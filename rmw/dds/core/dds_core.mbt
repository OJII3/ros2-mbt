///|
/// Pure DDS/ROS state machine: discovery, matching, reliable/best-effort
/// pub/sub, and bounded queues. The caller owns sockets, clocks, and tasks.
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
  priv mut last_now_ms : Int64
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
  let engine = match
    @rtps_discovery.DiscoveryEngine::new({
      participant: participant.copy(),
      reader_id: config.discovery_reader_id,
      writer_id: config.discovery_writer_id,
      destination: config.discovery_destination,
      first_sequence_number: config.first_sequence_number,
    }) {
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
    last_now_ms: 0L,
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
/// re-announcements. Calling `start` more than once is a no-op.
pub fn DdsCore::start(
  self : DdsCore,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  self.last_now_ms = now_ms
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
pub fn DdsCore::on_datagram(
  self : DdsCore,
  socket : CoreSocket,
  source : @rtps_core.Locator,
  bytes : Bytes,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  self.last_now_ms = now_ms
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
pub fn DdsCore::on_deadline(
  self : DdsCore,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  self.last_now_ms = now_ms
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
                match self.push_writer_messages(User, target, messages) {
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
pub fn DdsCore::close(
  self : DdsCore,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  self.last_now_ms = now_ms
  if self.closed {
    return Ok(())
  }
  let publisher_ids = self.publishers.map(fn(publisher) { publisher.id })
  let mut first_error : @errors.RosError? = None
  for id in publisher_ids {
    match self.close_publisher(id) {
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
    match self.close_subscription(id) {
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
pub fn DdsCore::subscription_queue_length(
  self : DdsCore,
  id : UInt64,
) -> Result[Int32, @errors.RosError] {
  self.subscription_queue_length_at(id, self.last_now_ms)
}

///|
/// Return the number of unexpired queued samples for a local subscription at
/// `now_ms`, discarding samples whose lifespan elapsed at `now_ms`.
/// Updates the core's last clock time to `now_ms`, which later calls that omit
/// a time use. A closed or unknown subscription id fails with `NotFound`.
pub fn DdsCore::subscription_queue_length_at(
  self : DdsCore,
  id : UInt64,
  now_ms : Int64,
) -> Result[Int32, @errors.RosError] {
  self.last_now_ms = now_ms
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
fn DdsCore::push_send(
  self : DdsCore,
  socket : CoreSocket,
  destination : @rtps_core.Locator,
  bytes : Bytes,
) -> Unit {
  let id = self.next_effect_id
  self.next_effect_id += 1UL
  self.effects.push({ id, kind: SendDatagram(socket, destination, bytes), })
}

///|
fn DdsCore::push_message(
  self : DdsCore,
  socket : CoreSocket,
  destination : @rtps_core.Locator,
  message : @rtps_core.Message,
) -> Result[Unit, @errors.RosError] {
  let bytes = match message.to_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.push_send(socket, destination, bytes)
  Ok(())
}

///|
fn DdsCore::apply_discovery_outputs(
  self : DdsCore,
  outputs : Array[@rtps_discovery.DiscoveryOutput],
) -> Result[Unit, @errors.RosError] {
  for output in outputs {
    match self.push_message(Discovery, output.destination, output.message) {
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
