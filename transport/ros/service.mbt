///|
/// `timeout_ms` bounds the whole `call` operation, including both the discovery
/// match wait and the response wait; on failure or timeout `call` cancels the
/// issued request token. Raw `request` requires a bidirectionally matched
/// server; waiting for that match is the caller's responsibility.
pub struct RosServiceClient {
  priv participant : @runtime.DdsParticipant
  priv service : @ros_endpoints.RosService
  priv handle : @runtime.ClientHandle
  priv timeout_ms : Int32
  priv mut closed : Bool
}

///|
pub struct RosServiceServer {
  priv participant : @runtime.DdsParticipant
  priv service : @ros_endpoints.RosService
  priv handle : @runtime.ServiceHandle
  priv pending : RosPendingServiceRequests
  priv mut closed : Bool
  priv mut node_namespace : String
  priv mut node_name : String
}

///|
fn RosServiceClient::create(
  participant : @runtime.DdsParticipant,
  service : @ros_endpoints.RosService,
  request_type_hash : String?,
  response_type_hash : String?,
  service_type_hash : String?,
  timeout_ms : Int32,
) -> Result[RosServiceClient, @errors.RosError] {
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery wait timeout must be positive",
      ),
    )
  }
  let options = ros_service_options(
    service,
    request_type_hash.unwrap_or(""),
    response_type_hash.unwrap_or(""),
    service_type_hash=service_type_hash.unwrap_or(""),
  )
  let handle = match participant.create_client(options) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ participant, service, handle, timeout_ms, closed: false, })
}

///|
fn RosServiceServer::create(
  service : @ros_endpoints.RosService,
  request_type_hash : String?,
  response_type_hash : String?,
  service_type_hash : String?,
  participant : @runtime.DdsParticipant,
) -> Result[RosServiceServer, @errors.RosError] {
  let options = ros_service_options(
    service,
    request_type_hash.unwrap_or(""),
    response_type_hash.unwrap_or(""),
    service_type_hash=service_type_hash.unwrap_or(""),
  )
  let handle = match participant.create_service(options) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    participant,
    service,
    handle,
    pending: RosPendingServiceRequests::new(),
    closed: false,
    node_namespace: "",
    node_name: "",
  })
}

///|
/// Record the identity of the node that adopted this server, so executor
/// handler errors can name it. Servers created without a node keep empty
/// strings.
fn RosServiceServer::attach_node_identity(
  self : RosServiceServer,
  node_namespace : String,
  node_name : String,
) -> Unit {
  self.node_namespace = node_namespace
  self.node_name = node_name
}

///|
fn RosServiceServer::node_namespace(self : RosServiceServer) -> String {
  self.node_namespace
}

///|
fn RosServiceServer::node_name(self : RosServiceServer) -> String {
  self.node_name
}

///|
fn RosServiceClient::ensure_open(
  self : RosServiceClient,
) -> Result[Unit, @errors.RosError] {
  if self.closed || !self.handle.is_active() {
    Err(@errors.RosError::invalid_state("the ROS service client is closed"))
  } else {
    Ok(())
  }
}

///|
fn RosServiceServer::ensure_open(
  self : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  if self.closed || !self.handle.is_active() {
    Err(@errors.RosError::invalid_state("the ROS service server is closed"))
  } else {
    Ok(())
  }
}

///|
pub fn RosServiceClient::service(
  self : RosServiceClient,
) -> @ros_endpoints.RosService {
  self.service
}

///|
pub fn RosServiceClient::service_name(self : RosServiceClient) -> String {
  self.service.ros_name()
}

///|
pub fn RosServiceClient::type_name(self : RosServiceClient) -> String {
  self.service.service_identity().to_type_path()
}

///|
pub fn RosServiceClient::is_open(self : RosServiceClient) -> Bool {
  !self.closed && self.handle.is_active()
}

///|
pub fn RosServiceClient::matched_server_count(self : RosServiceClient) -> Int32 {
  match self.handle.matched_server_count() {
    Ok(count) => count
    Err(_) => 0
  }
}

///|
/// Close the client and unregister its runtime endpoints. Idempotent.
pub fn RosServiceClient::close(
  self : RosServiceClient,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  self.handle.close()
}

