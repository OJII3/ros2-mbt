///|
/// Request heartbeat interval used while a service response is outstanding.
const SERVICE_REQUEST_HEARTBEAT_MS : Int32 = 200

///|
fn validate_service_endpoint(
  endpoint : @rtps_discovery.SedpEndpointData,
  kind : @rtps_discovery.SedpEndpointKind,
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
  if qos.reliability() != @rtps_discovery.RELIABILITY_RELIABLE ||
    qos.durability() != @rtps_discovery.DURABILITY_VOLATILE {
    return Err(
      @errors.RosError::protocol(
        "the discovered service endpoint has incompatible QoS",
      ),
    )
  }
  Ok(())
}

///|
fn related_endpoint_guid(
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Result[@core.Guid?, @errors.RosError] {
  let parameters = match endpoint.to_parameter_list() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for parameter in parameters.values() {
    if parameter.id() != @core.PID_RELATED_ENTITY_GUID {
      continue
    }
    let guid = match @core.Guid::from_bytes(parameter.value()) {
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
fn validate_service_endpoint_pair(
  request_endpoint : @rtps_discovery.SedpEndpointData,
  response_endpoint : @rtps_discovery.SedpEndpointData,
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
/// Return the service wire format used by a remote participant vendor.
pub fn RosServiceWireFormat::from_vendor_id(
  vendor_id : @core.VendorId,
) -> RosServiceWireFormat {
  if vendor_id == @core.VendorId::new(1, 16) {
    CycloneDdsPayload
  } else {
    DdsRpcInline
  }
}

///|
/// Infer the service wire format from the participant that published a
/// discovered service endpoint. Unknown participants default to DDS-RPC
/// inline payloads.
pub fn RosParticipant::service_wire_format_for(
  self : RosParticipant,
  endpoint : @rtps_discovery.SedpEndpointData,
) -> RosServiceWireFormat {
  match self.graph().participant_vendor_id(endpoint.participant_guid()) {
    Some(vendor) => RosServiceWireFormat::from_vendor_id(vendor)
    None => DdsRpcInline
  }
}

///|
fn service_payload_client_id(guid : @core.Guid) -> UInt64 {
  let bytes = guid.to_bytes()
  let mut value = 0L.reinterpret_as_uint64()
  for index in 0..<8 {
    value = value | (bytes[index].to_int().to_uint64() << (index * 8))
  }
  value
}

///|
/// Internal direct-socket configuration for a `RosServiceClient`.
///
/// The request socket sends requests and the response socket receives replies.
/// Both sockets are borrowed; the caller retains ownership and must close them.
/// Pass the same socket as `request_socket` and `response_socket` when requests
/// and responses share one user socket. Direct-socket clients created from this
/// config read their sockets themselves, so at most one direct reader may block
/// on a given socket; managed clients share the participant user socket.
pub(all) struct RosServiceClientConfig {
  service : @ros_types.RosService
  request_socket : @wire.Udp
  response_socket : @wire.Udp
  guid_prefix : @core.GuidPrefix
  vendor_id : @core.VendorId
  request_writer_id : @core.EntityId
  request_subscription : @rtps_discovery.SedpEndpointData
  response_reader_id : @core.EntityId
  response_publication : @rtps_discovery.SedpEndpointData
  first_request_sequence_number : Int64
}

///|
/// A ROS service client using reliable request/reply DATA endpoints.
///
/// Create clients with `RosParticipant::create_service_client` or
/// `RosNode::create_service_client` (or their `*_for` typed variants). They
/// discover the remote server, register their local SEDP endpoints, and own
/// those registrations; call `close` to unregister them. Node-created clients
/// are attached to executor dispatch, so `receive_response` waits on queued
/// datagrams instead of reading the socket. The payload methods `request`,
/// `receive_response`, and `receive_request_control` are low-level escape
/// hatches for callers that already hold serialized CDR; prefer `call` with a
/// `RosServiceType`.
pub struct RosServiceClient {
  priv middleware : MiddlewareServiceClient
  priv mut ownership : RosOwnedResources?
  priv mut closed : Bool
}

///|
/// DDS transport API used by the ROS layer: `new_with_dispatch`.
pub fn RosServiceClient::new_with_dispatch(
  config : RosServiceClientConfig,
  wire_format : RosServiceWireFormat,
  dispatch : RosDispatchOwnership,
) -> Result[RosServiceClient, @errors.RosError] {
  let middleware = match
    MiddlewareServiceClient::new_with_dispatch(config, wire_format, dispatch) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ middleware, ownership: None, closed: false, })
}

///|
/// Internal direct-socket constructor used by the managed factories and tests.
/// `wire_format` defaults to `DdsRpcInline`; use `CycloneDdsPayload` when the
/// remote service implementation uses Cyclone DDS payload headers.
#warnings("-unused_value-unused_optional_argument")
pub fn RosServiceClient::new(
  config : RosServiceClientConfig,
  wire_format~ : RosServiceWireFormat = DdsRpcInline,
) -> Result[RosServiceClient, @errors.RosError] {
  RosServiceClient::new_with_dispatch(config, wire_format, DirectSocket)
}

///|
/// DDS transport API used by the ROS layer: `is_dispatched`.
pub fn RosServiceClient::is_dispatched(self : RosServiceClient) -> Bool {
  self.middleware.dispatch.is_dispatched()
}

///|
fn RosServiceClient::ensure_open(
  self : RosServiceClient,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    Err(@errors.RosError::invalid_state("the ROS service client is closed"))
  } else {
    Ok(())
  }
}

///|
/// Unregister endpoints owned by the client and stop further use.
///
/// Closing marks the handle closed immediately (new operations are rejected)
/// while failed unregister attempts remain owned and are retried by a later
/// `close`.
pub async fn RosServiceClient::close(
  self : RosServiceClient,
) -> Result[Unit, @errors.RosError] {
  if !self.closed {
    self.closed = true
    self.middleware.abort_dispatch()
  }
  match self.ownership {
    Some(ownership) =>
      match ownership.close() {
        Ok(_) => {
          self.ownership = None
          Ok(())
        }
        Err(message) => Err(message)
      }
    None => Ok(())
  }
}

///|
/// DDS transport API used by the ROS layer: `shutdown_with_node`.
pub fn RosServiceClient::shutdown_with_node(self : RosServiceClient) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.middleware.abort_dispatch()
  self.ownership = None
}

///|
/// DDS transport API used by the ROS layer: `is_open`.
pub fn RosServiceClient::is_open(self : RosServiceClient) -> Bool {
  !self.closed
}

///|
/// Process one datagram in direct-socket mode without reading the socket.
/// Dispatcher-owned clients reject this internal entry point; their owner
/// routes datagrams internally.
pub async fn RosServiceClient::handle_message(
  self : RosServiceClient,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.is_dispatched() {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS service client is owned by an executor dispatcher",
      ),
    )
  }
  self.middleware.handle_message(message, source)
}

