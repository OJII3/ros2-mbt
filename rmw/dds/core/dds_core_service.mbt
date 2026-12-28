///|
pub const DDS_CORE_SERVICE_REQUEST_QUEUE_CAPACITY : Int32 = 64

///|
pub const DDS_CORE_SERVICE_RESPONSE_QUEUE_CAPACITY : Int32 = 64

///|
pub const DDS_CORE_SERVICE_ISSUED_REQUEST_CAPACITY : Int32 = 256

///|
pub const DDS_CORE_SERVICE_TOMBSTONE_CAPACITY : Int32 = 256

///|
/// Service payload wire format used by the remote ROS 2 implementation.
priv enum CoreServiceWireFormat {
  DdsRpcInline
  CycloneDdsPayload
}

///|
priv struct CoreServiceTokenData {
  wire_format : CoreServiceWireFormat
  client_id : UInt64
  sequence_number : Int64
  response_guid : @rtps_core.Guid
}

///|
const CORE_SERVICE_TOKEN_MAGIC : Byte = b'\x53'

///|
const CORE_SERVICE_TOKEN_LENGTH : Int32 = 34

///|
fn core_service_wire_format_from_vendor_id(
  vendor_id : @rtps_core.VendorId,
) -> CoreServiceWireFormat {
  if vendor_id == @rtps_core.VendorId::new(1, 16) {
    CycloneDdsPayload
  } else {
    DdsRpcInline
  }
}

///|
fn core_service_payload_client_id(guid : @rtps_core.Guid) -> UInt64 {
  let bytes = guid.to_bytes()
  let mut value = 0UL
  for index in 0..<8 {
    value = value | (bytes[index].to_int().to_uint64() << (index * 8))
  }
  value
}

///|
fn core_service_read_u32_le(input : Bytes, offset : Int32) -> UInt32 {
  input[offset].to_int().reinterpret_as_uint() |
  (input[offset + 1].to_int().reinterpret_as_uint() << 8) |
  (input[offset + 2].to_int().reinterpret_as_uint() << 16) |
  (input[offset + 3].to_int().reinterpret_as_uint() << 24)
}

///|
fn core_service_token_encode(
  wire_format : CoreServiceWireFormat,
  client_id : UInt64,
  sequence_number : Int64,
  response_guid : @rtps_core.Guid,
) -> Bytes {
  let buffer = @buffer.Buffer(capacity=CORE_SERVICE_TOKEN_LENGTH)
  buffer.write_byte(CORE_SERVICE_TOKEN_MAGIC)
  buffer.write_byte(
    match wire_format {
      DdsRpcInline => b'\x00'
      CycloneDdsPayload => b'\x01'
    },
  )
  buffer.write_uint_le((client_id >> 32).to_uint())
  buffer.write_uint_le(client_id.to_uint())
  let sequence = sequence_number.reinterpret_as_uint64()
  buffer.write_uint_le((sequence >> 32).to_uint())
  buffer.write_uint_le(sequence.to_uint())
  buffer.write_bytesview(response_guid.to_bytes())
  buffer.to_bytes()
}

///|
fn core_service_token_decode(
  bytes : Bytes,
) -> Result[CoreServiceTokenData, @errors.RosError] {
  if bytes.length() != CORE_SERVICE_TOKEN_LENGTH {
    return Err(
      @errors.RosError::invalid_argument(
        "the service token has an invalid length",
      ),
    )
  }
  if bytes[0] != CORE_SERVICE_TOKEN_MAGIC {
    return Err(
      @errors.RosError::invalid_argument(
        "the service token has an invalid header",
      ),
    )
  }
  let wire_format = match bytes[1] {
    b'\x00' => DdsRpcInline
    b'\x01' => CycloneDdsPayload
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "the service token has an unknown wire format",
        ),
      )
  }
  let client_high = core_service_read_u32_le(bytes, 2)
  let client_low = core_service_read_u32_le(bytes, 6)
  let client_id = (client_high.to_uint64() << 32) | client_low.to_uint64()
  let sequence_high = core_service_read_u32_le(bytes, 10)
  let sequence_low = core_service_read_u32_le(bytes, 14)
  let sequence_number = ((sequence_high.to_uint64() << 32) |
  sequence_low.to_uint64()).reinterpret_as_int64()
  let response_guid = match
    @rtps_core.Guid::from_bytes(bytes[18:34].to_owned()) {
    Ok(value) => value
    Err(_) =>
      return Err(
        @errors.RosError::invalid_argument(
          "the service token has an invalid response GUID",
        ),
      )
  }
  Ok({ wire_format, client_id, sequence_number, response_guid, })
}

///|
/// Return the request sequence number encoded in an RMW request token, or
/// `None` when the token is malformed.
pub fn request_token_sequence_number(token : @rmw.RequestToken) -> Int64? {
  match core_service_token_decode(token.to_bytes()) {
    Ok(data) => Some(data.sequence_number)
    Err(_) => None
  }
}

///|
fn core_service_optional_type_hash(
  hash : String,
) -> Result[String?, @errors.RosError] {
  if hash == "" {
    Ok(None)
  } else if @names.ros_type_hash_is_valid(hash) {
    Ok(Some(hash))
  } else {
    Err(
      @errors.RosError::invalid_argument(
        "the ROS type hash is not a valid RIHS01 hash: " + hash,
      ),
    )
  }
}

