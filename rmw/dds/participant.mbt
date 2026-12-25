///|
priv enum RosParticipantUserSocket {
  Owned(@wire.Udp)
  Borrowed(@wire.Udp)
}

///|
fn RosParticipantUserSocket::socket(
  self : RosParticipantUserSocket,
) -> @wire.Udp {
  match self {
    Owned(socket) => socket
    Borrowed(socket) => socket
  }
}

///|
priv struct RosParticipantLocked {
  participant : RosParticipant
}

///|
async fn[T] RosParticipant::with_state_lock(
  self : RosParticipant,
  operation : async (RosParticipantLocked) -> T,
) -> T {
  self.state_lock.acquire()
  defer self.state_lock.release()
  operation({ participant: self, })
}

///|
/// Lifecycle of the resources owned by a `RosParticipant`.
///
/// `Transferred` means `into_parts` handed the discovery service and user
/// socket to the caller; the stale participant handle can no longer operate on
/// them and `close` is a no-op.
priv enum RosParticipantLifecycle {
  Open
  Closed
  Transferred
}

///|
/// `new_ddsi` binds and owns its discovery, SPDP, and user-data sockets and
/// closes them on `close`/`dispose_and_close`. Constructors that accept an
/// already-bound user socket borrow it and never close it; its creator owns
/// the socket lifecycle. Discovery sessions own the discovery sockets handed
/// to them.
///
/// Once closed or transferred, capability operations return
/// `InvalidState` instead of silently using dead sockets; `close` itself is
/// idempotent while `into_parts` performs a one-time ownership transfer and
/// returns an error afterwards.
///
/// `DiscoveryService` owns the remote `DiscoveryGraph` and the discovery
/// session; `RosGraph` owns ROS graph discovery state, including reliable
/// graph endpoints, received `ros_discovery_info` samples, and cached local
/// graph publication state; `LocalEndpointRegistry` owns the local SEDP
/// endpoint list and its registration lifecycle; `ParticipantDiscoveryState`
/// owns SEDP replay tracking and discovery-event processing. This participant
/// owns socket lifecycle and the serialization locks, and delegates operations
/// to those collaborators.
pub struct RosParticipant {
  priv participant : @rtps_discovery.SpdpParticipantData
  priv discovery : @discovery.DiscoveryService
  priv user_socket : RosParticipantUserSocket
  priv user_locator : @core.Locator
  priv endpoints : LocalEndpointRegistry
  priv dispatcher : RosEndpointDispatcher
  priv receive_lock : @async.Mutex
  priv user_receive_lock : @async.Mutex
  priv state_lock : @async.Mutex
  priv mut spdp_socket : @wire.Udp?
  priv ros_graph : RosGraph
  priv discovery_state : ParticipantDiscoveryState
  priv mut next_entity_key : UInt32
  priv mut discovery_version : UInt64
  priv discovery_changed : @async.Cond
  priv close_signal : RosDispatchSignal
  priv mut external_discovery_pumps : Int32
  priv mut external_user_pumps : Int32
  priv mut lifecycle : RosParticipantLifecycle
  priv mut fail_endpoint_unregisters : Int32
  priv mut context_consumed : Bool
}

///|
/// Socket and discovery settings for a borrowed-socket `RosParticipant`.
#warnings("-struct_never_constructed")
pub struct RosParticipantSocketConfig {
  priv discovery_socket : @wire.Udp
  priv user_socket : @wire.Udp
  priv participant : @rtps_discovery.SpdpParticipantData
  priv domain_id : UInt32
  priv first_sequence_number : Int64
}

///|
/// Create a borrowed-socket participant configuration.
pub fn RosParticipantSocketConfig::new(
  discovery_socket~ : @wire.Udp,
  user_socket~ : @wire.Udp,
  participant~ : @rtps_discovery.SpdpParticipantData,
  domain_id~ : UInt32,
  first_sequence_number~ : Int64,
) -> RosParticipantSocketConfig {
  {
    discovery_socket,
    user_socket,
    participant,
    domain_id,
    first_sequence_number,
  }
}

