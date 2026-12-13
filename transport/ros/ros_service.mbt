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
) -> Result[Unit, String] {
  if endpoint.kind() != kind {
    return Err("the discovered endpoint has the wrong service role")
  }
  if endpoint.topic_name() != topic_name || endpoint.type_name() != type_name {
    return Err("the discovered endpoint does not match the ROS service")
  }
  let qos = match endpoint.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if qos.reliability() != @rtps.RELIABILITY_RELIABLE ||
    qos.durability() != @rtps.DURABILITY_VOLATILE {
    return Err("the discovered service endpoint has incompatible QoS")
  }
  Ok(())
}

///|
/// Read the optional DDS-RPC related endpoint GUID from SEDP metadata.
fn related_endpoint_guid(
  endpoint : @rtps.SedpEndpointData,
) -> Result[@rtps.Guid?, String] {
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
        return Err("invalid related service endpoint GUID: " + message)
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
) -> Result[Unit, String] {
  let request_related = match related_endpoint_guid(request_endpoint) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match request_related {
    Some(guid) if guid != response_endpoint.endpoint_guid() =>
      return Err(
        "the service request endpoint links to a different response endpoint",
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
        "the service response endpoint links to a different request endpoint",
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
/// A ROS service client using reliable request/reply DATA endpoints.
pub struct RosServiceClient {
  service : @ros_types.RosService
  priv middleware : MiddlewareServiceClient
}

///|
/// Create a client from the discovered service request subscription and
/// response publication.
pub fn RosServiceClient::new(
  service : @ros_types.RosService,
  request_socket : @wire.Udp,
  response_socket : @wire.Udp,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  request_writer_id : @rtps.EntityId,
  request_subscription : @rtps.SedpEndpointData,
  response_reader_id : @rtps.EntityId,
  response_publication : @rtps.SedpEndpointData,
  first_request_sequence_number : Int64,
) -> Result[RosServiceClient, String] {
  RosServiceClient::new_with_wire_format(
    service,
    request_socket,
    response_socket,
    guid_prefix,
    vendor_id,
    request_writer_id,
    request_subscription,
    response_reader_id,
    response_publication,
    first_request_sequence_number,
    DdsRpcInline,
  )
}

///|
/// Create a client with an explicit service payload wire format.
pub fn RosServiceClient::new_with_wire_format(
  service : @ros_types.RosService,
  request_socket : @wire.Udp,
  response_socket : @wire.Udp,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  request_writer_id : @rtps.EntityId,
  request_subscription : @rtps.SedpEndpointData,
  response_reader_id : @rtps.EntityId,
  response_publication : @rtps.SedpEndpointData,
  first_request_sequence_number : Int64,
  wire_format : RosServiceWireFormat,
) -> Result[RosServiceClient, String] {
  let middleware = match
    MiddlewareServiceClient::new(
      service, request_socket, response_socket, guid_prefix, vendor_id, request_writer_id,
      request_subscription, response_reader_id, response_publication, first_request_sequence_number,
      wire_format,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ service, middleware, })
}

///|
/// Create a client using one shared UDP socket for requests and responses.
pub fn RosServiceClient::new_with_shared_socket(
  service : @ros_types.RosService,
  socket : @wire.Udp,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  request_writer_id : @rtps.EntityId,
  request_subscription : @rtps.SedpEndpointData,
  response_reader_id : @rtps.EntityId,
  response_publication : @rtps.SedpEndpointData,
  first_request_sequence_number : Int64,
) -> Result[RosServiceClient, String] {
  RosServiceClient::new_with_shared_socket_and_wire_format(
    service,
    socket,
    guid_prefix,
    vendor_id,
    request_writer_id,
    request_subscription,
    response_reader_id,
    response_publication,
    first_request_sequence_number,
    DdsRpcInline,
  )
}

///|
/// Create a client on one shared socket with an explicit wire format.
pub fn RosServiceClient::new_with_shared_socket_and_wire_format(
  service : @ros_types.RosService,
  socket : @wire.Udp,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  request_writer_id : @rtps.EntityId,
  request_subscription : @rtps.SedpEndpointData,
  response_reader_id : @rtps.EntityId,
  response_publication : @rtps.SedpEndpointData,
  first_request_sequence_number : Int64,
  wire_format : RosServiceWireFormat,
) -> Result[RosServiceClient, String] {
  let middleware = match
    MiddlewareServiceClient::new_with_shared_socket_and_wire_format(
      service, socket, guid_prefix, vendor_id, request_writer_id, request_subscription,
      response_reader_id, response_publication, first_request_sequence_number, wire_format,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ service, middleware, })
}

///|
/// Return the client service descriptor.
pub fn RosServiceClient::service(
  self : RosServiceClient,
) -> @ros_types.RosService {
  self.middleware.service()
}

///|
fn RosServiceClient::uses_shared_socket(self : RosServiceClient) -> Bool {
  self.middleware.uses_shared_socket()
}

///|
/// Send one request and announce it to the reliable service reader.
pub async fn RosServiceClient::request(
  self : RosServiceClient,
  serialized_request : Bytes,
) -> Result[@rtps.SampleIdentity, String] {
  self.middleware.request(serialized_request)
}

///|
/// Receive the response associated with a previously sent request.
///
/// Request heartbeats continue while the response is outstanding so a service
/// reader that starts after the initial request still asks for retransmission.
pub async fn RosServiceClient::receive_response(
  self : RosServiceClient,
  request_identity : @rtps.SampleIdentity,
) -> Result[(Bytes, @socket.Addr), String] {
  let mut result : Result[(Bytes, @socket.Addr), String] = Err(
    "the service response reader stopped",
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
) -> Result[Unit, String] {
  self.middleware.receive_request_control()
}

///|
/// Close the service client sockets.
pub fn RosServiceClient::close(self : RosServiceClient) -> Unit {
  self.middleware.close()
}

///|
/// A ROS service server using reliable request/reply DATA endpoints.
pub struct RosServiceServer {
  priv middleware : MiddlewareServiceServer
}

///|
/// Create a server from the discovered service request publication and
/// response subscription.
pub fn RosServiceServer::new(
  service : @ros_types.RosService,
  request_socket : @wire.Udp,
  response_socket : @wire.Udp,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  request_reader_id : @rtps.EntityId,
  request_publication : @rtps.SedpEndpointData,
  response_writer_id : @rtps.EntityId,
  response_subscription : @rtps.SedpEndpointData,
  first_response_sequence_number : Int64,
) -> Result[RosServiceServer, String] {
  RosServiceServer::new_with_wire_format(
    service,
    request_socket,
    response_socket,
    guid_prefix,
    vendor_id,
    request_reader_id,
    request_publication,
    response_writer_id,
    response_subscription,
    first_response_sequence_number,
    DdsRpcInline,
  )
}

///|
/// Create a server with an explicit service payload wire format.
pub fn RosServiceServer::new_with_wire_format(
  service : @ros_types.RosService,
  request_socket : @wire.Udp,
  response_socket : @wire.Udp,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  request_reader_id : @rtps.EntityId,
  request_publication : @rtps.SedpEndpointData,
  response_writer_id : @rtps.EntityId,
  response_subscription : @rtps.SedpEndpointData,
  first_response_sequence_number : Int64,
  wire_format : RosServiceWireFormat,
) -> Result[RosServiceServer, String] {
  let middleware = match
    MiddlewareServiceServer::new_with_wire_format(
      service, request_socket, response_socket, guid_prefix, vendor_id, request_reader_id,
      request_publication, response_writer_id, response_subscription, first_response_sequence_number,
      wire_format,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ middleware, })
}

///|
/// Create a server using one shared UDP socket for requests and responses.
pub fn RosServiceServer::new_with_shared_socket(
  service : @ros_types.RosService,
  socket : @wire.Udp,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  request_reader_id : @rtps.EntityId,
  request_publication : @rtps.SedpEndpointData,
  response_writer_id : @rtps.EntityId,
  response_subscription : @rtps.SedpEndpointData,
  first_response_sequence_number : Int64,
) -> Result[RosServiceServer, String] {
  RosServiceServer::new_with_shared_socket_and_wire_format(
    service,
    socket,
    guid_prefix,
    vendor_id,
    request_reader_id,
    request_publication,
    response_writer_id,
    response_subscription,
    first_response_sequence_number,
    DdsRpcInline,
  )
}

///|
/// Create a server on one shared socket with an explicit wire format.
pub fn RosServiceServer::new_with_shared_socket_and_wire_format(
  service : @ros_types.RosService,
  socket : @wire.Udp,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  request_reader_id : @rtps.EntityId,
  request_publication : @rtps.SedpEndpointData,
  response_writer_id : @rtps.EntityId,
  response_subscription : @rtps.SedpEndpointData,
  first_response_sequence_number : Int64,
  wire_format : RosServiceWireFormat,
) -> Result[RosServiceServer, String] {
  let middleware = match
    MiddlewareServiceServer::new_with_shared_socket_and_wire_format(
      service, socket, guid_prefix, vendor_id, request_reader_id, request_publication,
      response_writer_id, response_subscription, first_response_sequence_number,
      wire_format,
    ) {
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
fn RosServiceServer::uses_shared_socket(self : RosServiceServer) -> Bool {
  self.middleware.uses_shared_socket()
}

///|
/// Receive a request and its RTPS sample identity.
pub async fn RosServiceServer::receive_request(
  self : RosServiceServer,
) -> Result[(Bytes, @rtps.SampleIdentity, @socket.Addr), String] {
  self.middleware.receive_request()
}

///|
/// Send a response correlated with the received request.
pub async fn RosServiceServer::respond(
  self : RosServiceServer,
  request_identity : @rtps.SampleIdentity,
  serialized_response : Bytes,
) -> Result[Unit, String] {
  self.middleware.respond(request_identity, serialized_response)
}

///|
/// Receive response-writer control traffic when request and response use
/// separate sockets.
pub async fn RosServiceServer::receive_response_control(
  self : RosServiceServer,
) -> Result[Unit, String] {
  self.middleware.receive_response_control()
}

///|
/// Close the service server sockets.
pub fn RosServiceServer::close(self : RosServiceServer) -> Unit {
  self.middleware.close()
}

///|
/// Dispatch a datagram received by the owner of a shared service socket.
/// Requests are retained until take_request or receive_request consumes them.
pub async fn RosServiceServer::handle_message(
  self : RosServiceServer,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[Unit, String] {
  self.middleware.handle_message(message, source)
}

///|
/// Consume one request retained by the shared-socket dispatcher, if available.
pub fn RosServiceServer::take_request(
  self : RosServiceServer,
) -> Result[(Bytes, @rtps.SampleIdentity, @socket.Addr)?, String] {
  self.middleware.take_request()
}
