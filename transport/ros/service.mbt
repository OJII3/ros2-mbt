///|
/// A ROS service client using reliable request/reply DATA endpoints.
///
/// Create clients with `RosNode::create_service_client` or
/// `RosNode::create_service_client_for`; call `close` to unregister the
/// endpoints they own. Node-created clients are attached to executor dispatch,
/// so `receive_response` waits on queued datagrams instead of reading the
/// socket. The payload methods `request`, `receive_response`, and
/// `receive_request_control` are low-level escape hatches for callers that
/// already hold serialized CDR; prefer `call` with a `RosServiceType`.
pub struct RosServiceClient {
  priv inner : @rmw_dds.DdsServiceClient
}

///|
/// A ROS service server using reliable request/reply DATA endpoints.
///
/// Create servers with `RosNode::create_service_server` or
/// `RosNode::create_service_server_for`; call `close` to unregister the
/// endpoints they own. Node-created servers receive requests through executor
/// dispatch and can wait in `receive_request` or consume retained requests
/// with `take_request`. The payload methods `receive_request`, `take_request`,
/// and `respond` are low-level escape hatches for callers that already hold
/// serialized CDR; prefer `receive_request_for`, `take_request_for`, and
/// `respond_for` with a `RosServiceType`.
pub struct RosServiceServer {
  priv inner : @rmw_dds.DdsServiceServer
}

///|
/// Wrap an internal service client handle.
fn RosServiceClient::from_inner(
  inner : @rmw_dds.DdsServiceClient,
) -> RosServiceClient {
  { inner, }
}

///|
/// Wrap an internal service server handle.
fn RosServiceServer::from_inner(
  inner : @rmw_dds.DdsServiceServer,
) -> RosServiceServer {
  { inner, }
}

///|
/// Reject use of a closed client with the inner handle's error.
fn RosServiceClient::ensure_open(
  self : RosServiceClient,
) -> Result[Unit, @errors.RosError] {
  if self.inner.is_open() {
    Ok(())
  } else {
    Err(@errors.RosError::invalid_state("the ROS service client is closed"))
  }
}

///|
/// Reject use of a closed server with the inner handle's error.
fn RosServiceServer::ensure_open(
  self : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  if self.inner.is_open() {
    Ok(())
  } else {
    Err(@errors.RosError::invalid_state("the ROS service server is closed"))
  }
}

///|
/// Convert an internal request sample identity to an opaque request token.
fn request_token_from_sample_identity(
  identity : @rmw_dds.SampleIdentity,
) -> @rmw.RequestToken {
  @rmw.RequestToken::new(identity.to_bytes())
}

///|
/// Convert an opaque request token back to an internal sample identity.
fn sample_identity_from_request_token(
  token : @rmw.RequestToken,
) -> Result[@rmw_dds.SampleIdentity, @errors.RosError] {
  match @rmw_dds.SampleIdentity::from_bytes(token.to_bytes()) {
    Ok(identity) => Ok(identity)
    Err(_) =>
      Err(@errors.RosError::invalid_argument("the request token is invalid"))
  }
}

///|
/// Return the client service descriptor.
pub fn RosServiceClient::service(
  self : RosServiceClient,
) -> @ros_types.RosService {
  self.inner.service()
}

///|
/// Return the ROS service name.
pub fn RosServiceClient::service_name(self : RosServiceClient) -> String {
  self.service().ros_name()
}

///|
/// Return the full ROS service type path.
pub fn RosServiceClient::type_name(self : RosServiceClient) -> String {
  self.service().service_identity().to_type_path()
}

///|
/// Return whether this client is still open.
pub fn RosServiceClient::is_open(self : RosServiceClient) -> Bool {
  self.inner.is_open()
}

///|
/// Return whether this client is owned by an executor dispatcher.
pub fn RosServiceClient::is_dispatched(self : RosServiceClient) -> Bool {
  self.inner.is_dispatched()
}

