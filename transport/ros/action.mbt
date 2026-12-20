///|
fn ros_action_matches(
  left : @ros_types.RosAction,
  right : @ros_types.RosAction,
) -> Bool {
  left.ros_name() == right.ros_name() &&
  left.package_name() == right.package_name() &&
  left.action_name() == right.action_name()
}

///|
/// The matching remote endpoints for one ROS 2 action client.
pub struct RosActionEndpoints {
  priv send_goal_request_subscription : @rtps_discovery.SedpEndpointData
  priv send_goal_response_publication : @rtps_discovery.SedpEndpointData
  priv get_result_request_subscription : @rtps_discovery.SedpEndpointData
  priv get_result_response_publication : @rtps_discovery.SedpEndpointData
  priv cancel_goal_request_subscription : @rtps_discovery.SedpEndpointData
  priv cancel_goal_response_publication : @rtps_discovery.SedpEndpointData
  priv feedback_publication : @rtps_discovery.SedpEndpointData
  priv status_publication : @rtps_discovery.SedpEndpointData
}

///|
fn RosActionEndpoints::from_graph(
  graph : RosDiscoveryGraph,
  action : @ros_types.RosAction,
) -> RosActionEndpoints? {
  let endpoints = match
    find_action_endpoints(graph, action, Subscription, Publication, Publication) {
    Some(value) => value
    None => return None
  }
  Some({
    send_goal_request_subscription: endpoints.send_goal_request,
    send_goal_response_publication: endpoints.send_goal_response,
    get_result_request_subscription: endpoints.get_result_request,
    get_result_response_publication: endpoints.get_result_response,
    cancel_goal_request_subscription: endpoints.cancel_goal_request,
    cancel_goal_response_publication: endpoints.cancel_goal_response,
    feedback_publication: endpoints.feedback,
    status_publication: endpoints.status,
  })
}

///|
/// Discover the service and topic endpoints for a ROS 2 action within a bounded timeout.
pub async fn RosActionEndpoints::discover(
  participant : RosParticipant,
  action : @ros_types.RosAction,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionEndpoints, @errors.RosError] {
  let timeout_message = "timed out waiting for ROS action endpoints after " +
    timeout_ms.to_string() +
    " ms"
  let graph = match
    participant.wait_for_discovery_until(
      fn(graph) { RosActionEndpoints::from_graph(graph, action) is Some(_) },
      timeout_ms,
      timeout_message,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match RosActionEndpoints::from_graph(graph, action) {
    Some(endpoints) => Ok(endpoints)
    None => Err(@errors.RosError::timeout(timeout_message))
  }
}

///|
/// Return the send-goal request subscription.
pub fn RosActionEndpoints::send_goal_request_subscription(
  self : RosActionEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.send_goal_request_subscription
}

///|
/// Return the send-goal response publication.
pub fn RosActionEndpoints::send_goal_response_publication(
  self : RosActionEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.send_goal_response_publication
}

///|
/// Return the get-result request subscription.
pub fn RosActionEndpoints::get_result_request_subscription(
  self : RosActionEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.get_result_request_subscription
}

///|
/// Return the get-result response publication.
pub fn RosActionEndpoints::get_result_response_publication(
  self : RosActionEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.get_result_response_publication
}

///|
/// Return the cancel-goal request subscription.
pub fn RosActionEndpoints::cancel_goal_request_subscription(
  self : RosActionEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.cancel_goal_request_subscription
}

///|
/// Return the cancel-goal response publication.
pub fn RosActionEndpoints::cancel_goal_response_publication(
  self : RosActionEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.cancel_goal_response_publication
}

///|
/// Return the feedback publication.
pub fn RosActionEndpoints::feedback_publication(
  self : RosActionEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.feedback_publication
}

///|
/// Return the status publication.
pub fn RosActionEndpoints::status_publication(
  self : RosActionEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.status_publication
}
