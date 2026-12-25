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
fn validate_service_endpoint_pair(
  request_endpoint : @rtps_discovery.SedpEndpointData,
  response_endpoint : @rtps_discovery.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  let request_related = match
    @dds_core.related_endpoint_guid(request_endpoint) {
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
  let response_related = match
    @dds_core.related_endpoint_guid(response_endpoint) {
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
/// Internal direct-socket configuration for a `DdsServiceClient`.
///
/// The request socket sends requests and the response socket receives replies.
/// Both sockets are borrowed; the caller retains ownership and must close them.
/// Pass the same socket as `request_socket` and `response_socket` when requests
/// and responses share one user socket. Direct-socket clients created from this
/// config read their sockets themselves, so at most one direct reader may block
/// on a given socket; managed clients share the participant user socket.
pub struct RosServiceClientConfig {
  priv service : @ros_types.RosService
  priv request_socket : @wire.Udp
  priv response_socket : @wire.Udp
  priv guid_prefix : @core.GuidPrefix
  priv vendor_id : @core.VendorId
  priv request_writer_id : @core.EntityId
  priv request_subscription : @rtps_discovery.SedpEndpointData
  priv response_reader_id : @core.EntityId
  priv response_publication : @rtps_discovery.SedpEndpointData
  priv first_request_sequence_number : Int64
}

///|
/// Create a direct-socket service client configuration.
pub fn RosServiceClientConfig::new(
  service~ : @ros_types.RosService,
  request_socket~ : @wire.Udp,
  response_socket~ : @wire.Udp,
  guid_prefix~ : @core.GuidPrefix,
  vendor_id~ : @core.VendorId,
  request_writer_id~ : @core.EntityId,
  request_subscription~ : @rtps_discovery.SedpEndpointData,
  response_reader_id~ : @core.EntityId,
  response_publication~ : @rtps_discovery.SedpEndpointData,
  first_request_sequence_number~ : Int64,
) -> RosServiceClientConfig {
  {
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
  }
}

///|
/// Deferred remote peer state for a managed service client.
priv struct RosServiceClientPending {
  participant : RosParticipant
  service : @ros_types.RosService
  request_writer_id : @core.EntityId
  response_reader_id : @core.EntityId
  wire_format : RosServiceWireFormat?
  timeout_ms : Int32
  dispatch : RosDispatchOwnership
}

///|
/// A ROS service client using reliable request/reply DATA endpoints.
///
/// Create clients with `RosParticipant::create_service_client` or
/// `RosNode::create_service_client` (or their `*_for` typed variants). They
/// register their local SEDP endpoints and resolve the remote server on first
/// use, and own those registrations; call `close` to unregister them.
/// Node-created clients are attached to executor dispatch, so
/// `receive_response` waits on queued datagrams instead of reading the socket.
/// The payload methods `request`, `receive_response`, and
/// `receive_request_control` are low-level escape hatches for callers that
/// already hold serialized CDR; prefer `call` with a `RosServiceType`.
pub struct DdsServiceClient {
  priv mut middleware : MiddlewareServiceClient?
  priv mut pending : RosServiceClientPending?
  priv mut ownership : RosOwnedResources?
  priv mut closed : Bool
  priv qos : @rmw.Qos
  priv lock : @async.Mutex
  priv resolver_ids : Array[UInt64]
  priv service : @ros_types.RosService
  priv participant : RosParticipant?
}

///|
/// DDS transport API used by the ROS layer: `new_with_dispatch`.
pub fn DdsServiceClient::new_with_dispatch(
  config : RosServiceClientConfig,
  wire_format : RosServiceWireFormat,
  dispatch : RosDispatchOwnership,
) -> Result[DdsServiceClient, @errors.RosError] {
  // The locally configured service profile is always the default service
  // profile; do not derive the getter from the discovered remote endpoint.
  let qos = @rmw.Qos::services_default()
  let middleware = match
    MiddlewareServiceClient::new_with_dispatch(config, wire_format, dispatch) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    middleware: Some(middleware),
    pending: None,
    ownership: None,
    closed: false,
    qos,
    lock: Mutex(),
    resolver_ids: [],
    service: config.service,
    participant: dispatch.pump(),
  })
}

///|
/// Create a managed client whose remote peer is resolved on first use.
fn DdsServiceClient::new_pending(
  participant : RosParticipant,
  service : @ros_types.RosService,
  request_writer_id : @core.EntityId,
  response_reader_id : @core.EntityId,
  wire_format : RosServiceWireFormat?,
  timeout_ms : Int32,
  dispatch : RosDispatchOwnership,
) -> DdsServiceClient {
  let client = DdsServiceClient::{
    middleware: None,
    pending: Some({
      participant,
      service,
      request_writer_id,
      response_reader_id,
      wire_format,
      timeout_ms,
      dispatch,
    }),
    ownership: None,
    closed: false,
    qos: @rmw.Qos::services_default(),
    lock: Mutex(),
    resolver_ids: [],
    service,
    participant: Some(participant),
  }
  client.register_pending_resolvers()
  client
}

///|
/// Internal direct-socket constructor used by the managed factories and tests.
/// `wire_format` defaults to `DdsRpcInline`; use `CycloneDdsPayload` when the
/// remote service implementation uses Cyclone DDS payload headers.
#warnings("-unused_value-unused_optional_argument")
pub fn DdsServiceClient::new(
  config : RosServiceClientConfig,
  wire_format~ : RosServiceWireFormat = DdsRpcInline,
) -> Result[DdsServiceClient, @errors.RosError] {
  DdsServiceClient::new_with_dispatch(config, wire_format, DirectSocket)
}

///|
/// DDS transport API used by the ROS layer: `is_dispatched`.
pub fn DdsServiceClient::is_dispatched(self : DdsServiceClient) -> Bool {
  match self.middleware {
    Some(middleware) => middleware.dispatch.is_dispatched()
    None =>
      match self.pending {
        Some(pending) => pending.dispatch.is_dispatched()
        None => false
      }
  }
}

///|
/// Return the locally configured service QoS profile.
///
/// Services only support the default service profile, so this always reports
/// the configured profile rather than re-projecting the discovered remote
/// endpoint QoS.
pub fn DdsServiceClient::qos(self : DdsServiceClient) -> @rmw.Qos {
  self.qos
}

///|
fn DdsServiceClient::ensure_open(
  self : DdsServiceClient,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the ROS service client is closed"),
    )
  }
  match self.participant {
    Some(participant) => participant.ensure_usable()
    None => Ok(())
  }
}

