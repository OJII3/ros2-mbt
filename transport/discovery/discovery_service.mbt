///|
/// Default timeout for waiting on discovery graph state.
pub const DEFAULT_DISCOVERY_TIMEOUT_MS : Int32 = 10_000

///|
/// Coordinates a discovery session with an in-memory discovery graph.
///
/// The service owns the discovery graph and serializes all event receives so
/// concurrent waiters observe one shared, fully ingested graph.
pub struct DiscoveryService {
  priv session : DiscoverySession
  priv graph : DiscoveryGraph
  priv receive_lock : @async.Mutex
}

///|
/// Create a discovery service from a discovery session.
pub fn DiscoveryService::new(session : DiscoverySession) -> DiscoveryService {
  { session, graph: DiscoveryGraph::new(), receive_lock: Mutex(), }
}

///|
/// Send one SPDP announcement through the underlying session.
pub async fn DiscoveryService::announce_once(
  self : DiscoveryService,
) -> Result[Unit, @errors.RosError] {
  self.session.announce_once()
}

///|
/// Send one SPDP announcement through a caller-provided socket.
pub async fn DiscoveryService::announce_once_on(
  self : DiscoveryService,
  socket : @wire.Udp,
) -> Result[Unit, @errors.RosError] {
  self.session.announce_once_on(socket)
}

///|
/// Send the local participant dispose through the underlying session.
pub async fn DiscoveryService::dispose_once(
  self : DiscoveryService,
) -> Result[Unit, @errors.RosError] {
  self.session.dispose_once()
}

///|
/// Send the local participant dispose through a caller-provided socket.
pub async fn DiscoveryService::dispose_once_on(
  self : DiscoveryService,
  socket : @wire.Udp,
) -> Result[Unit, @errors.RosError] {
  self.session.dispose_once_on(socket)
}

///|
/// Produce one reliable announcement using the engine's unique builtin writer.
pub async fn DiscoveryService::announce_sedp_once(
  self : DiscoveryService,
  endpoint : @rtps.SedpEndpointData,
  remote_participant : @rtps.SpdpParticipantData,
) -> Result[Unit, @errors.RosError] {
  self.send_sedp(endpoint, [remote_participant], false)
}

///|
async fn DiscoveryService::send_sedp(
  self : DiscoveryService,
  endpoint : @rtps.SedpEndpointData,
  remotes : Array[@rtps.SpdpParticipantData],
  dispose : Bool,
) -> Result[Unit, @errors.RosError] {
  match self.queue_sedp(endpoint, remotes, dispose) {
    Ok(_) => self.flush_outgoing()
    Err(message) => Err(message)
  }
}

///|
fn DiscoveryService::queue_sedp(
  self : DiscoveryService,
  endpoint : @rtps.SedpEndpointData,
  remotes : Array[@rtps.SpdpParticipantData],
  dispose : Bool,
) -> Result[Unit, @errors.RosError] {
  let outgoing = match
    self.session.engine.announce_sedp(endpoint, remotes, dispose) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.session.enqueue_outgoing(outgoing)
  self.session.notify_deadline_change()
  Ok(())
}

///|
/// Queue one local SEDP endpoint sample to every discovered participant,
/// borrowing participants only for the synchronous admission call.
fn DiscoveryService::queue_sedp_to_discovered(
  self : DiscoveryService,
  endpoint : @rtps.SedpEndpointData,
  dispose : Bool,
) -> Result[Unit, @errors.RosError] {
  self.queue_sedp(endpoint, self.graph.participants_for_read(), dispose)
}

///|
/// Send one local SEDP endpoint announcement to every discovered participant.
pub async fn DiscoveryService::announce_sedp_to_all(
  self : DiscoveryService,
  endpoint : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  match self.queue_sedp_to_discovered(endpoint, false) {
    Ok(_) => self.flush_outgoing()
    Err(message) => Err(message)
  }
}