///|
/// This constructor is useful when an application needs custom socket
/// binding. The discovery session takes responsibility for the discovery
/// socket, while `user_socket` remains owned by the caller and is only
/// borrowed by the participant. If constructing the participant fails after
/// the session was created, the session and its discovery socket are closed
/// while `user_socket` stays open. The discovery session still announces to
/// the DDSI multicast address for `domain_id`.
#warnings("-unused_value")
pub fn RosParticipant::from_sockets(
  config : RosParticipantSocketConfig,
) -> Result[RosParticipant, @errors.RosError] {
  let session = match
    @discovery.DiscoverySession::new_default({
      socket: config.discovery_socket,
      participant: config.participant,
      domain_id: config.domain_id,
      first_sequence_number: config.first_sequence_number,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  RosParticipant::from_discovery_session(session, config.user_socket)
}

///|
/// This is useful for custom discovery destinations and deterministic unicast
/// tests. The session's participant data is used as the local identity. The
/// participant borrows `user_socket`; the caller retains ownership and closes
/// it explicitly. If construction fails, the session and its discovery
/// sockets are closed while `user_socket` stays open.
pub fn RosParticipant::from_discovery_session(
  session : @discovery.DiscoverySession,
  user_socket : @wire.Udp,
) -> Result[RosParticipant, @errors.RosError] {
  RosParticipant::from_discovery_session_with_socket(
    session,
    Borrowed(user_socket),
  )
}

///|
fn RosParticipant::from_discovery_session_with_socket(
  session : @discovery.DiscoverySession,
  user_socket : RosParticipantUserSocket,
) -> Result[RosParticipant, @errors.RosError] {
  let user_locator = match user_socket.socket().local_unicast_locator() {
    Ok(value) => value
    Err(message) => {
      session.close()
      return Err(message)
    }
  }
  let participant = session.participant()
  Ok({
    participant,
    discovery: @discovery.DiscoveryService::new(session),
    user_socket,
    user_locator,
    endpoints: LocalEndpointRegistry::new(),
    // Participant-managed endpoints register routes lazily (for example a
    // service resolves its remote peer on first use). Retain a bounded window
    // of datagrams that match no route yet so endpoint reconciliation can
    // replay them instead of dropping samples that raced ahead of discovery.
    dispatcher: RosEndpointDispatcher::new_buffering_unmatched(),
    receive_lock: Mutex(),
    user_receive_lock: Mutex(),
    state_lock: Mutex(),
    spdp_socket: None,
    ros_graph: RosGraph::new(),
    discovery_state: ParticipantDiscoveryState::new(),
    next_entity_key: 1U,
    discovery_version: 0UL,
    discovery_changed: Cond(),
    close_signal: RosDispatchSignal::new(),
    external_discovery_pumps: 0,
    external_user_pumps: 0,
    lifecycle: Open,
    fail_endpoint_unregisters: 0,
    context_consumed: false,
  })
}

///|
fn RosParticipant::notify_discovery_change(self : RosParticipant) -> Unit {
  self.discovery_version += 1UL
  self.discovery_changed.broadcast()
}

///|
fn RosParticipant::ensure_open_under_lock(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  match self.lifecycle {
    Open => Ok(())
    Closed =>
      Err(@errors.RosError::invalid_state("the ROS participant is closed"))
    Transferred =>
      Err(
        @errors.RosError::invalid_state(
          "the ROS participant ownership was transferred with into_parts",
        ),
      )
  }
}

///|
/// Lifecycle check used by participant operations shared with the node's
/// middleware handle. Unlike `ensure_open`, this does not reject a participant
/// whose context handle was consumed by `create_node`, because the node shares
/// the same participant.
fn RosParticipant::ensure_usable(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  self.ensure_open_under_lock()
}

///|
/// Check the participant lifecycle while holding the state lock at an
/// operation commit point.
async fn RosParticipant::ensure_usable_locked(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  self.state_lock.acquire()
  defer self.state_lock.release()
  self.ensure_open_under_lock()
}

///|
/// DDS transport API used by the ROS layer: `ensure_open`.
///
/// This checks both the socket lifecycle and the context handle state. After
/// `@rmw.ContextFactory::create_node` consumes the context, the original
/// context handle is rejected with `InvalidState`; the returned node keeps
/// operating on the shared participant through its middleware handle.
pub fn RosParticipant::ensure_open(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_open_under_lock() {
    Err(message) => Err(message)
    Ok(_) =>
      if self.context_consumed {
        Err(
          @errors.RosError::invalid_state(
            "the ROS participant context was consumed by create_node",
          ),
        )
      } else {
        Ok(())
      }
  }
}

///|
/// Return whether this participant context handle was consumed by
/// `create_node`.
fn RosParticipant::is_context_consumed(self : RosParticipant) -> Bool {
  self.context_consumed
}

///|
/// Test hook: make the next `count` endpoint unregistrations fail with an
/// injected `Io` error before touching the local endpoint registry.
///
/// This is not part of the RMW contract; it exists so tests outside this
/// package can exercise retry behavior for failed endpoint releases.
pub fn RosParticipant::set_fail_endpoint_unregisters(
  self : RosParticipant,
  count : Int32,
) -> Unit {
  self.fail_endpoint_unregisters = count
}

///|
/// Test hook: return how many injected endpoint unregister failures remain.
pub fn RosParticipant::fail_endpoint_unregisters(
  self : RosParticipant,
) -> Int32 {
  self.fail_endpoint_unregisters
}

///|
fn RosParticipant::begin_external_discovery_pump(self : RosParticipant) -> Unit {
  self.external_discovery_pumps += 1
}

///|
fn RosParticipant::end_external_discovery_pump(self : RosParticipant) -> Unit {
  if self.external_discovery_pumps > 0 {
    self.external_discovery_pumps -= 1
  }
  self.notify_discovery_change()
}

///|
fn RosParticipant::begin_external_user_pump(self : RosParticipant) -> Unit {
  self.external_user_pumps += 1
}

///|
fn RosParticipant::end_external_user_pump(self : RosParticipant) -> Unit {
  if self.external_user_pumps > 0 {
    self.external_user_pumps -= 1
  }
  self.dispatcher.wake_all()
}

///|
fn RosParticipant::has_external_user_pump(self : RosParticipant) -> Bool {
  self.external_user_pumps > 0
}

///|
/// DDS transport API used by the ROS layer: `dispatch_ownership`.
pub fn RosParticipant::dispatch_ownership(
  self : RosParticipant,
) -> RosDispatchOwnership {
  Dispatched(self.dispatcher, Some(self))
}

///|
priv struct OwnedSockets {
  sockets : Array[@wire.Udp]
  mut armed : Bool
}

///|
fn OwnedSockets::new() -> OwnedSockets {
  { sockets: [], armed: true, }
}

///|
fn OwnedSockets::own(self : OwnedSockets, socket : @wire.Udp) -> @wire.Udp {
  self.sockets.push(socket)
  socket
}

///|
fn OwnedSockets::close_if_armed(self : OwnedSockets) -> Unit {
  if !self.armed {
    return
  }
  self.armed = false
  for socket in self.sockets {
    socket.close()
  }
  self.sockets.clear()
}

///|
fn OwnedSockets::disarm(self : OwnedSockets) -> Unit {
  self.armed = false
  self.sockets.clear()
}

///|
/// DDSI-RTPS participant settings and explicit participant identity.
///
/// `participant_id` selects the DDSI unicast ports and must be unique among
/// participants on the same host and domain. Binding conflicts are returned
/// as errors; use `new_ddsi_auto` to select an unused participant ID
/// automatically.
pub struct RosParticipantDdsiConfig {
  priv guid_prefix : @core.GuidPrefix
  priv vendor_id : @core.VendorId
  priv domain_id : UInt32
  priv participant_id : UInt32
  priv ip : UInt32
  priv lease_seconds : Int32
  priv first_sequence_number : Int64
}

///|
/// Create a DDSI participant configuration.
pub fn RosParticipantDdsiConfig::new(
  guid_prefix~ : @core.GuidPrefix,
  vendor_id~ : @core.VendorId,
  domain_id~ : UInt32,
  participant_id~ : UInt32,
  ip~ : UInt32,
  lease_seconds~ : Int32,
  first_sequence_number~ : Int64,
) -> RosParticipantDdsiConfig {
  {
    guid_prefix,
    vendor_id,
    domain_id,
    participant_id,
    ip,
    lease_seconds,
    first_sequence_number,
  }
}

///|
/// Return the largest participant ID whose SPDP and user-data unicast ports
/// stay inside both the UDP port range and the DDSI port window for
/// `domain_id`. Each domain owns a 250-port window, so IDs are capped at 119
/// even when the global port range would allow a larger value.
fn max_ddsi_participant_id(
  domain_id : UInt32,
) -> Result[UInt32, @errors.RosError] {
  let max_offset = if @core.DDSI_SPDP_UNICAST_OFFSET >
    @core.DDSI_USER_UNICAST_OFFSET {
    @core.DDSI_SPDP_UNICAST_OFFSET
  } else {
    @core.DDSI_USER_UNICAST_OFFSET
  }
  let max_domain = (65535 - @core.DDSI_PORT_BASE - max_offset) /
    @core.DDSI_DOMAIN_ID_GAIN
  if domain_id > max_domain.reinterpret_as_uint() {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDSI-RTPS domain ID is out of range",
      ),
    )
  }
  let domain = domain_id.reinterpret_as_int()
  let remaining = 65535 -
    @core.DDSI_PORT_BASE -
    domain * @core.DDSI_DOMAIN_ID_GAIN -
    max_offset
  if remaining < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDSI-RTPS domain ID is out of range",
      ),
    )
  }
  let global_limit = remaining / @core.DDSI_PARTICIPANT_ID_GAIN
  let domain_limit = (@core.DDSI_DOMAIN_ID_GAIN - 1 - max_offset) /
    @core.DDSI_PARTICIPANT_ID_GAIN
  Ok(global_limit.min(domain_limit).reinterpret_as_uint())
}

