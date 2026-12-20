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
priv struct ReplayedSedpEntry {
  participant_guid : @rtps.Guid
  metadata : Bytes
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
/// `new_ddsi` binds and owns its discovery, SPDP, and user-data sockets and
/// closes them on `close`/`dispose_and_close`. Constructors that accept an
/// already-bound user socket borrow it and never close it; its creator owns
/// the socket lifecycle. Discovery sessions own the discovery sockets handed
/// to them.
///
/// `DiscoveryService` owns the remote `DiscoveryGraph` and the discovery
/// session; `RosGraph` owns the reliable ROS graph endpoints and cached graph
/// publication state derived from that graph. This participant owns the local
/// endpoint list, socket lifecycle, and serialized event processing.
pub struct RosParticipant {
  priv participant : @rtps.SpdpParticipantData
  priv discovery : @discovery.DiscoveryService
  priv user_socket : RosParticipantUserSocket
  priv user_locator : @rtps.Locator
  priv local_endpoints : Array[@rtps.SedpEndpointData]
  priv receive_lock : @async.Mutex
  priv user_receive_lock : @async.Mutex
  priv state_lock : @async.Mutex
  priv mut spdp_socket : @wire.Udp?
  priv ros_graph : RosGraph
  priv ros_discovery : RosDiscoveryState
  priv mut replayed_sedp : Array[ReplayedSedpEntry]
  priv mut fail_next_sedp_replay : Bool
}

///|
/// Socket and discovery settings for a borrowed-socket `RosParticipant`.
pub(all) struct RosParticipantSocketConfig {
  discovery_socket : @wire.Udp
  user_socket : @wire.Udp
  participant : @rtps.SpdpParticipantData
  domain_id : UInt32
  first_sequence_number : Int64
}

///|
/// This constructor is useful when an application needs custom socket
/// binding. The discovery session takes responsibility for the discovery
/// socket, while `user_socket` remains owned by the caller and is only
/// borrowed by the participant. If constructing the participant fails after
/// the session was created, the session and its discovery socket are closed
/// while `user_socket` stays open. The discovery session still announces to
/// the DDSI multicast address for `domain_id`.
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
    local_endpoints: [],
    receive_lock: Mutex(),
    user_receive_lock: Mutex(),
    state_lock: Mutex(),
    spdp_socket: None,
    ros_graph: RosGraph::new(),
    ros_discovery: RosDiscoveryState::new(),
    replayed_sedp: [],
    fail_next_sedp_replay: false,
  })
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
/// DDSI-RTPS participant settings and identity.
pub(all) struct RosParticipantDdsiConfig {
  guid_prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  domain_id : UInt32
  participant_id : UInt32
  ip : UInt32
  lease_seconds : Int32
  first_sequence_number : Int64
}

