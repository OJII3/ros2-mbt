///|
/// Request heartbeat interval used while a service response is outstanding.
const SERVICE_REQUEST_HEARTBEAT_MS : Int32 = 200

///|
/// Validate one discovered endpoint against a ROS service role.
fn validate_service_endpoint(
  endpoint : @rtps.SedpEndpointData,
  kind : @rtps.SedpEndpointKind,
  topic_name : String,
  type_name : String,
) -> Result[Unit, @errors.RosError] {
  if endpoint.kind() != kind {
    return Err(
      @errors.RosError::protocol(
        "the discovered endpoint has the wrong service role",
      ),
    )
  }
  if endpoint.topic_name() != topic_name || endpoint.type_name() != type_name {
    return Err(
      @errors.RosError::protocol(
        "the discovered endpoint does not match the ROS service",
      ),
    )
  }
  let qos = match endpoint.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if qos.reliability() != @rtps.RELIABILITY_RELIABLE ||
    qos.durability() != @rtps.DURABILITY_VOLATILE {
    return Err(
      @errors.RosError::protocol(
        "the discovered service endpoint has incompatible QoS",
      ),
    )
  }
  Ok(())
}

///|
/// Read the optional DDS-RPC related endpoint GUID from SEDP metadata.
fn related_endpoint_guid(
  endpoint : @rtps.SedpEndpointData,
) -> Result[@rtps.Guid?, @errors.RosError] {
  let parameters = match endpoint.to_parameter_list() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for parameter in parameters.values() {
    if parameter.id() != @rtps.PID_RELATED_ENTITY_GUID {
      continue
    }
    let guid = match @rtps.Guid::from_bytes(parameter.value()) {
      Ok(value) => value
      Err(message) =>
        return Err(
          @errors.RosError::new(
            message.kind(),
            "invalid related service endpoint GUID: " + message.message(),
          ),
        )
    }
    return Ok(Some(guid))
  }
  Ok(None)
}

///|
/// Validate the optional cross-links in a service request/reply endpoint pair.
fn validate_service_endpoint_pair(
  request_endpoint : @rtps.SedpEndpointData,
  response_endpoint : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  let request_related = match related_endpoint_guid(request_endpoint) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match request_related {
    Some(guid) if guid != response_endpoint.endpoint_guid() =>
      return Err(
        @errors.RosError::invalid_argument(
          "the service request endpoint links to a different response endpoint",
        ),
      )
    _ => ()
  }
  let response_related = match related_endpoint_guid(response_endpoint) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match response_related {
    Some(guid) if guid != request_endpoint.endpoint_guid() =>
      return Err(
        @errors.RosError::invalid_argument(
          "the service response endpoint links to a different request endpoint",
        ),
      )
    _ => ()
  }
  Ok(())
}

///|
/// Service payload wire format used by the remote ROS 2 implementation.
#derive(Eq, Debug)
pub(all) enum RosServiceWireFormat {
  DdsRpcInline
  CycloneDdsPayload
}

///|
pub extend RosServiceWireFormat with Eq::{not_equal, equal}

///|
pub extend RosServiceWireFormat with @moonbitlang/core/debug.Debug::{to_repr}

///|
fn service_payload_client_id(guid : @rtps.Guid) -> UInt64 {
  let bytes = guid.to_bytes()
  let mut value = 0L.reinterpret_as_uint64()
  for index in 0..<8 {
    value = value | (bytes[index].to_int().to_uint64() << (index * 8))
  }
  value
}

///|
/// Endpoint and socket settings for a `RosServiceClient`.
///
/// The request socket sends requests and the response socket receives replies.
/// Both sockets are borrowed; the caller retains ownership and must close them.
/// Pass the same socket as `request_socket` and `response_socket` when requests
/// and responses share one user socket.
pub(all) struct RosServiceClientConfig {
  service : @ros_types.RosService
  request_socket : @wire.Udp
  response_socket : @wire.Udp
  guid_prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  request_writer_id : @rtps.EntityId
  request_subscription : @rtps.SedpEndpointData
  response_reader_id : @rtps.EntityId
  response_publication : @rtps.SedpEndpointData
  first_request_sequence_number : Int64
}