///|
fn core_resolve_service_options(
  options : @rmw.ServiceOptions,
) -> Result[
  (
    @ros_endpoints.RosService,
    @rtps_discovery.SedpQos,
    String?,
    String?,
    String?,
  ),
  @errors.RosError,
] {
  let qos = options.qos()
  let parameters_qos = @rmw.Qos::new(Reliable, Volatile, KeepLast, 1000)
  let qos_without_lifespan = qos.with_lifespan(@rmw.Duration::unspecified())
  if qos_without_lifespan != @rmw.Qos::services_default() &&
    qos_without_lifespan != parameters_qos {
    return Err(
      @errors.RosError::unsupported(
        "only the service default and parameters QoS profiles are supported for services",
      ),
    )
  }
  let sedp_qos = match sedp_qos_from_rmw(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let parts = options.type_name().split("/").collect()
  if parts.length() != 3 {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS service type path must contain package/namespace/type",
      ),
    )
  }
  let service = match
    @ros_endpoints.RosService::from_name(
      options.service_name(),
      parts[0].to_owned(),
      parts[2].to_owned(),
      interface_namespace=parts[1].to_owned(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let request_hash = match
    core_service_optional_type_hash(options.request_type_hash()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_hash = match
    core_service_optional_type_hash(options.response_type_hash()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let service_hash = match
    core_service_optional_type_hash(options.service_type_hash()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((service, sedp_qos, request_hash, response_hash, service_hash))
}

///|
fn core_build_service_local_endpoint(
  service : @ros_endpoints.RosService,
  kind : @rtps_discovery.SedpEndpointKind,
  is_request : Bool,
  endpoint_guid : @rtps_core.Guid,
  sedp_qos : @rtps_discovery.SedpQos,
  type_hash : String?,
  service_type_hash : String?,
  related_guid : @rtps_core.Guid,
  participant_guid : @rtps_core.Guid,
  locators : Array[@rtps_core.Locator],
) -> Result[@rtps_discovery.SedpEndpointData, @errors.RosError] {
  let endpoint = match is_request {
    true =>
      match
        ros_service_request_to_sedp(
          service,
          kind,
          endpoint_guid,
          qos=sedp_qos,
          type_hash?,
          service_type_hash?,
          related_endpoint=related_guid,
        ) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
    false =>
      match
        ros_service_response_to_sedp(
          service,
          kind,
          endpoint_guid,
          qos=sedp_qos,
          type_hash?,
          service_type_hash?,
          related_endpoint=related_guid,
        ) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
  }
  let endpoint = endpoint.with_participant_guid(participant_guid)
  for locator in locators {
    endpoint.add_unicast_locator(locator)
  }
  Ok(endpoint)
}

///|
fn DdsCore::find_service_client_index(self : DdsCore, id : UInt64) -> Int32? {
  self.service_clients.search_by(fn(client) { client.id == id })
}

///|
/// Return the index of a registered service client.
///
/// Closing removes a client, so a closed or never-registered id is unknown and
/// fails with `NotFound`.
fn DdsCore::open_service_client_index(
  self : DdsCore,
  id : UInt64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.find_service_client_index(id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service client is not registered"),
      )
  }
  Ok(index)
}

///|
fn DdsCore::subscription_lifespan_ns(
  self : DdsCore,
  subscription_id : UInt64,
) -> Int64? {
  match
    self.subscriptions.search_by(fn(subscription) {
      subscription.id == subscription_id
    }) {
    Some(index) => self.subscriptions[index].lifespan_ns
    None => None
  }
}

///|
fn DdsCore::find_service_server_index(self : DdsCore, id : UInt64) -> Int32? {
  self.service_servers.search_by(fn(server) { server.id == id })
}

///|
/// Return the index of a registered service server.
///
/// Closing removes a server, so a closed or never-registered id is unknown and
/// fails with `NotFound`.
fn DdsCore::open_service_server_index(
  self : DdsCore,
  id : UInt64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.find_service_server_index(id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service server is not registered"),
      )
  }
  Ok(index)
}

///|
fn DdsCore::find_service_client_index_by_response_subscription(
  self : DdsCore,
  subscription_id : UInt64,
) -> Int32? {
  self.service_clients.search_by(fn(client) {
    client.response_subscription_id == subscription_id
  })
}

///|
fn DdsCore::find_service_server_index_by_request_subscription(
  self : DdsCore,
  subscription_id : UInt64,
) -> Int32? {
  self.service_servers.search_by(fn(server) {
    server.request_subscription_id == subscription_id
  })
}

///|
fn core_service_array_contains(entries : Array[Bytes], value : Bytes) -> Bool {
  for entry in entries {
    if entry == value {
      return true
    }
  }
  false
}

///|
fn core_service_record_tombstone(entries : Array[Bytes], token : Bytes) -> Unit {
  if core_service_array_contains(entries, token) {
    return
  }
  while entries.length() >= DDS_CORE_SERVICE_TOMBSTONE_CAPACITY {
    ignore(entries.remove(0))
  }
  entries.push(token)
}

///|
fn core_service_record_issued_token(
  entries : Array[Bytes],
  token : Bytes,
) -> Unit {
  if core_service_array_contains(entries, token) {
    return
  }
  entries.push(token)
}

///|
fn core_service_find_issued_request(
  client : CoreServiceClient,
  token : Bytes,
) -> Int32? {
  client.issued.search_by(fn(record) { record.token == token })
}

///|
fn core_service_has_queued_response(
  client : CoreServiceClient,
  token : Bytes,
) -> Bool {
  client.responses.any(fn(entry) { entry.token == token })
}

///|
fn DdsCore::service_wire_format_for_publisher(
  self : DdsCore,
  publisher_index : Int32,
) -> CoreServiceWireFormat {
  for target in self.publishers[publisher_index].targets {
    match self.discovery_graph.participant_vendor_id(target.endpoint_guid) {
      Some(vendor) => return core_service_wire_format_from_vendor_id(vendor)
      None => ()
    }
  }
  DdsRpcInline
}

///|
fn DdsCore::service_wire_format_for_reader_target(
  self : DdsCore,
  target : CoreReaderTarget,
) -> CoreServiceWireFormat {
  match self.discovery_graph.participant_vendor_id(target.endpoint_guid) {
    Some(vendor) => core_service_wire_format_from_vendor_id(vendor)
    None => DdsRpcInline
  }
}

///|
/// Register a local service client: a request publisher paired with a response
/// subscription. Both endpoints are announced through SEDP with
/// PID_RELATED_ENTITY_GUID links.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::create_client(
  self : DdsCore,
  options : @rmw.ServiceOptions,
  now_ms : Int64,
) -> Result[UInt64, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let (service, sedp_qos, request_hash, response_hash, service_hash) = match
    core_resolve_service_options(options) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let request_endpoint_id = match self.allocate_endpoint_id(0x03) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_endpoint_id = match self.allocate_endpoint_id(0x04) {
    Ok(value) => value
    Err(message) => {
      self.release_entity_key(request_endpoint_id)
      return Err(message)
    }
  }
  let prefix = self.participant_guid().prefix()
  let request_guid = @rtps_core.Guid::new(prefix, request_endpoint_id)
  let response_guid = @rtps_core.Guid::new(prefix, response_endpoint_id)
  let request_endpoint = match
    core_build_service_local_endpoint(
      service,
      Publication,
      true,
      request_guid,
      sedp_qos,
      request_hash,
      service_hash,
      response_guid,
      self.participant_guid(),
      self.user_locators,
    ) {
    Ok(value) => value
    Err(message) => {
      self.release_entity_key(request_endpoint_id)
      self.release_entity_key(response_endpoint_id)
      return Err(message)
    }
  }
  let response_endpoint = match
    core_build_service_local_endpoint(
      service,
      Subscription,
      false,
      response_guid,
      sedp_qos,
      response_hash,
      service_hash,
      request_guid,
      self.participant_guid(),
      self.user_locators,
    ) {
    Ok(value) => value
    Err(message) => {
      self.release_entity_key(request_endpoint_id)
      self.release_entity_key(response_endpoint_id)
      return Err(message)
    }
  }
  let request_publisher_id = match
    self.register_publisher(
      service.dds_request_name(),
      service.dds_request_type_name(),
      sedp_qos,
      request_hash,
      request_guid,
      true,
      request_endpoint,
      now_ms,
    ) {
    Ok(value) => value
    Err(message) => {
      self.release_entity_key(response_endpoint_id)
      return Err(message)
    }
  }
  let response_subscription_id = match
    self.register_subscription(
      service.dds_response_name(),
      service.dds_response_type_name(),
      sedp_qos,
      response_hash,
      response_guid,
      true,
      ClientResponse,
      response_endpoint,
      now_ms,
    ) {
    Ok(value) => value
    Err(message) => {
      match self.close_publisher(request_publisher_id, now_ms) {
        Ok(_) => ()
        Err(_) => ()
      }
      return Err(message)
    }
  }
  let id = self.allocate_entity_id()
  self.service_clients.push({
    id,
    request_publisher_id,
    response_subscription_id,
    payload_client_id: core_service_payload_client_id(request_guid),
    request_writer_guid: request_guid,
    response_reader_guid: response_guid,
    issued: [],
    consumed: [],
    responses: [],
    matched_count: 0,
  })
  self.emit_service_match_changes()
  Ok(id)
}

///|
/// Register a local service server: a request subscription paired with a
/// response publisher. Both endpoints are announced through SEDP with
/// PID_RELATED_ENTITY_GUID links.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::create_service(
  self : DdsCore,
  options : @rmw.ServiceOptions,
  now_ms : Int64,
) -> Result[UInt64, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let (service, sedp_qos, request_hash, response_hash, service_hash) = match
    core_resolve_service_options(options) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let request_endpoint_id = match self.allocate_endpoint_id(0x04) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_endpoint_id = match self.allocate_endpoint_id(0x03) {
    Ok(value) => value
    Err(message) => {
      self.release_entity_key(request_endpoint_id)
      return Err(message)
    }
  }
  let prefix = self.participant_guid().prefix()
  let request_guid = @rtps_core.Guid::new(prefix, request_endpoint_id)
  let response_guid = @rtps_core.Guid::new(prefix, response_endpoint_id)
  let request_endpoint = match
    core_build_service_local_endpoint(
      service,
      Subscription,
      true,
      request_guid,
      sedp_qos,
      request_hash,
      service_hash,
      response_guid,
      self.participant_guid(),
      self.user_locators,
    ) {
    Ok(value) => value
    Err(message) => {
      self.release_entity_key(request_endpoint_id)
      self.release_entity_key(response_endpoint_id)
      return Err(message)
    }
  }
  let response_endpoint = match
    core_build_service_local_endpoint(
      service,
      Publication,
      false,
      response_guid,
      sedp_qos,
      response_hash,
      service_hash,
      request_guid,
      self.participant_guid(),
      self.user_locators,
    ) {
    Ok(value) => value
    Err(message) => {
      self.release_entity_key(request_endpoint_id)
      self.release_entity_key(response_endpoint_id)
      return Err(message)
    }
  }
  let request_subscription_id = match
    self.register_subscription(
      service.dds_request_name(),
      service.dds_request_type_name(),
      sedp_qos,
      request_hash,
      request_guid,
      true,
      ServerRequest,
      request_endpoint,
      now_ms,
    ) {
    Ok(value) => value
    Err(message) => {
      self.release_entity_key(response_endpoint_id)
      return Err(message)
    }
  }
  let response_publisher_id = match
    self.register_publisher(
      service.dds_response_name(),
      service.dds_response_type_name(),
      sedp_qos,
      response_hash,
      response_guid,
      true,
      response_endpoint,
      now_ms,
    ) {
    Ok(value) => value
    Err(message) => {
      match self.close_subscription(request_subscription_id, now_ms) {
        Ok(_) => ()
        Err(_) => ()
      }
      return Err(message)
    }
  }
  let id = self.allocate_entity_id()
  self.service_servers.push({
    id,
    request_subscription_id,
    response_publisher_id,
    request_reader_guid: request_guid,
    response_writer_guid: response_guid,
    pending_requests: [],
    issued: [],
    responded: [],
    matched_count: 0,
  })
  self.emit_service_match_changes()
  Ok(id)
}