///|
/// Return the client service descriptor.
pub fn RosServiceClient::service(
  self : RosServiceClient,
) -> @ros_types.RosService {
  self.middleware.service()
}

///|
/// The service type must describe the same service as this client.
pub async fn[Req, Res] RosServiceClient::call(
  self : RosServiceClient,
  service_type : @ros_types.RosServiceType[Req, Res],
  request : Req,
) -> Result[Res, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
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
) -> Result[@core.SampleIdentity, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  self.middleware.request(serialized_request)
}

///|
/// Request heartbeats continue while the response is outstanding so a service
/// reader that starts after the initial request still asks for retransmission.
/// With a shared socket, do not run `receive_request_control` concurrently
/// with this method.
pub async fn RosServiceClient::receive_response(
  self : RosServiceClient,
  request_identity : @core.SampleIdentity,
) -> Result[(Bytes, @socket.Addr), @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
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
/// Call this when request and response processing are intentionally sequenced.
/// With shared sockets, do not run it concurrently with `receive_response`.
pub async fn RosServiceClient::receive_request_control(
  self : RosServiceClient,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  self.middleware.receive_request_control()
}

///|
/// Internal direct-socket configuration for a `RosServiceServer`.
///
/// The request socket receives requests and the response socket sends replies.
/// Both sockets are borrowed; the caller retains ownership and must close them.
/// Pass the same socket as `request_socket` and `response_socket` when requests
/// and responses share one user socket. Direct-socket servers created from this
/// config read their sockets themselves, so at most one direct reader may block
/// on a given socket; managed servers share the participant user socket.
pub(all) struct RosServiceServerConfig {
  service : @ros_types.RosService
  request_socket : @wire.Udp
  response_socket : @wire.Udp
  guid_prefix : @core.GuidPrefix
  vendor_id : @core.VendorId
  request_reader_id : @core.EntityId
  request_publication : @rtps_discovery.SedpEndpointData
  response_writer_id : @core.EntityId
  response_subscription : @rtps_discovery.SedpEndpointData
  first_response_sequence_number : Int64
}

///|
/// A ROS service server using reliable request/reply DATA endpoints.
///
/// Create servers with `RosParticipant::create_service_server` or
/// `RosNode::create_service_server` (or their `*_for` typed variants). They
/// discover the remote client, register their local SEDP endpoints, and own
/// those registrations; call `close` to unregister them. Node-created servers
/// receive requests through executor dispatch and can wait in
/// `receive_request` or consume retained requests with `take_request`. The
/// payload methods `receive_request`, `take_request`, and `respond` are
/// low-level escape hatches for callers that already hold serialized CDR;
/// prefer `receive_request_for`, `take_request_for`, and `respond_for` with a
/// `RosServiceType`.
pub struct RosServiceServer {
  priv middleware : MiddlewareServiceServer
  priv mut ownership : RosOwnedResources?
  priv mut closed : Bool
}

///|
/// DDS transport API used by the ROS layer: `new_with_dispatch`.
pub fn RosServiceServer::new_with_dispatch(
  config : RosServiceServerConfig,
  wire_format : RosServiceWireFormat,
  dispatch : RosDispatchOwnership,
) -> Result[RosServiceServer, @errors.RosError] {
  let middleware = match
    MiddlewareServiceServer::new_with_dispatch(config, wire_format, dispatch) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ middleware, ownership: None, closed: false, })
}

