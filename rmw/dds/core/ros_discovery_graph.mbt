///|
/// ROS graph-discovery participant state derived from `ros_discovery_info`
/// samples and remote discovery events.
priv struct RosDiscoveryState {
  mut ros_participants : Array[@rmw_dds_common.ParticipantEntitiesInfo]
}

///|
fn RosDiscoveryState::new() -> RosDiscoveryState {
  { ros_participants: [], }
}

///|
fn RosDiscoveryState::snapshot(self : RosDiscoveryState) -> RosDiscoveryState {
  { ros_participants: self.ros_participants.map(fn(info) { info.copy() }), }
}

///|
fn RosDiscoveryState::ingest(
  self : RosDiscoveryState,
  info : @rmw_dds_common.ParticipantEntitiesInfo,
) -> Unit {
  match
    self.ros_participants.search_by(fn(existing) {
      existing.gid() == info.gid()
    }) {
    Some(index) => self.ros_participants[index] = info.copy()
    None => self.ros_participants.push(info.copy())
  }
}

///|
fn RosDiscoveryState::remove_endpoint(
  self : RosDiscoveryState,
  endpoint_guid : @rtps_core.Guid,
) -> Unit {
  let endpoint_gid_bytes = endpoint_guid.to_bytes()
  let remaining : Array[@rmw_dds_common.ParticipantEntitiesInfo] = []
  for info in self.ros_participants {
    let updated = @rmw_dds_common.ParticipantEntitiesInfo::new(info.gid())
    for node in info.node_entities_info_seq() {
      let updated_node = @rmw_dds_common.NodeEntitiesInfo::new(
        node.node_namespace(),
        node.node_name(),
      )
      for gid in node.reader_gid_seq() {
        if gid.data() != endpoint_gid_bytes {
          updated_node.add_reader_gid(gid)
        }
      }
      for gid in node.writer_gid_seq() {
        if gid.data() != endpoint_gid_bytes {
          updated_node.add_writer_gid(gid)
        }
      }
      updated.add_node(updated_node)
    }
    remaining.push(updated)
  }
  self.ros_participants = remaining
}

///|
fn RosDiscoveryState::remove_participant(
  self : RosDiscoveryState,
  participant_guid : @rtps_core.Guid,
) -> Unit {
  let participant_gid_bytes = participant_guid.to_bytes()
  self.ros_participants = self.ros_participants.filter(fn(info) {
    info.gid().data() != participant_gid_bytes
  })
}

///|
fn RosDiscoveryState::ros_participant_count(self : RosDiscoveryState) -> Int32 {
  self.ros_participants.length()
}

///|
fn RosDiscoveryState::ros_participants(
  self : RosDiscoveryState,
) -> Array[@rmw_dds_common.ParticipantEntitiesInfo] {
  self.ros_participants.map(fn(info) { info.copy() })
}

///|
/// Discovery graph snapshot including generic RTPS discovery state and the
/// ROS-specific participant graph derived from `ros_discovery_info` samples.
pub struct RosDiscoveryGraph {
  priv discovery : @rtps_discovery.DiscoveryGraph
  priv ros : RosDiscoveryState
}

///|
/// Create an empty ROS discovery graph.
pub fn RosDiscoveryGraph::new() -> RosDiscoveryGraph {
  {
    discovery: @rtps_discovery.DiscoveryGraph::new(),
    ros: RosDiscoveryState::new(),
  }
}

///|
/// Return a snapshot that shares no mutable arrays with this graph.
pub fn RosDiscoveryGraph::snapshot(
  self : RosDiscoveryGraph,
) -> RosDiscoveryGraph {
  { discovery: self.discovery.snapshot(), ros: self.ros.snapshot(), }
}

///|
/// Insert or replace one participant or endpoint discovery event.
pub fn RosDiscoveryGraph::ingest(
  self : RosDiscoveryGraph,
  event : @rtps_discovery.DiscoveryEvent,
) -> Unit {
  match event {
    EndpointRemoved(kind, endpoint_guid) => {
      self.discovery.ingest(EndpointRemoved(kind, endpoint_guid))
      self.ros.remove_endpoint(endpoint_guid)
    }
    ParticipantRemoved(participant_guid) => {
      self.discovery.ingest(ParticipantRemoved(participant_guid))
      self.ros.remove_participant(participant_guid)
    }
    other => self.discovery.ingest(other)
  }
}

