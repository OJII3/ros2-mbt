///|
/// DDS transport type used by the ROS layer: `RosGraphPublisherEntry`.
pub(all) struct RosGraphPublisherEntry {
  guid : @core.Guid
  publisher : ReliableRosDiscoveryPublisher
}

///|
/// DDS transport type used by the ROS layer: `RosGraphSubscriptionEntry`.
pub(all) struct RosGraphSubscriptionEntry {
  guid : @core.Guid
  subscription : ReliableRosDiscoverySubscription
}

///|
/// State for local ROS graph publication, remote graph readers, and received
/// `ros_discovery_info` participant samples.
///
/// Kept separate from `RosParticipant` so graph discovery can evolve without
/// expanding the participant's socket and DDSI lifecycle state.
pub(all) struct RosGraph {
  mut graph_publication_id : @core.EntityId?
  mut graph_subscription_id : @core.EntityId?
  mut ros_node_namespace : String?
  mut ros_node_name : String?
  mut latest_graph_info : @ros_types.ParticipantEntitiesInfo?
  mut graph_publishers : Array[RosGraphPublisherEntry]
  mut graph_subscriptions : Array[RosGraphSubscriptionEntry]
  priv ros_discovery : RosDiscoveryState
}

///|
fn RosGraph::new() -> RosGraph {
  {
    graph_publication_id: None,
    graph_subscription_id: None,
    ros_node_namespace: None,
    ros_node_name: None,
    latest_graph_info: None,
    graph_publishers: [],
    graph_subscriptions: [],
    ros_discovery: RosDiscoveryState::new(),
  }
}

///|
fn RosGraph::ros_discovery_snapshot(self : RosGraph) -> RosDiscoveryState {
  self.ros_discovery.snapshot()
}

///|
fn RosGraph::set_graph_endpoint_ids(
  self : RosGraph,
  publication_id : @core.EntityId,
  subscription_id : @core.EntityId,
) -> Unit {
  self.graph_publication_id = Some(publication_id)
  self.graph_subscription_id = Some(subscription_id)
}

///|
fn RosGraph::clear_graph_endpoint_ids(self : RosGraph) -> Unit {
  self.graph_publication_id = None
  self.graph_subscription_id = None
}

///|
fn RosGraph::reset_ros_discovery_links(self : RosGraph) -> Unit {
  self.graph_publishers = []
  self.graph_subscriptions = []
  self.latest_graph_info = None
}

///|
fn RosGraph::publisher_count(self : RosGraph) -> Int32 {
  self.graph_publishers.length()
}

///|
fn RosGraph::subscription_count(self : RosGraph) -> Int32 {
  self.graph_subscriptions.length()
}

///|
fn RosGraph::forget_local_endpoint_metadata(
  self : RosGraph,
  participant_guid : @core.Guid,
  endpoint_guid : @core.Guid,
) -> Unit {
  let prefix = participant_guid.prefix()
  match self.graph_publication_id {
    Some(id) if endpoint_guid == @core.Guid::new(prefix, id) => {
      self.graph_publication_id = None
      self.graph_publishers = []
      self.latest_graph_info = None
    }
    _ => ()
  }
  match self.graph_subscription_id {
    Some(id) if endpoint_guid == @core.Guid::new(prefix, id) => {
      self.graph_subscription_id = None
      self.graph_subscriptions = []
    }
    _ => ()
  }
}

///|
fn RosGraph::remove_ros_discovery_endpoint(
  self : RosGraph,
  endpoint_guid : @core.Guid,
) -> Unit {
  self.ros_discovery.remove_endpoint(endpoint_guid)
}

///|
fn RosGraph::remove_ros_discovery_participant(
  self : RosGraph,
  participant_guid : @core.Guid,
) -> Unit {
  self.ros_discovery.remove_participant(participant_guid)
}

///|
fn RosGraph::ingest_ros_discovery_info(
  self : RosGraph,
  info : @ros_types.ParticipantEntitiesInfo,
) -> Unit {
  self.ros_discovery.ingest(info)
}

///|
fn RosGraph::configured_info(
  self : RosGraph,
  participant_guid : @core.Guid,
  endpoints : LocalEndpointRegistry,
) -> Result[@ros_types.ParticipantEntitiesInfo, @errors.RosError] {
  match (self.ros_node_namespace, self.ros_node_name) {
    (Some(node_namespace), Some(name)) =>
      endpoints.participant_entities_info(
        participant_guid, node_namespace, name,
      )
    _ =>
      Err(
        @errors.RosError::invalid_state(
          "the ROS node identity has not been configured",
        ),
      )
  }
}