///|
/// Internal direct-socket constructor used by the managed factories and tests.
/// `wire_format` defaults to `DdsRpcInline`; use `CycloneDdsPayload` when the
/// remote service implementation uses Cyclone DDS payload headers.
#warnings("-unused_value-unused_optional_argument")
pub fn RosServiceServer::new(
  config : RosServiceServerConfig,
  wire_format~ : RosServiceWireFormat = DdsRpcInline,
) -> Result[RosServiceServer, @errors.RosError] {
  RosServiceServer::new_with_dispatch(config, wire_format, DirectSocket)
}

///|
/// DDS transport API used by the ROS layer: `is_dispatched`.
pub fn RosServiceServer::is_dispatched(self : RosServiceServer) -> Bool {
  self.middleware.dispatch.is_dispatched()
}

///|
fn RosServiceServer::ensure_open(
  self : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    Err(@errors.RosError::invalid_state("the ROS service server is closed"))
  } else {
    Ok(())
  }
}

///|
/// Unregister endpoints owned by the server and stop further use.
///
/// Closing marks the handle closed immediately while failed unregister attempts
/// remain owned and are retried by a later `close`.
pub async fn RosServiceServer::close(
  self : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  if !self.closed {
    self.closed = true
    self.middleware.abort_dispatch()
  }
  match self.ownership {
    Some(ownership) =>
      match ownership.close() {
        Ok(_) => {
          self.ownership = None
          Ok(())
        }
        Err(message) => Err(message)
      }
    None => Ok(())
  }
}