///|
/// Send one service request and return its opaque correlation token.
///
/// A request requires a bidirectionally matched server: both the request
/// publisher and the response subscription must have at least one matched
/// remote target. When either side is unmatched the request is not
/// transmitted, the publisher sequence number does not advance, no token is
/// issued, and `InvalidState` is returned.
///
/// `deadline_ms` is an absolute deadline on the caller's clock. When it is
/// supplied it must be strictly after `now_ms`; a past or current deadline
/// fails with `InvalidArgument` without transmitting, advancing the sequence
/// number, or issuing a token. Expiry is reported by `on_deadline` and a late
/// response is dropped. Omitting it issues a request that never expires; such
/// a token stays outstanding until its response is consumed, the request is
/// cancelled, or the client closes.
///
/// At most `DDS_CORE_SERVICE_ISSUED_REQUEST_CAPACITY` requests may be
/// outstanding at once. When the table is full the request is rejected with
/// `CapacityExceeded` instead of silently evicting an older token.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::request(
  self : DdsCore,
  client_id : UInt64,
  payload : Bytes,
  now_ms : Int64,
  deadline_ms? : Int64,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  self.request_impl(client_id, payload, now_ms, deadline_ms?, true)
}

///|
/// Send one service request without requiring a matched server, returning its
/// opaque correlation token.
///
/// This is the relaxed counterpart of `request` for RMW callers, which accept a
/// request even when no server is matched. The request publisher sequence
/// number still advances and a token is still issued. When the request
/// publisher has no matched remote target the payload is not transmitted; when
/// the response subscription is unmatched no response can arrive for the
/// token. When a bidirectionally matched server exists the request is sent
/// exactly as with `request`.
///
/// Deadline rules, the `CapacityExceeded` limit on outstanding tokens, and all
/// other errors are the same as `request`.
pub fn DdsCore::request_relaxed(
  self : DdsCore,
  client_id : UInt64,
  payload : Bytes,
  now_ms : Int64,
  deadline_ms? : Int64,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  self.request_impl(client_id, payload, now_ms, deadline_ms?, false)
}