///|
async fn RosGraph::publish(
  self : RosGraph,
  info : @ros_types.ParticipantEntitiesInfo,
) -> Result[Unit, @errors.RosError] {
  self.latest_graph_info = Some(info)
  for entry in self.graph_publishers {
    if entry.publisher.announce_once(info) is Err(message) {
      return Err(message)
    }
  }
  Ok(())
}

///|
async fn RosGraph::set_node_identity(
  self : RosGraph,
  participant_guid : @core.Guid,
  endpoints : LocalEndpointRegistry,
  node_namespace : String,
  node_name : String,
) -> Result[Unit, @errors.RosError] {
  let probe = @ros_types.NodeEntitiesInfo::new(node_namespace, node_name)
  if probe.to_cdr_bytes() is Err(message) {
    return Err(message)
  }
  let previous_namespace = self.ros_node_namespace
  let previous_name = self.ros_node_name
  self.ros_node_namespace = Some(node_namespace)
  self.ros_node_name = Some(node_name)
  match self.refresh(participant_guid, endpoints) {
    Ok(_) => Ok(())
    Err(message) => {
      // Restore the previous identity so a failed refresh does not leave the
      // participant with an identity that cannot be replaced.
      self.ros_node_namespace = previous_namespace
      self.ros_node_name = previous_name
      ignore(self.refresh(participant_guid, endpoints))
      Err(message)
    }
  }
}

///|
async fn RosGraph::publish_graph_info(
  self : RosGraph,
  info : @ros_types.ParticipantEntitiesInfo,
) -> Result[Unit, @errors.RosError] {
  if self.graph_publishers.length() == 0 {
    self.latest_graph_info = Some(info)
    return Err(
      @errors.RosError::not_found(
        "no remote ROS graph subscriptions have been discovered",
      ),
    )
  }
  self.publish(info)
}

///|
async fn RosGraph::refresh(
  self : RosGraph,
  participant_guid : @core.Guid,
  endpoints : LocalEndpointRegistry,
) -> Result[Unit, @errors.RosError] {
  if self.ros_node_namespace is None || self.ros_node_name is None {
    self.latest_graph_info = None
    return Ok(())
  }
  let info = match self.configured_info(participant_guid, endpoints) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if self.graph_publication_id is None {
    self.latest_graph_info = Some(info)
    return Ok(())
  }
  self.publish(info)
}