///|
/// Return the dispatch ownership for this handle, whether it is still pending
/// or already resolved.
fn DdsServiceClient::dispatch_ownership(
  self : DdsServiceClient,
) -> RosDispatchOwnership? {
  match self.pending {
    Some(pending) => Some(pending.dispatch)
    None =>
      match self.middleware {
        Some(middleware) => Some(middleware.dispatch)
        None => None
      }
  }
}

///|
fn DdsServiceClient::clear_resolvers(self : DdsServiceClient) -> Unit {
  match self.dispatch_ownership() {
    Some(dispatch) =>
      for id in self.resolver_ids {
        dispatch.unregister_resolver(Some(id))
      }
    None => ()
  }
  self.resolver_ids.clear()
}

///|
/// Register lazy resolvers so a datagram arriving before the first
/// receive/take resolves the middleware and is still delivered.
fn DdsServiceClient::register_pending_resolvers(
  self : DdsServiceClient,
) -> Unit {
  let pending = match self.pending {
    Some(value) => value
    None => return
  }
  match pending.dispatch {
    DirectSocket => ()
    Dispatched(_, _) => {
      let handler = async fn(message, source) {
        // Only perform a synchronous graph check here. Awaiting discovery
        // inside the dispatcher would stall the executor loop (discovery
        // pumps are gated while the executor processes a datagram), so an
        // unresolved datagram is re-buffered for a later reconciliation.
        match self.try_ensure_ready() {
          Err(message) => Err(message)
          Ok(true) =>
            match self.middleware {
              Some(middleware) =>
                match middleware.handle_message(message, source) {
                  Err(error) => Err(error)
                  Ok(_) => middleware.flush_pending_incoming()
                }
              None => Ok(())
            }
          Ok(false) => {
            pending.dispatch.buffer_pending_unmatched(message, source)
            Ok(())
          }
        }
      }
      // Both directions share one handler group so a single datagram matching
      // the request writer and response reader invokes the resolver once.
      let mut group : UInt64? = None
      match
        pending.dispatch.register_resolver(
          Writer,
          pending.request_writer_id,
          handler,
        ) {
        Some(id) => {
          self.resolver_ids.push(id)
          group = Some(id)
        }
        None => ()
      }
      match
        pending.dispatch.register_resolver(
          Reader,
          pending.response_reader_id,
          handler,
          group?,
        ) {
        Some(id) => self.resolver_ids.push(id)
        None => ()
      }
    }
  }
}