///|
/// `multicast_interface` optionally selects the IPv4 interface for multicast
/// sends and defaults to no explicit interface.
pub async fn RosParticipant::new_ddsi(
  config : RosParticipantDdsiConfig,
  multicast_interface? : UInt32,
) -> Result[RosParticipant, @errors.RosError] {
  let guid_prefix = config.guid_prefix
  let vendor_id = config.vendor_id
  let domain_id = config.domain_id
  let participant_id = config.participant_id
  let ip = config.ip
  let lease_seconds = config.lease_seconds
  let first_sequence_number = config.first_sequence_number
  let participant = match
    @wire.new_ddsi_participant({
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
  let setup_sockets = OwnedSockets::new()
  defer setup_sockets.close_if_armed()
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
  let metatraffic_socket = match
    @wire.Udp::ddsi_spdp_unicast(domain_id, participant_id, ip) {
    Ok(value) => setup_sockets.own(value)
    Err(message) => return Err(message)
  }
  let user_socket = match
    @wire.Udp::ddsi_user_unicast(domain_id, participant_id, ip) {
    Ok(value) => setup_sockets.own(value)
    Err(message) => return Err(message)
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
/// Return the local SPDP participant data.
pub fn RosParticipant::participant(
  self : RosParticipant,
) -> @rtps.SpdpParticipantData {
  self.participant.copy()
}

///|
fn RosParticipant::local_participant_guid(self : RosParticipant) -> @rtps.Guid {
  self.participant.participant_guid()
}

///|
fn RosParticipant::local_vendor_id(self : RosParticipant) -> @rtps.VendorId {
  self.participant.vendor_id()
}

///|
fn RosParticipant::has_local_endpoint_registered(
  self : RosParticipant,
  endpoint_guid : @rtps.Guid,
) -> Bool {
  for endpoint in self.local_endpoints {
    if endpoint.endpoint_guid() == endpoint_guid {
      return true
    }
  }
  false
}

///|
fn RosParticipant::discovered_publications_for_topic(
  self : RosParticipant,
  topic : @ros_types.RosTopic,
) -> Array[@rtps.SedpEndpointData] {
  self.discovery.find_publications(topic.dds_name(), topic.dds_type_name())
}

///|
fn RosParticipant::discovered_subscriptions_for_topic(
  self : RosParticipant,
  topic : @ros_types.RosTopic,
) -> Array[@rtps.SedpEndpointData] {
  self.discovery.find_subscriptions(topic.dds_name(), topic.dds_type_name())
}

///|
/// Return the locator advertised for the bound user-data socket.
pub fn RosParticipant::user_locator(self : RosParticipant) -> @rtps.Locator {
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
    self.ros_discovery.snapshot(),
  )
}

///|
/// Return a snapshot of the local SEDP endpoints registered with this participant.
pub fn RosParticipant::local_endpoints(
  self : RosParticipant,
) -> Array[@rtps.SedpEndpointData] {
  self.local_endpoints.map(fn(endpoint) { endpoint.copy() })
}

///|
/// Build one ROS graph-discovery sample from the registered local endpoints.
pub fn RosParticipant::participant_entities_info(
  self : RosParticipant,
  node_namespace : String,
  node_name : String,
) -> Result[@ros_types.ParticipantEntitiesInfo, @errors.RosError] {
  build_participant_entities_info(
    self.participant.participant_guid(),
    self.local_endpoints,
    node_namespace,
    node_name,
  )
}

///|
async fn RosParticipantLocked::refresh_ros_discovery_info(
  self : RosParticipantLocked,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  participant.ros_graph.refresh(
    participant.participant.participant_guid(),
    participant.local_endpoints,
  )
}

///|
async fn RosParticipantLocked::set_ros_node_identity(
  self : RosParticipantLocked,
  node_namespace : String,
  node_name : String,
) -> Result[Unit, @errors.RosError] {
  if @ros_types.NodeEntitiesInfo::new(node_namespace, node_name) is Err(message) {
    return Err(message)
  }
  let participant = self.participant
  participant.ros_graph.ros_node_namespace = Some(node_namespace)
  participant.ros_graph.ros_node_name = Some(node_name)
  self.refresh_ros_discovery_info()
}

///|
/// The current endpoint set is cached immediately. Subsequent endpoint
/// registration and removal refresh this sample automatically.
pub async fn RosParticipant::set_ros_node_identity(
  self : RosParticipant,
  node_namespace : String,
  node_name : String,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.set_ros_node_identity(node_namespace, node_name)
  })
}

///|
fn RosParticipantLocked::admit_endpoint(
  self : RosParticipantLocked,
  endpoint : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  let registered = endpoint.with_participant_guid(
    participant.participant.participant_guid(),
  )
  for existing in participant.local_endpoints {
    if existing.endpoint_guid() == registered.endpoint_guid() {
      return Err(
        @errors.RosError::invalid_state(
          "the SEDP endpoint is already registered",
        ),
      )
    }
  }
  if participant.discovery.queue_sedp_to_all(registered) is Err(message) {
    return Err(message)
  }
  participant.local_endpoints.push(registered)
  Ok(())
}

///|
async fn RosParticipantLocked::register_endpoint(
  self : RosParticipantLocked,
  endpoint : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  if self.admit_endpoint(endpoint) is Err(message) {
    return Err(message)
  }
  let participant = self.participant
  if participant.discovery.flush_outgoing() is Err(message) {
    return Err(message)
  }
  self.refresh_ros_discovery_info()
}

///|
/// The participant GUID in the endpoint is normalized to the local participant
/// GUID. The endpoint is retained so it can be announced to participants that
/// are discovered later.
pub async fn RosParticipant::register_endpoint(
  self : RosParticipant,
  endpoint : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) { state.register_endpoint(endpoint) })
}