///|
fn DdsCore::request_impl(
  self : DdsCore,
  client_id : UInt64,
  payload : Bytes,
  now_ms : Int64,
  deadline_ms? : Int64,
  require_match : Bool,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let index = match self.find_service_client_index(client_id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service client is not registered"),
      )
  }
  let client = self.service_clients[index]
  let publisher_index = match
    self.find_publisher_index(client.request_publisher_id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found(
          "the service request publisher is not registered",
        ),
      )
  }
  let publisher = self.publishers[publisher_index]
  match deadline_ms {
    Some(deadline) if deadline <= now_ms =>
      return Err(
        @errors.RosError::invalid_argument(
          "the service request deadline must be in the future",
        ),
      )
    _ => ()
  }
  let response_subscription_index = match
    self.find_subscription_index(client.response_subscription_id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_state(
          "the service request requires a matched server on both endpoints",
        ),
      )
  }
  let response_subscription = self.subscriptions[response_subscription_index]
  if require_match &&
    (
      publisher.targets.length() == 0 ||
      response_subscription.targets.length() == 0
    ) {
    return Err(
      @errors.RosError::invalid_state(
        "the service request requires a matched server on both endpoints",
      ),
    )
  }
  if client.issued.length() >= DDS_CORE_SERVICE_ISSUED_REQUEST_CAPACITY {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS service client issued request table is full",
      ),
    )
  }
  let wire_format = self.service_wire_format_for_publisher(publisher_index)
  let sequence_number = publisher.next_sequence_number
  let (wire_payload, related) = match wire_format {
    DdsRpcInline => {
      let related = @rtps_core.SampleIdentity::unknown_sequence(
        client.response_reader_guid,
      )
      (payload, Some(related))
    }
    CycloneDdsPayload => {
      let header = @ros_endpoints.RosServicePayloadHeader::new(
        client.payload_client_id,
        sequence_number,
      )
      let wrapped = match header.to_cdr_payload(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      (wrapped, None)
    }
  }
  let used_sequence = match
    self.publish_at(
      client.request_publisher_id,
      wire_payload,
      now_ms,
      related_sample_identity?=related,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let token = core_service_token_encode(
    wire_format,
    client.payload_client_id,
    used_sequence,
    client.response_reader_guid,
  )
  client.issued.push({ token, deadline_ms, expired: false, })
  Ok(@rmw.RequestToken::new(token))
}

///|
/// Take a matching service response without blocking.
///
/// Unknown or malformed tokens fail with `InvalidArgument`; a token whose
/// response was already consumed fails with `InvalidState`; a cancelled token
/// fails with `InvalidArgument`; an issued token with no response yet returns
/// `Ok(None)`.
///
/// A response that arrived before the request deadline is returned even when
/// the deadline has since passed. Otherwise, when the request has expired or
/// `now_ms` reached its deadline, the token is removed and `Timeout` is
/// returned. Once `Timeout` has been returned, the expired token is released;
/// later calls with that token fail with `InvalidArgument`.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::take_response_now(
  self : DdsCore,
  client_id : UInt64,
  token : @rmw.RequestToken,
  now_ms : Int64,
) -> Result[Bytes?, @errors.RosError] {
  match self.take_response_now_with_info(client_id, token, now_ms) {
    Ok(Some(response)) => Ok(Some(response.payload))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Error, expiry, and token-consumption behavior are the same as
/// `take_response_now`.
pub fn DdsCore::take_response_now_with_info(
  self : DdsCore,
  client_id : UInt64,
  token : @rmw.RequestToken,
  now_ms : Int64,
) -> Result[ServiceResponse?, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let index = match self.find_service_client_index(client_id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service client is not registered"),
      )
  }
  let client = self.service_clients[index]
  ignore(core_prune_client_responses(client, now_ms))
  let token_bytes = token.to_bytes()
  let token_data = match core_service_token_decode(token_bytes) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if core_service_array_contains(client.consumed, token_bytes) {
    return Err(
      @errors.RosError::invalid_state(
        "the service response token has already been consumed",
      ),
    )
  }
  let issued_index = match
    core_service_find_issued_request(client, token_bytes) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_argument(
          "the service response token does not belong to this service client",
        ),
      )
  }
  match client.responses.search_by(fn(entry) { entry.token == token_bytes }) {
    Some(response_index) => {
      let response = client.responses.remove(response_index)
      ignore(client.issued.remove(issued_index))
      core_service_record_tombstone(client.consumed, token_bytes)
      Ok(
        Some({
          payload: response.payload,
          request_id: RequestId::new(
            client.request_writer_guid,
            token_data.sequence_number,
          ),
          sample_info: response.info,
        }),
      )
    }
    None => {
      let record = client.issued[issued_index]
      let deadline_passed = match record.deadline_ms {
        Some(deadline) => now_ms >= deadline
        None => false
      }
      if record.expired || deadline_passed {
        if !record.expired {
          record.expired = true
          self.events.push(RequestExpired(client.id, token))
        }
        ignore(client.issued.remove(issued_index))
        return Err(
          @errors.RosError::timeout(
            "the service request expired before a response arrived",
          ),
        )
      }
      Ok(None)
    }
  }
}