///|
/// Send a local SEDP endpoint dispose sample to every discovered participant.
pub async fn DiscoveryService::dispose_sedp_to_all(
  self : DiscoveryService,
  endpoint : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  match self.queue_sedp_to_discovered(endpoint, true) {
    Ok(_) => self.flush_outgoing()
    Err(message) => Err(message)
  }
}

///|
/// Send a local SEDP endpoint announcement a finite number of times.
pub async fn DiscoveryService::announce_sedp_n(
  self : DiscoveryService,
  endpoint : @rtps.SedpEndpointData,
  interval_ms : Int32,
  count : Int32,
) -> Result[Unit, @errors.RosError] {
  if interval_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the SEDP announcement interval must be positive",
      ),
    )
  }
  if count < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the SEDP announcement count must not be negative",
      ),
    )
  }
  for index in 0..<count {
    if index > 0 {
      @async.sleep(interval_ms)
    }
    if self.announce_sedp_to_all(endpoint) is Err(message) {
      return Err(message)
    }
  }
  Ok(())
}

///|
/// Announce a local SEDP endpoint until the surrounding async task is stopped.
pub async fn DiscoveryService::announce_sedp_forever(
  self : DiscoveryService,
  endpoint : @rtps.SedpEndpointData,
  interval_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  if interval_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the SEDP announcement interval must be positive",
      ),
    )
  }
  while true {
    if self.announce_sedp_to_all(endpoint) is Err(message) {
      return Err(message)
    }
    @async.sleep(interval_ms)
  } nobreak {
    Ok(())
  }
}

///|
/// Return the next sequence number for a local SEDP endpoint kind.
pub fn DiscoveryService::next_sedp_sequence_number(
  self : DiscoveryService,
  kind : @rtps.SedpEndpointKind,
) -> Int64 {
  self.session.engine.next_sedp_sequence_number(kind)
}

///|
/// Receive one SPDP or SEDP event and upsert it into the graph.
pub async fn DiscoveryService::receive_once(
  self : DiscoveryService,
) -> Result[(@socket.Addr, @rtps.DiscoveryEvent), @errors.RosError] {
  self.receive_lock.acquire()
  defer self.receive_lock.release()
  self.receive_once_unlocked()
}

///|
async fn DiscoveryService::receive_once_unlocked(
  self : DiscoveryService,
) -> Result[(@socket.Addr, @rtps.DiscoveryEvent), @errors.RosError] {
  let (received_event, source) = match self.session.receive_once() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let event = match received_event {
    Publication(endpoint) =>
      @rtps.DiscoveryEvent::Publication(
        self.endpoint_with_participant_locator(endpoint),
      )
    Subscription(endpoint) =>
      Subscription(self.endpoint_with_participant_locator(endpoint))
    other => other
  }
  self.graph.ingest(event)
  Ok((source, event))
}

