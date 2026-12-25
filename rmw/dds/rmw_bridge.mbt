///|
/// Build an `rmw::Graph` snapshot from a ROS discovery graph and its ROS graph
/// participant samples.
///
/// This converts the remote discovery state represented by `graph`. Local
/// endpoints are not part of that state; use `RosParticipant::to_rmw_graph` to
/// include local entities. ROS graph participant samples supply node
/// identities and map endpoint GIDs to their owning node. DDS topic and type
/// names are converted back to ROS names. Service request/response endpoint
/// pairs are collapsed into one `ServiceEndpointInfo` per client or service
/// server, with reader GID first and writer GID second and matching QoS
/// profiles in the same order. Both the request and response endpoint QoS are
/// converted and validated; a pair whose request or response QoS cannot be
/// converted is skipped. The service type hash is always empty because the
/// paired request and response endpoints only advertise endpoint-specific type
/// hashes; newer ROS 2's service-level `sertypehash=` USER_DATA entry is not yet
/// parsed or advertised. The
/// conversion is tolerant of partial discovery state and lossy; see
/// `@dds_core.rmw_graph_from_endpoints` for the exact treatment of missing node
/// information and malformed endpoints.
pub fn rmw_graph_from_ros_discovery_graph(
  graph : RosDiscoveryGraph,
  participants : Array[@ros_types.ParticipantEntitiesInfo],
) -> @rmw.Graph {
  let endpoints = graph.publications()
  for endpoint in graph.subscriptions() {
    endpoints.push(endpoint)
  }
  @dds_core.rmw_graph_from_endpoints(participants, endpoints)
}

///|
/// Return an `rmw::Graph` snapshot of the remote discovery state in this graph.
///
/// Local endpoints are intentionally not included here; use
/// `RosParticipant::to_rmw_graph` for a snapshot that includes local entities.
pub fn RosDiscoveryGraph::to_rmw_graph(self : RosDiscoveryGraph) -> @rmw.Graph {
  rmw_graph_from_ros_discovery_graph(self, self.ros_participants())
}

///|
/// Return an `rmw::Graph` snapshot containing remote discovery entries and the
/// participant's local endpoints.
///
/// The local node identity and a local `ParticipantEntitiesInfo` sample are
/// added so local endpoints map to the local node. Local graph-discovery
/// (`ros_discovery_info`) endpoints are excluded. Service request/response
/// pairs are reported as one client or service endpoint with reader GID first
/// and writer GID second and matching reader/writer QoS profiles, with an empty
/// service type hash because service-level `sertypehash=` is not yet parsed or
/// advertised. The
/// conversion is tolerant of partial discovery state and lossy; see
/// `@dds_core.rmw_graph_from_endpoints` for the exact treatment of missing node
/// information and malformed endpoints.
pub fn RosParticipant::to_rmw_graph(self : RosParticipant) -> @rmw.Graph {
  let discovery = self.graph()
  let participants = discovery.ros_participants()
  match (self.ros_graph.ros_node_namespace, self.ros_graph.ros_node_name) {
    (Some(node_namespace), Some(node_name)) =>
      match self.participant_entities_info(node_namespace, node_name) {
        Ok(info) => participants.push(info)
        Err(_) => ()
      }
    _ => ()
  }
  let endpoints = discovery.publications()
  for endpoint in discovery.subscriptions() {
    endpoints.push(endpoint)
  }
  for endpoint in self.local_endpoints() {
    if endpoint.topic_name() == @ros_types.ROS_DISCOVERY_INFO_TOPIC_NAME {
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
      endpoints.push(endpoint)
    }
  }
  @dds_core.rmw_graph_from_endpoints(participants, endpoints)
}
