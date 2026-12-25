///|
/// Create a managed endpoint and adopt it into this node unless the node
/// closed while the endpoint was being created.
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
/// Create an asynchronously constructed managed endpoint and adopt it into
/// this node unless the node closed while it was being created.
async fn[T] RosNode::create_managed_endpoint_async(
  self : RosNode,
  create : async () -> Result[T, @errors.RosError],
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
/// Create a service client backed by a runtime `ClientHandle`.
pub fn RosNode::create_service_client(
  self : RosNode,
  service : @ros_types.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceClient, @errors.RosError] {
  self.create_managed_endpoint_sync(
    fn() {
      RosServiceClient::create(
        self.participant,
        service,
        request_type_hash,
        response_type_hash,
        timeout_ms,
      )
    },
    fn(node, endpoint) { node.service_clients.push(endpoint) },
    fn(endpoint) { endpoint.close() },
  )
}

///|
/// Create a typed service client backed by a runtime `ClientHandle`.
pub fn[Req, Res] RosNode::create_service_client_for(
  self : RosNode,
  service_type : @ros_types.RosServiceType[Req, Res],
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceClient, @errors.RosError] {
  self.create_service_client(
    service_type.service(),
    request_type_hash=service_type.request_type().type_hash(),
    response_type_hash=service_type.response_type().type_hash(),
    timeout_ms~,
  )
}

///|
/// Create a service server backed by a runtime `ServiceHandle`.
pub fn RosNode::create_service_server(
  self : RosNode,
  service : @ros_types.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceServer, @errors.RosError] {
  ignore(timeout_ms)
  self.create_managed_endpoint_sync(
    fn() {
      RosServiceServer::create(
        service,
        request_type_hash,
        response_type_hash,
        self.participant,
      )
    },
    fn(node, endpoint) { node.service_servers.push(endpoint) },
    fn(endpoint) { endpoint.close() },
  )
}

///|
/// Create a typed service server backed by a runtime `ServiceHandle`.
pub fn[Req, Res] RosNode::create_service_server_for(
  self : RosNode,
  service_type : @ros_types.RosServiceType[Req, Res],
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceServer, @errors.RosError] {
  self.create_service_server(
    service_type.service(),
    request_type_hash=service_type.request_type().type_hash(),
    response_type_hash=service_type.response_type().type_hash(),
    timeout_ms~,
  )
}

///|
/// Create an action client backed by runtime service and topic handles.
///
/// Creation waits (bounded by `timeout_ms`) until all three service clients
/// match a remote action server and both feedback/status subscriptions match
/// a remote publication.
pub async fn RosNode::create_action_client(
  self : RosNode,
  action : @ros_types.RosAction,
  type_hashes : @ros_types.RosActionTypeHashes,
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionClient, @errors.RosError] {
  self.create_managed_endpoint_async(
    async fn() {
      RosActionClient::create(self.participant, action, type_hashes, timeout_ms)
    },
    fn(node, endpoint) { node.action_clients.push(endpoint) },
    fn(endpoint) { endpoint.close() },
  )
}

///|
/// Create a typed action client backed by runtime handles.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosNode::create_action_client_for(
  self : RosNode,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  type_hashes : @ros_types.RosActionTypeHashes,
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionClient, @errors.RosError] {
  self.create_action_client(action_type.action(), type_hashes, timeout_ms~)
}

///|
/// Create an action server backed by runtime service and topic handles.
///
/// The server creates its handles immediately and does not wait for a remote
/// action client to be discovered.
pub fn RosNode::create_action_server(
  self : RosNode,
  action : @ros_types.RosAction,
  type_hashes : @ros_types.RosActionTypeHashes,
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionServer, @errors.RosError] {
  ignore(timeout_ms)
  self.create_managed_endpoint_sync(
    fn() { RosActionServer::create(self.participant, action, type_hashes) },
    fn(node, endpoint) { node.action_servers.push(endpoint) },
    fn(endpoint) { endpoint.close() },
  )
}

///|
/// Create a typed action server backed by runtime handles.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosNode::create_action_server_for(
  self : RosNode,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  type_hashes : @ros_types.RosActionTypeHashes,
  timeout_ms~ : Int32 = ROS_DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionServer, @errors.RosError] {
  self.create_action_server(action_type.action(), type_hashes, timeout_ms~)
}

///|
/// Create a parameter client backed by the six standard `rcl_interfaces`
/// runtime service clients of `target`.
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