///|
fn RosParticipantLocked::forget_ros_graph_endpoint_metadata(
  self : RosParticipantLocked,
  endpoint_guid : @rtps.Guid,
) -> Unit {
  let participant = self.participant
  let prefix = participant.participant.participant_guid().prefix()
  match participant.ros_graph.graph_publication_id {
    Some(id) if endpoint_guid == @rtps.Guid::new(prefix, id) => {
      participant.ros_graph.graph_publication_id = None
      participant.ros_graph.graph_publishers = []
      participant.ros_graph.latest_graph_info = None
    }
    _ => ()
  }
  match participant.ros_graph.graph_subscription_id {
    Some(id) if endpoint_guid == @rtps.Guid::new(prefix, id) => {
      participant.ros_graph.graph_subscription_id = None
      participant.ros_graph.graph_subscriptions = []
    }
    _ => ()
  }
}

///|
async fn RosParticipantLocked::unregister_endpoint(
  self : RosParticipantLocked,
  endpoint_guid : @rtps.Guid,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  let endpoint_index = match
    participant.local_endpoints.search_by(fn(endpoint) {
      endpoint.endpoint_guid() == endpoint_guid
    }) {
    Some(index) => index
    None =>
      return Err(
        @errors.RosError::invalid_state("the SEDP endpoint is not registered"),
      )
  }
  let endpoint = participant.local_endpoints[endpoint_index]
  if participant.discovery.dispose_sedp_to_all(endpoint) is Err(message) {
    return Err(message)
  }
  ignore(participant.local_endpoints.remove(endpoint_index))
  self.forget_ros_graph_endpoint_metadata(endpoint_guid)
  self.refresh_ros_discovery_info()
}

///|
/// Dispose and forget one locally registered SEDP endpoint.
pub async fn RosParticipant::unregister_endpoint(
  self : RosParticipant,
  endpoint_guid : @rtps.Guid,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.unregister_endpoint(endpoint_guid)
  })
}

///|
async fn RosParticipantLocked::rollback_endpoint_registration(
  self : RosParticipantLocked,
  endpoint_guid : @rtps.Guid,
) -> Unit {
  let participant = self.participant
  let endpoint_index = match
    participant.local_endpoints.search_by(fn(endpoint) {
      endpoint.endpoint_guid() == endpoint_guid
    }) {
    Some(index) => index
    None => return
  }
  let endpoint = participant.local_endpoints[endpoint_index]
  ignore(participant.local_endpoints.remove(endpoint_index))
  self.forget_ros_graph_endpoint_metadata(endpoint_guid)
  ignore(participant.discovery.dispose_sedp_to_all(endpoint))
  ignore(self.refresh_ros_discovery_info())
}

///|
async fn RosParticipant::rollback_endpoint_registration(
  self : RosParticipant,
  endpoint_guid : @rtps.Guid,
) -> Unit {
  self.with_state_lock(async fn(state) {
    state.rollback_endpoint_registration(endpoint_guid)
  })
}