///|
/// Cancel an outstanding service request.
///
/// The token is removed from the issued request table and any buffered
/// response for it is discarded. Cancelling is idempotent: cancelling an
/// already consumed, expired, cancelled, or unknown well-formed token succeeds
/// without changing state. A malformed token fails with `InvalidArgument`.
pub fn DdsCore::cancel_request(
  self : DdsCore,
  client_id : UInt64,
  token : @rmw.RequestToken,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let index = match self.find_service_client_index(client_id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service client is not registered"),
      )
  }
  let client = self.service_clients[index]
  let token_bytes = token.to_bytes()
  match core_service_token_decode(token_bytes) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  match core_service_find_issued_request(client, token_bytes) {
    Some(issued_index) => ignore(client.issued.remove(issued_index))
    None => ()
  }
  match client.responses.search_by(fn(entry) { entry.token == token_bytes }) {
    Some(response_index) => ignore(client.responses.remove(response_index))
    None => ()
  }
  Ok(())
}

///|
/// Take one pending service request without blocking.
///
/// `now_ms` is the caller's current time in milliseconds, used to discard
/// requests whose lifespan elapsed. The core keeps no clock, so the value is
/// used for this call only and must be monotonic with the times passed to
/// other calls.
pub fn DdsCore::take_request_now(
  self : DdsCore,
  service_id : UInt64,
  now_ms : Int64,
) -> Result[@rmw.ServiceRequest?, @errors.RosError] {
  match self.take_request_now_with_info(service_id, now_ms) {
    Ok(Some(sample)) => Ok(Some(sample.request))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Take the oldest unexpired pending request at `now_ms`.
///
/// Errors match `take_request_now`; requests whose lifespan elapsed at
/// `now_ms` are discarded.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::take_request_now_with_info(
  self : DdsCore,
  service_id : UInt64,
  now_ms : Int64,
) -> Result[ServiceRequestSample?, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let index = match self.find_service_server_index(service_id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service server is not registered"),
      )
  }
  let server = self.service_servers[index]
  ignore(core_prune_server_requests(server, now_ms))
  if server.pending_requests.length() == 0 {
    return Ok(None)
  }
  let request = server.pending_requests.remove(0)
  Ok(
    Some({
      request: @rmw.ServiceRequest::new(
        request.payload,
        @rmw.RequestToken::new(request.token),
      ),
      info: request.info,
    }),
  )
}