///|
/// Resolve the remote peer synchronously when the current discovery graph
/// already contains it. Returns `true` when the middleware client is ready.
fn DdsServiceClient::try_ensure_ready(
  self : DdsServiceClient,
) -> Result[Bool, @errors.RosError] {
  match self.ensure_open() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.middleware is Some(_) {
    return Ok(true)
  }
  if !self.lock.try_acquire() {
    return Ok(false)
  }
  defer self.lock.release()
  match self.ensure_open() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.middleware is Some(_) {
    return Ok(true)
  }
  let pending = match self.pending {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_state(
          "the ROS service client is not initialized",
        ),
      )
  }
  let graph = pending.participant.graph()
  let request_subscription = match
    find_service_request_endpoint(graph, pending.service, Subscription) {
    Some(value) => value
    None => return Ok(false)
  }
  let response_publication = match
    find_service_response_endpoint(graph, pending.service, Publication) {
    Some(value) => value
    None => return Ok(false)
  }
  let wire_format = match pending.wire_format {
    Some(value) => value
    None => pending.participant.service_wire_format_for(response_publication)
  }
  let middleware = match
    MiddlewareServiceClient::new_with_dispatch(
      pending.participant.service_client_config(
        pending.service,
        pending.request_writer_id,
        request_subscription,
        pending.response_reader_id,
        response_publication,
      ),
      wire_format,
      pending.dispatch,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.middleware = Some(middleware)
  self.pending = None
  self.clear_resolvers()
  match middleware.flush_pending_incoming_sync() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(true)
}

///|
/// Resolve the remote peer on first use and build the middleware client.
async fn DdsServiceClient::ensure_ready(
  self : DdsServiceClient,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_open() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.middleware is Some(_) {
    return Ok(())
  }
  self.lock.acquire()
  defer self.lock.release()
  match self.ensure_open() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.middleware is Some(_) {
    return Ok(())
  }
  let pending = match self.pending {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_state(
          "the ROS service client is not initialized",
        ),
      )
  }
  let (request_subscription, response_publication) = match
    pending.participant.wait_for_service_endpoints(
      pending.service,
      Subscription,
      Publication,
      timeout_ms=pending.timeout_ms,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let wire_format = match pending.wire_format {
    Some(value) => value
    None => pending.participant.service_wire_format_for(response_publication)
  }
  let middleware = match
    MiddlewareServiceClient::new_with_dispatch(
      pending.participant.service_client_config(
        pending.service,
        pending.request_writer_id,
        request_subscription,
        pending.response_reader_id,
        response_publication,
      ),
      wire_format,
      pending.dispatch,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match self.ensure_open() {
    Err(message) => {
      middleware.abort_dispatch()
      return Err(message)
    }
    Ok(_) => ()
  }
  self.middleware = Some(middleware)
  self.pending = None
  self.clear_resolvers()
  match middleware.flush_pending_incoming() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(())
}

///|
/// Unregister endpoints owned by the client and stop further use.
///
/// Closing marks the handle closed immediately (new operations are rejected)
/// while failed unregister attempts remain owned and are retried by a later
/// `close`.
pub async fn DdsServiceClient::close(
  self : DdsServiceClient,
) -> Result[Unit, @errors.RosError] {
  if !self.closed {
    self.closed = true
    self.clear_resolvers()
    match self.middleware {
      Some(middleware) => middleware.abort_dispatch()
      None => ()
    }
    self.pending = None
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
pub fn DdsServiceClient::shutdown_with_node(self : DdsServiceClient) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.clear_resolvers()
  match self.middleware {
    Some(middleware) => middleware.abort_dispatch()
    None => ()
  }
  self.pending = None
  self.ownership = None
}

///|
/// DDS transport API used by the ROS layer: `is_open`.
pub fn DdsServiceClient::is_open(self : DdsServiceClient) -> Bool {
  !self.closed
}

///|
/// Process one datagram in direct-socket mode without reading the socket.
/// Dispatcher-owned clients reject this internal entry point; their owner
/// routes datagrams internally.
pub async fn DdsServiceClient::handle_message(
  self : DdsServiceClient,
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
  match self.middleware {
    Some(middleware) => middleware.handle_message(message, source)
    None =>
      Err(
        @errors.RosError::invalid_state(
          "the ROS service client is not initialized",
        ),
      )
  }
}

///|
/// Return the client service descriptor.
pub fn DdsServiceClient::service(
  self : DdsServiceClient,
) -> @ros_types.RosService {
  self.service
}

///|
/// The service type must describe the same service as this client.
pub async fn[Req, Res] DdsServiceClient::call(
  self : DdsServiceClient,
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
pub async fn DdsServiceClient::request(
  self : DdsServiceClient,
  serialized_request : Bytes,
) -> Result[@core.SampleIdentity, @errors.RosError] {
  match self.ensure_ready() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  let middleware = match self.middleware {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_state(
          "the ROS service client is not initialized",
        ),
      )
  }
  middleware.request(serialized_request)
}

///|
/// Request heartbeats continue while the response is outstanding so a service
/// reader that starts after the initial request still asks for retransmission.
/// With a shared socket, do not run `receive_request_control` concurrently
/// with this method.
pub async fn DdsServiceClient::receive_response(
  self : DdsServiceClient,
  request_identity : @core.SampleIdentity,
) -> Result[(Bytes, @socket.Addr), @errors.RosError] {
  match self.ensure_ready() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  let middleware = match self.middleware {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_state(
          "the ROS service client is not initialized",
        ),
      )
  }
  let mut result : Result[(Bytes, @socket.Addr), @errors.RosError] = Err(
    @errors.RosError::invalid_state("the service response reader stopped"),
  )
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      while true {
        if middleware.send_request_heartbeat() is Err(_) {
          return
        }
        @async.sleep(SERVICE_REQUEST_HEARTBEAT_MS)
      }
    }
    result = middleware.receive_response(request_identity)
  }
  result
}

