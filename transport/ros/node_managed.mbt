///|
fn RosNode::ensure_open(self : RosNode) -> Result[Unit, @errors.RosError] {
  if self.closed {
    Err(@errors.RosError::invalid_state("the ROS node is closed"))
  } else {
    Ok(())
  }
}

///|
/// Create a managed service client attached to this node's executor dispatch.
///
/// Discovery waits observe events processed by the executor's discovery pump.
/// Once the executor owns the participant user socket, responses and control
/// traffic are queued by the executor and consumed by `receive_response`.
pub async fn RosNode::create_service_client(
  self : RosNode,
  service : @ros_types.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  wire_format? : RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceClient, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let client = match
    self.middleware.backend.create_service_client(
      service,
      request_type_hash?,
      response_type_hash?,
      wire_format?,
      timeout_ms~,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if self.ensure_open() is Err(message) {
    ignore(client.close())
    return Err(message)
  }
  client.attach_dispatch()
  self.lock.acquire()
  self.service_clients.push(client)
  self.lock.release()
  Ok(client)
}

///|
/// Managed typed service client attached to this node's executor dispatch.
pub async fn[Req, Res] RosNode::create_service_client_for(
  self : RosNode,
  service_type : @ros_types.RosServiceType[Req, Res],
  wire_format? : RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceClient, @errors.RosError] {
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
/// Requests are queued by the executor; `take_request` and `receive_request`
/// can be called from timers or tasks without reading the socket directly.
pub async fn RosNode::create_service_server(
  self : RosNode,
  service : @ros_types.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  wire_format? : RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceServer, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let server = match
    self.middleware.backend.create_service_server(
      service,
      request_type_hash?,
      response_type_hash?,
      wire_format?,
      timeout_ms~,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if self.ensure_open() is Err(message) {
    ignore(server.close())
    return Err(message)
  }
  server.attach_dispatch()
  self.lock.acquire()
  self.service_servers.push(server)
  self.lock.release()
  Ok(server)
}

///|
/// Managed typed service server attached to this node's executor dispatch.
pub async fn[Req, Res] RosNode::create_service_server_for(
  self : RosNode,
  service_type : @ros_types.RosServiceType[Req, Res],
  wire_format? : RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceServer, @errors.RosError] {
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
  wire_format? : RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionClient, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let client = match
    self.middleware.backend.create_action_client(
      action,
      type_hashes,
      wire_format?,
      timeout_ms~,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if self.ensure_open() is Err(message) {
    ignore(client.close())
    return Err(message)
  }
  client.attach_dispatch()
  self.lock.acquire()
  self.action_clients.push(client)
  self.lock.release()
  Ok(client)
}

///|
/// Managed typed action client attached to this node's executor dispatch.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosNode::create_action_client_for(
  self : RosNode,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format? : RosServiceWireFormat,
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
  wire_format? : RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionServer, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let server = match
    self.middleware.backend.create_action_server(
      action,
      type_hashes,
      wire_format?,
      timeout_ms~,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if self.ensure_open() is Err(message) {
    ignore(server.close())
    return Err(message)
  }
  server.attach_dispatch()
  self.lock.acquire()
  self.action_servers.push(server)
  self.lock.release()
  Ok(server)
}

///|
/// Managed typed action server attached to this node's executor dispatch.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosNode::create_action_server_for(
  self : RosNode,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format? : RosServiceWireFormat,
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
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let client = match
    self.middleware.backend.create_parameter_client(target, timeout_ms~) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if self.ensure_open() is Err(message) {
    ignore(client.close())
    return Err(message)
  }
  client.attach_dispatch()
  self.lock.acquire()
  self.parameter_clients.push(client)
  self.lock.release()
  Ok(client)
}