///|
/// When `type_hash` is supplied, it is advertised in the SEDP USER_DATA
/// parameter as the RIHS01 type hash.
pub async fn RosParticipant::register_topic_endpoint(
  self : RosParticipant,
  topic : @ros_types.RosTopic,
  kind : @rtps.SedpEndpointKind,
  endpoint_id : @rtps.EntityId,
  qos : @rtps.SedpQos,
  type_hash? : String,
) -> Result[Unit, @errors.RosError] {
  let endpoint = match
    topic.to_sedp(
      kind,
      @rtps.Guid::new(self.participant.participant_guid().prefix(), endpoint_id),
      qos~,
      type_hash?,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  endpoint.add_unicast_locator(self.user_locator)
  self.register_endpoint(endpoint)
}

///|
async fn RosParticipantLocked::register_service_server(
  self : RosParticipantLocked,
  service : @ros_types.RosService,
  request_reader_id : @rtps.EntityId,
  response_writer_id : @rtps.EntityId,
  request_type_hash : String?,
  response_type_hash : String?,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  let prefix = participant.participant.participant_guid().prefix()
  let request_guid = @rtps.Guid::new(prefix, request_reader_id)
  let response_guid = @rtps.Guid::new(prefix, response_writer_id)
  let request = match
    service.request_to_sedp(
      Subscription,
      request_guid,
      related_endpoint=response_guid,
      type_hash?=request_type_hash,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  request.add_unicast_locator(participant.user_locator)
  if self.register_endpoint(request) is Err(message) {
    return Err(message)
  }
  let response = match
    service.response_to_sedp(
      Publication,
      response_guid,
      related_endpoint=request_guid,
      type_hash?=response_type_hash,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  response.add_unicast_locator(participant.user_locator)
  self.register_endpoint(response)
}

///|
/// Optional `request_type_hash` and `response_type_hash` values are advertised
/// in the corresponding SEDP USER_DATA parameters.
pub async fn RosParticipant::register_service_server(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_reader_id : @rtps.EntityId,
  response_writer_id : @rtps.EntityId,
  request_type_hash? : String,
  response_type_hash? : String,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.register_service_server(
      service, request_reader_id, response_writer_id, request_type_hash, response_type_hash,
    )
  })
}

///|
async fn RosParticipantLocked::register_service_client(
  self : RosParticipantLocked,
  service : @ros_types.RosService,
  request_writer_id : @rtps.EntityId,
  response_reader_id : @rtps.EntityId,
  request_type_hash : String?,
  response_type_hash : String?,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  let prefix = participant.participant.participant_guid().prefix()
  let request_guid = @rtps.Guid::new(prefix, request_writer_id)
  let response_guid = @rtps.Guid::new(prefix, response_reader_id)
  let request = match
    service.request_to_sedp(
      Publication,
      request_guid,
      related_endpoint=response_guid,
      type_hash?=request_type_hash,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  request.add_unicast_locator(participant.user_locator)
  if self.register_endpoint(request) is Err(message) {
    return Err(message)
  }
  let response = match
    service.response_to_sedp(
      Subscription,
      response_guid,
      related_endpoint=request_guid,
      type_hash?=response_type_hash,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  response.add_unicast_locator(participant.user_locator)
  self.register_endpoint(response)
}

///|
/// Optional `request_type_hash` and `response_type_hash` values are advertised
/// in the corresponding SEDP USER_DATA parameters.
pub async fn RosParticipant::register_service_client(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_writer_id : @rtps.EntityId,
  response_reader_id : @rtps.EntityId,
  request_type_hash? : String,
  response_type_hash? : String,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.register_service_client(
      service, request_writer_id, response_reader_id, request_type_hash, response_type_hash,
    )
  })
}

///|
async fn RosParticipantLocked::register_ros_discovery_info(
  self : RosParticipantLocked,
  publication_id : @rtps.EntityId,
  subscription_id : @rtps.EntityId,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  let prefix = participant.participant.participant_guid().prefix()
  let publication = match
    @ros_types.ros_discovery_info_to_sedp(
      Publication,
      @rtps.Guid::new(prefix, publication_id),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  publication.add_unicast_locator(participant.user_locator)
  if self.register_endpoint(publication) is Err(message) {
    return Err(message)
  }
  let subscription = match
    @ros_types.ros_discovery_info_to_sedp(
      Subscription,
      @rtps.Guid::new(prefix, subscription_id),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  subscription.add_unicast_locator(participant.user_locator)
  match self.register_endpoint(subscription) {
    Ok(_) => {
      participant.ros_graph.graph_publication_id = Some(publication_id)
      participant.ros_graph.graph_subscription_id = Some(subscription_id)
      self.reconcile_ros_discovery_endpoints()
    }
    Err(message) => Err(message)
  }
}

///|
/// Register the reliable ROS graph-discovery publication and subscription.
pub async fn RosParticipant::register_ros_discovery_info(
  self : RosParticipant,
  publication_id : @rtps.EntityId,
  subscription_id : @rtps.EntityId,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.register_ros_discovery_info(publication_id, subscription_id)
  })
}

///|
/// Register the default ROS graph endpoints (`b"gph"` publication and
/// subscription) and enable `ros_discovery_info` exchange.
pub async fn RosParticipant::register_default_ros_discovery_info(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  let publication_id = match
    @rtps.EntityId::new(b"gph", @ros_types.ROS_GRAPH_PUBLICATION_ENTITY_KIND) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let subscription_id = match
    @rtps.EntityId::new(b"gph", @ros_types.ROS_GRAPH_SUBSCRIPTION_ENTITY_KIND) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.register_ros_discovery_info(publication_id, subscription_id)
}

///|
/// Return the number of remote ROS graph publishers discovered so far.
pub fn RosParticipant::ros_discovery_publisher_count(
  self : RosParticipant,
) -> Int32 {
  self.ros_graph.graph_publishers.length()
}

///|
/// Return the number of remote ROS graph subscriptions discovered so far.
pub fn RosParticipant::ros_discovery_subscription_count(
  self : RosParticipant,
) -> Int32 {
  self.ros_graph.graph_subscriptions.length()
}

///|
async fn RosParticipantLocked::publish_ros_discovery_info(
  self : RosParticipantLocked,
  info : @ros_types.ParticipantEntitiesInfo,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  if participant.ros_graph.graph_publishers.length() == 0 {
    participant.ros_graph.latest_graph_info = Some(info)
    return Err(
      @errors.RosError::not_found(
        "no remote ROS graph subscriptions have been discovered",
      ),
    )
  }
  participant.ros_graph.publish(info)
}

///|
/// Publish one local graph-discovery sample to every discovered subscription.
pub async fn RosParticipant::publish_ros_discovery_info(
  self : RosParticipant,
  info : @ros_types.ParticipantEntitiesInfo,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.publish_ros_discovery_info(info)
  })
}