///|
/// Call this when request and response processing are intentionally sequenced.
/// With shared sockets, do not run it concurrently with `receive_response`.
pub async fn DdsServiceClient::receive_request_control(
  self : DdsServiceClient,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_ready() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  match self.middleware {
    Some(middleware) => middleware.receive_request_control()
    None =>
      Err(
        @errors.RosError::invalid_state(
          "the ROS service client is not initialized",
        ),
      )
  }
}

///|
/// Internal direct-socket configuration for a `DdsServiceServer`.
///
/// The request socket receives requests and the response socket sends replies.
/// Both sockets are borrowed; the caller retains ownership and must close them.
/// Pass the same socket as `request_socket` and `response_socket` when requests
/// and responses share one user socket. Direct-socket servers created from this
/// config read their sockets themselves, so at most one direct reader may block
/// on a given socket; managed servers share the participant user socket.
pub struct RosServiceServerConfig {
  priv service : @ros_types.RosService
  priv request_socket : @wire.Udp
  priv response_socket : @wire.Udp
  priv guid_prefix : @core.GuidPrefix
  priv vendor_id : @core.VendorId
  priv request_reader_id : @core.EntityId
  priv request_publication : @rtps_discovery.SedpEndpointData
  priv response_writer_id : @core.EntityId
  priv response_subscription : @rtps_discovery.SedpEndpointData
  priv first_response_sequence_number : Int64
}

///|
/// Create a direct-socket service server configuration.
pub fn RosServiceServerConfig::new(
  service~ : @ros_types.RosService,
  request_socket~ : @wire.Udp,
  response_socket~ : @wire.Udp,
  guid_prefix~ : @core.GuidPrefix,
  vendor_id~ : @core.VendorId,
  request_reader_id~ : @core.EntityId,
  request_publication~ : @rtps_discovery.SedpEndpointData,
  response_writer_id~ : @core.EntityId,
  response_subscription~ : @rtps_discovery.SedpEndpointData,
  first_response_sequence_number~ : Int64,
) -> RosServiceServerConfig {
  {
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
  }
}

///|
/// Return the local request reader entity identifier.
pub fn RosServiceServerConfig::request_reader_id(
  self : RosServiceServerConfig,
) -> @core.EntityId {
  self.request_reader_id
}

///|
/// Return the local request writer entity identifier.
pub fn RosServiceClientConfig::request_writer_id(
  self : RosServiceClientConfig,
) -> @core.EntityId {
  self.request_writer_id
}

///|
/// Deferred remote peer state for a managed service server.
priv struct RosServiceServerPending {
  participant : RosParticipant
  service : @ros_types.RosService
  request_reader_id : @core.EntityId
  response_writer_id : @core.EntityId
  wire_format : RosServiceWireFormat?
  timeout_ms : Int32
  dispatch : RosDispatchOwnership
}