///|
fn RosServiceClient::shutdown_with_node(self : RosServiceClient) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  ignore(self.handle.close())
}

///|
/// The service type must describe the same service as this client.
pub async fn[Req, Res] RosServiceClient::call(
  self : RosServiceClient,
  service_type : @ros_endpoints.RosServiceType[Req, Res],
  request : Req,
) -> Result[Res, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.service != service_type.service() {
    return Err(
      @errors.RosError::invalid_argument(
        "the service type does not match the service client",
      ),
    )
  }
  let payload = match service_type.encode_request(request) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let deadline = @async.now() + self.timeout_ms.to_int64()
  match
    ros_wait_for_client_ready_until(
      self.participant,
      self.handle,
      deadline,
      self.timeout_ms,
      "the ROS service call",
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let token = match self.handle.request_until(payload, deadline) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response = match
    ros_receive_response_until(
      self.handle,
      token,
      deadline,
      self.timeout_ms,
      "the ROS service call",
    ) {
    Ok(value) => value
    Err(message) => {
      ignore(self.handle.cancel_request(token))
      return Err(message)
    }
  }
  service_type.decode_response(response)
}

///|
/// The client must already have a bidirectionally matched server; otherwise
/// `InvalidState` is returned. The returned token never expires and stays valid
/// until its response is consumed, `cancel_request` is called, or the client
/// closes.
pub fn RosServiceClient::request(
  self : RosServiceClient,
  serialized_request : Bytes,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if !ros_client_has_bidirectional_match(self.handle) {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS service client has no matched server",
      ),
    )
  }
  self.handle.request(serialized_request)
}

///|
/// Cancel an outstanding raw request and discard any buffered response for it.
/// Cancelling is idempotent.
pub fn RosServiceClient::cancel_request(
  self : RosServiceClient,
  request_token : @rmw.RequestToken,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  self.handle.cancel_request(request_token)
}

///|
/// `timeout_ms` optionally bounds the wait; when omitted, the wait ends only
/// when a response arrives or the client/participant closes. A wait timeout
/// does not cancel the request; call `cancel_request` explicitly to release a
/// token that will no longer be waited on.
pub async fn RosServiceClient::receive_response(
  self : RosServiceClient,
  request_token : @rmw.RequestToken,
  timeout_ms? : Int32,
) -> Result[Bytes, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  self.handle.receive_response(request_token, timeout_ms?)
}

///|
pub fn RosServiceServer::service(
  self : RosServiceServer,
) -> @ros_endpoints.RosService {
  self.service
}

///|
pub fn RosServiceServer::service_name(self : RosServiceServer) -> String {
  self.service.ros_name()
}

///|
pub fn RosServiceServer::type_name(self : RosServiceServer) -> String {
  self.service.service_identity().to_type_path()
}

///|
pub fn RosServiceServer::is_open(self : RosServiceServer) -> Bool {
  !self.closed && self.handle.is_active()
}

///|
pub fn RosServiceServer::matched_client_count(self : RosServiceServer) -> Int32 {
  match self.handle.matched_client_count() {
    Ok(count) => count
    Err(_) => 0
  }
}

///|
/// Close the server and unregister its runtime endpoints. Idempotent.
pub fn RosServiceServer::close(
  self : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  self.pending.clear()
  self.handle.close()
}

///|
fn RosServiceServer::shutdown_with_node(self : RosServiceServer) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.pending.clear()
  ignore(self.handle.close())
}

///|
/// Reject a take while the pending request queue is full, so a request is never
/// consumed from the runtime request table and then dropped for lack of pending
/// capacity.
fn RosServiceServer::ensure_pending_capacity(
  self : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  if self.pending.is_full() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS service server pending request queue is full",
      ),
    )
  }
  Ok(())
}