///|
/// `multicast_interface` optionally selects the IPv4 interface for multicast
/// sends and defaults to no explicit interface.
///
/// The explicit `config.participant_id` must fit within the domain's DDSI port
/// window and is bound without retrying, so a conflicting participant on the
/// same host and domain returns an error.
pub async fn RosParticipant::new_ddsi(
  config : RosParticipantDdsiConfig,
  multicast_interface? : UInt32,
) -> Result[RosParticipant, @errors.RosError] {
  let max_participant_id = match max_ddsi_participant_id(config.domain_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if config.participant_id > max_participant_id {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDSI-RTPS participant ID " +
        config.participant_id.to_string() +
        " exceeds the maximum " +
        max_participant_id.to_string() +
        " for domain " +
        config.domain_id.to_string(),
      ),
    )
  }
  let metatraffic_socket = match
    @wire.Udp::ddsi_spdp_unicast(
      config.domain_id,
      config.participant_id,
      config.ip,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let user_socket = match
    @wire.Udp::ddsi_user_unicast(
      config.domain_id,
      config.participant_id,
      config.ip,
    ) {
    Ok(value) => value
    Err(message) => {
      metatraffic_socket.close()
      return Err(message)
    }
  }
  RosParticipant::new_ddsi_with_ports(
    config,
    metatraffic_socket,
    user_socket,
    multicast_interface?,
  )
}