///|
/// A ROS service client using reliable request/reply DATA endpoints.
pub struct RosServiceClient {
  priv middleware : MiddlewareServiceClient
}

///|
/// Create a client from its discovered service endpoints and borrowed sockets.
///
/// `wire_format` defaults to `DdsRpcInline`; use `CycloneDdsPayload` when the
/// remote service implementation uses Cyclone DDS payload headers.
pub fn RosServiceClient::new(
  config : RosServiceClientConfig,
  wire_format~ : RosServiceWireFormat = DdsRpcInline,
) -> Result[RosServiceClient, @errors.RosError] {
  let middleware = match MiddlewareServiceClient::new(config, wire_format) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ middleware, })
}

///|
/// Return the client service descriptor.
pub fn RosServiceClient::service(
  self : RosServiceClient,
) -> @ros_types.RosService {
  self.middleware.service()
}

///|
/// Encode and call a typed ROS 2 service, returning the decoded response.
///
/// The service type must describe the same service as this client.
pub async fn[Req, Res] RosServiceClient::call(
  self : RosServiceClient,
  service_type : @ros_types.RosServiceType[Req, Res],
  request : Req,
) -> Result[Res, @errors.RosError] {
  if self.service() != service_type.service() {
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
  let identity = match self.request(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (response_payload, _) = match self.receive_response(identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  service_type.decode_response(response_payload)
}

///|
/// Send one serialized request and announce it to the reliable service reader.
///
/// This is the low-level raw payload API; prefer `call` with a
/// `RosServiceType` when a typed service descriptor is available.
pub async fn RosServiceClient::request(
  self : RosServiceClient,
  serialized_request : Bytes,
) -> Result[@rtps.SampleIdentity, @errors.RosError] {
  self.middleware.request(serialized_request)
}

///|
/// Receive the response associated with a previously sent request.
///
/// Request heartbeats continue while the response is outstanding so a service
/// reader that starts after the initial request still asks for retransmission.
/// With a shared socket, do not run `receive_request_control` concurrently
/// with this method.
pub async fn RosServiceClient::receive_response(
  self : RosServiceClient,
  request_identity : @rtps.SampleIdentity,
) -> Result[(Bytes, @socket.Addr), @errors.RosError] {
  let mut result : Result[(Bytes, @socket.Addr), @errors.RosError] = Err(
    @errors.RosError::invalid_state("the service response reader stopped"),
  )
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      while true {
        if self.middleware.send_request_heartbeat() is Err(_) {
          return
        }
        @async.sleep(SERVICE_REQUEST_HEARTBEAT_MS)
      }
    }
    result = self.middleware.receive_response(request_identity)
  }
  result
}

///|
/// Receive one request-writer control message.
///
/// Call this when request and response processing are intentionally sequenced.
/// With shared sockets, do not run it concurrently with `receive_response`.
pub async fn RosServiceClient::receive_request_control(
  self : RosServiceClient,
) -> Result[Unit, @errors.RosError] {
  self.middleware.receive_request_control()
}

///|
/// Endpoint and socket settings for a `RosServiceServer`.
///
/// The request socket receives requests and the response socket sends replies.
/// Both sockets are borrowed; the caller retains ownership and must close them.
/// Pass the same socket as `request_socket` and `response_socket` when requests
/// and responses share one user socket.
pub(all) struct RosServiceServerConfig {
  service : @ros_types.RosService
  request_socket : @wire.Udp
  response_socket : @wire.Udp
  guid_prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  request_reader_id : @rtps.EntityId
  request_publication : @rtps.SedpEndpointData
  response_writer_id : @rtps.EntityId
  response_subscription : @rtps.SedpEndpointData
  first_response_sequence_number : Int64
}

///|
/// A ROS service server using reliable request/reply DATA endpoints.
pub struct RosServiceServer {
  priv middleware : MiddlewareServiceServer
}

///|
/// Create a server from its discovered service endpoints and borrowed sockets.
///
/// `wire_format` defaults to `DdsRpcInline`; use `CycloneDdsPayload` when the
/// remote service implementation uses Cyclone DDS payload headers.
pub fn RosServiceServer::new(
  config : RosServiceServerConfig,
  wire_format~ : RosServiceWireFormat = DdsRpcInline,
) -> Result[RosServiceServer, @errors.RosError] {
  let middleware = match MiddlewareServiceServer::new(config, wire_format) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ middleware, })
}