///|
/// A ROS service server using reliable request/reply DATA endpoints.
///
/// Create servers with `RosParticipant::create_service_server` or
/// `RosNode::create_service_server` (or their `*_for` typed variants). They
/// register their local SEDP endpoints and resolve the remote client on first
/// use, and own those registrations; call `close` to unregister them.
/// Node-created servers receive requests through executor dispatch and can
/// wait in `receive_request` or consume retained requests with `take_request`.
/// The payload methods `receive_request`, `take_request`, and `respond` are
/// low-level escape hatches for callers that already hold serialized CDR;
/// prefer `receive_request_for`, `take_request_for`, and `respond_for` with a
/// `RosServiceType`.
pub struct DdsServiceServer {
  priv mut middleware : MiddlewareServiceServer?
  priv mut pending : RosServiceServerPending?
  priv mut ownership : RosOwnedResources?
  priv mut closed : Bool
  priv qos : @rmw.Qos
  priv lock : @async.Mutex
  priv resolver_ids : Array[UInt64]
  priv service : @ros_types.RosService
  priv participant : RosParticipant?
}

///|
/// DDS transport API used by the ROS layer: `new_with_dispatch`.
pub fn DdsServiceServer::new_with_dispatch(
  config : RosServiceServerConfig,
  wire_format : RosServiceWireFormat,
  dispatch : RosDispatchOwnership,
) -> Result[DdsServiceServer, @errors.RosError] {
  // The locally configured service profile is always the default service
  // profile; do not derive the getter from the discovered remote endpoint.
  let qos = @rmw.Qos::services_default()
  let middleware = match
    MiddlewareServiceServer::new_with_dispatch(config, wire_format, dispatch) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    middleware: Some(middleware),
    pending: None,
    ownership: None,
    closed: false,
    qos,
    lock: Mutex(),
    resolver_ids: [],
    service: config.service,
    participant: dispatch.pump(),
  })
}

///|
/// Create a managed server whose remote peer is resolved on first use.
fn DdsServiceServer::new_pending(
  participant : RosParticipant,
  service : @ros_types.RosService,
  request_reader_id : @core.EntityId,
  response_writer_id : @core.EntityId,
  wire_format : RosServiceWireFormat?,
  timeout_ms : Int32,
  dispatch : RosDispatchOwnership,
) -> DdsServiceServer {
  let server = DdsServiceServer::{
    middleware: None,
    pending: Some({
      participant,
      service,
      request_reader_id,
      response_writer_id,
      wire_format,
      timeout_ms,
      dispatch,
    }),
    ownership: None,
    closed: false,
    qos: @rmw.Qos::services_default(),
    lock: Mutex(),
    resolver_ids: [],
    service,
    participant: Some(participant),
  }
  server.register_pending_resolvers()
  server
}

///|
/// Internal direct-socket constructor used by the managed factories and tests.
/// `wire_format` defaults to `DdsRpcInline`; use `CycloneDdsPayload` when the
/// remote service implementation uses Cyclone DDS payload headers.
#warnings("-unused_value-unused_optional_argument")
pub fn DdsServiceServer::new(
  config : RosServiceServerConfig,
  wire_format~ : RosServiceWireFormat = DdsRpcInline,
) -> Result[DdsServiceServer, @errors.RosError] {
  DdsServiceServer::new_with_dispatch(config, wire_format, DirectSocket)
}

///|
/// DDS transport API used by the ROS layer: `is_dispatched`.
pub fn DdsServiceServer::is_dispatched(self : DdsServiceServer) -> Bool {
  match self.middleware {
    Some(middleware) => middleware.dispatch.is_dispatched()
    None =>
      match self.pending {
        Some(pending) => pending.dispatch.is_dispatched()
        None => false
      }
  }
}

///|
/// Return the locally configured service QoS profile.
///
/// Services only support the default service profile, so this always reports
/// the configured profile rather than re-projecting the discovered remote
/// endpoint QoS.
pub fn DdsServiceServer::qos(self : DdsServiceServer) -> @rmw.Qos {
  self.qos
}

///|
fn DdsServiceServer::ensure_open(
  self : DdsServiceServer,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the ROS service server is closed"),
    )
  }
  match self.participant {
    Some(participant) => participant.ensure_usable()
    None => Ok(())
  }
}

///|
/// Return the dispatch ownership for this handle, whether it is still pending
/// or already resolved.
fn DdsServiceServer::dispatch_ownership(
  self : DdsServiceServer,
) -> RosDispatchOwnership? {
  match self.pending {
    Some(pending) => Some(pending.dispatch)
    None =>
      match self.middleware {
        Some(middleware) => Some(middleware.dispatch)
        None => None
      }
  }
}