///|
/// Release a service request that will not be answered.
///
/// The token is removed from the server's issued table and from the pending
/// request queue if it was not taken yet. Discarding is idempotent: discarding
/// an already responded, discarded, or unknown well-formed token succeeds
/// without changing state. A malformed token fails with `InvalidArgument`.
pub fn DdsCore::discard_request(
  self : DdsCore,
  service_id : UInt64,
  request : @rmw.ServiceRequest,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let index = match self.find_service_server_index(service_id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service server is not registered"),
      )
  }
  let server = self.service_servers[index]
  let token_bytes = request.token().to_bytes()
  match core_service_token_decode(token_bytes) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  match server.issued.search_by(fn(entry) { entry == token_bytes }) {
    Some(issued_index) => ignore(server.issued.remove(issued_index))
    None => ()
  }
  let mut pending_index = 0
  while pending_index < server.pending_requests.length() {
    if server.pending_requests[pending_index].token == token_bytes {
      ignore(server.pending_requests.remove(pending_index))
    } else {
      pending_index += 1
    }
  }
  Ok(())
}

///|
/// Send one service response for a previously taken request.
///
/// The same request can be responded to once. A duplicate response fails with
/// `InvalidState`, as does responding while the server has no bidirectionally
/// matched client; a token that was never issued by this server fails with
/// `InvalidArgument`.
///
/// `now_ms` is the caller's current time in milliseconds and becomes the
/// source timestamp of the response sample. The core keeps no clock, so the
/// value is used for this call only and must be monotonic with the times
/// passed to other calls.
pub fn DdsCore::respond(
  self : DdsCore,
  service_id : UInt64,
  request : @rmw.ServiceRequest,
  payload : Bytes,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let index = match self.find_service_server_index(service_id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service server is not registered"),
      )
  }
  let server = self.service_servers[index]
  let token_bytes = request.token().to_bytes()
  if core_service_array_contains(server.responded, token_bytes) {
    return Err(
      @errors.RosError::invalid_state(
        "the service request token has already been responded to",
      ),
    )
  }
  if !core_service_array_contains(server.issued, token_bytes) {
    return Err(
      @errors.RosError::invalid_argument("the service request token is unknown"),
    )
  }
  let token_data = match core_service_token_decode(token_bytes) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match self.find_publisher_index(server.response_publisher_id) {
    Some(_) => ()
    None =>
      return Err(
        @errors.RosError::not_found(
          "the service response publisher is not registered",
        ),
      )
  }
  if self.service_matched_client_count_for(server) == 0 {
    return Err(
      @errors.RosError::invalid_state(
        "the service response requires a matched client on both endpoints",
      ),
    )
  }
  match token_data.wire_format {
    DdsRpcInline => {
      let related = match
        @rtps_core.SampleIdentity::new(
          token_data.response_guid,
          token_data.sequence_number,
        ) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      match
        self.publish_at(
          server.response_publisher_id,
          payload,
          now_ms,
          related_sample_identity=related,
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
    CycloneDdsPayload => {
      let header = @ros_endpoints.RosServicePayloadHeader::new(
        token_data.client_id,
        token_data.sequence_number,
      )
      let wrapped = match header.to_cdr_payload(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      match self.publish_at(server.response_publisher_id, wrapped, now_ms) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
  }
  match server.issued.search_by(fn(entry) { entry == token_bytes }) {
    Some(issued_index) => ignore(server.issued.remove(issued_index))
    None => ()
  }
  core_service_record_tombstone(server.responded, token_bytes)
  Ok(())
}

///|
/// Close a service client and dispose its request/response endpoints.
///
/// The client is then removed and its id returned to the free list, so closing
/// it again, or any other call with this id, fails with `NotFound`.
///
/// `now_ms` is the caller's current time in milliseconds, used for the
/// `ros_discovery_info` notifications of the endpoint removals. The core keeps
/// no clock, so a removal is always reported at the time of the closing call.
pub fn DdsCore::close_client(
  self : DdsCore,
  id : UInt64,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  let index = match self.find_service_client_index(id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service client is not registered"),
      )
  }
  let client = self.service_clients[index]
  let mut first_error : @errors.RosError? = None
  match self.close_publisher(client.request_publisher_id, now_ms) {
    Ok(_) => ()
    Err(message) =>
      match first_error {
        None => first_error = Some(message)
        Some(_) => ()
      }
  }
  match self.close_subscription(client.response_subscription_id, now_ms) {
    Ok(_) => ()
    Err(message) =>
      match first_error {
        None => first_error = Some(message)
        Some(_) => ()
      }
  }
  self.discard_service_client(id)
  match first_error {
    Some(message) => Err(message)
    None => Ok(())
  }
}

///|
/// Close a service server and dispose its request/response endpoints.
///
/// The server is then removed and its id returned to the free list, so closing
/// it again, or any other call with this id, fails with `NotFound`.
///
/// `now_ms` is the caller's current time in milliseconds, used for the
/// `ros_discovery_info` notifications of the endpoint removals. The core keeps
/// no clock, so a removal is always reported at the time of the closing call.
pub fn DdsCore::close_service(
  self : DdsCore,
  id : UInt64,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  let index = match self.find_service_server_index(id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service server is not registered"),
      )
  }
  let server = self.service_servers[index]
  let mut first_error : @errors.RosError? = None
  match self.close_subscription(server.request_subscription_id, now_ms) {
    Ok(_) => ()
    Err(message) =>
      match first_error {
        None => first_error = Some(message)
        Some(_) => ()
      }
  }
  match self.close_publisher(server.response_publisher_id, now_ms) {
    Ok(_) => ()
    Err(message) =>
      match first_error {
        None => first_error = Some(message)
        Some(_) => ()
      }
  }
  self.discard_service_server(id)
  match first_error {
    Some(message) => Err(message)
    None => Ok(())
  }
}

///|
/// Remove a service client from the registry and return its id to the free
/// list. The client's own endpoints are released by closing them.
fn DdsCore::discard_service_client(self : DdsCore, id : UInt64) -> Unit {
  match self.find_service_client_index(id) {
    Some(index) => {
      let client = self.service_clients.remove(index)
      self.release_entity_id(client.id)
    }
    None => ()
  }
}

///|
/// Remove a service server from the registry and return its id to the free
/// list. The server's own endpoints are released by closing them.
fn DdsCore::discard_service_server(self : DdsCore, id : UInt64) -> Unit {
  match self.find_service_server_index(id) {
    Some(index) => {
      let server = self.service_servers.remove(index)
      self.release_entity_id(server.id)
    }
    None => ()
  }
}

///|
/// Return the number of unexpired pending requests at `now_ms`.
/// A closed or unknown service server id fails with `NotFound`.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::service_pending_request_count(
  self : DdsCore,
  id : UInt64,
  now_ms : Int64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.open_service_server_index(id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let server = self.service_servers[index]
  ignore(core_prune_server_requests(server, now_ms))
  Ok(server.pending_requests.length())
}

///|
/// Return the number of unexpired pending responses at `now_ms`.
/// A closed or unknown service client id fails with `NotFound`.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::client_pending_response_count(
  self : DdsCore,
  id : UInt64,
  now_ms : Int64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.open_service_client_index(id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let client = self.service_clients[index]
  ignore(core_prune_client_responses(client, now_ms))
  Ok(client.responses.length())
}

///|
/// Return the number of matched remote service servers. A closed or unknown
/// service client id fails with `NotFound`.
pub fn DdsCore::client_matched_server_count(
  self : DdsCore,
  id : UInt64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.open_service_client_index(id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(self.client_matched_server_count_for(self.service_clients[index]))
}

///|
fn DdsCore::client_matched_server_count_for(
  self : DdsCore,
  client : CoreServiceClient,
) -> Int32 {
  let request_count = match
    self.find_publisher_index(client.request_publisher_id) {
    Some(publisher_index) => self.publishers[publisher_index].targets.length()
    None => 0
  }
  let response_count = match
    self.find_subscription_index(client.response_subscription_id) {
    Some(subscription_index) =>
      self.subscriptions[subscription_index].targets.length()
    None => 0
  }
  request_count.min(response_count)
}

///|

///|
/// Return the number of matched remote service clients. A closed or unknown
/// service server id fails with `NotFound`.
pub fn DdsCore::service_matched_client_count(
  self : DdsCore,
  id : UInt64,
) -> Result[Int32, @errors.RosError] {
  let index = match self.open_service_server_index(id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(self.service_matched_client_count_for(self.service_servers[index]))
}

///|
fn DdsCore::service_matched_client_count_for(
  self : DdsCore,
  server : CoreServiceServer,
) -> Int32 {
  let request_count = match
    self.find_subscription_index(server.request_subscription_id) {
    Some(subscription_index) =>
      self.subscriptions[subscription_index].targets.length()
    None => 0
  }
  let response_count = match
    self.find_publisher_index(server.response_publisher_id) {
    Some(publisher_index) => self.publishers[publisher_index].targets.length()
    None => 0
  }
  request_count.min(response_count)
}

///|
fn DdsCore::emit_service_match_changes(self : DdsCore) -> Unit {
  for client in self.service_clients {
    let count = self.client_matched_server_count_for(client)
    if count != client.matched_count {
      client.matched_count = count
      self.events.push(Matched(client.id, count))
    }
  }
  for server in self.service_servers {
    let count = self.service_matched_client_count_for(server)
    if count != server.matched_count {
      server.matched_count = count
      self.events.push(Matched(server.id, count))
    }
  }
}

///|
/// The client GID reported by ROS graph discovery.
pub fn DdsCore::client_request_writer_gid(
  self : DdsCore,
  id : UInt64,
) -> Result[@rtps_core.Guid, @errors.RosError] {
  let index = match self.find_service_client_index(id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service client is not registered"),
      )
  }
  Ok(self.service_clients[index].request_writer_guid)
}

///|
pub fn DdsCore::client_response_reader_gid(
  self : DdsCore,
  id : UInt64,
) -> Result[@rtps_core.Guid, @errors.RosError] {
  let index = match self.find_service_client_index(id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service client is not registered"),
      )
  }
  Ok(self.service_clients[index].response_reader_guid)
}

///|
pub fn DdsCore::service_response_writer_gid(
  self : DdsCore,
  id : UInt64,
) -> Result[@rtps_core.Guid, @errors.RosError] {
  let index = match self.find_service_server_index(id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service server is not registered"),
      )
  }
  Ok(self.service_servers[index].response_writer_guid)
}

