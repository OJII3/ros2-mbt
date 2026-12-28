///|
/// Pure DDS/ROS state machine: discovery, matching, reliable/best-effort
/// pub/sub, and bounded queues. The caller owns sockets, clocks, and tasks.
///
/// The core keeps no clock of its own. Every entry point that depends on time
/// takes `now_ms` as a required argument and uses only the value of that call:
/// the caller passes its current time in milliseconds, and the core expects the
/// value to be monotonic across calls. The result of a call therefore depends
/// only on its arguments and the current state, never on the calls before it.
///
/// This package depends only on lower layers — `ros/names`, `ros/endpoints`,
/// `ros/discovery`, `ros/messages/rmw_dds_common`, `rmw`, `rmw/spec`,
/// `rtps/core`, `rtps/discovery`, `rtps/spec`, and `errors` — and none of them
/// imports this package, so the dependency graph stays acyclic. The discovery
/// engine is built with a `DiscoveryPolicy` whose `heartbeat_interval_ms` is
/// `DdsCoreConfig::heartbeat_interval_ms`; every other policy value keeps
/// `DiscoveryPolicy::default()`.
pub struct DdsCore {
  priv config : DdsCoreConfig
  priv engine : @rtps_discovery.DiscoveryEngine
  priv discovery_graph : RosDiscoveryGraph
  priv local_endpoints : Array[@rtps_discovery.SedpEndpointData]
  priv publishers : Array[CorePublisher]
  priv subscriptions : Array[CoreSubscription]
  priv service_clients : Array[CoreServiceClient]
  priv service_servers : Array[CoreServiceServer]
  priv mut effects : Array[Effect]
  priv mut events : Array[Event]
  priv mut replayed_sedp : Array[CoreReplayedSedp]
  priv mut next_effect_id : UInt64
  /// Effects whose send result has not been reported yet, keyed by effect id.
  priv pending_effects : Map[UInt64, CorePendingEffect]
  /// Failed datagrams waiting for their retry deadline.
  priv mut pending_retries : Array[CorePendingRetry]
  priv mut next_control_plan_id : UInt64
  priv mut failed_effect_count : UInt64
  priv mut last_effect_error : @errors.RosError?
  priv mut next_id : UInt64
  priv mut next_entity_key : UInt32
  /// Core entity ids whose entity has been removed. A reused id is handed out
  /// only after every pending event that mentions it has been dropped.
  priv free_entity_ids : Array[UInt64]
  /// RTPS entity keys released by removed local endpoints. Reusing a key
  /// bounds identifier growth across create/close cycles.
  priv free_entity_keys : Array[UInt32]
  priv mut next_spdp_announce_ms : Int64?
  priv mut started : Bool
  priv mut closed : Bool
  priv mut ros_node_namespace : String?
  priv mut ros_node_name : String?
  priv mut latest_graph_info : @rmw_dds_common.ParticipantEntitiesInfo?
  priv mut graph_publication_core_id : UInt64?
  priv mut graph_subscription_core_id : UInt64?
  priv user_locators : Array[@rtps_core.Locator]
  priv mut pending_unmatched : Array[CorePendingUserDatagram]
}