///|
async fn RosParticipant::new_ddsi_with_ports(
  config : RosParticipantDdsiConfig,
  metatraffic_socket : @wire.Udp,
  user_socket : @wire.Udp,
  multicast_interface? : UInt32,
) -> Result[RosParticipant, @errors.RosError] {
  let guid_prefix = config.guid_prefix
  let vendor_id = config.vendor_id
  let domain_id = config.domain_id
  let participant_id = config.participant_id
  let ip = config.ip
  let lease_seconds = config.lease_seconds
  let first_sequence_number = config.first_sequence_number
  let setup_sockets = OwnedSockets::new()
  defer setup_sockets.close_if_armed()
  ignore(setup_sockets.own(metatraffic_socket))
  ignore(setup_sockets.own(user_socket))
  let participant = match
    @rtps_discovery.new_ddsi_participant({
      guid_prefix,
      vendor_id,
      domain_id,
      participant_id,
      ip,
      lease_seconds,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let interface_addr = multicast_interface.map(fn(ip) { @socket.IpAddr::v4(ip) })
  let discovery_receive_socket = match
    @wire.Udp::ddsi_spdp_multicast(domain_id, interface_addr?) {
    Ok(value) => setup_sockets.own(value)
    Err(message) => return Err(message)
  }
  let discovery_send_socket = match @wire.Udp::bind(@wire.udp_ipv4_addr(0, 0)) {
    Ok(value) => setup_sockets.own(value)
    Err(message) => return Err(message)
  }
  let spdp_send_socket = match @wire.Udp::bind(@wire.udp_ipv4_addr(0, 0)) {
    Ok(value) => setup_sockets.own(value)
    Err(message) => return Err(message)
  }
  match interface_addr {
    Some(address) => {
      if discovery_send_socket.set_multicast_interface(address) is Err(message) {
        return Err(message)
      }
      if spdp_send_socket.set_multicast_interface(address) is Err(message) {
        return Err(message)
      }
    }
    None => ()
  }
  let session = match
    @discovery.DiscoverySession::new_default(
      {
        socket: discovery_send_socket,
        participant,
        domain_id,
        first_sequence_number,
      },
      receive_sockets=[discovery_receive_socket, metatraffic_socket],
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let participant_sockets = OwnedSockets::new()
  defer participant_sockets.close_if_armed()
  ignore(participant_sockets.own(user_socket))
  ignore(participant_sockets.own(spdp_send_socket))
  setup_sockets.disarm()
  let result = match
    RosParticipant::from_discovery_session_with_socket(
      session,
      Owned(user_socket),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  participant_sockets.disarm()
  result.spdp_socket = Some(spdp_send_socket)
  Ok(result)
}

///|
/// Create a DDSI participant with an automatically allocated participant ID.
///
/// Candidate IDs are scanned in ascending order over the range whose DDSI
/// SPDP and user-data unicast ports stay inside the domain's DDSI port window
/// and the UDP port range for `domain_id`. A candidate whose unicast ports are
/// already bound is skipped, cleaning up any socket bound for that attempt;
/// other errors are returned immediately.
/// Returns `CapacityExceeded` when every valid participant ID is in use.
///
/// `multicast_interface` optionally selects the IPv4 interface for multicast
/// sends and defaults to no explicit interface.
pub async fn RosParticipant::new_ddsi_auto(
  guid_prefix~ : @core.GuidPrefix,
  vendor_id~ : @core.VendorId,
  domain_id~ : UInt32,
  ip~ : UInt32,
  lease_seconds~ : Int32,
  first_sequence_number~ : Int64,
  multicast_interface? : UInt32,
) -> Result[RosParticipant, @errors.RosError] {
  let max_participant_id = match max_ddsi_participant_id(domain_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut participant_id = 0U
  let mut last_collision : @errors.RosError? = None
  while participant_id <= max_participant_id {
    let metatraffic_socket = match
      @wire.Udp::ddsi_spdp_unicast(domain_id, participant_id, ip) {
      Ok(value) => value
      Err(message) => {
        if @wire.udp_bind_error_is_address_in_use(message) {
          last_collision = Some(message)
          participant_id += 1U
          continue
        }
        return Err(message)
      }
    }
    let user_socket = match
      @wire.Udp::ddsi_user_unicast(domain_id, participant_id, ip) {
      Ok(value) => value
      Err(message) => {
        metatraffic_socket.close()
        if @wire.udp_bind_error_is_address_in_use(message) {
          last_collision = Some(message)
          participant_id += 1U
          continue
        }
        return Err(message)
      }
    }
    return RosParticipant::new_ddsi_with_ports(
      {
        guid_prefix,
        vendor_id,
        domain_id,
        participant_id,
        ip,
        lease_seconds,
        first_sequence_number,
      },
      metatraffic_socket,
      user_socket,
      multicast_interface?,
    )
  }
  let message = "no DDSI-RTPS participant ID is available for domain " +
    domain_id.to_string() +
    ": all " +
    (max_participant_id + 1U).to_string() +
    " participant IDs are in use"
  match last_collision {
    Some(cause) => Err(@errors.RosError::wrap(cause, CapacityExceeded, message))
    None => Err(@errors.RosError::capacity_exceeded(message))
  }
}

///|
/// Return the local SPDP participant data.
#warnings("-unused_value")
pub fn RosParticipant::participant(
  self : RosParticipant,
) -> @rtps_discovery.SpdpParticipantData {
  self.participant.copy()
}

///|
/// DDS transport API used by the ROS layer: `local_participant_guid`.
pub fn RosParticipant::local_participant_guid(
  self : RosParticipant,
) -> @core.Guid {
  self.participant.participant_guid()
}

///|
/// DDS transport API used by the ROS layer: `local_vendor_id`.
pub fn RosParticipant::local_vendor_id(self : RosParticipant) -> @core.VendorId {
  self.participant.vendor_id()
}

///|
/// Allocate a fresh local endpoint entity identifier for `kind`.
///
/// Low-level CLI escape hatch; prefer the managed endpoint factories. ROS
/// nodes, managed services, actions, and parameter clients all allocate
/// through this participant so endpoint identifiers cannot collide. The
/// default ROS graph discovery key `b"gph"` is skipped.
pub fn RosParticipant::allocate_endpoint_id(
  self : RosParticipant,
  kind : Byte,
) -> Result[@core.EntityId, @errors.RosError] {
  if self.ensure_usable() is Err(message) {
    return Err(message)
  }
  if self.next_entity_key > 0xFFFFFFU {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS participant exhausted its RTPS endpoint identifiers",
      ),
    )
  }
  if self.next_entity_key == 0x677068U {
    self.next_entity_key += 1U
  }
  let key = self.next_entity_key
  self.next_entity_key += 1U
  @core.EntityId::new(
    Bytes::from_array([
      (key >> 16).to_byte(),
      (key >> 8).to_byte(),
      key.to_byte(),
    ]),
    kind,
  )
}

///|
fn RosParticipant::discovered_publications_for_topic(
  self : RosParticipant,
  topic : @ros_types.RosTopic,
) -> Array[@rtps_discovery.SedpEndpointData] {
  self.discovery.find_publications(topic.dds_name(), topic.dds_type_name())
}

///|
fn RosParticipant::discovered_subscriptions_for_topic(
  self : RosParticipant,
  topic : @ros_types.RosTopic,
) -> Array[@rtps_discovery.SedpEndpointData] {
  self.discovery.find_subscriptions(topic.dds_name(), topic.dds_type_name())
}

///|
/// Return the locator advertised for the bound user-data socket.
#warnings("-unused_value")
pub fn RosParticipant::user_locator(self : RosParticipant) -> @core.Locator {
  self.user_locator
}

///|
/// Endpoint objects borrow the socket; its owner (the participant for
/// `new_ddsi`, otherwise the caller) is responsible for closing it.
pub fn RosParticipant::user_socket(self : RosParticipant) -> @wire.Udp {
  self.user_socket.socket()
}

///|
/// Return a snapshot of the current discovery graph.
pub fn RosParticipant::graph(self : RosParticipant) -> RosDiscoveryGraph {
  RosDiscoveryGraph::from_parts(
    self.discovery.graph(),
    self.ros_graph.ros_discovery_snapshot(),
  )
}

///|
/// Return the participant's endpoint dispatcher.
pub fn RosParticipant::dispatcher(
  self : RosParticipant,
) -> RosEndpointDispatcher {
  self.dispatcher
}

///|
/// Return the number of routes registered on the participant dispatcher.
pub fn RosParticipant::route_count(self : RosParticipant) -> Int32 {
  self.dispatcher.route_count()
}

///|
/// Return the participant's ROS graph-discovery state.
///
/// The returned value shares its mutable collections with the participant;
/// scalar fields are copied. Use the participant-level accessors when a
/// scalar field must be updated.
pub fn RosParticipant::ros_graph(self : RosParticipant) -> RosGraph {
  self.ros_graph
}

///|
/// Return the next local endpoint entity key.
pub fn RosParticipant::next_entity_key(self : RosParticipant) -> UInt32 {
  self.next_entity_key
}

///|
/// Set the next local endpoint entity key.
///
/// Low-level helper used by tests that need deterministic endpoint
/// identifiers.
pub fn RosParticipant::set_next_entity_key(
  self : RosParticipant,
  key : UInt32,
) -> Unit {
  self.next_entity_key = key
}

///|
/// Set the local ROS graph-discovery endpoint identifiers.
pub fn RosParticipant::set_graph_endpoint_ids(
  self : RosParticipant,
  publication_id : @core.EntityId,
  subscription_id : @core.EntityId,
) -> Unit {
  self.ros_graph.set_graph_endpoint_ids(publication_id, subscription_id)
}

///|
/// Return the configured local ROS node namespace.
pub fn RosParticipant::ros_node_namespace(self : RosParticipant) -> String? {
  self.ros_graph.ros_node_namespace
}

///|
/// Return the configured local ROS node name.
pub fn RosParticipant::ros_node_name(self : RosParticipant) -> String? {
  self.ros_graph.ros_node_name
}

///|
/// Return the cached local ROS graph-discovery sample.
pub fn RosParticipant::latest_graph_info(
  self : RosParticipant,
) -> @ros_types.ParticipantEntitiesInfo? {
  self.ros_graph.latest_graph_info
}

///|
/// Return the local ROS graph publication entity identifier.
pub fn RosParticipant::graph_publication_id(
  self : RosParticipant,
) -> @core.EntityId? {
  self.ros_graph.graph_publication_id
}

///|
/// Return the local ROS graph subscription entity identifier.
pub fn RosParticipant::graph_subscription_id(
  self : RosParticipant,
) -> @core.EntityId? {
  self.ros_graph.graph_subscription_id
}

///|
/// The current endpoint set is cached immediately. Subsequent endpoint
/// registration and removal refresh this sample automatically.
async fn RosParticipant::set_ros_node_identity(
  self : RosParticipant,
  node_namespace : String,
  node_name : String,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    if state.participant.ensure_open_under_lock() is Err(message) {
      return Err(message)
    }
    state.set_ros_node_identity(node_namespace, node_name)
  })
}

///|
/// Return the number of remote ROS graph publishers discovered so far.
#warnings("-unused_value")
fn RosParticipant::ros_discovery_publisher_count(
  self : RosParticipant,
) -> Int32 {
  self.ros_graph.publisher_count()
}

///|
/// Return the number of remote ROS graph subscriptions discovered so far.
///
/// Low-level CLI/graph pumping helper.
pub fn RosParticipant::ros_discovery_subscription_count(
  self : RosParticipant,
) -> Int32 {
  self.ros_graph.subscription_count()
}

///|
async fn RosParticipantLocked::publish_ros_discovery_info(
  self : RosParticipantLocked,
  info : @ros_types.ParticipantEntitiesInfo,
) -> Result[Unit, @errors.RosError] {
  self.participant.ros_graph.publish_graph_info(info)
}

///|
/// Publish one local graph-discovery sample to every discovered subscription.
#warnings("-unused_value")
async fn RosParticipant::publish_ros_discovery_info(
  self : RosParticipant,
  info : @ros_types.ParticipantEntitiesInfo,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    if state.participant.ensure_open_under_lock() is Err(message) {
      return Err(message)
    }
    state.publish_ros_discovery_info(info)
  })
}

