///|
fn find_discovered_endpoint(
  graph : RosDiscoveryGraph,
  kind : @rtps_discovery.SedpEndpointKind,
  topic_name : String,
  type_name : String,
) -> @rtps_discovery.SedpEndpointData? {
  let endpoints = match kind {
    Publication => graph.publications()
    Subscription => graph.subscriptions()
  }
  for endpoint in endpoints {
    if endpoint.kind() == kind &&
      endpoint.topic_name() == topic_name &&
      endpoint.type_name() == type_name {
      return Some(endpoint)
    }
  }
  None
}

///|
/// DDS transport API used by the ROS layer: `find_service_request_endpoint`.
pub fn find_service_request_endpoint(
  graph : RosDiscoveryGraph,
  service : @ros_types.RosService,
  kind : @rtps_discovery.SedpEndpointKind,
) -> @rtps_discovery.SedpEndpointData? {
  find_discovered_endpoint(
    graph,
    kind,
    service.dds_request_name(),
    service.dds_request_type_name(),
  )
}

///|
/// DDS transport API used by the ROS layer: `find_service_response_endpoint`.
pub fn find_service_response_endpoint(
  graph : RosDiscoveryGraph,
  service : @ros_types.RosService,
  kind : @rtps_discovery.SedpEndpointKind,
) -> @rtps_discovery.SedpEndpointData? {
  find_discovered_endpoint(
    graph,
    kind,
    service.dds_response_name(),
    service.dds_response_type_name(),
  )
}

///|
/// DDS transport API used by the ROS layer: `find_topic_endpoint`.
pub fn find_topic_endpoint(
  graph : RosDiscoveryGraph,
  topic : @ros_types.RosTopic,
  kind : @rtps_discovery.SedpEndpointKind,
) -> @rtps_discovery.SedpEndpointData? {
  find_discovered_endpoint(graph, kind, topic.dds_name(), topic.dds_type_name())
}

///|
/// `request_kind` and `response_kind` select the SEDP roles of the remote
/// service side: `(Subscription, Publication)` for a service server and
/// `(Publication, Subscription)` for a service client.
async fn RosParticipant::wait_for_service_endpoints(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_kind : @rtps_discovery.SedpEndpointKind,
  response_kind : @rtps_discovery.SedpEndpointKind,
  timeout_ms~ : Int32,
) -> Result[
  (@rtps_discovery.SedpEndpointData, @rtps_discovery.SedpEndpointData),
  @errors.RosError,
] {
  if self.ensure_usable() is Err(message) {
    return Err(message)
  }
  let timeout_message = "timed out waiting for ROS service endpoints after " +
    timeout_ms.to_string() +
    " ms"
  let graph = match
    self.wait_for_discovery_until(
      fn(graph) {
        find_service_request_endpoint(graph, service, request_kind) is Some(_) &&
        find_service_response_endpoint(graph, service, response_kind) is Some(_)
      },
      timeout_ms,
      timeout_message,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match
    (
      find_service_request_endpoint(graph, service, request_kind),
      find_service_response_endpoint(graph, service, response_kind),
    ) {
    (Some(request), Some(response)) => Ok((request, response))
    _ => Err(@errors.RosError::timeout(timeout_message))
  }
}