///|
pub fn DdsCore::new(
  config : DdsCoreConfig,
) -> Result[DdsCore, @errors.RosError] {
  if config.first_sequence_number < 1L {
    return Err(
      @errors.RosError::invalid_argument(
        "an SPDP sequence number must be positive",
      ),
    )
  }
  if config.spdp_announce_interval_ms <= 0L {
    return Err(
      @errors.RosError::invalid_argument(
        "the SPDP announcement interval must be positive",
      ),
    )
  }
  if config.heartbeat_interval_ms <= 0L {
    return Err(
      @errors.RosError::invalid_argument(
        "the heartbeat interval must be positive",
      ),
    )
  }
  let participant = config.participant.copy()
  // The discovery engine keeps its own copy of the timings it applies, so the
  // core hands it the interval it was configured with instead of letting the
  // discovery layer fall back to its default.
  let policy : @rtps_discovery.DiscoveryPolicy = {
    ..@rtps_discovery.DiscoveryPolicy::default(),
    heartbeat_interval_ms: config.heartbeat_interval_ms,
  }
  let engine = match
    @rtps_discovery.DiscoveryEngine::new(
      {
        participant: participant.copy(),
        reader_id: config.discovery_reader_id,
        writer_id: config.discovery_writer_id,
        destination: config.discovery_destination,
        first_sequence_number: config.first_sequence_number,
      },
      policy~,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let user_locators = match config.user_locator {
    Some(locator) => [locator]
    None => participant.default_unicast_locators()
  }
  let stored_config : DdsCoreConfig = {
    ..config,
    participant: participant.copy(),
  }
  Ok({
    config: stored_config,
    engine,
    discovery_graph: RosDiscoveryGraph::new(),
    local_endpoints: [],
    publishers: [],
    subscriptions: [],
    service_clients: [],
    service_servers: [],
    effects: [],
    events: [],
    replayed_sedp: [],
    next_effect_id: 1UL,
    pending_effects: Map([]),
    pending_retries: [],
    next_control_plan_id: 1UL,
    failed_effect_count: 0UL,
    last_effect_error: None,
    next_id: 1UL,
    next_entity_key: 1U,
    free_entity_ids: [],
    free_entity_keys: [],
    next_spdp_announce_ms: None,
    started: false,
    closed: false,
    ros_node_namespace: None,
    ros_node_name: None,
    latest_graph_info: None,
    graph_publication_core_id: None,
    graph_subscription_core_id: None,
    user_locators,
    pending_unmatched: [],
  })
}

///|
pub fn DdsCore::participant_guid(self : DdsCore) -> @rtps_core.Guid {
  self.config.participant.participant_guid()
}

///|
pub fn DdsCore::vendor_id(self : DdsCore) -> @rtps_core.VendorId {
  self.config.participant.vendor_id()
}

///|
pub fn DdsCore::is_closed(self : DdsCore) -> Bool {
  self.closed
}

///|
pub fn DdsCore::is_started(self : DdsCore) -> Bool {
  self.started
}

///|
/// Return the locator the driver should advertise for the discovery socket,
/// if the participant has a metatraffic unicast locator.
pub fn DdsCore::local_discovery_locator(self : DdsCore) -> @rtps_core.Locator? {
  let locators = self.config.participant.metatraffic_unicast_locators()
  if locators.length() == 0 {
    None
  } else {
    Some(locators[0])
  }
}

///|
/// Return the locator the driver should advertise for the user socket.
pub fn DdsCore::local_user_locator(self : DdsCore) -> @rtps_core.Locator? {
  if self.user_locators.length() == 0 {
    None
  } else {
    Some(self.user_locators[0])
  }
}

///|
pub fn DdsCore::discovered_participant_count(self : DdsCore) -> Int32 {
  self.discovery_graph.participant_count()
}

///|
/// Announce the local participant through SPDP and schedule periodic
/// re-announcements from `now_ms` on. Calling `start` more than once is a
/// no-op.
///
/// `now_ms` is the caller's current time in milliseconds; the core keeps no
/// clock and requires the times passed to it to be monotonic.
pub fn DdsCore::start(
  self : DdsCore,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  if self.started {
    return Ok(())
  }
  let outputs = match self.engine.announce_spdp(false) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match self.apply_discovery_outputs(outputs) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  self.next_spdp_announce_ms = Some(
    now_ms + self.config.spdp_announce_interval_ms,
  )
  self.started = true
  Ok(())
}

///|
/// Return the earliest deadline the driver should schedule `on_deadline` for.
pub fn DdsCore::next_deadline_ms(self : DdsCore) -> Int64? {
  if self.closed {
    return None
  }
  let mut deadline = self.engine.next_deadline()
  match self.next_spdp_announce_ms {
    Some(value) => deadline = core_min_deadline(deadline, value)
    None => ()
  }
  for publisher in self.publishers {
    for target in publisher.targets {
      match target.next_heartbeat_ms {
        Some(value) => deadline = core_min_deadline(deadline, value)
        None => ()
      }
    }
  }
  for retry in self.pending_retries {
    deadline = core_min_deadline(deadline, retry.at_ms)
  }
  for client in self.service_clients {
    for record in client.issued {
      if record.expired {
        continue
      }
      if core_service_has_queued_response(client, record.token) {
        continue
      }
      match record.deadline_ms {
        Some(value) => deadline = core_min_deadline(deadline, value)
        None => ()
      }
    }
  }
  match lifespan_next_deadline_ms(self) {
    Some(value) => deadline = core_min_deadline(deadline, value)
    None => ()
  }
  deadline
}

///|
fn core_min_deadline(current : Int64?, candidate : Int64) -> Int64? {
  match current {
    Some(value) => Some(value.min(candidate))
    None => Some(candidate)
  }
}

///|
/// Receive one datagram at the caller's current time `now_ms`.
///
/// The core keeps no clock, so `now_ms` is used for this call only and must be
/// monotonic with the times passed to other calls.
pub fn DdsCore::on_datagram(
  self : DdsCore,
  socket : CoreSocket,
  source : @rtps_core.Locator,
  bytes : Bytes,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  self.expire_lifespan(now_ms)
  let message = match @rtps_core.Message::from_bytes(bytes) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match socket {
    Discovery => {
      let effects = self.engine.receive(message, source, now_ms)
      let rejected = effects.errors
      match self.apply_discovery_effects(effects, now_ms) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
      if rejected.length() > 0 {
        return Err(rejected[0])
      }
      Ok(())
    }
    User => self.handle_user_message(message, source, now_ms)
  }
}

///|
/// Advance deadlines that are due at the caller's current time `now_ms`.
///
/// The core keeps no clock, so `now_ms` is used for this call only and must be
/// monotonic with the times passed to other calls.
pub fn DdsCore::on_deadline(
  self : DdsCore,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  let mut first_error : @errors.RosError? = None
  self.expire_lifespan(now_ms)
  let effects = self.engine.advance(now_ms)
  match self.apply_discovery_effects(effects, now_ms) {
    Ok(_) => ()
    Err(message) =>
      match first_error {
        None => first_error = Some(message)
        Some(_) => ()
      }
  }
  match self.next_spdp_announce_ms {
    Some(deadline) if now_ms >= deadline => {
      self.next_spdp_announce_ms = Some(
        now_ms + self.config.spdp_announce_interval_ms,
      )
      match self.engine.announce_spdp(false) {
        Ok(outputs) =>
          match self.apply_discovery_outputs(outputs) {
            Ok(_) => ()
            Err(message) =>
              match first_error {
                None => first_error = Some(message)
                Some(_) => ()
              }
          }
        Err(message) =>
          match first_error {
            None => first_error = Some(message)
            Some(_) => ()
          }
      }
    }
    _ => ()
  }
  let due_retries : Array[CorePendingRetry] = []
  let waiting_retries : Array[CorePendingRetry] = []
  for retry in self.pending_retries {
    if retry.at_ms <= now_ms {
      due_retries.push(retry)
    } else {
      waiting_retries.push(retry)
    }
  }
  self.pending_retries = waiting_retries
  for retry in due_retries {
    self.push_send(
      retry.socket,
      retry.destination,
      retry.bytes,
      RetrySend(retry.remaining),
    )
  }
  for publisher in self.publishers {
    for target in publisher.targets {
      match target.writer {
        Reliable(state) =>
          match target.next_heartbeat_ms {
            Some(deadline) if now_ms >= deadline => {
              let messages = match state.heartbeat_messages() {
                Ok(value) => value
                Err(message) => {
                  self.emit_endpoint_error(publisher.id, message)
                  []
                }
              }
              if messages.length() > 0 {
                match
                  self.push_writer_messages(
                    User,
                    publisher.id,
                    target,
                    messages,
                  ) {
                  Ok(_) => state.commit_heartbeat()
                  Err(message) =>
                    self.emit_endpoint_error(publisher.id, message)
                }
              }
              if state.history_length() == 0 {
                target.next_heartbeat_ms = None
              } else {
                target.next_heartbeat_ms = Some(
                  now_ms + self.config.heartbeat_interval_ms,
                )
              }
            }
            _ => ()
          }
        BestEffort(_) => ()
      }
    }
  }
  for client in self.service_clients {
    for record in client.issued {
      if record.expired {
        continue
      }
      if core_service_has_queued_response(client, record.token) {
        continue
      }
      match record.deadline_ms {
        Some(deadline) if now_ms >= deadline => {
          record.expired = true
          self.events.push(
            RequestExpired(client.id, @rmw.RequestToken::new(record.token)),
          )
        }
        _ => ()
      }
    }
  }
  match first_error {
    Some(message) => Err(message)
    None => Ok(())
  }
}

///|
/// Close the core at the caller's current time `now_ms`.
///
/// Every local publisher and subscription is closed at `now_ms`, so the
/// `ros_discovery_info` notification sent for each removal carries that time.
/// The core keeps no clock and requires the times passed to it to be monotonic.
pub fn DdsCore::close(
  self : DdsCore,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  let publisher_ids = self.publishers.map(fn(publisher) { publisher.id })
  let mut first_error : @errors.RosError? = None
  for id in publisher_ids {
    match self.close_publisher(id, now_ms) {
      Ok(_) => ()
      Err(message) =>
        match first_error {
          None => first_error = Some(message)
          Some(_) => ()
        }
    }
  }
  let subscription_ids = self.subscriptions.map(fn(subscription) {
    subscription.id
  })
  for id in subscription_ids {
    match self.close_subscription(id, now_ms) {
      Ok(_) => ()
      Err(message) =>
        match first_error {
          None => first_error = Some(message)
          Some(_) => ()
        }
    }
  }
  let client_ids = self.service_clients.map(fn(client) { client.id })
  for id in client_ids {
    self.discard_service_client(id)
  }
  let server_ids = self.service_servers.map(fn(server) { server.id })
  for id in server_ids {
    self.discard_service_server(id)
  }
  let outputs = match self.engine.announce_spdp(true) {
    Ok(value) => Some(value)
    Err(message) => {
      match first_error {
        None => first_error = Some(message)
        Some(_) => ()
      }
      None
    }
  }
  match outputs {
    Some(value) =>
      match self.apply_discovery_outputs(value) {
        Ok(_) => ()
        Err(message) =>
          match first_error {
            None => first_error = Some(message)
            Some(_) => ()
          }
      }
    None => ()
  }
  self.closed = true
  self.next_spdp_announce_ms = None
  self.pending_effects.clear()
  self.pending_retries = []
  self.latest_graph_info = None
  self.graph_publication_core_id = None
  self.graph_subscription_core_id = None
  self.pending_unmatched = []
  self.events.push(Closed)
  match first_error {
    Some(message) => Err(message)
    None => Ok(())
  }
}

///|
/// Return a snapshot of the ROS graph built from discovered SEDP endpoints,
/// received `ros_discovery_info` samples, and local endpoints.
///
/// When the local node identity is configured, a local
/// `ParticipantEntitiesInfo` sample is synthesized so local endpoints map to
/// the local node. Local graph-discovery endpoints are excluded. The
/// conversion is lossy; use `graph_snapshot` to inspect what was skipped.
pub fn DdsCore::graph(self : DdsCore) -> @rmw.Graph {
  self.graph_snapshot().graph()
}

///|
/// Return the ROS graph snapshot together with the diagnostics of the
/// DDS-to-ROS conversion.
///
/// The graph matches `graph`. Every discovered or local entry that the
/// conversion skipped is counted in the returned diagnostics; a failure to
/// synthesize the local `ParticipantEntitiesInfo` sample is counted as
/// `LocalEntities`.
pub fn DdsCore::graph_snapshot(self : DdsCore) -> GraphSnapshot {
  let diagnostics = GraphDiagnostics::new()
  let participants = self.discovery_graph.ros_participants()
  match (self.ros_node_namespace, self.ros_node_name) {
    (Some(_), Some(_)) =>
      match self.local_participant_entities_info() {
        Ok(info) => participants.push(info)
        Err(_) => diagnostics.record(LocalEntities)
      }
    _ => ()
  }
  let endpoints = self.discovery_graph.publications()
  for endpoint in self.discovery_graph.subscriptions() {
    endpoints.push(endpoint)
  }
  for endpoint in self.local_endpoints {
    if endpoint.topic_name() == @ros_discovery.ROS_DISCOVERY_INFO_TOPIC_NAME {
      continue
    }
    let gid = endpoint.endpoint_guid()
    let mut exists = false
    for known in endpoints {
      if known.endpoint_guid() == gid {
        exists = true
        break
      }
    }
    if !exists {
      endpoints.push(endpoint.copy())
    }
  }
  let graph = rmw_graph_build(participants, endpoints, diagnostics)
  { graph, diagnostics, }
}

///|
pub fn DdsCore::ros_discovery_graph(self : DdsCore) -> RosDiscoveryGraph {
  self.discovery_graph.snapshot()
}

///|
pub fn DdsCore::ros_node_name(self : DdsCore) -> String? {
  self.ros_node_name
}

///|
pub fn DdsCore::ros_node_namespace(self : DdsCore) -> String? {
  self.ros_node_namespace
}

///|
pub fn DdsCore::latest_ros_discovery_info(
  self : DdsCore,
) -> @rmw_dds_common.ParticipantEntitiesInfo? {
  match self.latest_graph_info {
    Some(info) => Some(info.copy())
    None => None
  }
}

///|
pub fn DdsCore::local_endpoints(
  self : DdsCore,
) -> Array[@rtps_discovery.SedpEndpointData] {
  self.local_endpoints.map(fn(endpoint) { endpoint.copy() })
}

///|
/// Take all pending effects, clearing the queue.
pub fn DdsCore::take_effects(self : DdsCore) -> Array[Effect] {
  let effects = self.effects
  self.effects = []
  effects
}

///|
/// Report the outcome of one effect produced by the core.
///
/// The driver calls this once per effect after attempting the send: `Ok` when
/// the datagram was handed to the socket, `Err` with the send error when it
/// was not. `now_ms` is the caller's current time in milliseconds and is used
/// only to schedule the recovery of a failure. The core keeps no clock, so the
/// value is used for this call only.
///
/// A failure increments `failed_effect_count`, is kept by `last_effect_error`,
/// and recovers according to what the effect was for:
///
/// - A discovery datagram is queued again verbatim and re-emitted by the
///   `on_deadline` call at `now_ms + 100`, up to two retries per datagram. A
///   retry that is not due yet is included in `next_deadline_ms`.
/// - A user datagram for a reliable writer target re-arms that target's
///   heartbeat deadline to `now_ms + 100` when it retains history, so the
///   next `on_deadline` sends a HEARTBEAT and the reader NACKs the samples it
///   still misses.
/// - The control messages of a reliable reader plan are committed only when
///   every effect of the plan was reported as sent. A failure drops the plan
///   without advancing the reader's control counts or acknowledged bound, so
///   the next HEARTBEAT plans the same response again.
/// - A best-effort user datagram cannot be retransmitted by RTPS; only the
///   failure is recorded.
///
/// An id the core does not know — never issued, already reported, or issued
/// before the core was closed — is ignored, so reporting the result of an
/// effect twice changes nothing.
pub fn DdsCore::on_effect_result(
  self : DdsCore,
  effect_id : UInt64,
  result : Result[Unit, @errors.RosError],
  now_ms : Int64,
) -> Unit {
  let pending = match self.pending_effects.remove_and_get(effect_id) {
    Some(value) => value
    None => return
  }
  match result {
    Ok(_) => self.complete_effect(pending.recovery)
    Err(error) => {
      self.failed_effect_count += 1UL
      self.last_effect_error = Some(error)
      self.recover_failed_effect(pending, now_ms)
    }
  }
}

///|
/// Number of send failures reported through `on_effect_result` since the core
/// was created. Results reported after the core was closed are ignored and not
/// counted.
pub fn DdsCore::failed_effect_count(self : DdsCore) -> UInt64 {
  self.failed_effect_count
}

///|
/// Error of the most recently reported send failure, or `None` when no send
/// failure was reported.
pub fn DdsCore::last_effect_error(self : DdsCore) -> @errors.RosError? {
  self.last_effect_error
}

///|
fn DdsCore::complete_effect(
  self : DdsCore,
  recovery : CoreEffectRecovery,
) -> Unit {
  match recovery {
    ReaderControlPlan(subscription_id, endpoint_guid, plan_id) =>
      self.resolve_reader_control_plan(
        subscription_id, endpoint_guid, plan_id, true,
      )
    RetrySend(_) | WriterHeartbeat(_, _) | Record => ()
  }
}

///|
fn DdsCore::recover_failed_effect(
  self : DdsCore,
  pending : CorePendingEffect,
  now_ms : Int64,
) -> Unit {
  match pending.recovery {
    RetrySend(remaining) =>
      if remaining > 0 {
        self.pending_retries.push({
          at_ms: now_ms + CORE_SEND_RETRY_DELAY_MS,
          socket: pending.socket,
          destination: pending.destination,
          bytes: pending.bytes,
          remaining: remaining - 1,
        })
      }
    WriterHeartbeat(publisher_id, endpoint_guid) =>
      match self.writer_target_for(publisher_id, endpoint_guid) {
        Some(target) =>
          match target.writer {
            Reliable(state) =>
              if state.history_length() > 0 {
                let retry_at = now_ms + CORE_SEND_RETRY_DELAY_MS
                match target.next_heartbeat_ms {
                  Some(existing) =>
                    target.next_heartbeat_ms = Some(existing.min(retry_at))
                  None => target.next_heartbeat_ms = Some(retry_at)
                }
              }
            BestEffort(_) => ()
          }
        None => ()
      }
    ReaderControlPlan(subscription_id, endpoint_guid, plan_id) =>
      self.resolve_reader_control_plan(
        subscription_id, endpoint_guid, plan_id, false,
      )
    Record => ()
  }
}

///|
fn DdsCore::writer_target_for(
  self : DdsCore,
  publisher_id : UInt64,
  endpoint_guid : @rtps_core.Guid,
) -> CoreWriterTarget? {
  match self.find_publisher_index(publisher_id) {
    Some(index) => {
      for target in self.publishers[index].targets {
        if target.endpoint_guid == endpoint_guid {
          return Some(target)
        }
      }
      None
    }
    None => None
  }
}

///|
fn DdsCore::reader_target_for(
  self : DdsCore,
  subscription_id : UInt64,
  endpoint_guid : @rtps_core.Guid,
) -> CoreReaderTarget? {
  match self.find_subscription_index(subscription_id) {
    Some(index) => {
      for target in self.subscriptions[index].targets {
        if target.endpoint_guid == endpoint_guid {
          return Some(target)
        }
      }
      None
    }
    None => None
  }
}

///|
/// Record the outcome of one effect of a reader control plan. The plan is
/// committed when its last outstanding effect succeeds, and dropped without
/// committing when any effect failed. A plan whose target was removed is
/// dropped.
fn DdsCore::resolve_reader_control_plan(
  self : DdsCore,
  subscription_id : UInt64,
  endpoint_guid : @rtps_core.Guid,
  plan_id : UInt64,
  succeeded : Bool,
) -> Unit {
  let target = match self.reader_target_for(subscription_id, endpoint_guid) {
    Some(value) => value
    None => return
  }
  let state = match target.reader {
    Reliable(state) => state
    BestEffort(_) => return
  }
  let retained : Array[CoreReaderControlPlanState] = []
  let mut completed : CoreReaderControlPlanState? = None
  for entry in target.pending_control_plans {
    if entry.plan_id != plan_id {
      retained.push(entry)
      continue
    }
    if !succeeded {
      entry.failed = true
    }
    entry.outstanding -= 1
    if entry.outstanding <= 0 {
      completed = Some(entry)
    } else {
      retained.push(entry)
    }
  }
  target.pending_control_plans = retained
  match completed {
    Some(entry) => if !entry.failed { state.commit_plan(entry.plan) }
    None => ()
  }
}

///|
/// Take all pending events, clearing the queue.
pub fn DdsCore::take_events(self : DdsCore) -> Array[Event] {
  let events = self.events
  self.events = []
  events
}

///|
/// Return the number of registered local publishers.
pub fn DdsCore::publisher_count(self : DdsCore) -> Int32 {
  self.publishers.length()
}

///|
/// Return the number of registered local subscriptions.
pub fn DdsCore::subscription_count(self : DdsCore) -> Int32 {
  self.subscriptions.length()
}

///|
/// Return the index of a registered publisher.
///
/// Closing removes a publisher, so a closed or never-registered id is unknown
/// and fails with `NotFound`.
fn DdsCore::open_publisher_index(
  self : DdsCore,
  id : UInt64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.find_publisher_index(id) {
    Some(value) => value
    None =>
      return Err(@errors.RosError::not_found("the publisher is not registered"))
  }
  Ok(index)
}

///|
/// Return the index of a registered subscription.
///
/// Closing removes a subscription, so a closed or never-registered id is
/// unknown and fails with `NotFound`.
fn DdsCore::open_subscription_index(
  self : DdsCore,
  id : UInt64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.find_subscription_index(id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the subscription is not registered"),
      )
  }
  Ok(index)
}