///|
/// Returns `Ok(None)` when no graph sample arrives within `timeout_ms` or when
/// no graph publication is currently discovered. User-socket datagrams are
/// dispatched to all reliable ROS graph endpoints together, so one graph
/// subscription cannot consume datagrams intended for another.
///
/// Low-level CLI/graph pumping helper.
pub async fn RosParticipant::receive_ros_discovery_info(
  self : RosParticipant,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[
  (@ros_types.ParticipantEntitiesInfo, @socket.Addr)?,
  @errors.RosError,
] {
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS graph discovery receive timeout must be positive",
      ),
    )
  }
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.ros_graph.subscription_count() == 0 {
    return Ok(None)
  }
  self.user_receive_lock.acquire()
  defer self.user_receive_lock.release()
  let result = @async.with_timeout_opt(timeout_ms, async fn() {
    while true {
      let (datagram, source) = match
        @wire.receive_rtps_datagram(self.user_socket.socket()) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let message = match datagram {
        Decoded(message) => message
        Malformed(_) => continue
      }
      let infos = match
        @async.protect_from_cancel(async fn() {
          self.dispatch_incoming_user_message(message, source)
        }) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if infos.length() > 0 {
        return Ok(infos[0])
      }
    } nobreak {
      Err(
        @errors.RosError::invalid_state("ROS graph discovery receive stopped"),
      )
    }
  })
  match result {
    None => Ok(None)
    Some(Ok(value)) => Ok(Some(value))
    Some(Err(message)) => Err(message)
  }
}

