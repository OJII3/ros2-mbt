///|
priv struct RosActionEndpointSet {
  send_goal_request : @rmw_dds.SedpEndpointData
  send_goal_response : @rmw_dds.SedpEndpointData
  get_result_request : @rmw_dds.SedpEndpointData
  get_result_response : @rmw_dds.SedpEndpointData
  cancel_goal_request : @rmw_dds.SedpEndpointData
  cancel_goal_response : @rmw_dds.SedpEndpointData
  feedback : @rmw_dds.SedpEndpointData
  status : @rmw_dds.SedpEndpointData
}

///|
fn find_action_endpoints(
  graph : @rmw_dds.RosDiscoveryGraph,
  action : @ros_types.RosAction,
  request_kind : @rmw_dds.SedpEndpointKind,
  response_kind : @rmw_dds.SedpEndpointKind,
  topic_kind : @rmw_dds.SedpEndpointKind,
) -> RosActionEndpointSet? {
  let send_goal = action.send_goal_service()
  let get_result = action.get_result_service()
  let cancel_goal = action.cancel_goal_service()
  let send_goal_request = @rmw_dds.find_service_request_endpoint(
    graph, send_goal, request_kind,
  )
  let send_goal_response = @rmw_dds.find_service_response_endpoint(
    graph, send_goal, response_kind,
  )
  let get_result_request = @rmw_dds.find_service_request_endpoint(
    graph, get_result, request_kind,
  )
  let get_result_response = @rmw_dds.find_service_response_endpoint(
    graph, get_result, response_kind,
  )
  let cancel_goal_request = @rmw_dds.find_service_request_endpoint(
    graph, cancel_goal, request_kind,
  )
  let cancel_goal_response = @rmw_dds.find_service_response_endpoint(
    graph, cancel_goal, response_kind,
  )
  let feedback = @rmw_dds.find_topic_endpoint(
    graph,
    action.feedback_topic(),
    topic_kind,
  )
  let status = @rmw_dds.find_topic_endpoint(
    graph,
    action.status_topic(),
    topic_kind,
  )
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