///|
pub fn DdsCore::service_request_reader_gid(
  self : DdsCore,
  id : UInt64,
) -> Result[@rtps_core.Guid, @errors.RosError] {
  let index = match self.find_service_server_index(id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the service server is not registered"),
      )
  }
  Ok(self.service_servers[index].request_reader_guid)
}

///|
fn core_service_response_payload_for_token(
  token : CoreServiceTokenData,
  data : @rtps_core.DataSubmessage,
) -> Bytes? {
  match token.wire_format {
    DdsRpcInline =>
      match data.related_sample_identity() {
        Ok(Some(related)) =>
          match
            @rtps_core.SampleIdentity::new(
              token.response_guid,
              token.sequence_number,
            ) {
            Ok(expected) =>
              if related == expected {
                Some(data.serialized_payload())
              } else {
                None
              }
            Err(_) => None
          }
        _ => None
      }
    CycloneDdsPayload =>
      match
        @ros_endpoints.ros_service_payload_from_cdr(data.serialized_payload()) {
        Ok((header, body)) =>
          if header.client_id() == token.client_id &&
            header.sequence_number() == token.sequence_number {
            Some(body)
          } else {
            None
          }
        Err(_) => None
      }
  }
}

///|
fn DdsCore::handle_service_client_response(
  self : DdsCore,
  client_index : Int32,
  target : CoreReaderTarget,
  data : @rtps_core.DataSubmessage,
  source_timestamp_ns : Int64,
  now_ms : Int64,
) -> Unit {
  let client = self.service_clients[client_index]
  let expires_at_ns = core_source_expires_at_ns(
    source_timestamp_ns,
    self.subscription_lifespan_ns(client.response_subscription_id),
  )
  if core_expired_at(expires_at_ns, now_ms) {
    return
  }
  ignore(core_prune_client_responses(client, now_ms))
  let mut matched_token : Bytes? = None
  let mut matched_payload : Bytes? = None
  for index in 0..<client.issued.length() {
    let record = client.issued[index]
    let token = match core_service_token_decode(record.token) {
      Ok(value) => value
      Err(_) => continue
    }
    match core_service_response_payload_for_token(token, data) {
      Some(payload) => {
        matched_token = Some(record.token)
        matched_payload = Some(payload)
        break
      }
      None => ()
    }
  }
  let token_bytes = match matched_token {
    Some(value) => value
    None => return
  }
  let payload = match matched_payload {
    Some(value) => value
    None => return
  }
  if client.responses.any(fn(entry) { entry.token == token_bytes }) {
    return
  }
  let issued_index = match
    core_service_find_issued_request(client, token_bytes) {
    Some(value) => value
    None => return
  }
  let record = client.issued[issued_index]
  let deadline_passed = match record.deadline_ms {
    Some(deadline) => now_ms >= deadline
    None => false
  }
  if record.expired || deadline_passed {
    self.events.push(
      LateResponseDropped(client.id, @rmw.RequestToken::new(token_bytes)),
    )
    return
  }
  if client.responses.length() >= DDS_CORE_SERVICE_RESPONSE_QUEUE_CAPACITY {
    self.emit_endpoint_error(
      client.id,
      @errors.RosError::capacity_exceeded(
        "the ROS service client response queue is full",
      ),
    )
    return
  }
  let info = core_sample_info(
    data,
    target,
    source_timestamp_ns,
    now_ms * 1_000_000L,
  )
  client.responses.push({ token: token_bytes, payload, info, expires_at_ns, })
  self.events.push(
    ResponseAvailable(client.id, @rmw.RequestToken::new(token_bytes)),
  )
}