///|
async fn RosGraph::dispatch_user_message(
  self : RosGraph,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[
  Array[(@ros_types.ParticipantEntitiesInfo, @socket.Addr)],
  @errors.RosError,
] {
  let decoded : Array[(@ros_types.ParticipantEntitiesInfo, @socket.Addr)] = []
  for entry in self.graph_subscriptions {
    match entry.subscription.handle_message(message, source) {
      Ok(infos) =>
        for info in infos {
          self.ros_discovery.ingest(info)
          decoded.push((info, source))
        }
      Err(message) => return Err(message)
    }
  }
  for entry in self.graph_publishers {
    if entry.publisher.handle_message(message) is Err(message) {
      return Err(message)
    }
  }
  Ok(decoded)
}

///|
async fn RosGraph::send_heartbeats(
  self : RosGraph,
) -> Result[Unit, @errors.RosError] {
  for entry in self.graph_publishers {
    if entry.publisher.writer.send_heartbeat() is Err(message) {
      return Err(message)
    }
  }
  Ok(())
}

///|
fn RosGraph::forget_endpoint(
  self : RosGraph,
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_guid : @core.Guid,
) -> Unit {
  match kind {
    Publication =>
      self.graph_subscriptions = self.graph_subscriptions.filter(fn(entry) {
        entry.guid != endpoint_guid
      })
    Subscription =>
      self.graph_publishers = self.graph_publishers.filter(fn(entry) {
        entry.guid != endpoint_guid
      })
  }
}

///|
/// Match a discovered ROS graph publication endpoint.
pub fn RosGraph::match_publication(
  self : RosGraph,
  publication : @rtps_discovery.SedpEndpointData,
  socket : @wire.Udp,
  participant_guid : @core.Guid,
  vendor_id : @core.VendorId,
) -> Result[Unit, @errors.RosError] {
  if publication.topic_name() != @ros_types.ROS_DISCOVERY_INFO_TOPIC_NAME ||
    publication.type_name() != @ros_types.ROS_DISCOVERY_INFO_TYPE_NAME {
    return Ok(())
  }
  match
    @ros_types.validate_ros_discovery_info_endpoint(publication, Publication) {
    Ok(_) => ()
    Err(_) => return Ok(())
  }
  let qos = match publication.qos() {
    Ok(value) => value
    Err(_) => return Ok(())
  }
  if qos.durability() != @rtps_discovery.DURABILITY_TRANSIENT_LOCAL ||
    !@dds_core.ros_endpoint_has_udp_v4_locator(publication) {
    return Ok(())
  }
  let reader_id = match self.graph_subscription_id {
    Some(value) => value
    None => return Ok(())
  }
  let endpoint_guid = publication.endpoint_guid()
  if self.graph_subscriptions.any(fn(entry) { entry.guid == endpoint_guid }) {
    return Ok(())
  }
  let reader = match
    ReliableRosDiscoverySubscription::new_for_publication({
      socket,
      guid_prefix: participant_guid.prefix(),
      vendor_id,
      reader_id,
      publication,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.graph_subscriptions.push({ guid: endpoint_guid, subscription: reader, })
  Ok(())
}

///|
/// Match a discovered ROS graph subscription endpoint.
pub async fn RosGraph::match_subscription(
  self : RosGraph,
  subscription : @rtps_discovery.SedpEndpointData,
  socket : @wire.Udp,
  participant_guid : @core.Guid,
  vendor_id : @core.VendorId,
  announce_initial : Bool,
  current_info : @ros_types.ParticipantEntitiesInfo?,
) -> Result[Unit, @errors.RosError] {
  if subscription.topic_name() != @ros_types.ROS_DISCOVERY_INFO_TOPIC_NAME ||
    subscription.type_name() != @ros_types.ROS_DISCOVERY_INFO_TYPE_NAME {
    return Ok(())
  }
  match
    @ros_types.validate_ros_discovery_info_endpoint(subscription, Subscription) {
    Ok(_) => ()
    Err(_) => return Ok(())
  }
  let qos = match subscription.qos() {
    Ok(value) => value
    Err(_) => return Ok(())
  }
  // The local graph publication offers TRANSIENT_LOCAL durability. A remote
  // graph subscription requesting TRANSIENT or PERSISTENT durability is not
  // compatible with that offer, and those durabilities are not representable
  // in the RMW graph model. Reject them the same way `match_publication`
  // rejects unsupported remote publication durability.
  if qos.durability() != @rtps_discovery.DURABILITY_VOLATILE &&
    qos.durability() != @rtps_discovery.DURABILITY_TRANSIENT_LOCAL {
    return Ok(())
  }
  if !@dds_core.ros_endpoint_has_udp_v4_locator(subscription) {
    return Ok(())
  }
  let writer_id = match self.graph_publication_id {
    Some(value) => value
    None => return Ok(())
  }
  let endpoint_guid = subscription.endpoint_guid()
  if self.graph_publishers.any(fn(entry) { entry.guid == endpoint_guid }) {
    return Ok(())
  }
  let publisher = match
    ReliableRosDiscoveryPublisher::new_for_subscription({
      socket,
      guid_prefix: participant_guid.prefix(),
      vendor_id,
      writer_id,
      subscription,
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if announce_initial {
    let info = match self.latest_graph_info {
      Some(info) => Some(info)
      None => current_info
    }
    match info {
      Some(info) => {
        self.latest_graph_info = Some(info)
        if publisher.announce_once(info) is Err(message) {
          return Err(message)
        }
      }
      None => ()
    }
  }
  self.graph_publishers.push({ guid: endpoint_guid, publisher, })
  Ok(())
}

///|
async fn RosGraph::reconcile_endpoints(
  self : RosGraph,
  publications : Array[@rtps_discovery.SedpEndpointData],
  subscriptions : Array[@rtps_discovery.SedpEndpointData],
  socket : @wire.Udp,
  participant_guid : @core.Guid,
  vendor_id : @core.VendorId,
) -> Result[Unit, @errors.RosError] {
  for publication in publications {
    match
      self.match_publication(publication, socket, participant_guid, vendor_id) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  for subscription in subscriptions {
    match
      self.match_subscription(
        subscription,
        socket,
        participant_guid,
        vendor_id,
        false,
        None,
      ) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  Ok(())
}

///|
fn RosGraph::forget_participant(
  self : RosGraph,
  participant_prefix : @core.GuidPrefix,
) -> Unit {
  self.graph_subscriptions = self.graph_subscriptions.filter(fn(entry) {
    entry.guid.prefix() != participant_prefix
  })
  self.graph_publishers = self.graph_publishers.filter(fn(entry) {
    entry.guid.prefix() != participant_prefix
  })
}