///|
/// DDS transport API used by the ROS layer: `shutdown_with_node`.
pub fn RosServiceServer::shutdown_with_node(self : RosServiceServer) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.middleware.abort_dispatch()
  self.ownership = None
}

///|
/// DDS transport API used by the ROS layer: `is_open`.
pub fn RosServiceServer::is_open(self : RosServiceServer) -> Bool {
  !self.closed
}

///|
/// Send periodic HEARTBEATs for retained service responses.
pub async fn RosServiceServer::send_heartbeats(
  self : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  self.middleware.send_heartbeats()
}

///|
/// Return the server service descriptor.
pub fn RosServiceServer::service(
  self : RosServiceServer,
) -> @ros_types.RosService {
  self.middleware.service()
}

///|
/// The service type must describe the same service as this server.
pub async fn[Req, Res] RosServiceServer::receive_request_for(
  self : RosServiceServer,
  service_type : @ros_types.RosServiceType[Req, Res],
) -> Result[(Req, @core.SampleIdentity, @socket.Addr), @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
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
    Err(message) => {
      self.middleware.discard_pending_payload_header(identity)
      return Err(message)
    }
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
) -> Result[(Bytes, @core.SampleIdentity, @socket.Addr), @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  self.middleware.receive_request()
}

///|
/// Send a serialized response correlated with the received request.
///
/// This is the low-level raw payload API; prefer `respond_for` with a
/// `RosServiceType`.
pub async fn RosServiceServer::respond(
  self : RosServiceServer,
  request_identity : @core.SampleIdentity,
  serialized_response : Bytes,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  self.middleware.respond(request_identity, serialized_response)
}

///|
/// The service type must describe the same service as this server.
pub async fn[Req, Res] RosServiceServer::respond_for(
  self : RosServiceServer,
  service_type : @ros_types.RosServiceType[Req, Res],
  request_identity : @core.SampleIdentity,
  response : Res,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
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
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  self.middleware.receive_response_control()
}

///|
/// Discard a retained request payload header without consuming the request.
pub fn RosServiceServer::discard_pending_payload_header(
  self : RosServiceServer,
  request_identity : @core.SampleIdentity,
) -> Unit {
  self.middleware.discard_pending_payload_header(request_identity)
}

///|
/// Return the number of retained service request payload headers.
pub fn RosServiceServer::pending_payload_header_count(
  self : RosServiceServer,
) -> Int32 {
  self.middleware.pending_payload_header_count()
}

///|
/// Return whether a retained service request payload header exists.
pub fn RosServiceServer::has_pending_payload_header(
  self : RosServiceServer,
  request_identity : @core.SampleIdentity,
) -> Bool {
  self.middleware.has_pending_payload_header(request_identity)
}

///|
/// Process one datagram in direct-socket mode without reading the socket.
/// Dispatcher-owned servers reject this internal entry point; their owner
/// routes datagrams internally.
pub async fn RosServiceServer::handle_message(
  self : RosServiceServer,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.is_dispatched() {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS service server is owned by an executor dispatcher",
      ),
    )
  }
  self.middleware.handle_message(message, source)
}

///|
/// Consume one request retained by the shared-socket dispatcher, if available.
///
/// This is the low-level raw payload API; prefer `take_request_for`.
pub fn RosServiceServer::take_request(
  self : RosServiceServer,
) -> Result[(Bytes, @core.SampleIdentity, @socket.Addr)?, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  self.middleware.take_request()
}

///|
/// The service type must describe the same service as this server.
pub fn[Req, Res] RosServiceServer::take_request_for(
  self : RosServiceServer,
  service_type : @ros_types.RosServiceType[Req, Res],
) -> Result[(Req, @core.SampleIdentity, @socket.Addr)?, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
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
    Err(message) => {
      self.middleware.discard_pending_payload_header(identity)
      return Err(message)
    }
  }
  Ok(Some((decoded, identity, source)))
}