///|
/// Wait until `predicate` accepts the current discovery graph snapshot.
///
/// The current snapshot is checked before waiting. Event receives are
/// serialized and always ingested into the shared graph; waiters recheck the
/// graph after acquiring the receive lock so no waiter loses another waiter's
/// event. Returns an error after `timeout_ms`.
pub async fn DiscoveryService::wait_for_graph(
  self : DiscoveryService,
  predicate : (DiscoveryGraph) -> Bool,
  timeout_ms~ : Int32 = DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[DiscoveryGraph, @errors.RosError] {
  let timeout_message = "discovery wait timed out after " +
    timeout_ms.to_string() +
    " ms"
  self.wait_for_graph_until(predicate, timeout_ms, timeout_message)
}

///|
async fn DiscoveryService::receive_for_wait(
  self : DiscoveryService,
  predicate : (DiscoveryGraph) -> Bool,
) -> Result[DiscoveryGraph?, @errors.RosError] {
  self.receive_lock.acquire()
  defer self.receive_lock.release()
  let snapshot = self.graph()
  if predicate(snapshot) {
    return Ok(Some(snapshot))
  }
  match self.receive_once_unlocked() {
    Ok(_) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
async fn DiscoveryService::wait_for_graph_until(
  self : DiscoveryService,
  predicate : (DiscoveryGraph) -> Bool,
  timeout_ms : Int32,
  timeout_message : String,
) -> Result[DiscoveryGraph, @errors.RosError] {
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery wait timeout must be positive",
      ),
    )
  }
  let snapshot = self.graph()
  if predicate(snapshot) {
    return Ok(snapshot)
  }
  let result = @async.with_timeout_opt(timeout_ms, async fn() {
    while true {
      match self.receive_for_wait(predicate) {
        Ok(Some(snapshot)) => return Ok(snapshot)
        Ok(None) => {
          let updated = self.graph()
          if predicate(updated) {
            return Ok(updated)
          }
        }
        Err(message) => return Err(message)
      }
    } nobreak {
      Err(@errors.RosError::invalid_state("discovery wait stopped"))
    }
  })
  match result {
    Some(Ok(snapshot)) => Ok(snapshot)
    Some(Err(message)) => Err(message)
    None => {
      let snapshot = self.graph()
      if predicate(snapshot) {
        Ok(snapshot)
      } else {
        Err(@errors.RosError::timeout(timeout_message))
      }
    }
  }
}

///|
/// Return whether a UDP locator has an unspecified address.
fn discovery_locator_has_unspecified_address(locator : @rtps.Locator) -> Bool {
  let address = locator.address()
  if locator.kind() == @rtps.LOCATOR_KIND_UDP_V4 {
    address[12] == 0 && address[13] == 0 && address[14] == 0 && address[15] == 0
  } else if locator.kind() == @rtps.LOCATOR_KIND_UDP_V6 {
    let mut unspecified = true
    for byte in address {
      if byte != 0 {
        unspecified = false
        break
      }
    }
    unspecified
  } else {
    false
  }
}

///|
/// Resolve unspecified endpoint locators and use participant defaults when absent.
fn DiscoveryService::endpoint_with_participant_locator(
  self : DiscoveryService,
  endpoint : @rtps.SedpEndpointData,
) -> @rtps.SedpEndpointData {
  for participant in self.graph.participants_for_read() {
    if participant.participant_guid().prefix() !=
      endpoint.endpoint_guid().prefix() {
      continue
    }
    let endpoint_locators = endpoint.unicast_locators()
    if endpoint_locators.length() > 0 {
      let normalized_locators : Array[@rtps.Locator] = []
      for locator in endpoint_locators {
        if !discovery_locator_has_unspecified_address(locator) {
          normalized_locators.push(locator)
          continue
        }
        let mut replacements = 0
        for default_locator in participant.default_unicast_locators() {
          if default_locator.kind() != locator.kind() ||
            discovery_locator_has_unspecified_address(default_locator) {
            continue
          }
          normalized_locators.push(
            @rtps.Locator::new(
              locator.kind(),
              locator.port(),
              default_locator.address(),
            ).unwrap(),
          )
          replacements += 1
        }
        if replacements == 0 {
          normalized_locators.push(locator)
        }
      }
      return endpoint.with_unicast_locators(normalized_locators)
    }
    if endpoint.multicast_locators().length() > 0 {
      return endpoint
    }
    let unicast = participant.default_unicast_locators()
    if unicast.length() > 0 {
      endpoint.add_unicast_locator(unicast[0])
    } else {
      let multicast = participant.default_multicast_locators()
      if multicast.length() > 0 {
        endpoint.add_multicast_locator(multicast[0])
      }
    }
    break
  }
  endpoint
}

///|
/// Receive one `ros_discovery_info` sample and upsert its participant graph.
pub async fn DiscoveryService::receive_ros_discovery_info(
  self : DiscoveryService,
) -> Result[
  (@socket.Addr, @rmw_dds_common.ParticipantEntitiesInfo),
  @errors.RosError,
] {
  self.receive_ros_discovery_info_from(self.session.socket)
}