///|
/// Return the server service descriptor.
pub fn RosServiceServer::service(
  self : RosServiceServer,
) -> @ros_types.RosService {
  self.middleware.service()
}

///|
/// Receive a request and decode it with a typed service descriptor.
///
/// The service type must describe the same service as this server.
pub async fn[Req, Res] RosServiceServer::receive_request_for(
  self : RosServiceServer,
  service_type : @ros_types.RosServiceType[Req, Res],
) -> Result[(Req, @rtps.SampleIdentity, @socket.Addr), @errors.RosError] {
  if self.service() != service_type.service() {
    return Err(
      @errors.RosError::invalid_argument(
        "the service type does not match the service server",
      ),
    )
  }
  let (payload, identity, source) = match self.receive_request() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let request = match service_type.decode_request(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((request, identity, source))
}

///|
/// Receive a serialized request and its RTPS sample identity.
///
/// This is the low-level raw payload API; prefer `receive_request_for` or
/// `take_request_for` with a `RosServiceType`.
pub async fn RosServiceServer::receive_request(
  self : RosServiceServer,
) -> Result[(Bytes, @rtps.SampleIdentity, @socket.Addr), @errors.RosError] {
  self.middleware.receive_request()
}

///|
/// Send a serialized response correlated with the received request.
///
/// This is the low-level raw payload API; prefer `respond_for` with a
/// `RosServiceType`.
pub async fn RosServiceServer::respond(
  self : RosServiceServer,
  request_identity : @rtps.SampleIdentity,
  serialized_response : Bytes,
) -> Result[Unit, @errors.RosError] {
  self.middleware.respond(request_identity, serialized_response)
}

///|
/// Encode and send a typed response correlated with the received request.
///
/// The service type must describe the same service as this server.
pub async fn[Req, Res] RosServiceServer::respond_for(
  self : RosServiceServer,
  service_type : @ros_types.RosServiceType[Req, Res],
  request_identity : @rtps.SampleIdentity,
  response : Res,
) -> Result[Unit, @errors.RosError] {
  if self.service() != service_type.service() {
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
  self.respond(request_identity, payload)
}

///|
/// Receive response-writer control traffic when request and response use
/// separate sockets.
pub async fn RosServiceServer::receive_response_control(
  self : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  self.middleware.receive_response_control()
}

///|
/// Dispatch a datagram received by the owner of a shared service socket.
/// Requests are retained until take_request or receive_request consumes them.
pub async fn RosServiceServer::handle_message(
  self : RosServiceServer,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  self.middleware.handle_message(message, source)
}

///|
/// Consume one request retained by the shared-socket dispatcher, if available.
///
/// This is the low-level raw payload API; prefer `take_request_for`.
pub fn RosServiceServer::take_request(
  self : RosServiceServer,
) -> Result[(Bytes, @rtps.SampleIdentity, @socket.Addr)?, @errors.RosError] {
  self.middleware.take_request()
}

///|
/// Consume and decode one request retained by the shared-socket dispatcher.
///
/// The service type must describe the same service as this server.
pub fn[Req, Res] RosServiceServer::take_request_for(
  self : RosServiceServer,
  service_type : @ros_types.RosServiceType[Req, Res],
) -> Result[(Req, @rtps.SampleIdentity, @socket.Addr)?, @errors.RosError] {
  if self.service() != service_type.service() {
    return Err(
      @errors.RosError::invalid_argument(
        "the service type does not match the service server",
      ),
    )
  }
  let request = match self.take_request() {
    Ok(Some(value)) => value
    Ok(None) => return Ok(None)
    Err(message) => return Err(message)
  }
  let (payload, identity, source) = request
  let decoded = match service_type.decode_request(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(Some((decoded, identity, source)))
}