///|
/// Unregister endpoints owned by the client and stop further use.
pub async fn RosServiceClient::close(
  self : RosServiceClient,
) -> Result[Unit, @errors.RosError] {
  self.inner.close()
}

///|
/// The service type must describe the same service as this client.
pub async fn[Req, Res] RosServiceClient::call(
  self : RosServiceClient,
  service_type : @ros_types.RosServiceType[Req, Res],
  request : Req,
) -> Result[Res, @errors.RosError] {
  self.inner.call(service_type, request)
}

///|
/// Send one serialized request and return its opaque correlation token.
///
/// This is the low-level raw payload API; prefer `call` with a
/// `RosServiceType` when a typed service descriptor is available.
pub async fn RosServiceClient::request(
  self : RosServiceClient,
  serialized_request : Bytes,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  match self.inner.request(serialized_request) {
    Ok(identity) => Ok(request_token_from_sample_identity(identity))
    Err(message) => Err(message)
  }
}

///|
/// Wait for and return the serialized response for a request token.
///
/// This is the low-level raw payload API; prefer `call` with a
/// `RosServiceType` when a typed service descriptor is available.
pub async fn RosServiceClient::receive_response(
  self : RosServiceClient,
  request_token : @rmw.RequestToken,
) -> Result[Bytes, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let identity = match sample_identity_from_request_token(request_token) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match self.inner.receive_response(identity) {
    Ok((response, _source)) => Ok(response)
    Err(message) => Err(message)
  }
}

///|
/// Call this when request and response processing are intentionally sequenced.
/// With shared sockets, do not run it concurrently with `receive_response`.
pub async fn RosServiceClient::receive_request_control(
  self : RosServiceClient,
) -> Result[Unit, @errors.RosError] {
  self.inner.receive_request_control()
}

