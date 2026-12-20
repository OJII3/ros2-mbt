///|
priv struct RosGraphPublisherEntry {
  guid : @rtps.Guid
  publisher : ReliableRosDiscoveryPublisher
}

///|
priv struct RosGraphSubscriptionEntry {
  guid : @rtps.Guid
  subscription : ReliableRosDiscoverySubscription
}

///|
/// State for local ROS graph publication and remote graph readers.
///
/// Kept separate from `RosParticipant` so graph discovery can evolve without
/// expanding the participant's socket and DDSI lifecycle state.
pub struct RosGraph {
  priv mut graph_publication_id : @rtps.EntityId?
  priv mut graph_subscription_id : @rtps.EntityId?
  priv mut ros_node_namespace : String?
  priv mut ros_node_name : String?
  priv mut latest_graph_info : @ros_types.ParticipantEntitiesInfo?
  priv mut graph_publishers : Array[RosGraphPublisherEntry]
  priv mut graph_subscriptions : Array[RosGraphSubscriptionEntry]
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
  }
}

///|
fn build_participant_entities_info(
  participant_guid : @rtps.Guid,
  endpoints : Array[@rtps.SedpEndpointData],
  node_namespace : String,
  node_name : String,
) -> Result[@ros_types.ParticipantEntitiesInfo, @errors.RosError] {
  let node = match @ros_types.NodeEntitiesInfo::new(node_namespace, node_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for endpoint in endpoints {
    if endpoint.topic_name() == @ros_types.ROS_DISCOVERY_INFO_TOPIC_NAME {
      continue
    }
    let gid = match @ros_types.gid_from_guid(endpoint.endpoint_guid()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match endpoint.kind() {
      Publication => node.add_writer_gid(gid)
      Subscription => node.add_reader_gid(gid)
    }
  }
  let participant_gid = match @ros_types.gid_from_guid(participant_guid) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let info = @ros_types.ParticipantEntitiesInfo::new(participant_gid)
  info.add_node(node)
  Ok(info)
}

///|
fn RosGraph::configured_info(
  self : RosGraph,
  participant_guid : @rtps.Guid,
  endpoints : Array[@rtps.SedpEndpointData],
) -> Result[@ros_types.ParticipantEntitiesInfo, @errors.RosError] {
  match (self.ros_node_namespace, self.ros_node_name) {
    (Some(node_namespace), Some(name)) =>
      build_participant_entities_info(
        participant_guid, endpoints, node_namespace, name,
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
async fn RosGraph::refresh(
  self : RosGraph,
  participant_guid : @rtps.Guid,
  endpoints : Array[@rtps.SedpEndpointData],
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
fn RosGraph::forget_endpoint(
  self : RosGraph,
  kind : @rtps.SedpEndpointKind,
  endpoint_guid : @rtps.Guid,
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
fn RosGraph::match_publication(
  self : RosGraph,
  publication : @rtps.SedpEndpointData,
  socket : @wire.Udp,
  participant_guid : @rtps.Guid,
  vendor_id : @rtps.VendorId,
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
  if qos.durability() != @rtps.DURABILITY_TRANSIENT_LOCAL ||
    !ros_endpoint_has_udp_v4_locator(publication) {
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
async fn RosGraph::match_subscription(
  self : RosGraph,
  subscription : @rtps.SedpEndpointData,
  socket : @wire.Udp,
  participant_guid : @rtps.Guid,
  vendor_id : @rtps.VendorId,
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
  if !ros_endpoint_has_udp_v4_locator(subscription) {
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
  publications : Array[@rtps.SedpEndpointData],
  subscriptions : Array[@rtps.SedpEndpointData],
  socket : @wire.Udp,
  participant_guid : @rtps.Guid,
  vendor_id : @rtps.VendorId,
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
  participant_prefix : @rtps.GuidPrefix,
) -> Unit {
  self.graph_subscriptions = self.graph_subscriptions.filter(fn(entry) {
    entry.guid.prefix() != participant_prefix
  })
  self.graph_publishers = self.graph_publishers.filter(fn(entry) {
    entry.guid.prefix() != participant_prefix
  })
}