///|
fn DdsServiceServer::clear_resolvers(self : DdsServiceServer) -> Unit {
  match self.dispatch_ownership() {
    Some(dispatch) =>
      for id in self.resolver_ids {
        dispatch.unregister_resolver(Some(id))
      }
    None => ()
  }
  self.resolver_ids.clear()
}

///|
/// Register lazy resolvers so a datagram arriving before the first
/// receive/take resolves the middleware and is still delivered.
fn DdsServiceServer::register_pending_resolvers(
  self : DdsServiceServer,
) -> Unit {
  let pending = match self.pending {
    Some(value) => value
    None => return
  }
  match pending.dispatch {
    DirectSocket => ()
    Dispatched(_, _) => {
      let handler = async fn(message, source) {
        // Only perform a synchronous graph check here. Awaiting discovery
        // inside the dispatcher would stall the executor loop (discovery
        // pumps are gated while the executor processes a datagram), so an
        // unresolved datagram is re-buffered for a later reconciliation.
        match self.try_ensure_ready() {
          Err(message) => Err(message)
          Ok(true) =>
            match self.middleware {
              Some(middleware) =>
                match middleware.handle_message(message, source) {
                  Err(error) => Err(error)
                  Ok(_) => middleware.flush_pending_incoming()
                }
              None => Ok(())
            }
          Ok(false) => {
            pending.dispatch.buffer_pending_unmatched(message, source)
            Ok(())
          }
        }
      }
      // Both directions share one handler group so a single datagram matching
      // the request reader and response writer invokes the resolver once.
      let mut group : UInt64? = None
      match
        pending.dispatch.register_resolver(
          Reader,
          pending.request_reader_id,
          handler,
        ) {
        Some(id) => {
          self.resolver_ids.push(id)
          group = Some(id)
        }
        None => ()
      }
      match
        pending.dispatch.register_resolver(
          Writer,
          pending.response_writer_id,
          handler,
          group?,
        ) {
        Some(id) => self.resolver_ids.push(id)
        None => ()
      }
    }
  }
}