///|
///
/// Build the direct-service-client configuration from discovered endpoints.
pub fn RosParticipant::service_client_config(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_writer_id : @core.EntityId,
  request_subscription : @rtps_discovery.SedpEndpointData,
  response_reader_id : @core.EntityId,
  response_publication : @rtps_discovery.SedpEndpointData,
) -> RosServiceClientConfig {
  let socket = self.user_socket()
  {
    service,
    request_socket: socket,
    response_socket: socket,
    guid_prefix: self.local_participant_guid().prefix(),
    vendor_id: self.local_vendor_id(),
    request_writer_id,
    request_subscription,
    response_reader_id,
    response_publication,
    first_request_sequence_number: 1L,
  }
}

///|
///
/// Build the direct-service-server configuration from discovered endpoints.
pub fn RosParticipant::service_server_config(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_reader_id : @core.EntityId,
  request_publication : @rtps_discovery.SedpEndpointData,
  response_writer_id : @core.EntityId,
  response_subscription : @rtps_discovery.SedpEndpointData,
) -> RosServiceServerConfig {
  let socket = self.user_socket()
  {
    service,
    request_socket: socket,
    response_socket: socket,
    guid_prefix: self.local_participant_guid().prefix(),
    vendor_id: self.local_vendor_id(),
    request_reader_id,
    request_publication,
    response_writer_id,
    response_subscription,
    first_response_sequence_number: 1L,
  }
}

///|
///
/// Register the request/response endpoints for a managed service client.
pub async fn RosParticipant::register_managed_service_client(
  self : RosParticipant,
  service : @ros_types.RosService,
  ownership : RosOwnedResources,
  request_type_hash? : String,
  response_type_hash? : String,
) -> Result[(@core.EntityId, @core.EntityId), @errors.RosError] {
  let request_writer_id = match self.allocate_endpoint_id(0x03) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ownership.track_endpoint(request_writer_id)
  let response_reader_id = match self.allocate_endpoint_id(0x04) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ownership.track_endpoint(response_reader_id)
  match
    self.register_service_client(
      service,
      request_writer_id,
      response_reader_id,
      request_type_hash?,
      response_type_hash?,
    ) {
    Ok(_) => Ok((request_writer_id, response_reader_id))
    Err(message) => Err(message)
  }
}

///|
///
/// Register the request/response endpoints for a managed service server.
pub async fn RosParticipant::register_managed_service_server(
  self : RosParticipant,
  service : @ros_types.RosService,
  ownership : RosOwnedResources,
  request_type_hash? : String,
  response_type_hash? : String,
) -> Result[(@core.EntityId, @core.EntityId), @errors.RosError] {
  let request_reader_id = match self.allocate_endpoint_id(0x04) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ownership.track_endpoint(request_reader_id)
  let response_writer_id = match self.allocate_endpoint_id(0x03) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ownership.track_endpoint(response_writer_id)
  match
    self.register_service_server(
      service,
      request_reader_id,
      response_writer_id,
      request_type_hash?,
      response_type_hash?,
    ) {
    Ok(_) => Ok((request_reader_id, response_writer_id))
    Err(message) => Err(message)
  }
}