///|
/// Returns `Ok(None)` when no graph sample arrives within `timeout_ms` or when
/// no graph publication is currently discovered. User-socket datagrams are
/// dispatched to all reliable ROS graph endpoints together, so one graph
/// subscription cannot consume datagrams intended for another.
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
  if self.ros_graph.graph_subscriptions.length() == 0 {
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
          self.dispatch_user_message(message, source)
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
pub async fn RosParticipant::receive_ros_discovery_info_from(
  self : RosParticipant,
  socket : @wire.Udp,
) -> Result[
  (@socket.Addr, @ros_types.ParticipantEntitiesInfo),
  @errors.RosError,
] {
  let (info, source) = match receive_ros_discovery_info(socket) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.state_lock.acquire()
  defer self.state_lock.release()
  self.ros_discovery.ingest(info)
  Ok((source, info))
}

///|
/// Receive one graph sample from a reliable discovered publication and ingest
/// it into the ROS participant graph.
pub async fn RosParticipant::receive_ros_discovery_info_reliable(
  self : RosParticipant,
  reader : @wire.ReliableDataReaderSession,
) -> Result[
  (@socket.Addr, @ros_types.ParticipantEntitiesInfo),
  @errors.RosError,
] {
  let (info, source) = match receive_ros_discovery_info_reliable(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.state_lock.acquire()
  defer self.state_lock.release()
  self.ros_discovery.ingest(info)
  Ok((source, info))
}

///|
async fn RosParticipantLocked::dispatch_user_message(
  self : RosParticipantLocked,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[
  Array[(@ros_types.ParticipantEntitiesInfo, @socket.Addr)],
  @errors.RosError,
] {
  let participant = self.participant
  let decoded : Array[(@ros_types.ParticipantEntitiesInfo, @socket.Addr)] = []
  for entry in participant.ros_graph.graph_subscriptions {
    match entry.subscription.handle_message(message, source) {
      Ok(infos) =>
        for info in infos {
          participant.ros_discovery.ingest(info)
          decoded.push((info, source))
        }
      Err(message) => return Err(message)
    }
  }
  for entry in participant.ros_graph.graph_publishers {
    if entry.publisher.handle_message(message) is Err(message) {
      return Err(message)
    }
  }
  Ok(decoded)
}

///|
async fn RosParticipant::dispatch_user_message(
  self : RosParticipant,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[
  Array[(@ros_types.ParticipantEntitiesInfo, @socket.Addr)],
  @errors.RosError,
] {
  self.with_state_lock(async fn(state) {
    state.dispatch_user_message(message, source)
  })
}

///|
/// Receive one user-socket datagram, dispatch it to the reliable ROS graph
/// endpoints, and return it for the caller's application endpoints.
///
/// Malformed RTPS datagrams are discarded while the caller waits for the next
/// valid datagram; operational receive and dispatch failures are returned.
pub async fn RosParticipant::receive_user_message(
  self : RosParticipant,
) -> Result[(@rtps.Message, @socket.Addr), @errors.RosError] {
  self.user_receive_lock.acquire()
  defer self.user_receive_lock.release()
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
async fn RosParticipantLocked::send_ros_discovery_heartbeats(
  self : RosParticipantLocked,
) -> Result[Unit, @errors.RosError] {
  for entry in self.participant.ros_graph.graph_publishers {
    if entry.publisher.writer.send_heartbeat() is Err(message) {
      return Err(message)
    }
  }
  Ok(())
}

///|
/// Send periodic HEARTBEATs for active ROS graph writers.
pub async fn RosParticipant::send_ros_discovery_heartbeats(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) { state.send_ros_discovery_heartbeats() })
}

///|
/// Send one SPDP participant announcement.
pub async fn RosParticipant::announce_spdp_once(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  match self.spdp_socket {
    Some(socket) => self.discovery.announce_once_on(socket)
    None => self.discovery.announce_once()
  }
}

///|
/// Announce the local participant until the surrounding async task is stopped.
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
async fn RosParticipantLocked::dispose_and_close(
  self : RosParticipantLocked,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  let mut result : Result[Unit, @errors.RosError] = Ok(())
  for endpoint in participant.local_endpoints {
    if participant.discovery.dispose_sedp_to_all(endpoint) is Err(message) {
      result = Err(message)
      break
    }
  }
  if result is Ok(_) {
    let spdp_result = match participant.spdp_socket {
      Some(socket) => participant.discovery.dispose_once_on(socket)
      None => participant.discovery.dispose_once()
    }
    result = spdp_result
  }
  participant.close()
  result
}

///|
/// Send SEDP/SPDP disposal samples and close all participant sockets.
pub async fn RosParticipant::dispose_and_close(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) { state.dispose_and_close() })
}

///|
async fn RosParticipantLocked::reconcile_ros_discovery_endpoints(
  self : RosParticipantLocked,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  let graph = participant.graph()
  match
    participant.ros_graph.reconcile_endpoints(
      graph.publications(),
      graph.subscriptions(),
      participant.user_socket.socket(),
      participant.participant.participant_guid(),
      participant.participant.vendor_id(),
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  self.refresh_ros_discovery_info()
}

///|
/// Concurrent receivers are serialized and always publish the event into the
/// shared graph before releasing the lock.
pub async fn RosParticipant::receive_discovery_once(
  self : RosParticipant,
) -> Result[(@socket.Addr, @rtps.DiscoveryEvent), @errors.RosError] {
  self.receive_lock.acquire()
  defer self.receive_lock.release()
  self.receive_discovery_once_unlocked()
}

///|
async fn RosParticipant::receive_discovery_once_unlocked(
  self : RosParticipant,
) -> Result[(@socket.Addr, @rtps.DiscoveryEvent), @errors.RosError] {
  let (source, event) = match self.discovery.receive_once() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match
    @async.protect_from_cancel(async fn() {
      self.with_state_lock(async fn(state) {
        state.process_discovery_event(event)
      })
    }) {
    Ok(_) => Ok((source, event))
    Err(message) => Err(message)
  }
}

///|
fn RosParticipantLocked::mark_sedp_replayed(
  self : RosParticipantLocked,
  participant_guid : @rtps.Guid,
  metadata : Bytes,
) -> Unit {
  let replayed_sedp = self.participant.replayed_sedp
  match
    replayed_sedp.search_by(fn(entry) {
      entry.participant_guid == participant_guid
    }) {
    Some(index) => replayed_sedp[index] = { participant_guid, metadata, }
    None => replayed_sedp.push({ participant_guid, metadata, })
  }
}

///|
fn RosParticipantLocked::forget_replayed_sedp(
  self : RosParticipantLocked,
  participant_guid : @rtps.Guid,
) -> Unit {
  let participant = self.participant
  participant.replayed_sedp = participant.replayed_sedp.filter(fn(entry) {
    entry.participant_guid != participant_guid
  })
}

///|
async fn RosParticipantLocked::process_discovery_event(
  self : RosParticipantLocked,
  event : @rtps.DiscoveryEvent,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  match event {
    Participant(remote_participant) =>
      if remote_participant.participant_guid() !=
        participant.participant.participant_guid() {
        let participant_guid = remote_participant.participant_guid()
        let metadata = remote_participant.to_cdr_bytes()
        let replayed = participant.replayed_sedp.any(fn(entry) {
          entry.participant_guid == participant_guid &&
          entry.metadata == metadata
        })
        if !replayed {
          if participant.fail_next_sedp_replay {
            participant.fail_next_sedp_replay = false
            return Err(@errors.RosError::io("injected SEDP replay failure"))
          }
          if participant.discovery.replay_sedp(remote_participant)
            is Err(message) {
            return Err(message)
          }
          self.mark_sedp_replayed(participant_guid, metadata)
        }
      }
    Publication(publication) =>
      match
        participant.ros_graph.match_publication(
          publication,
          participant.user_socket.socket(),
          participant.participant.participant_guid(),
          participant.participant.vendor_id(),
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    Subscription(subscription) =>
      match
        participant.ros_graph.match_subscription(
          subscription,
          participant.user_socket.socket(),
          participant.participant.participant_guid(),
          participant.participant.vendor_id(),
          true,
          match
            participant.ros_graph.configured_info(
              participant.participant.participant_guid(),
              participant.local_endpoints,
            ) {
            Ok(info) => Some(info)
            Err(_) => None
          },
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    EndpointRemoved(kind, endpoint_guid) => {
      match kind {
        Publication =>
          participant.ros_graph.forget_endpoint(Publication, endpoint_guid)
        Subscription =>
          participant.ros_graph.forget_endpoint(Subscription, endpoint_guid)
      }
      participant.ros_discovery.remove_endpoint(endpoint_guid)
    }
    ParticipantRemoved(participant_guid) => {
      self.forget_replayed_sedp(participant_guid)
      participant.ros_graph.forget_participant(participant_guid.prefix())
      participant.ros_discovery.remove_participant(participant_guid)
    }
  }
  Ok(())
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
  match self.receive_discovery_once_unlocked() {
    Ok(_) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
async fn RosParticipant::wait_for_discovery_until(
  self : RosParticipant,
  predicate : (RosDiscoveryGraph) -> Bool,
  timeout_ms : Int32,
  timeout_message : String,
) -> Result[RosDiscoveryGraph, @errors.RosError] {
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
/// The caller becomes responsible for closing both, including any socket
/// previously owned by the participant.
pub fn RosParticipant::into_parts(
  self : RosParticipant,
) -> (@discovery.DiscoveryService, @wire.Udp) {
  match self.spdp_socket {
    Some(socket) => socket.close()
    None => ()
  }
  (self.discovery, self.user_socket.socket())
}

///|
/// A borrowed user-data socket is left open for its owner to close.
pub fn RosParticipant::close(self : RosParticipant) -> Unit {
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