///|
/// Return the number of matched remote subscriptions. A closed or unknown
/// publisher id fails with `NotFound`.
pub fn DdsCore::publisher_matched_subscription_count(
  self : DdsCore,
  id : UInt64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.open_publisher_index(id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(self.publishers[index].targets.length())
}

///|
/// Return the endpoint GUID of a publisher. A closed or unknown publisher id
/// fails with `NotFound`.
pub fn DdsCore::publisher_gid(
  self : DdsCore,
  id : UInt64,
) -> Result[@rtps_core.Guid, @errors.RosError] {
  let index = match self.open_publisher_index(id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(self.publishers[index].endpoint_guid)
}

///|
/// Return the endpoint GUID of a subscription. A closed or unknown
/// subscription id fails with `NotFound`.
pub fn DdsCore::subscription_gid(
  self : DdsCore,
  id : UInt64,
) -> Result[@rtps_core.Guid, @errors.RosError] {
  let index = match self.open_subscription_index(id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(self.subscriptions[index].endpoint_guid)
}

///|
/// Return the number of matched remote publications. A closed or unknown
/// subscription id fails with `NotFound`.
pub fn DdsCore::subscription_matched_publication_count(
  self : DdsCore,
  id : UInt64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.open_subscription_index(id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(self.subscriptions[index].targets.length())
}

///|
/// Return the number of unexpired queued samples for a local subscription at
/// `now_ms`, discarding samples whose lifespan elapsed at `now_ms`.
/// A closed or unknown subscription id fails with `NotFound`.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::subscription_queue_length(
  self : DdsCore,
  id : UInt64,
  now_ms : Int64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.open_subscription_index(id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let subscription = self.subscriptions[index]
  ignore(core_prune_subscription_queue(subscription, now_ms))
  Ok(subscription.queue.length())
}

///|
/// Return the maximum retained reliable history length across a publisher's
/// matched remote subscriptions. A closed or unknown publisher id fails with
/// `NotFound`.
pub fn DdsCore::publisher_history_length(
  self : DdsCore,
  id : UInt64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.open_publisher_index(id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let publisher = self.publishers[index]
  Ok(
    publisher.targets.fold(init=0, fn(length, target) {
      match target.writer {
        Reliable(state) => length.max(state.history_length())
        BestEffort(_) => length
      }
    }),
  )
}

///|
/// Return the next sequence number of a publisher. A closed or unknown
/// publisher id fails with `NotFound`.
pub fn DdsCore::publisher_next_sequence_number(
  self : DdsCore,
  id : UInt64,
) -> Result[Int64, @errors.RosError] {
  let index = match self.open_publisher_index(id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(self.publishers[index].next_sequence_number)
}

///|
fn DdsCore::find_publisher_index(self : DdsCore, id : UInt64) -> Int32? {
  self.publishers.search_by(fn(publisher) { publisher.id == id })
}

///|
fn DdsCore::find_subscription_index(self : DdsCore, id : UInt64) -> Int32? {
  self.subscriptions.search_by(fn(subscription) { subscription.id == id })
}

///|
fn DdsCore::find_local_endpoint_index(
  self : DdsCore,
  endpoint_guid : @rtps_core.Guid,
) -> Int32? {
  self.local_endpoints.search_by(fn(endpoint) {
    endpoint.endpoint_guid() == endpoint_guid
  })
}

///|
fn core_entity_key_uint(key : Bytes) -> UInt32 {
  (key[0].to_uint() << 16) | (key[1].to_uint() << 8) | key[2].to_uint()
}

///|
/// Take a 24-bit RTPS entity key from the free list, or advance the
/// allocator. The key `0x677068` (`"gph"`) is reserved for the built-in ROS
/// graph endpoints and is never handed out.
fn DdsCore::allocate_entity_key(
  self : DdsCore,
) -> Result[UInt32, @errors.RosError] {
  match self.free_entity_keys.pop() {
    Some(key) => Ok(key)
    None => {
      if self.next_entity_key > 0xFFFFFFU {
        return Err(
          @errors.RosError::capacity_exceeded(
            "the DDS participant exhausted its RTPS endpoint identifiers",
          ),
        )
      }
      if self.next_entity_key == 0x677068U {
        self.next_entity_key += 1U
      }
      let key = self.next_entity_key
      self.next_entity_key += 1U
      Ok(key)
    }
  }
}

///|
/// Return the entity key of `endpoint_guid` to the free list. Callers must
/// only release keys they took from `allocate_entity_key`.
fn DdsCore::release_endpoint_key(
  self : DdsCore,
  endpoint_guid : @rtps_core.Guid,
) -> Unit {
  self.release_entity_key(endpoint_guid.entity_id())
}

///|
/// Return the key of `endpoint_id` to the free list. Callers must only release
/// keys they took from `allocate_entity_key`.
fn DdsCore::release_entity_key(
  self : DdsCore,
  endpoint_id : @rtps_core.EntityId,
) -> Unit {
  self.free_entity_keys.push(core_entity_key_uint(endpoint_id.key()))
}

///|
fn DdsCore::allocate_endpoint_id(
  self : DdsCore,
  kind : Byte,
) -> Result[@rtps_core.EntityId, @errors.RosError] {
  let key = match self.allocate_entity_key() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  @rtps_core.EntityId::new(
    Bytes::from_array([
      (key >> 16).to_byte(),
      (key >> 8).to_byte(),
      key.to_byte(),
    ]),
    kind,
  )
}

///|
/// Return whether an event mentions the entity `id`.
fn core_event_references_id(event : Event, id : UInt64) -> Bool {
  match event {
    SampleAvailable(value)
    | RequestAvailable(value)
    | Matched(value, _)
    | ResponseAvailable(value, _)
    | RequestExpired(value, _)
    | LateResponseDropped(value, _)
    | EndpointError(value, _) => value == id
    GraphChanged | Closed => false
  }
}

///|
/// Drop every pending event that mentions `id`. A reused id must not deliver
/// events raised for the entity that previously owned it.
fn DdsCore::purge_events_for_id(self : DdsCore, id : UInt64) -> Unit {
  let retained : Array[Event] = []
  for event in self.events {
    if !core_event_references_id(event, id) {
      retained.push(event)
    }
  }
  self.events = retained
}

///|
/// Allocate a core entity id. A released id is reused only after its pending
/// events have been dropped, so an event can never reach a newer entity that
/// inherited the id.
fn DdsCore::allocate_entity_id(self : DdsCore) -> UInt64 {
  match self.free_entity_ids.pop() {
    Some(id) => {
      self.purge_events_for_id(id)
      id
    }
    None => {
      let id = self.next_id
      self.next_id += 1UL
      id
    }
  }
}

///|
fn DdsCore::release_entity_id(self : DdsCore, id : UInt64) -> Unit {
  self.free_entity_ids.push(id)
}

///|
/// Delay before a failed discovery datagram is sent again and before a failed
/// reliable writer datagram re-arms the heartbeat of its target.
const CORE_SEND_RETRY_DELAY_MS : Int64 = 100L

///|
/// How many times a failed discovery datagram is retried before the failure is
/// only recorded.
const CORE_SEND_RETRY_ATTEMPTS : Int32 = 2

///|
fn DdsCore::push_send(
  self : DdsCore,
  socket : CoreSocket,
  destination : @rtps_core.Locator,
  bytes : Bytes,
  recovery : CoreEffectRecovery,
) -> Unit {
  let id = self.next_effect_id
  self.next_effect_id += 1UL
  self.effects.push({ id, kind: SendDatagram(socket, destination, bytes), })
  self.pending_effects.set(id, { socket, destination, bytes, recovery, })
}

///|
fn DdsCore::push_message(
  self : DdsCore,
  socket : CoreSocket,
  destination : @rtps_core.Locator,
  message : @rtps_core.Message,
  recovery : CoreEffectRecovery,
) -> Result[Unit, @errors.RosError] {
  let bytes = match message.to_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.push_send(socket, destination, bytes, recovery)
  Ok(())
}

///|
fn DdsCore::apply_discovery_outputs(
  self : DdsCore,
  outputs : Array[@rtps_discovery.DiscoveryOutput],
) -> Result[Unit, @errors.RosError] {
  for output in outputs {
    match
      self.push_message(
        Discovery,
        output.destination,
        output.message,
        RetrySend(CORE_SEND_RETRY_ATTEMPTS),
      ) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  Ok(())
}

///|
fn DdsCore::apply_discovery_effects(
  self : DdsCore,
  effects : @rtps_discovery.DiscoveryEffects,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  match self.apply_discovery_outputs(effects.outgoing) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  self.handle_discovery_events(effects.events, now_ms)
}

///|
fn DdsCore::emit_graph_changed(self : DdsCore) -> Unit {
  self.events.push(GraphChanged)
}

///|
fn DdsCore::emit_endpoint_error(
  self : DdsCore,
  id : UInt64,
  error : @errors.RosError,
) -> Unit {
  self.events.push(EndpointError(id, error))
}

///|
fn DdsCore::emit_sample_available(self : DdsCore, id : UInt64) -> Unit {
  self.events.push(SampleAvailable(id))
}