///|
fn DdsCore::handle_service_server_request(
  self : DdsCore,
  server_index : Int32,
  target : CoreReaderTarget,
  data : @rtps_core.DataSubmessage,
  source_timestamp_ns : Int64,
  now_ms : Int64,
) -> Unit {
  let server = self.service_servers[server_index]
  let expires_at_ns = core_source_expires_at_ns(
    source_timestamp_ns,
    self.subscription_lifespan_ns(server.request_subscription_id),
  )
  if core_expired_at(expires_at_ns, now_ms) {
    return
  }
  ignore(core_prune_server_requests(server, now_ms))
  let wire_format = self.service_wire_format_for_reader_target(target)
  let identity = match data.sample_identity(target.endpoint_guid.prefix()) {
    Ok(value) => value
    Err(message) => {
      self.emit_endpoint_error(server.id, message)
      return
    }
  }
  let response_guid = match data.related_sample_identity() {
    Ok(Some(related)) => related.writer_guid()
    _ => identity.writer_guid()
  }
  let (payload, client_id, sequence_number) = match wire_format {
    DdsRpcInline =>
      (
        data.serialized_payload(),
        core_service_payload_client_id(identity.writer_guid()),
        identity.sequence_number(),
      )
    CycloneDdsPayload => {
      let (header, body) = match
        @ros_endpoints.ros_service_payload_from_cdr(data.serialized_payload()) {
        Ok(value) => value
        Err(message) => {
          self.emit_endpoint_error(server.id, message)
          return
        }
      }
      (body, header.client_id(), header.sequence_number())
    }
  }
  if server.pending_requests.length() >= DDS_CORE_SERVICE_REQUEST_QUEUE_CAPACITY {
    self.emit_endpoint_error(
      server.id,
      @errors.RosError::capacity_exceeded(
        "the ROS service server request queue is full",
      ),
    )
    return
  }
  let token = core_service_token_encode(
    wire_format, client_id, sequence_number, response_guid,
  )
  if core_service_array_contains(server.issued, token) ||
    core_service_array_contains(server.responded, token) {
    return
  }
  if server.issued.length() >= DDS_CORE_SERVICE_ISSUED_REQUEST_CAPACITY {
    self.emit_endpoint_error(
      server.id,
      @errors.RosError::capacity_exceeded(
        "the ROS service server issued request table is full",
      ),
    )
    return
  }
  core_service_record_issued_token(server.issued, token)
  let info = SampleInfo::new(
    identity.writer_guid(),
    sequence_number,
    source_timestamp_ns,
    now_ms * 1_000_000L,
  )
  server.pending_requests.push({ payload, token, info, expires_at_ns, })
  self.events.push(RequestAvailable(server.id))
}
