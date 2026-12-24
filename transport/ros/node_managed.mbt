///|
fn RosNode::ensure_open(self : RosNode) -> Result[Unit, @errors.RosError] {
  if self.closed {
    Err(@errors.RosError::invalid_state("the ROS node is closed"))
  } else {
    Ok(())
  }
}

///|
/// Create a managed endpoint and commit it to this node atomically with
/// respect to close.
///
/// Creation runs without holding the node lock. The commit rechecks the closed
/// flag under the lock; if the node closed while the endpoint was being
/// created, the new endpoint is released instead of leaking into a closed
/// node.
async fn[T] RosNode::create_managed_endpoint(
  self : RosNode,
  create : async () -> Result[T, @errors.RosError],
  adopt : (RosNode, T) -> Unit,
  release : async (T) -> Result[Unit, @errors.RosError],
) -> Result[T, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let endpoint = match create() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.lock.acquire()
  if self.closed {
    self.lock.release()
    ignore(release(endpoint))
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  adopt(self, endpoint)
  self.lock.release()
  Ok(endpoint)
}

///|
/// Create a managed service client attached to this node's executor dispatch.
///
/// Discovery waits observe events processed by the executor's discovery pump.
/// Responses and control traffic are routed to this client's own routes by
/// the node dispatcher and consumed by `receive_response`.
pub async fn RosNode::create_service_client(
  self : RosNode,
  service : @ros_types.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[@rmw_dds.RosServiceClient, @errors.RosError] {
  self.create_managed_endpoint(
    async fn() {
      self.middleware.create_service_client(
        service, request_type_hash, response_type_hash, wire_format, timeout_ms,
      )
    },
    fn(node, endpoint) { node.service_clients.push(endpoint) },
    async fn(endpoint) { endpoint.close() },
  )
}

///|
/// Managed typed service client attached to this node's executor dispatch.
pub async fn[Req, Res] RosNode::create_service_client_for(
  self : RosNode,
  service_type : @ros_types.RosServiceType[Req, Res],
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[@rmw_dds.RosServiceClient, @errors.RosError] {
  self.create_service_client(
    service_type.service(),
    request_type_hash=service_type.request_type().type_hash(),
    response_type_hash=service_type.response_type().type_hash(),
    wire_format?,
    timeout_ms~,
  )
}

///|
/// Create a managed service server attached to this node's executor dispatch.
///
/// Requests are routed to this server and queued by the node dispatcher;
/// `take_request` and `receive_request` can be called from timers or tasks
/// without reading the socket directly.
pub async fn RosNode::create_service_server(
  self : RosNode,
  service : @ros_types.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[@rmw_dds.RosServiceServer, @errors.RosError] {
  self.create_managed_endpoint(
    async fn() {
      self.middleware.create_service_server(
        service, request_type_hash, response_type_hash, wire_format, timeout_ms,
      )
    },
    fn(node, endpoint) { node.service_servers.push(endpoint) },
    async fn(endpoint) { endpoint.close() },
  )
}

///|
/// Managed typed service server attached to this node's executor dispatch.
pub async fn[Req, Res] RosNode::create_service_server_for(
  self : RosNode,
  service_type : @ros_types.RosServiceType[Req, Res],
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[@rmw_dds.RosServiceServer, @errors.RosError] {
  self.create_service_server(
    service_type.service(),
    request_type_hash=service_type.request_type().type_hash(),
    response_type_hash=service_type.response_type().type_hash(),
    wire_format?,
    timeout_ms~,
  )
}

///|
/// Create a managed action client attached to this node's executor dispatch.
pub async fn RosNode::create_action_client(
  self : RosNode,
  action : @ros_types.RosAction,
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionClient, @errors.RosError] {
  self.create_managed_endpoint(
    async fn() {
      create_action_client_with_dispatch(
        self.middleware.participant(),
        action,
        type_hashes,
        wire_format,
        timeout_ms,
        self.middleware.dispatch_ownership(),
      )
    },
    fn(node, endpoint) { node.action_clients.push(endpoint) },
    async fn(endpoint) { endpoint.close() },
  )
}

///|
/// Managed typed action client attached to this node's executor dispatch.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosNode::create_action_client_for(
  self : RosNode,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionClient, @errors.RosError] {
  self.create_action_client(
    action_type.action(),
    type_hashes,
    wire_format?,
    timeout_ms~,
  )
}

///|
/// Create a managed action server attached to this node's executor dispatch.
pub async fn RosNode::create_action_server(
  self : RosNode,
  action : @ros_types.RosAction,
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionServer, @errors.RosError] {
  self.create_managed_endpoint(
    async fn() {
      create_action_server_with_dispatch(
        self.middleware.participant(),
        action,
        type_hashes,
        wire_format,
        timeout_ms,
        self.middleware.dispatch_ownership(),
      )
    },
    fn(node, endpoint) { node.action_servers.push(endpoint) },
    async fn(endpoint) { endpoint.close() },
  )
}

///|
/// Managed typed action server attached to this node's executor dispatch.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosNode::create_action_server_for(
  self : RosNode,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionServer, @errors.RosError] {
  self.create_action_server(
    action_type.action(),
    type_hashes,
    wire_format?,
    timeout_ms~,
  )
}

///|
/// Create a managed parameter client attached to this node's executor
/// dispatch.
pub async fn RosNode::create_parameter_client(
  self : RosNode,
  target : String,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosParameterClient, @errors.RosError] {
  self.create_managed_endpoint(
    async fn() {
      create_parameter_client_with_dispatch(
        self.middleware.participant(),
        target,
        timeout_ms,
        self.middleware.dispatch_ownership(),
      )
    },
    fn(node, endpoint) { node.parameter_clients.push(endpoint) },
    async fn(endpoint) { endpoint.close() },
  )
}