///|
/// RMW client contract implemented for the high-level service client wrapper.
pub impl @rmw.Client for RosServiceClient with fn call(self, payload) {
  let token = match RosServiceClient::request(self, payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  RosServiceClient::receive_response(self, token)
}

///|
pub impl @rmw.Client for RosServiceClient with fn request(self, payload) {
  RosServiceClient::request(self, payload)
}

///|
pub impl @rmw.Client for RosServiceClient with fn receive_response(self, token) {
  RosServiceClient::receive_response(self, token)
}

///|
pub impl @rmw.Client for RosServiceClient with fn service_name(self) {
  RosServiceClient::service_name(self)
}

///|
pub impl @rmw.Client for RosServiceClient with fn type_name(self) {
  RosServiceClient::type_name(self)
}

///|
pub impl @rmw.Client for RosServiceClient with fn qos(self) {
  self.inner.qos()
}

///|
pub impl @rmw.Client for RosServiceClient with fn close(self) {
  RosServiceClient::close(self)
}

///|
/// Return the server service descriptor.
pub fn RosServiceServer::service(
  self : RosServiceServer,
) -> @ros_types.RosService {
  self.inner.service()
}

///|
/// Return the ROS service name.
pub fn RosServiceServer::service_name(self : RosServiceServer) -> String {
  self.service().ros_name()
}

///|
/// Return the full ROS service type path.
pub fn RosServiceServer::type_name(self : RosServiceServer) -> String {
  self.service().service_identity().to_type_path()
}

///|
/// Return whether this server is still open.
pub fn RosServiceServer::is_open(self : RosServiceServer) -> Bool {
  self.inner.is_open()
}

///|
/// Return whether this server is owned by an executor dispatcher.
pub fn RosServiceServer::is_dispatched(self : RosServiceServer) -> Bool {
  self.inner.is_dispatched()
}

///|
/// Unregister endpoints owned by the server and stop further use.
pub async fn RosServiceServer::close(
  self : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  self.inner.close()
}

///|
/// Consume one request retained by the shared-socket dispatcher, if available.
///
/// This is the low-level raw payload API; prefer `take_request_for`.
pub fn RosServiceServer::take_request(
  self : RosServiceServer,
) -> Result[(Bytes, @rmw.RequestToken)?, @errors.RosError] {
  match self.inner.take_request() {
    Ok(Some((payload, identity, _source))) =>
      Ok(Some((payload, request_token_from_sample_identity(identity))))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// The service type must describe the same service as this server.
pub fn[Req, Res] RosServiceServer::take_request_for(
  self : RosServiceServer,
  service_type : @ros_types.RosServiceType[Req, Res],
) -> Result[(Req, @rmw.RequestToken)?, @errors.RosError] {
  match self.inner.take_request_for(service_type) {
    Ok(Some((request, identity, _source))) =>
      Ok(Some((request, request_token_from_sample_identity(identity))))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Receive a serialized request and its opaque correlation token.
///
/// This is the low-level raw payload API; prefer `receive_request_for` or
/// `take_request_for` with a `RosServiceType`.
pub async fn RosServiceServer::receive_request(
  self : RosServiceServer,
) -> Result[(Bytes, @rmw.RequestToken), @errors.RosError] {
  match self.inner.receive_request() {
    Ok((payload, identity, _source)) =>
      Ok((payload, request_token_from_sample_identity(identity)))
    Err(message) => Err(message)
  }
}

///|
/// The service type must describe the same service as this server.
pub async fn[Req, Res] RosServiceServer::receive_request_for(
  self : RosServiceServer,
  service_type : @ros_types.RosServiceType[Req, Res],
) -> Result[(Req, @rmw.RequestToken), @errors.RosError] {
  match self.inner.receive_request_for(service_type) {
    Ok((request, identity, _source)) =>
      Ok((request, request_token_from_sample_identity(identity)))
    Err(message) => Err(message)
  }
}

///|
/// Send a serialized response correlated with the received request token.
///
/// This is the low-level raw payload API; prefer `respond_for` with a
/// `RosServiceType`.
pub async fn RosServiceServer::respond(
  self : RosServiceServer,
  request_token : @rmw.RequestToken,
  serialized_response : Bytes,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let identity = match sample_identity_from_request_token(request_token) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.inner.respond(identity, serialized_response)
}

///|
/// The service type must describe the same service as this server.
pub async fn[Req, Res] RosServiceServer::respond_for(
  self : RosServiceServer,
  service_type : @ros_types.RosServiceType[Req, Res],
  request_token : @rmw.RequestToken,
  response : Res,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let identity = match sample_identity_from_request_token(request_token) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.inner.respond_for(service_type, identity, response)
}

///|
/// Send periodic HEARTBEATs for retained service responses.
pub async fn RosServiceServer::send_heartbeats(
  self : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  self.inner.send_heartbeats()
}

///|
/// Receive response-writer control traffic when request and response use
/// separate sockets.
pub async fn RosServiceServer::receive_response_control(
  self : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  self.inner.receive_response_control()
}

///|
/// RMW service contract implemented for the high-level service server wrapper.
pub impl @rmw.Service for RosServiceServer with fn take_request(self) {
  match RosServiceServer::take_request(self) {
    Ok(Some((payload, token))) =>
      Ok(Some(@rmw.ServiceRequest::new(payload, token)))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Service for RosServiceServer with fn respond(
  self,
  request,
  payload,
) {
  RosServiceServer::respond(self, request.token(), payload)
}

///|
pub impl @rmw.Service for RosServiceServer with fn service_name(self) {
  RosServiceServer::service_name(self)
}

///|
pub impl @rmw.Service for RosServiceServer with fn type_name(self) {
  RosServiceServer::type_name(self)
}

///|
pub impl @rmw.Service for RosServiceServer with fn qos(self) {
  self.inner.qos()
}

///|
pub impl @rmw.Service for RosServiceServer with fn close(self) {
  RosServiceServer::close(self)
}