///|
/// Receive one graph sample from an explicitly supplied user-data socket.
///
/// This is the preferred form when SPDP/SEDP and user DATA use separate DDSI
/// sockets or ports.
pub async fn DiscoveryService::receive_ros_discovery_info_from(
  self : DiscoveryService,
  socket : @wire.Udp,
) -> Result[
  (@socket.Addr, @rmw_dds_common.ParticipantEntitiesInfo),
  @errors.RosError,
] {
  let (info, source) = match receive_ros_discovery_info(socket) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.ingest_ros_discovery_info(info)
  Ok((source, info))
}

///|
/// Receive one graph sample from a reliable discovered publication.
pub async fn DiscoveryService::receive_ros_discovery_info_reliable(
  self : DiscoveryService,
  reader : @wire.ReliableDataReaderSession,
) -> Result[
  (@socket.Addr, @rmw_dds_common.ParticipantEntitiesInfo),
  @errors.RosError,
] {
  let (data, _, source) = match reader.receive_data() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let info = match
    @rmw_dds_common.ParticipantEntitiesInfo::from_cdr_bytes(
      data.serialized_payload(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.ingest_ros_discovery_info(info)
  Ok((source, info))
}

///|
/// Insert one decoded ROS graph sample into the discovery graph.
pub fn DiscoveryService::ingest_ros_discovery_info(
  self : DiscoveryService,
  info : @rmw_dds_common.ParticipantEntitiesInfo,
) -> Unit {
  self.graph.ingest_ros_discovery_info(info)
}

///|
/// Return the local address bound to the service's primary discovery socket.
pub fn DiscoveryService::local_addr(self : DiscoveryService) -> @socket.Addr {
  self.session.local_addr()
}

///|
/// Return a snapshot of the current discovery graph.
pub fn DiscoveryService::graph(self : DiscoveryService) -> DiscoveryGraph {
  self.graph.snapshot()
}

///|
/// Return isolated copies of discovered publications matching a DDS topic and
/// type without snapshotting the rest of the graph.
pub fn DiscoveryService::find_publications(
  self : DiscoveryService,
  topic_name : String,
  type_name : String,
) -> Array[@rtps.SedpEndpointData] {
  self.graph.find_publications(topic_name, type_name)
}

///|
/// Return isolated copies of discovered subscriptions matching a DDS topic and
/// type without snapshotting the rest of the graph.
pub fn DiscoveryService::find_subscriptions(
  self : DiscoveryService,
  topic_name : String,
  type_name : String,
) -> Array[@rtps.SedpEndpointData] {
  self.graph.find_subscriptions(topic_name, type_name)
}

///|
/// Close the underlying discovery session.
pub fn DiscoveryService::close(self : DiscoveryService) -> Unit {
  self.session.close()
}

///|
/// Replay the latest retained endpoint samples without registering new writes.
pub async fn DiscoveryService::replay_sedp(
  self : DiscoveryService,
  remote : @rtps.SpdpParticipantData,
) -> Result[Unit, @errors.RosError] {
  let outgoing = match self.session.engine.replay_sedp(remote) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.session.enqueue_outgoing(outgoing)
  self.session.flush_outgoing()
}

///|
/// Admit an endpoint announcement and queue its effects synchronously. An error
/// leaves writer history and sequence state unchanged; UDP sends happen later.
pub fn DiscoveryService::queue_sedp_to_all(
  self : DiscoveryService,
  endpoint : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  self.queue_sedp(endpoint, self.graph.participants_for_read(), false)
}

///|
/// Deliver or retry effects admitted by queue_sedp_to_all without new writes.
pub async fn DiscoveryService::flush_outgoing(
  self : DiscoveryService,
) -> Result[Unit, @errors.RosError] {
  self.session.flush_outgoing()
}