///|
/// Receive one `ros_discovery_info` sample from an explicitly supplied
/// user-data socket and ingest it into the ROS participant graph.
#warnings("-unused_value")
async fn RosParticipant::receive_ros_discovery_info_from(
  self : RosParticipant,
  socket : @wire.Udp,
) -> Result[
  (@socket.Addr, @ros_types.ParticipantEntitiesInfo),
  @errors.RosError,
] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let (info, source) = match receive_ros_discovery_info(socket) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.state_lock.acquire()
  defer self.state_lock.release()
  self.ros_graph.ingest_ros_discovery_info(info)
  self.notify_discovery_change()
  Ok((source, info))
}

///|
/// Receive one graph sample from a reliable discovered publication and ingest
/// it into the ROS participant graph.
#warnings("-unused_value")
async fn RosParticipant::receive_ros_discovery_info_reliable(
  self : RosParticipant,
  reader : @wire.ReliableDataReaderSession,
) -> Result[
  (@socket.Addr, @ros_types.ParticipantEntitiesInfo),
  @errors.RosError,
] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let (info, source) = match receive_ros_discovery_info_reliable(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.state_lock.acquire()
  defer self.state_lock.release()
  self.ros_graph.ingest_ros_discovery_info(info)
  self.notify_discovery_change()
  Ok((source, info))
}