///|
/// Create a managed service client that discovers the remote server, allocates
/// local entity IDs, registers its SEDP endpoints transactionally, and infers
/// the remote wire format when `wire_format` is omitted.
///
/// The returned client is bound to the participant dispatcher and owns its two
/// local endpoints. Participant-managed clients drive the participant user
/// socket on demand while no executor pump is active. Call `close` to release
/// them and stop further use; failed releases remain owned for retry. Sockets
/// are borrowed from the participant.
async fn RosParticipant::create_service_client_with_dispatch(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_type_hash : String?,
  response_type_hash : String?,
  wire_format : RosServiceWireFormat?,
  timeout_ms : Int32,
  dispatch : RosDispatchOwnership,
) -> Result[RosServiceClient, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery wait timeout must be positive",
      ),
    )
  }
  let ownership = RosOwnedResources::new(self)
  ownership.complete_or_rollback(async fn() {
    let (request_writer_id, response_reader_id) = match
      self.register_managed_service_client(
        service,
        ownership,
        request_type_hash?,
        response_type_hash?,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let discovered = match
      self.wait_for_service_endpoints(
        service,
        Subscription,
        Publication,
        timeout_ms~,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (request_subscription, response_publication) = discovered
    let wire_format = match wire_format {
      Some(value) => value
      None => self.service_wire_format_for(response_publication)
    }
    let client = match
      RosServiceClient::new_with_dispatch(
        self.service_client_config(
          service, request_writer_id, request_subscription, response_reader_id, response_publication,
        ),
        wire_format,
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    client.ownership = Some(ownership)
    Ok(client)
  })
}

///|
/// Create a managed service client that discovers the remote server, allocates
/// local entity IDs, registers its SEDP endpoints transactionally, and infers
/// the remote wire format when `wire_format` is omitted.
///
/// The returned client is bound to the participant dispatcher and owns its two
/// local endpoints. Call `close` to unregister them and stop further use.
/// Failed unregister attempts remain owned for retry. Sockets are borrowed
/// from the participant.
pub async fn RosParticipant::create_service_client(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  wire_format? : RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceClient, @errors.RosError] {
  self.create_service_client_with_dispatch(
    service,
    request_type_hash,
    response_type_hash,
    wire_format,
    timeout_ms,
    self.dispatch_ownership(),
  )
}

///|
/// Managed typed service client constructor using the request and response
/// message type hashes from `service_type`.
pub async fn[Req, Res] RosParticipant::create_service_client_for(
  self : RosParticipant,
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
/// Create a managed service server bound to an explicit dispatch owner.
async fn RosParticipant::create_service_server_with_dispatch(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_type_hash : String?,
  response_type_hash : String?,
  wire_format : RosServiceWireFormat?,
  timeout_ms : Int32,
  dispatch : RosDispatchOwnership,
) -> Result[RosServiceServer, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery wait timeout must be positive",
      ),
    )
  }
  let ownership = RosOwnedResources::new(self)
  ownership.complete_or_rollback(async fn() {
    let (request_reader_id, response_writer_id) = match
      self.register_managed_service_server(
        service,
        ownership,
        request_type_hash?,
        response_type_hash?,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let discovered = match
      self.wait_for_service_endpoints(
        service,
        Publication,
        Subscription,
        timeout_ms~,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (request_publication, response_subscription) = discovered
    let wire_format = match wire_format {
      Some(value) => value
      None => self.service_wire_format_for(request_publication)
    }
    let server = match
      RosServiceServer::new_with_dispatch(
        self.service_server_config(
          service, request_reader_id, request_publication, response_writer_id, response_subscription,
        ),
        wire_format,
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    server.ownership = Some(ownership)
    Ok(server)
  })
}

///|
/// Create a managed service server that allocates local entity IDs, registers
/// its SEDP endpoints transactionally, discovers the remote client endpoints,
/// and infers the remote wire format when `wire_format` is omitted.
///
/// The returned server is bound to the participant dispatcher and owns its two
/// local endpoints. Call `close` to unregister them and stop further use; failed
/// unregister attempts remain owned for retry. Sockets are borrowed from the
/// participant.
pub async fn RosParticipant::create_service_server(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  wire_format? : RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosServiceServer, @errors.RosError] {
  self.create_service_server_with_dispatch(
    service,
    request_type_hash,
    response_type_hash,
    wire_format,
    timeout_ms,
    self.dispatch_ownership(),
  )
}

///|
/// Managed typed service server constructor using the request and response
/// message type hashes from `service_type`.
pub async fn[Req, Res] RosParticipant::create_service_server_for(
  self : RosParticipant,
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