///|
/// Resolve the remote peer on first use and build the middleware server.
async fn DdsServiceServer::ensure_ready(
  self : DdsServiceServer,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_open() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.middleware is Some(_) {
    return Ok(())
  }
  self.lock.acquire()
  defer self.lock.release()
  match self.ensure_open() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.middleware is Some(_) {
    return Ok(())
  }
  let pending = match self.pending {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_state(
          "the ROS service server is not initialized",
        ),
      )
  }
  let (request_publication, response_subscription) = match
    pending.participant.wait_for_service_endpoints(
      pending.service,
      Publication,
      Subscription,
      timeout_ms=pending.timeout_ms,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let wire_format = match pending.wire_format {
    Some(value) => value
    None => pending.participant.service_wire_format_for(request_publication)
  }
  let middleware = match
    MiddlewareServiceServer::new_with_dispatch(
      pending.participant.service_server_config(
        pending.service,
        pending.request_reader_id,
        request_publication,
        pending.response_writer_id,
        response_subscription,
      ),
      wire_format,
      pending.dispatch,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match self.ensure_open() {
    Err(message) => {
      middleware.abort_dispatch()
      return Err(message)
    }
    Ok(_) => ()
  }
  self.middleware = Some(middleware)
  self.pending = None
  self.clear_resolvers()
  match middleware.flush_pending_incoming() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(())
}

///|
/// Resolve the remote peer synchronously when the current discovery graph
/// already contains it. Returns `true` when the middleware server is ready.
fn DdsServiceServer::try_ensure_ready(
  self : DdsServiceServer,
) -> Result[Bool, @errors.RosError] {
  match self.ensure_open() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.middleware is Some(_) {
    return Ok(true)
  }
  // Do not create a second middleware while an async resolution is in
  // progress; the async path re-checks and installs the single instance.
  if !self.lock.try_acquire() {
    return Ok(false)
  }
  defer self.lock.release()
  match self.ensure_open() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.middleware is Some(_) {
    return Ok(true)
  }
  let pending = match self.pending {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_state(
          "the ROS service server is not initialized",
        ),
      )
  }
  let graph = pending.participant.graph()
  let request_publication = match
    find_service_request_endpoint(graph, pending.service, Publication) {
    Some(value) => value
    None => return Ok(false)
  }
  let response_subscription = match
    find_service_response_endpoint(graph, pending.service, Subscription) {
    Some(value) => value
    None => return Ok(false)
  }
  let wire_format = match pending.wire_format {
    Some(value) => value
    None => pending.participant.service_wire_format_for(request_publication)
  }
  let middleware = match
    MiddlewareServiceServer::new_with_dispatch(
      pending.participant.service_server_config(
        pending.service,
        pending.request_reader_id,
        request_publication,
        pending.response_writer_id,
        response_subscription,
      ),
      wire_format,
      pending.dispatch,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.middleware = Some(middleware)
  self.pending = None
  self.clear_resolvers()
  match middleware.flush_pending_incoming_sync() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(true)
}

///|
/// Unregister endpoints owned by the server and stop further use.
///
/// Closing marks the handle closed immediately while failed unregister attempts
/// remain owned and are retried by a later `close`.
pub async fn DdsServiceServer::close(
  self : DdsServiceServer,
) -> Result[Unit, @errors.RosError] {
  if !self.closed {
    self.closed = true
    self.clear_resolvers()
    match self.middleware {
      Some(middleware) => middleware.abort_dispatch()
      None => ()
    }
    self.pending = None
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
pub fn DdsServiceServer::shutdown_with_node(self : DdsServiceServer) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.clear_resolvers()
  match self.middleware {
    Some(middleware) => middleware.abort_dispatch()
    None => ()
  }
  self.pending = None
  self.ownership = None
}

///|
/// DDS transport API used by the ROS layer: `is_open`.
pub fn DdsServiceServer::is_open(self : DdsServiceServer) -> Bool {
  !self.closed
}

///|
/// Send periodic HEARTBEATs for retained service responses.
pub async fn DdsServiceServer::send_heartbeats(
  self : DdsServiceServer,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  match self.middleware {
    Some(middleware) => middleware.send_heartbeats()
    None => Ok(())
  }
}

///|
/// Return the server service descriptor.
pub fn DdsServiceServer::service(
  self : DdsServiceServer,
) -> @ros_types.RosService {
  self.service
}

///|
/// The service type must describe the same service as this server.
pub async fn[Req, Res] DdsServiceServer::receive_request_for(
  self : DdsServiceServer,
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
      match self.middleware {
        Some(middleware) => middleware.discard_pending_payload_header(identity)
        None => ()
      }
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
pub async fn DdsServiceServer::receive_request(
  self : DdsServiceServer,
) -> Result[(Bytes, @core.SampleIdentity, @socket.Addr), @errors.RosError] {
  match self.ensure_ready() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  match self.middleware {
    Some(middleware) => middleware.receive_request()
    None =>
      Err(
        @errors.RosError::invalid_state(
          "the ROS service server is not initialized",
        ),
      )
  }
}

///|
/// Send a serialized response correlated with the received request.
///
/// This is the low-level raw payload API; prefer `respond_for` with a
/// `RosServiceType`.
pub async fn DdsServiceServer::respond(
  self : DdsServiceServer,
  request_identity : @core.SampleIdentity,
  serialized_response : Bytes,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_ready() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  match self.middleware {
    Some(middleware) =>
      middleware.respond(request_identity, serialized_response)
    None =>
      Err(
        @errors.RosError::invalid_state(
          "the ROS service server is not initialized",
        ),
      )
  }
}

///|
/// The service type must describe the same service as this server.
pub async fn[Req, Res] DdsServiceServer::respond_for(
  self : DdsServiceServer,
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
pub async fn DdsServiceServer::receive_response_control(
  self : DdsServiceServer,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_ready() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  match self.middleware {
    Some(middleware) => middleware.receive_response_control()
    None =>
      Err(
        @errors.RosError::invalid_state(
          "the ROS service server is not initialized",
        ),
      )
  }
}

///|
/// Discard the retained payload header and pending response token for a
/// request without sending a response. A later `respond` for the same token
/// is rejected.
pub fn DdsServiceServer::discard_pending_payload_header(
  self : DdsServiceServer,
  request_identity : @core.SampleIdentity,
) -> Unit {
  match self.middleware {
    Some(middleware) =>
      middleware.discard_pending_payload_header(request_identity)
    None => ()
  }
}

///|
/// Return the number of retained service request payload headers.
pub fn DdsServiceServer::pending_payload_header_count(
  self : DdsServiceServer,
) -> Int32 {
  match self.middleware {
    Some(middleware) => middleware.pending_payload_header_count()
    None => 0
  }
}

///|
/// Return whether a retained service request payload header exists.
pub fn DdsServiceServer::has_pending_payload_header(
  self : DdsServiceServer,
  request_identity : @core.SampleIdentity,
) -> Bool {
  match self.middleware {
    Some(middleware) => middleware.has_pending_payload_header(request_identity)
    None => false
  }
}

///|
/// Process one datagram in direct-socket mode without reading the socket.
/// Dispatcher-owned servers reject this internal entry point; their owner
/// routes datagrams internally.
pub async fn DdsServiceServer::handle_message(
  self : DdsServiceServer,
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
  match self.middleware {
    Some(middleware) => middleware.handle_message(message, source)
    None =>
      Err(
        @errors.RosError::invalid_state(
          "the ROS service server is not initialized",
        ),
      )
  }
}

///|
/// Consume one request retained by the shared-socket dispatcher, if available.
///
/// This is the low-level raw payload API; prefer `take_request_for`.
pub fn DdsServiceServer::take_request(
  self : DdsServiceServer,
) -> Result[(Bytes, @core.SampleIdentity, @socket.Addr)?, @errors.RosError] {
  match self.try_ensure_ready() {
    Err(message) => return Err(message)
    Ok(false) => return Ok(None)
    Ok(true) => ()
  }
  match self.middleware {
    Some(middleware) => middleware.take_request()
    None =>
      Err(
        @errors.RosError::invalid_state(
          "the ROS service server is not initialized",
        ),
      )
  }
}

///|
/// The service type must describe the same service as this server.
pub fn[Req, Res] DdsServiceServer::take_request_for(
  self : DdsServiceServer,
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
      match self.middleware {
        Some(middleware) => middleware.discard_pending_payload_header(identity)
        None => ()
      }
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
) -> Result[DdsServiceClient, @errors.RosError] {
  if self.ensure_usable() is Err(message) {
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
    let client = DdsServiceClient::new_pending(
      self, service, request_writer_id, response_reader_id, wire_format, timeout_ms,
      dispatch,
    )
    client.ownership = Some(ownership)
    Ok(client)
  })
}

///|
/// Create a managed service client that discovers the remote server, allocates
/// local entity IDs, registers its SEDP endpoints transactionally, and infers
/// the remote wire format when `wire_format` is omitted.
///
/// Creation registers the local SEDP endpoints and succeeds without waiting
/// for a discovered peer. The remote server endpoints are resolved on first
/// use (`call`, `request`, `receive_response`, or control receive) using
/// `timeout_ms`; the resolved peer's wire format is inferred when
/// `wire_format` is omitted. The returned client is bound to the participant
/// dispatcher and owns its two local endpoints. Call `close` to unregister
/// them and stop further use. Failed unregister attempts remain owned for
/// retry. Sockets are borrowed from the participant.
pub async fn RosParticipant::create_service_client(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  wire_format? : RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[DdsServiceClient, @errors.RosError] {
  if self.is_context_consumed() {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS participant context was consumed by create_node",
      ),
    )
  }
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
) -> Result[DdsServiceClient, @errors.RosError] {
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
) -> Result[DdsServiceServer, @errors.RosError] {
  if self.ensure_usable() is Err(message) {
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
    let server = DdsServiceServer::new_pending(
      self, service, request_reader_id, response_writer_id, wire_format, timeout_ms,
      dispatch,
    )
    server.ownership = Some(ownership)
    Ok(server)
  })
}

///|
/// Create a managed service server that allocates local entity IDs, registers
/// its SEDP endpoints transactionally, discovers the remote client endpoints,
/// and infers the remote wire format when `wire_format` is omitted.
///
/// Creation registers the local SEDP endpoints and succeeds without waiting
/// for a discovered peer. The remote client endpoints are resolved on first
/// use (`receive_request`, `respond`, or control receive) using `timeout_ms`;
/// `take_request` resolves synchronously when the peer is already in the
/// discovery graph and otherwise returns `Ok(None)`. The returned server is
/// bound to the participant dispatcher and owns its two local endpoints. Call
/// `close` to unregister them and stop further use; failed unregister attempts
/// remain owned for retry. Sockets are borrowed from the participant.
pub async fn RosParticipant::create_service_server(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_type_hash? : String,
  response_type_hash? : String,
  wire_format? : RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[DdsServiceServer, @errors.RosError] {
  if self.is_context_consumed() {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS participant context was consumed by create_node",
      ),
    )
  }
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
) -> Result[DdsServiceServer, @errors.RosError] {
  self.create_service_server(
    service_type.service(),
    request_type_hash=service_type.request_type().type_hash(),
    response_type_hash=service_type.response_type().type_hash(),
    wire_format?,
    timeout_ms~,
  )
}
