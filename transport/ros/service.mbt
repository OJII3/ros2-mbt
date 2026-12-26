///|
/// A ROS service client backed by a runtime `ClientHandle`.
///
/// `call` encodes a typed request, waits for a matched server, sends the
/// request, and waits for the matching response. The raw payload methods
/// expose the runtime's synchronous `request` and asynchronous
/// `receive_response` operations. `timeout_ms` bounds the whole `call`
/// operation, including both the discovery match wait and the response wait;
/// on failure or timeout `call` cancels the issued request token. A request
/// requires a bidirectionally matched server, and waiting for that match is
/// the caller's responsibility for the raw `request` API.
///
/// A raw `receive_response` timeout only bounds waiting and does not cancel
/// the request; use `cancel_request` when a token will no longer be waited on.
pub struct RosServiceClient {
  priv participant : @runtime.DdsParticipant
  priv service : @ros_endpoints.RosService
  priv handle : @runtime.ClientHandle
  priv timeout_ms : Int32
  priv mut closed : Bool
}

///|
/// A ROS service server backed by a runtime `ServiceHandle`.
///
/// Requests are taken from the runtime service queue and their tokens are
/// tracked so `respond` can deliver the response for the matching request.
pub struct RosServiceServer {
  priv participant : @runtime.DdsParticipant
  priv service : @ros_endpoints.RosService
  priv handle : @runtime.ServiceHandle
  priv pending : RosPendingServiceRequests
  priv mut closed : Bool
}

///|
fn RosServiceClient::create(
  participant : @runtime.DdsParticipant,
  service : @ros_endpoints.RosService,
  request_type_hash : String?,
  response_type_hash : String?,
  timeout_ms : Int32,
) -> Result[RosServiceClient, @errors.RosError] {
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery wait timeout must be positive",
      ),
    )
  }
  let options = @rmw.ServiceOptions::new(
    service.ros_name(),
    service.service_identity().to_type_path(),
    request_type_hash.unwrap_or(""),
    response_type_hash.unwrap_or(""),
    @rmw.Qos::services_default(),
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
  participant : @runtime.DdsParticipant,
) -> Result[RosServiceServer, @errors.RosError] {
  let options = @rmw.ServiceOptions::new(
    service.ros_name(),
    service.service_identity().to_type_path(),
    request_type_hash.unwrap_or(""),
    response_type_hash.unwrap_or(""),
    @rmw.Qos::services_default(),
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
  })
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
/// Return the client service descriptor.
pub fn RosServiceClient::service(
  self : RosServiceClient,
) -> @ros_endpoints.RosService {
  self.service
}

///|
/// Return the ROS service name.
pub fn RosServiceClient::service_name(self : RosServiceClient) -> String {
  self.service.ros_name()
}

///|
/// Return the full ROS service type path.
pub fn RosServiceClient::type_name(self : RosServiceClient) -> String {
  self.service.service_identity().to_type_path()
}

///|
/// Return whether this client is still open.
pub fn RosServiceClient::is_open(self : RosServiceClient) -> Bool {
  !self.closed && self.handle.is_active()
}

///|
/// Return the number of matched remote service servers.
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
/// Send one serialized request and return its opaque correlation token.
///
/// This is the raw payload API; prefer `call` with a `RosServiceType`. The
/// client must already have a bidirectionally matched server (waiting for a
/// match belongs to the caller); otherwise `InvalidState` is returned. The
/// returned token never expires and stays valid until its response is
/// consumed, `cancel_request` is called, or the client closes.
pub fn RosServiceClient::request(
  self : RosServiceClient,
  serialized_request : Bytes,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if !ros_client_matched(self.handle) {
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
/// Wait for and return the serialized response for a request token.
///
/// This is the raw payload API; prefer `call` with a `RosServiceType`.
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
/// Return the server service descriptor.
pub fn RosServiceServer::service(
  self : RosServiceServer,
) -> @ros_endpoints.RosService {
  self.service
}

///|
/// Return the ROS service name.
pub fn RosServiceServer::service_name(self : RosServiceServer) -> String {
  self.service.ros_name()
}

///|
/// Return the full ROS service type path.
pub fn RosServiceServer::type_name(self : RosServiceServer) -> String {
  self.service.service_identity().to_type_path()
}

///|
/// Return whether this server is still open.
pub fn RosServiceServer::is_open(self : RosServiceServer) -> Bool {
  !self.closed && self.handle.is_active()
}

///|
/// Return the number of matched remote service clients.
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
/// Take one serialized request and its opaque correlation token without
/// blocking.
pub fn RosServiceServer::take_request(
  self : RosServiceServer,
) -> Result[(Bytes, @rmw.RequestToken)?, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if !ros_service_server_matched(self.handle) {
    return Ok(None)
  }
  if self.pending.is_full() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS service server pending request queue is full",
      ),
    )
  }
  match self.handle.try_take_request() {
    Ok(Some(request)) => {
      let payload = request.payload()
      let token = request.token()
      match self.pending.record(request) {
        Ok(_) => ()
        Err(message) => {
          ignore(self.handle.discard_request(request))
          return Err(message)
        }
      }
      Ok(Some((payload, token)))
    }
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Take and decode one request without blocking.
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
  if !ros_service_server_matched(self.handle) {
    return Ok(None)
  }
  if self.pending.is_full() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS service server pending request queue is full",
      ),
    )
  }
  match self.handle.try_take_request() {
    Ok(Some(request)) => {
      let decoded = match service_type.decode_request(request.payload()) {
        Ok(value) => value
        Err(message) => {
          ignore(self.handle.discard_request(request))
          return Err(message)
        }
      }
      let token = request.token()
      match self.pending.record(request) {
        Ok(_) => ()
        Err(message) => {
          ignore(self.handle.discard_request(request))
          return Err(message)
        }
      }
      Ok(Some((decoded, token)))
    }
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Wait for a serialized request and its opaque correlation token.
pub async fn RosServiceServer::receive_request(
  self : RosServiceServer,
) -> Result[(Bytes, @rmw.RequestToken), @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  match ros_wait_for_service_server_ready(self.participant, self.handle) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.pending.is_full() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS service server pending request queue is full",
      ),
    )
  }
  match self.handle.take_request() {
    Ok(Some(request)) => {
      let payload = request.payload()
      let token = request.token()
      match self.pending.record(request) {
        Ok(_) => ()
        Err(message) => {
          ignore(self.handle.discard_request(request))
          return Err(message)
        }
      }
      Ok((payload, token))
    }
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
/// Wait for and decode one typed request.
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
  match ros_wait_for_service_server_ready(self.participant, self.handle) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.pending.is_full() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS service server pending request queue is full",
      ),
    )
  }
  match self.handle.take_request() {
    Ok(Some(request)) => {
      let decoded = match service_type.decode_request(request.payload()) {
        Ok(value) => value
        Err(message) => {
          ignore(self.handle.discard_request(request))
          return Err(message)
        }
      }
      let token = request.token()
      match self.pending.record(request) {
        Ok(_) => ()
        Err(message) => {
          ignore(self.handle.discard_request(request))
          return Err(message)
        }
      }
      Ok((decoded, token))
    }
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
/// Send a serialized response correlated with the received request token.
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
/// Encode and send a typed response correlated with the received request
/// token.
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