///|
async fn RosParticipantLocked::dispatch_user_message(
  self : RosParticipantLocked,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[
  Array[(@ros_types.ParticipantEntitiesInfo, @socket.Addr)],
  @errors.RosError,
] {
  self.participant.ros_graph.dispatch_user_message(message, source)
}

///|
/// DDS transport API used by the ROS layer: `dispatch_user_message`.
pub async fn RosParticipant::dispatch_user_message(
  self : RosParticipant,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[
  Array[(@ros_types.ParticipantEntitiesInfo, @socket.Addr)],
  @errors.RosError,
] {
  let result = self.with_state_lock(async fn(state) {
    state.dispatch_user_message(message, source)
  })
  match result {
    Ok(infos) => {
      if infos.length() > 0 {
        self.notify_discovery_change()
      }
      Ok(infos)
    }
    Err(message) => Err(message)
  }
}

///|
async fn RosParticipant::dispatch_incoming_user_message(
  self : RosParticipant,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[
  Array[(@ros_types.ParticipantEntitiesInfo, @socket.Addr)],
  @errors.RosError,
] {
  let infos = match self.dispatch_user_message(message, source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match self.dispatcher.dispatch(message, source) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(infos)
}

///|
async fn RosParticipant::receive_user_message_locked(
  self : RosParticipant,
) -> Result[(@core.Message, @socket.Addr), @errors.RosError] {
  while true {
    // Race the socket receive against participant close so closing a
    // participant whose user socket is borrowed (and therefore not closed)
    // still wakes a blocked executor pump promptly.
    let received = ros_await_or_close(self.close_signal, async fn() {
      @wire.receive_rtps_datagram(self.user_socket.socket())
    })
    let (datagram, source) = match received {
      Some(Ok(value)) => value
      Some(Err(message)) =>
        match self.ensure_usable() {
          Ok(_) => return Err(message)
          Err(closed) => return Err(closed)
        }
      None =>
        return Err(
          @errors.RosError::invalid_state(
            "the ROS participant was closed while receiving a user message",
          ),
        )
    }
    let message = match datagram {
      Decoded(message) => message
      Malformed(_) => continue
    }
    match
      @async.protect_from_cancel(async fn() {
        self.dispatch_user_message(message, source)
      }) {
      Ok(_) => return Ok((message, source))
      Err(message) => return Err(message)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("user message receive loop stopped"))
  }
}

///|
async fn RosParticipant::receive_and_dispatch_user_message_locked(
  self : RosParticipant,
) -> Result[(@core.Message, @socket.Addr), @errors.RosError] {
  let (message, source) = match self.receive_user_message_locked() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  // Once the datagram has been consumed from the socket, finish dispatching it
  // even if a racing close or on-demand pump cancellation wins.
  match
    @async.protect_from_cancel(async fn() {
      self.dispatcher.dispatch(message, source)
    }) {
    Ok(_) => Ok((message, source))
    Err(message) => Err(message)
  }
}

///|
/// Receive one user-socket datagram, dispatch it to the reliable ROS graph
/// endpoints and registered participant endpoints, and return it for the
/// caller's application endpoints.
///
/// Malformed RTPS datagrams are discarded while the caller waits for the next
/// valid datagram; operational receive and dispatch failures are returned.
pub async fn RosParticipant::receive_user_message(
  self : RosParticipant,
) -> Result[(@core.Message, @socket.Addr), @errors.RosError] {
  if self.ensure_usable() is Err(message) {
    return Err(message)
  }
  self.user_receive_lock.acquire()
  defer self.user_receive_lock.release()
  self.receive_and_dispatch_user_message_locked()
}

///|
/// DDS transport API used by the ROS layer: `try_receive_user_message`.
///
/// Receive and dispatch one user-socket datagram only when no other task is
/// currently receiving from the socket. Returns `Ok(None)` when another
/// receiver holds the receive lock, so an on-demand `take` can wait for that
/// receiver to deliver instead of blocking behind an active executor pump.
pub async fn RosParticipant::try_receive_user_message(
  self : RosParticipant,
) -> Result[(@core.Message, @socket.Addr)?, @errors.RosError] {
  if self.ensure_usable() is Err(message) {
    return Err(message)
  }
  if !self.user_receive_lock.try_acquire() {
    return Ok(None)
  }
  defer self.user_receive_lock.release()
  if self.ensure_usable() is Err(message) {
    return Err(message)
  }
  match self.receive_and_dispatch_user_message_locked() {
    Ok(value) => Ok(Some(value))
    Err(message) => Err(message)
  }
}

///|
/// Read and dispatch one user-socket datagram for a participant-managed
/// endpoint that is driving the socket on demand because no executor pump is
/// active. Returns `Ok(())` without reading when an external pump is active.
///
/// The datagram is routed to `dispatcher`, the dispatcher that owns the
/// endpoint driving the socket. Once a datagram has been consumed from the
/// socket, dispatch to `dispatcher` is protected from cancellation so a
/// bounded wait cannot drop an accepted message.
async fn RosParticipant::pump_user_message_once_to(
  self : RosParticipant,
  dispatcher : RosEndpointDispatcher,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_usable() is Err(message) {
    return Err(message)
  }
  self.user_receive_lock.acquire()
  defer self.user_receive_lock.release()
  if self.has_external_user_pump() {
    return Ok(())
  }
  let (message, source) = match self.receive_user_message_locked() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  @async.protect_from_cancel(async fn() { dispatcher.dispatch(message, source) })
}

///|
async fn RosParticipantLocked::send_ros_discovery_heartbeats(
  self : RosParticipantLocked,
) -> Result[Unit, @errors.RosError] {
  self.participant.ros_graph.send_heartbeats()
}

///|
/// Send periodic HEARTBEATs for active ROS graph writers.
async fn RosParticipant::send_ros_discovery_heartbeats(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    if state.participant.ensure_open_under_lock() is Err(message) {
      return Err(message)
    }
    state.send_ros_discovery_heartbeats()
  })
}

///|
/// Send one SPDP participant announcement.
pub async fn RosParticipant::announce_spdp_once(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_usable() is Err(message) {
    return Err(message)
  }
  match self.spdp_socket {
    Some(socket) => self.discovery.announce_once_on(socket)
    None => self.discovery.announce_once()
  }
}

///|
/// Announce the local participant until the surrounding async task is stopped.
///
/// Low-level CLI/graph pumping helper.
pub async fn RosParticipant::announce_spdp_forever(
  self : RosParticipant,
  interval_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  if interval_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery announcement interval must be positive",
      ),
    )
  }
  while true {
    if self.announce_spdp_once() is Err(message) {
      return Err(message)
    }
    @async.sleep(interval_ms)
  } nobreak {
    Ok(())
  }
}

///|
/// Send SEDP/SPDP disposal samples and close all participant sockets.
///
/// Closing is idempotent: a second call after a completed close returns
/// `Ok(())`. A transferred participant is rejected with `InvalidState`.
///
/// This low-level release path deliberately does not reject a participant
/// whose context handle was consumed by `create_node`: the node (and its
/// middleware) may dispose the shared participant even though
/// `@rmw.Context::close` on the consumed context handle returns
/// `InvalidState`. Prefer closing the node, which calls the participant's
/// disposal path when required.
pub async fn RosParticipant::dispose_and_close(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    let participant = state.participant
    match participant.lifecycle {
      Closed => return Ok(())
      Transferred =>
        return Err(
          @errors.RosError::invalid_state(
            "the ROS participant ownership was transferred with into_parts",
          ),
        )
      Open => ()
    }
    let mut result = participant.endpoints.dispose_all(participant.discovery)
    if result is Ok(_) {
      result = match participant.spdp_socket {
        Some(socket) => participant.discovery.dispose_once_on(socket)
        None => participant.discovery.dispose_once()
      }
    }
    participant.lifecycle = Closed
    participant.close_signal.close()
    participant.dispatcher.close()
    participant.close_resources_under_lock()
    result
  })
}

///|
/// Concurrent receivers are serialized and always publish the event into the
/// shared graph before releasing the lock.
///
/// Low-level CLI/discovery pumping helper.
pub async fn RosParticipant::receive_discovery_once(
  self : RosParticipant,
) -> Result[(@socket.Addr, @rtps_discovery.DiscoveryEvent), @errors.RosError] {
  if self.ensure_usable() is Err(message) {
    return Err(message)
  }
  self.receive_lock.acquire()
  defer self.receive_lock.release()
  self.receive_discovery_once_unlocked()
}