///|
/// Commit a request taken from the runtime request table: decode it, then record
/// it as pending.
///
/// `decode` runs first, and a request that fails to decode is discarded from the
/// runtime table so an undecodable request neither leaks its issued token nor
/// occupies the pending queue. A request that cannot be recorded is discarded
/// the same way. On success the request is recorded before its value is
/// returned, so the returned token is always resolvable by `respond` and
/// `discard_request`.
fn[T] RosServiceServer::commit_taken_request(
  self : RosServiceServer,
  request : @rmw.ServiceRequest,
  decode : (Bytes) -> Result[T, @errors.RosError],
) -> Result[(T, @rmw.RequestToken), @errors.RosError] {
  let value = match decode(request.payload()) {
    Ok(value) => value
    Err(message) => {
      ignore(self.handle.discard_request(request))
      return Err(message)
    }
  }
  match self.pending.record(request) {
    Ok(_) => ()
    Err(message) => {
      ignore(self.handle.discard_request(request))
      return Err(message)
    }
  }
  Ok((value, request.token()))
}

///|
/// Shared body of the synchronous server take paths: check the pending capacity,
/// take at most one request with `take`, then commit it.
fn[T] RosServiceServer::accept_taken_request(
  self : RosServiceServer,
  take : () -> Result[@rmw.ServiceRequest?, @errors.RosError],
  decode : (Bytes) -> Result[T, @errors.RosError],
) -> Result[(T, @rmw.RequestToken)?, @errors.RosError] {
  if self.ensure_pending_capacity() is Err(message) {
    return Err(message)
  }
  match take() {
    Ok(Some(request)) =>
      match self.commit_taken_request(request, decode) {
        Ok(value) => Ok(Some(value))
        Err(message) => Err(message)
      }
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Shared body of the asynchronous server receive paths: wait until a request
/// may be available, re-check that the server is still open and that the
/// pending queue has room, then take and commit one request.
///
/// A runtime take that stops without a request is an `InvalidState` error rather
/// than an empty result, because the wait only ends early when the server or the
/// participant closes.
async fn[T] RosServiceServer::receive_taken_request(
  self : RosServiceServer,
  wait : async () -> Result[Unit, @errors.RosError],
  decode : (Bytes) -> Result[T, @errors.RosError],
) -> Result[(T, @rmw.RequestToken), @errors.RosError] {
  if wait() is Err(message) {
    return Err(message)
  }
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.ensure_pending_capacity() is Err(message) {
    return Err(message)
  }
  match self.handle.take_request() {
    Ok(Some(request)) => self.commit_taken_request(request, decode)
    Ok(None) =>
      Err(
        @errors.RosError::invalid_state(
          "the ROS service server request wait stopped",
        ),
      )
    Err(message) => Err(message)
  }
}

///|
/// Take the next request without waiting, as raw payload bytes.
///
/// Returns `Ok(None)` when no request is available or no client is
/// bidirectionally matched. The returned token is recorded as pending and stays
/// valid until it is answered by `respond` or released by `discard_request`.
pub fn RosServiceServer::take_request(
  self : RosServiceServer,
) -> Result[(Bytes, @rmw.RequestToken)?, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if !ros_service_server_has_bidirectional_match(self.handle) {
    return Ok(None)
  }
  self.accept_taken_request(fn() { self.handle.try_take_request() }, fn(
    payload,
  ) {
    Ok(payload)
  })
}

///|
/// Take the next request without waiting and decode it with `service_type`.
///
/// A request that fails to decode is discarded from the runtime table and the
/// decode error is returned. The returned token is recorded as pending and stays
/// valid until it is answered by `respond_for` or released by `discard_request`.
pub fn[Req, Res] RosServiceServer::take_request_for(
  self : RosServiceServer,
  service_type : @ros_endpoints.RosServiceType[Req, Res],
) -> Result[(Req, @rmw.RequestToken)?, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.service != service_type.service() {
    return Err(
      @errors.RosError::invalid_argument(
        "the service type does not match the service server",
      ),
    )
  }
  if !ros_service_server_has_bidirectional_match(self.handle) {
    return Ok(None)
  }
  self.accept_taken_request(fn() { self.handle.try_take_request() }, fn(
    payload,
  ) {
    service_type.decode_request(payload)
  })
}

///|
/// Wait for the next request and return it as raw payload bytes.
///
/// The wait ends when a request arrives, the server closes, or the participant
/// closes. The returned token is recorded as pending and stays valid until it is
/// answered by `respond` or released by `discard_request`.
pub async fn RosServiceServer::receive_request(
  self : RosServiceServer,
) -> Result[(Bytes, @rmw.RequestToken), @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  self.receive_taken_request(
    async fn() {
      ros_wait_for_service_server_ready(self.participant, self.handle)
    },
    fn(payload) { Ok(payload) },
  )
}

///|
/// Wait for the next request and decode it with `service_type`.
///
/// A request that fails to decode is discarded from the runtime table and the
/// decode error is returned. The returned token is recorded as pending and stays
/// valid until it is answered by `respond_for` or released by `discard_request`.
pub async fn[Req, Res] RosServiceServer::receive_request_for(
  self : RosServiceServer,
  service_type : @ros_endpoints.RosServiceType[Req, Res],
) -> Result[(Req, @rmw.RequestToken), @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.service != service_type.service() {
    return Err(
      @errors.RosError::invalid_argument(
        "the service type does not match the service server",
      ),
    )
  }
  self.receive_taken_request(
    async fn() {
      ros_wait_for_service_server_ready(self.participant, self.handle)
    },
    fn(payload) { service_type.decode_request(payload) },
  )
}

///|
/// Send the response for a token taken by `take_request` or `receive_request`.
///
/// The pending entry is released only when the response is sent. A failed send
/// keeps the request pending, so the caller can retry `respond` or release the
/// token with `discard_request`; an unknown or already answered token fails with
/// `InvalidArgument`.
pub fn RosServiceServer::respond(
  self : RosServiceServer,
  request_token : @rmw.RequestToken,
  serialized_response : Bytes,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  ros_respond_pending_service_request(
    self.handle,
    self.pending,
    request_token,
    serialized_response,
  )
}

///|
/// Release a taken request that will not be answered, without sending a
/// response. The issued token is released so it no longer occupies the
/// server's bounded request table. Discarding is idempotent: an unknown or
/// already discarded token succeeds without changing state.
pub fn RosServiceServer::discard_request(
  self : RosServiceServer,
  request_token : @rmw.RequestToken,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  match self.pending.find(request_token) {
    Some(request) =>
      match self.handle.discard_request(request) {
        Ok(_) => {
          self.pending.remove(request_token)
          Ok(())
        }
        Err(message) => Err(message)
      }
    None => Ok(())
  }
}

///|
/// Send the typed response for a token taken by `take_request_for` or
/// `receive_request_for`.
///
/// The pending entry is released only when the response is sent. A failed send
/// keeps the request pending, so the caller can retry `respond_for` or release
/// the token with `discard_request`; an unknown or already answered token fails
/// with `InvalidArgument`.
pub fn[Req, Res] RosServiceServer::respond_for(
  self : RosServiceServer,
  service_type : @ros_endpoints.RosServiceType[Req, Res],
  request_token : @rmw.RequestToken,
  response : Res,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.service != service_type.service() {
    return Err(
      @errors.RosError::invalid_argument(
        "the service type does not match the service server",
      ),
    )
  }
  let payload = match service_type.encode_response(response) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ros_respond_pending_service_request(
    self.handle,
    self.pending,
    request_token,
    payload,
  )
}

///|
/// Build the poll function of an executor service handler: take at most one
/// decoded request, call `handler`, and answer it with `respond_for`.
///
/// A handler error discards the taken request and is returned so the executor
/// records it; the pending entry is released either way.
fn[Req, Res] ros_service_handler_poll(
  server : RosServiceServer,
  service_type : @ros_endpoints.RosServiceType[Req, Res],
  handler : async (Req) -> Result[Res, @errors.RosError],
) -> async () -> Result[Bool, @errors.RosError] {
  async fn() {
    if !server.is_open() {
      return Ok(false)
    }
    let taken = match server.take_request_for(service_type) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match taken {
      Some((request, token)) => {
        let response = match handler(request) {
          Ok(value) => value
          Err(message) => {
            ignore(server.discard_request(token))
            return Err(message)
          }
        }
        match server.respond_for(service_type, token, response) {
          Ok(_) => Ok(true)
          Err(message) => Err(message)
        }
      }
      None => Ok(false)
    }
  }
}
