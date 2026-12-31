///|
fn[T] RosNode::create_managed_endpoint_sync(
  self : RosNode,
  create : () -> Result[T, @errors.RosError],
  adopt : (RosNode, T) -> Unit,
  release : (T) -> Result[Unit, @errors.RosError],
) -> Result[T, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let endpoint = match create() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if self.closed {
    ignore(release(endpoint))
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  adopt(self, endpoint)
  Ok(endpoint)
}

///|
pub fn RosNode::create_service_client(
  self : RosNode,
  service : @ros_endpoints.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  service_type_hash? : String,
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceClient, @errors.RosError] {
  self.create_managed_endpoint_sync(
    fn() {
      RosServiceClient::create(
        self.participant,
        service,
        request_type_hash,
        response_type_hash,
        service_type_hash,
        timeout_ms,
      )
    },
    fn(node, endpoint) { node.service_clients.push(endpoint) },
    fn(endpoint) { endpoint.close() },
  )
}

///|
pub fn[Req, Res] RosNode::create_service_client_for(
  self : RosNode,
  service_type : @ros_endpoints.RosServiceType[Req, Res],
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceClient, @errors.RosError] {
  self.create_service_client(
    service_type.service(),
    request_type_hash=service_type.request_type().type_hash(),
    response_type_hash=service_type.response_type().type_hash(),
    service_type_hash=service_type.service_type_hash(),
    timeout_ms~,
  )
}

///|
pub fn RosNode::create_service_server(
  self : RosNode,
  service : @ros_endpoints.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  service_type_hash? : String,
) -> Result[RosServiceServer, @errors.RosError] {
  self.create_managed_endpoint_sync(
    fn() {
      RosServiceServer::create(
        service,
        request_type_hash,
        response_type_hash,
        service_type_hash,
        self.participant,
      )
    },
    fn(node, endpoint) {
      endpoint.attach_node_identity(
        node.participant.node_namespace(),
        node.participant.node_name(),
      )
      node.service_servers.push(endpoint)
    },
    fn(endpoint) { endpoint.close() },
  )
}

///|
pub fn[Req, Res] RosNode::create_service_server_for(
  self : RosNode,
  service_type : @ros_endpoints.RosServiceType[Req, Res],
) -> Result[RosServiceServer, @errors.RosError] {
  self.create_service_server(
    service_type.service(),
    request_type_hash=service_type.request_type().type_hash(),
    response_type_hash=service_type.response_type().type_hash(),
    service_type_hash=service_type.service_type_hash(),
  )
}

///|
pub fn RosNode::create_action_client(
  self : RosNode,
  action : @ros_endpoints.RosAction,
  type_hashes : @ros_endpoints.RosActionTypeHashes,
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionClient, @errors.RosError] {
  self.create_managed_endpoint_sync(
    fn() {
      RosActionClient::create(self.participant, action, type_hashes, timeout_ms)
    },
    fn(node, endpoint) { node.action_clients.push(endpoint) },
    fn(endpoint) { endpoint.close() },
  )
}

///|
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosNode::create_action_client_for(
  self : RosNode,
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  type_hashes : @ros_endpoints.RosActionTypeHashes,
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionClient, @errors.RosError] {
  self.create_action_client(action_type.action(), type_hashes, timeout_ms~)
}

///|
pub fn RosNode::create_action_server(
  self : RosNode,
  action : @ros_endpoints.RosAction,
  type_hashes : @ros_endpoints.RosActionTypeHashes,
) -> Result[RosActionServer, @errors.RosError] {
  self.create_managed_endpoint_sync(
    fn() { RosActionServer::create(self.participant, action, type_hashes) },
    fn(node, endpoint) { node.action_servers.push(endpoint) },
    fn(endpoint) { endpoint.close() },
  )
}

///|
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosNode::create_action_server_for(
  self : RosNode,
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  type_hashes : @ros_endpoints.RosActionTypeHashes,
) -> Result[RosActionServer, @errors.RosError] {
  self.create_action_server(action_type.action(), type_hashes)
}

///|
pub fn RosNode::create_parameter_client(
  self : RosNode,
  target : String,
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosParameterClient, @errors.RosError] {
  self.create_managed_endpoint_sync(
    fn() { RosParameterClient::create(self.participant, target, timeout_ms) },
    fn(node, endpoint) { node.parameter_clients.push(endpoint) },
    fn(endpoint) { endpoint.close() },
  )
}
