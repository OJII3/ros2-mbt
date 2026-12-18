///|
/// Return the first discovered SEDP endpoint matching a DDS topic and type.
fn find_discovered_endpoint(
  graph : @discovery.DiscoveryGraph,
  kind : @rtps.SedpEndpointKind,
  topic_name : String,
  type_name : String,
) -> @rtps.SedpEndpointData? {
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
/// Return a discovered ROS service request endpoint for the requested SEDP role.
fn find_service_request_endpoint(
  graph : @discovery.DiscoveryGraph,
  service : @ros_types.RosService,
  kind : @rtps.SedpEndpointKind,
) -> @rtps.SedpEndpointData? {
  find_discovered_endpoint(
    graph,
    kind,
    service.dds_request_name(),
    service.dds_request_type_name(),
  )
}

///|
/// Return a discovered ROS service response endpoint for the requested SEDP role.
fn find_service_response_endpoint(
  graph : @discovery.DiscoveryGraph,
  service : @ros_types.RosService,
  kind : @rtps.SedpEndpointKind,
) -> @rtps.SedpEndpointData? {
  find_discovered_endpoint(
    graph,
    kind,
    service.dds_response_name(),
    service.dds_response_type_name(),
  )
}

///|
/// Return the discovered ROS topic endpoint for the requested SEDP role.
fn find_topic_endpoint(
  graph : @discovery.DiscoveryGraph,
  topic : @ros_types.RosTopic,
  kind : @rtps.SedpEndpointKind,
) -> @rtps.SedpEndpointData? {
  find_discovered_endpoint(graph, kind, topic.dds_name(), topic.dds_type_name())
}

///|
/// The eight discovered endpoints shared by action clients and servers.
priv struct RosActionEndpointSet {
  send_goal_request : @rtps.SedpEndpointData
  send_goal_response : @rtps.SedpEndpointData
  get_result_request : @rtps.SedpEndpointData
  get_result_response : @rtps.SedpEndpointData
  cancel_goal_request : @rtps.SedpEndpointData
  cancel_goal_response : @rtps.SedpEndpointData
  feedback : @rtps.SedpEndpointData
  status : @rtps.SedpEndpointData
}

///|
/// Match all action service and topic endpoints from a graph snapshot.
fn find_action_endpoints(
  graph : @discovery.DiscoveryGraph,
  action : @ros_types.RosAction,
  request_kind : @rtps.SedpEndpointKind,
  response_kind : @rtps.SedpEndpointKind,
  topic_kind : @rtps.SedpEndpointKind,
) -> RosActionEndpointSet? {
  let send_goal = action.send_goal_service()
  let get_result = action.get_result_service()
  let cancel_goal = action.cancel_goal_service()
  let send_goal_request = find_service_request_endpoint(
    graph, send_goal, request_kind,
  )
  let send_goal_response = find_service_response_endpoint(
    graph, send_goal, response_kind,
  )
  let get_result_request = find_service_request_endpoint(
    graph, get_result, request_kind,
  )
  let get_result_response = find_service_response_endpoint(
    graph, get_result, response_kind,
  )
  let cancel_goal_request = find_service_request_endpoint(
    graph, cancel_goal, request_kind,
  )
  let cancel_goal_response = find_service_response_endpoint(
    graph, cancel_goal, response_kind,
  )
  let feedback = find_topic_endpoint(graph, action.feedback_topic(), topic_kind)
  let status = find_topic_endpoint(graph, action.status_topic(), topic_kind)
  match
    (
      send_goal_request, send_goal_response, get_result_request, get_result_response,
      cancel_goal_request, cancel_goal_response, feedback, status,
    ) {
    (
      Some(send_goal_request),
      Some(send_goal_response),
      Some(get_result_request),
      Some(get_result_response),
      Some(cancel_goal_request),
      Some(cancel_goal_response),
      Some(feedback),
      Some(status),
    ) =>
      Some({
        send_goal_request,
        send_goal_response,
        get_result_request,
        get_result_response,
        cancel_goal_request,
        cancel_goal_response,
        feedback,
        status,
      })
    _ => None
  }
}

///|
/// Wait until a matching ROS topic endpoint is discovered.
pub async fn RosParticipant::wait_for_topic_endpoint(
  self : RosParticipant,
  topic : @ros_types.RosTopic,
  kind : @rtps.SedpEndpointKind,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[@rtps.SedpEndpointData, @errors.RosError] {
  let timeout_message = "timed out waiting for ROS topic endpoint after " +
    timeout_ms.to_string() +
    " ms"
  let graph = match
    self.wait_for_discovery_until(
      fn(graph) { find_topic_endpoint(graph, topic, kind) is Some(_) },
      timeout_ms,
      timeout_message,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match find_topic_endpoint(graph, topic, kind) {
    Some(endpoint) => Ok(endpoint)
    None => Err(@errors.RosError::timeout(timeout_message))
  }
}

///|
/// Wait until matching ROS service request and response endpoints are discovered.
///
/// `request_kind` and `response_kind` select the SEDP roles of the remote
/// service side: `(Subscription, Publication)` for a service server and
/// `(Publication, Subscription)` for a service client.
pub async fn RosParticipant::wait_for_service_endpoints(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_kind : @rtps.SedpEndpointKind,
  response_kind : @rtps.SedpEndpointKind,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[(@rtps.SedpEndpointData, @rtps.SedpEndpointData), @errors.RosError] {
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