///|
/// Insert or replace one ROS graph-discovery sample by participant GID.
pub fn RosDiscoveryGraph::ingest_ros_discovery_info(
  self : RosDiscoveryGraph,
  info : @rmw_dds_common.ParticipantEntitiesInfo,
) -> Unit {
  self.ros.ingest(info)
}

///|
/// Return the number of discovered participants.
pub fn RosDiscoveryGraph::participant_count(self : RosDiscoveryGraph) -> Int32 {
  self.discovery.participant_count()
}

///|
/// Return the number of discovered publications.
pub fn RosDiscoveryGraph::publication_count(self : RosDiscoveryGraph) -> Int32 {
  self.discovery.publication_count()
}

///|
/// Return the number of discovered subscriptions.
pub fn RosDiscoveryGraph::subscription_count(self : RosDiscoveryGraph) -> Int32 {
  self.discovery.subscription_count()
}

///|
/// Return the number of ROS graph participants.
pub fn RosDiscoveryGraph::ros_participant_count(
  self : RosDiscoveryGraph,
) -> Int32 {
  self.ros.ros_participant_count()
}

///|
/// Return the retained ROS graph participant information.
pub fn RosDiscoveryGraph::ros_participants(
  self : RosDiscoveryGraph,
) -> Array[@rmw_dds_common.ParticipantEntitiesInfo] {
  self.ros.ros_participants()
}

///|
/// Return the discovered participants.
pub fn RosDiscoveryGraph::participants(
  self : RosDiscoveryGraph,
) -> Array[@rtps_discovery.SpdpParticipantData] {
  self.discovery.participants()
}

///|
/// Return the vendor ID of the participant owning an endpoint GUID prefix.
pub fn RosDiscoveryGraph::participant_vendor_id(
  self : RosDiscoveryGraph,
  participant_guid : @rtps_core.Guid,
) -> @rtps_core.VendorId? {
  self.discovery.participant_vendor_id(participant_guid)
}

///|
/// Return the discovered publications.
pub fn RosDiscoveryGraph::publications(
  self : RosDiscoveryGraph,
) -> Array[@rtps_discovery.SedpEndpointData] {
  self.discovery.publications()
}

///|
/// Return the discovered subscriptions.
pub fn RosDiscoveryGraph::subscriptions(
  self : RosDiscoveryGraph,
) -> Array[@rtps_discovery.SedpEndpointData] {
  self.discovery.subscriptions()
}

///|
/// Return all discovered publications matching a DDS topic/type identity.
pub fn RosDiscoveryGraph::find_publications(
  self : RosDiscoveryGraph,
  topic_name : String,
  type_name : String,
) -> Array[@rtps_discovery.SedpEndpointData] {
  self.discovery.find_publications(topic_name, type_name)
}

///|
/// Return all discovered subscriptions matching a DDS topic/type identity.
pub fn RosDiscoveryGraph::find_subscriptions(
  self : RosDiscoveryGraph,
  topic_name : String,
  type_name : String,
) -> Array[@rtps_discovery.SedpEndpointData] {
  self.discovery.find_subscriptions(topic_name, type_name)
}

///|
/// Return publications matching a subscription's topic, type, and basic QoS.
pub fn RosDiscoveryGraph::find_compatible_publications(
  self : RosDiscoveryGraph,
  subscription : @rtps_discovery.SedpEndpointData,
) -> Result[Array[@rtps_discovery.SedpEndpointData], @errors.RosError] {
  self.discovery.find_compatible_publications(subscription)
}

///|
/// Return an `rmw::Graph` snapshot of the remote discovery state in this graph.
///
/// Local endpoints are not part of this graph; `DdsCore::graph` adds them.
pub fn RosDiscoveryGraph::to_rmw_graph(self : RosDiscoveryGraph) -> @rmw.Graph {
  let endpoints = self.discovery.publications()
  for endpoint in self.discovery.subscriptions() {
    endpoints.push(endpoint)
  }
  rmw_graph_from_endpoints(self.ros.ros_participants(), endpoints)
}