///|
async fn RosParticipant::receive_discovery_once_unlocked(
  self : RosParticipant,
) -> Result[(@socket.Addr, @rtps_discovery.DiscoveryEvent), @errors.RosError] {
  let (source, event) = match self.discovery.receive_once() {
    Ok(value) => value
    Err(message) =>
      match self.ensure_usable() {
        Ok(_) => return Err(message)
        Err(closed) => return Err(closed)
      }
  }
  match
    @async.protect_from_cancel(async fn() {
      self.with_state_lock(async fn(state) {
        state.process_discovery_event(event)
      })
    }) {
    Ok(_) => {
      self.notify_discovery_change()
      Ok((source, event))
    }
    Err(message) => {
      self.notify_discovery_change()
      Err(message)
    }
  }
}

///|
/// The current snapshot is checked before waiting. Event receives are
/// serialized with other receivers and every event is applied to the shared
/// graph before another waiter can observe it, so no waiter loses events.
/// Returns an error after `timeout_ms`.
pub async fn RosParticipant::wait_for_discovery(
  self : RosParticipant,
  predicate : (RosDiscoveryGraph) -> Bool,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosDiscoveryGraph, @errors.RosError] {
  if self.ensure_usable() is Err(message) {
    return Err(message)
  }
  let timeout_message = "discovery wait timed out after " +
    timeout_ms.to_string() +
    " ms"
  self.wait_for_discovery_until(predicate, timeout_ms, timeout_message)
}

///|
async fn RosParticipant::receive_for_wait(
  self : RosParticipant,
  predicate : (RosDiscoveryGraph) -> Bool,
) -> Result[RosDiscoveryGraph?, @errors.RosError] {
  self.receive_lock.acquire()
  defer self.receive_lock.release()
  let snapshot = self.graph()
  if predicate(snapshot) {
    return Ok(Some(snapshot))
  }
  if self.external_discovery_pumps > 0 {
    return Ok(None)
  }
  match self.receive_discovery_once_unlocked() {
    Ok(_) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
async fn RosParticipant::wait_for_discovery_version(
  self : RosParticipant,
  version : UInt64,
) -> Unit {
  while self.discovery_version == version && self.external_discovery_pumps > 0 {
    self.discovery_changed.wait()
  }
}

///|
/// DDS transport API used by the ROS layer: `wait_for_discovery_until`.
pub async fn RosParticipant::wait_for_discovery_until(
  self : RosParticipant,
  predicate : (RosDiscoveryGraph) -> Bool,
  timeout_ms : Int32,
  timeout_message : String,
) -> Result[RosDiscoveryGraph, @errors.RosError] {
  if self.ensure_usable() is Err(message) {
    return Err(message)
  }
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
      if self.ensure_usable() is Err(message) {
        return Err(message)
      }
      let version = self.discovery_version
      let updated = self.graph()
      if predicate(updated) {
        return Ok(updated)
      }
      if self.external_discovery_pumps > 0 {
        self.wait_for_discovery_version(version)
      } else {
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
fn RosParticipant::close_resources_under_lock(self : RosParticipant) -> Unit {
  self.endpoints.clear()
  self.discovery.close()
  match self.spdp_socket {
    Some(socket) => socket.close()
    None => ()
  }
  match self.user_socket {
    Owned(socket) => socket.close()
    Borrowed(_) => ()
  }
}

///|
/// Transfer ownership of the discovery service and user-data socket to the
/// caller. Both are returned once; subsequent calls and use of this stale
/// participant return `InvalidState`, and `close` on it is a no-op. Closing the
/// returned discovery service and socket remains the caller's responsibility.
///
/// Low-level CLI escape hatch; prefer the managed `RosNode` APIs.
pub fn RosParticipant::into_parts(
  self : RosParticipant,
) -> Result[(@discovery.DiscoveryService, @wire.Udp), @errors.RosError] {
  if self.context_consumed {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS participant context was consumed by create_node",
      ),
    )
  }
  match self.lifecycle {
    Open => ()
    Closed =>
      return Err(
        @errors.RosError::invalid_state(
          "the ROS participant is closed; its parts were released",
        ),
      )
    Transferred =>
      return Err(
        @errors.RosError::invalid_state(
          "the ROS participant parts were already transferred",
        ),
      )
  }
  self.lifecycle = Transferred
  self.close_signal.close()
  self.dispatcher.close()
  match self.spdp_socket {
    Some(socket) => socket.close()
    None => ()
  }
  Ok((self.discovery, self.user_socket.socket()))
}

///|
/// Close the participant's discovery session, SPDP socket, and owned user
/// socket. Borrowed user sockets are left open for their owner. Closing is
/// idempotent; after a transfer via `into_parts` this is a no-op because the
/// caller owns the resources. This synchronous transition contains no await
/// points, so it is atomic relative to cooperative tasks; async operations
/// recheck the lifecycle under the state lock before mutating graph or
/// endpoint state.
///
/// This inherent method always releases the underlying participant, including
/// when the `RosParticipant` context handle was consumed by `create_node`; the
/// returned node uses it to close the shared participant. In contrast,
/// `@rmw.Context::close` rejects a consumed context handle with
/// `InvalidState`, and `RosParticipant::ensure_open` also rejects the consumed
/// handle so it cannot be used to create endpoints after ownership moved to
/// the node.
pub fn RosParticipant::close(self : RosParticipant) -> Unit {
  match self.lifecycle {
    Closed | Transferred => return
    Open => ()
  }
  self.lifecycle = Closed
  self.close_signal.close()
  self.notify_discovery_change()
  self.dispatcher.close()
  self.close_resources_under_lock()
}
