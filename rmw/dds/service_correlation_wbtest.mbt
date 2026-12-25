///|
fn service_correlation_prefix(first : Byte, second : Byte) -> @core.GuidPrefix {
  @core.GuidPrefix::from_array([first, second, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]).unwrap()
}

///|
fn service_correlation_vendor() -> @core.VendorId {
  @core.VendorId::new(1, 15)
}

///|
fn service_correlation_server_config(
  local_prefix : @core.GuidPrefix,
  remote_prefix : @core.GuidPrefix,
  socket : @wire.Udp,
  response_locator : @core.Locator,
  request_locator : @core.Locator,
) -> RosServiceServerConfig {
  let service = @ros_types.RosService::from_name(
    "/service_correlation", "test_pkg", "Test",
  ).unwrap()
  let local_request_reader_id = @core.EntityId::new(b"srq", 0xC7).unwrap()
  let local_response_writer_id = @core.EntityId::new(b"srs", 0xC2).unwrap()
  let remote_request_writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let remote_response_reader_id = @core.EntityId::new(b"crs", 0xC7).unwrap()
  let request_publication = @dds_core.ros_service_request_to_sedp(
    service,
    Publication,
    @core.Guid::new(remote_prefix, remote_request_writer_id),
    related_endpoint=@core.Guid::new(remote_prefix, remote_response_reader_id),
  ).unwrap()
  request_publication.add_unicast_locator(request_locator)
  let response_subscription = @dds_core.ros_service_response_to_sedp(
    service,
    Subscription,
    @core.Guid::new(remote_prefix, remote_response_reader_id),
    related_endpoint=@core.Guid::new(remote_prefix, remote_request_writer_id),
  ).unwrap()
  response_subscription.add_unicast_locator(response_locator)
  {
    service,
    request_socket: socket,
    response_socket: socket,
    guid_prefix: local_prefix,
    vendor_id: service_correlation_vendor(),
    request_reader_id: local_request_reader_id,
    request_publication,
    response_writer_id: local_response_writer_id,
    response_subscription,
    first_response_sequence_number: 1L,
  }
}

///|
fn service_correlation_body(value : Int64) -> Bytes {
  let writer = @cdr.Writer::new()
  writer.write_i64(value)
  writer.to_bytes()
}

///|
fn service_correlation_request_message(
  config : RosServiceServerConfig,
  remote_prefix : @core.GuidPrefix,
  writer_id : @core.EntityId,
  sequence : Int64,
  client_id : UInt64,
  header_sequence : Int64,
  body_value : Int64,
) -> @core.Message {
  let header = @ros_types.RosServicePayloadHeader::new(
    client_id, header_sequence,
  )
  let payload = header
    .to_cdr_payload(service_correlation_body(body_value))
    .unwrap()
  @core.DataSubmessage::new(
    config.request_reader_id,
    writer_id,
    sequence,
    payload,
  ).to_message(remote_prefix, service_correlation_vendor())
}

///|
async fn service_correlation_receive_responses(
  receiver : @wire.Udp,
  count : Int32,
) -> Array[(UInt64, Int64, Bytes)] {
  let responses : Array[(UInt64, Int64, Bytes)] = []
  while responses.length() < count {
    let (message, _) = @async.with_timeout(2000, () => {
      @wire.receive_rtps_message(receiver)
    }).unwrap()
    for submessage in message.submessages() {
      if submessage.id() != Data {
        continue
      }
      let data = @core.DataSubmessage::from_submessage(submessage).unwrap()
      let (header, body) = match
        @ros_types.ros_service_payload_from_cdr(data.serialized_payload()) {
        Ok(value) => value
        Err(_) => continue
      }
      responses.push((header.client_id(), header.sequence_number(), body))
    }
  }
  responses
}

///|
async fn service_correlation_exercise(dispatched : Bool) -> Unit {
  let local_prefix = service_correlation_prefix(0, 1)
  let remote_prefix = service_correlation_prefix(11, 10)
  let server_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_socket.close()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let config = service_correlation_server_config(
    local_prefix,
    remote_prefix,
    server_socket,
    receiver.local_unicast_locator().unwrap(),
    sender.local_unicast_locator().unwrap(),
  )
  let writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let message1 = service_correlation_request_message(
    config, remote_prefix, writer_id, 1L, 1111UL, 101L, 1L,
  )
  let message2 = service_correlation_request_message(
    config, remote_prefix, writer_id, 2L, 2222UL, 202L, 2L,
  )
  let source = sender.local_addr()
  let server = if dispatched {
    let dispatcher = RosEndpointDispatcher::new()
    let server = DdsServiceServer::new_with_dispatch(
      config,
      CycloneDdsPayload,
      Dispatched(dispatcher, None),
    ).unwrap()
    dispatcher.dispatch(message1, source).unwrap()
    dispatcher.dispatch(message2, source).unwrap()
    server
  } else {
    let server = DdsServiceServer::new(config, wire_format=CycloneDdsPayload).unwrap()
    server.handle_message(message1, source).unwrap()
    server.handle_message(message2, source).unwrap()
    server
  }
  let (payload1, identity1, _) = server.take_request().unwrap().unwrap()
  let (payload2, identity2, _) = server.take_request().unwrap().unwrap()
  assert_eq(payload1, service_correlation_body(1L))
  assert_eq(payload2, service_correlation_body(2L))
  assert_true(identity1 != identity2)
  server.respond(identity1, service_correlation_body(11L)).unwrap()
  server.respond(identity2, service_correlation_body(22L)).unwrap()
  let responses = service_correlation_receive_responses(receiver, 2)
  let mut matched1 = false
  let mut matched2 = false
  for response in responses {
    let (client_id, header_sequence, body) = response
    if body == service_correlation_body(11L) {
      assert_eq(client_id, 1111UL)
      assert_eq(header_sequence, 101L)
      matched1 = true
    } else if body == service_correlation_body(22L) {
      assert_eq(client_id, 2222UL)
      assert_eq(header_sequence, 202L)
      matched2 = true
    }
  }
  assert_true(matched1)
  assert_true(matched2)
}

///|
async test "direct CycloneDdsPayload service server correlates each retained request header" {
  service_correlation_exercise(false)
}

///|
async test "dispatched CycloneDdsPayload service server correlates each retained request header" {
  service_correlation_exercise(true)
}

///|
async test "CycloneDdsPayload service server retries with retained header after write failure" {
  let local_prefix = service_correlation_prefix(0, 1)
  let remote_prefix = service_correlation_prefix(11, 10)
  let server_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_socket.close()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let config = service_correlation_server_config(
    local_prefix,
    remote_prefix,
    server_socket,
    receiver.local_unicast_locator().unwrap(),
    sender.local_unicast_locator().unwrap(),
  )
  let writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let message = service_correlation_request_message(
    config, remote_prefix, writer_id, 1L, 4444UL, 404L, 7L,
  )
  let server = DdsServiceServer::new(config, wire_format=CycloneDdsPayload).unwrap()
  server.handle_message(message, sender.local_addr()).unwrap()
  let (payload, identity, _) = server.take_request().unwrap().unwrap()
  assert_eq(payload, service_correlation_body(7L))
  server.middleware.unwrap().response_writer
  .set_keep_all_history_limits(1, 1)
  .unwrap()
  match server.respond(identity, service_correlation_body(17L)) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected the response write to fail")
  }
  assert_eq(server.middleware.unwrap().pending_payload_headers.length(), 1)
  server.middleware.unwrap().response_writer
  .set_keep_all_history_limits(64, 1024 * 1024)
  .unwrap()
  server.respond(identity, service_correlation_body(17L)).unwrap()
  assert_eq(server.middleware.unwrap().pending_payload_headers.length(), 0)
  let responses = service_correlation_receive_responses(receiver, 1)
  let (client_id, header_sequence, body) = responses[0]
  assert_eq(client_id, 4444UL)
  assert_eq(header_sequence, 404L)
  assert_eq(body, service_correlation_body(17L))
  server.close().unwrap()
}

///|
async test "CycloneDdsPayload service server responds out of order without losing headers" {
  let local_prefix = service_correlation_prefix(0, 1)
  let remote_prefix = service_correlation_prefix(11, 10)
  let server_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_socket.close()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let config = service_correlation_server_config(
    local_prefix,
    remote_prefix,
    server_socket,
    receiver.local_unicast_locator().unwrap(),
    sender.local_unicast_locator().unwrap(),
  )
  let writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let source = sender.local_addr()
  let message1 = service_correlation_request_message(
    config, remote_prefix, writer_id, 1L, 1111UL, 101L, 1L,
  )
  let message2 = service_correlation_request_message(
    config, remote_prefix, writer_id, 2L, 2222UL, 202L, 2L,
  )
  let server = DdsServiceServer::new(config, wire_format=CycloneDdsPayload).unwrap()
  server.handle_message(message1, source).unwrap()
  server.handle_message(message2, source).unwrap()
  let (_, identity1, _) = server.take_request().unwrap().unwrap()
  let (_, identity2, _) = server.take_request().unwrap().unwrap()
  assert_eq(server.middleware.unwrap().pending_payload_headers.length(), 2)
  server.respond(identity2, service_correlation_body(22L)).unwrap()
  assert_eq(server.middleware.unwrap().pending_payload_headers.length(), 1)
  assert_true(
    server.middleware.unwrap().pending_payload_header(identity2) is None,
  )
  assert_true(
    server.middleware.unwrap().pending_payload_header(identity1) is Some(_),
  )
  server.respond(identity1, service_correlation_body(11L)).unwrap()
  assert_eq(server.middleware.unwrap().pending_payload_headers.length(), 0)
  let responses = service_correlation_receive_responses(receiver, 2)
  let mut matched1 = false
  let mut matched2 = false
  for response in responses {
    let (client_id, header_sequence, body) = response
    if body == service_correlation_body(11L) {
      assert_eq(client_id, 1111UL)
      assert_eq(header_sequence, 101L)
      matched1 = true
    } else if body == service_correlation_body(22L) {
      assert_eq(client_id, 2222UL)
      assert_eq(header_sequence, 202L)
      matched2 = true
    }
  }
  assert_true(matched1)
  assert_true(matched2)
  server.close().unwrap()
}

///|
async test "CycloneDdsPayload service server bounds and evicts retained request headers" {
  let local_prefix = service_correlation_prefix(0, 1)
  let remote_prefix = service_correlation_prefix(11, 10)
  let server_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_socket.close()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let config = service_correlation_server_config(
    local_prefix,
    remote_prefix,
    server_socket,
    receiver.local_unicast_locator().unwrap(),
    sender.local_unicast_locator().unwrap(),
  )
  let writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let source = sender.local_addr()
  let server = DdsServiceServer::new(config, wire_format=CycloneDdsPayload).unwrap()
  let identities : Array[@core.SampleIdentity] = []
  let total = ROS_SERVICE_REQUEST_QUEUE_CAPACITY + 5
  for index in 0..<total {
    let message = service_correlation_request_message(
      config,
      remote_prefix,
      writer_id,
      (index + 1).to_int64(),
      1000UL + index.to_uint64(),
      100L + index.to_int64(),
      index.to_int64(),
    )
    server.handle_message(message, source).unwrap()
    let (_, identity, _) = server.take_request().unwrap().unwrap()
    identities.push(identity)
  }
  assert_eq(
    server.middleware.unwrap().pending_payload_headers.length(),
    ROS_SERVICE_REQUEST_QUEUE_CAPACITY,
  )
  assert_true(
    server.middleware.unwrap().pending_payload_header(identities[0]) is None,
  )
  assert_eq(
    server.middleware.unwrap().issued_requests.length(),
    ROS_SERVICE_REQUEST_QUEUE_CAPACITY,
  )
  assert_true(
    server.middleware.unwrap().find_issued_request(identities[0]) is None,
  )
  let latest_index = total - 1
  assert_true(
    server.middleware.unwrap().pending_payload_header(identities[latest_index])
    is Some(_),
  )
  server
  .respond(identities[latest_index], service_correlation_body(999L))
  .unwrap()
  assert_true(
    server.middleware.unwrap().pending_payload_header(identities[latest_index])
    is None,
  )
  let responses = service_correlation_receive_responses(receiver, 1)
  let (client_id, header_sequence, body) = responses[0]
  assert_eq(client_id, 1000UL + latest_index.to_uint64())
  assert_eq(header_sequence, 100L + latest_index.to_int64())
  assert_eq(body, service_correlation_body(999L))
  server.close().unwrap()
}

///|
async test "CycloneDdsPayload service server close clears retained request headers" {
  let local_prefix = service_correlation_prefix(0, 1)
  let remote_prefix = service_correlation_prefix(11, 10)
  let server_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_socket.close()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let config = service_correlation_server_config(
    local_prefix,
    remote_prefix,
    server_socket,
    receiver.local_unicast_locator().unwrap(),
    sender.local_unicast_locator().unwrap(),
  )
  let writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let source = sender.local_addr()
  let server = DdsServiceServer::new(config, wire_format=CycloneDdsPayload).unwrap()
  for index in 0..<2 {
    let message = service_correlation_request_message(
      config,
      remote_prefix,
      writer_id,
      (index + 1).to_int64(),
      3000UL + index.to_uint64(),
      300L + index.to_int64(),
      index.to_int64(),
    )
    server.handle_message(message, source).unwrap()
    ignore(server.take_request().unwrap().unwrap())
  }
  assert_eq(server.middleware.unwrap().pending_payload_headers.length(), 2)
  server.close().unwrap()
  assert_eq(server.middleware.unwrap().pending_payload_headers.length(), 0)
  assert_eq(server.middleware.unwrap().pending_requests.length(), 0)
}

///|
async test "CycloneDdsPayload service server drops retained header when typed decode fails" {
  let local_prefix = service_correlation_prefix(0, 1)
  let remote_prefix = service_correlation_prefix(11, 10)
  let server_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_socket.close()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let config = service_correlation_server_config(
    local_prefix,
    remote_prefix,
    server_socket,
    receiver.local_unicast_locator().unwrap(),
    sender.local_unicast_locator().unwrap(),
  )
  let writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let message = service_correlation_request_message(
    config, remote_prefix, writer_id, 1L, 5555UL, 505L, 1L,
  )
  let server = DdsServiceServer::new(config, wire_format=CycloneDdsPayload).unwrap()
  server.handle_message(message, sender.local_addr()).unwrap()
  let request_type : @ros_types.RosMessageType[TestAddTwoIntsRequest] = @ros_types.RosMessageType::from_parts(
    "test_pkg",
    "srv",
    "Test_Request",
    "RIHS01_3333333333333333333333333333333333333333333333333333333333333333",
    fn(_request : TestAddTwoIntsRequest) { Ok(b"") },
    fn(_payload : Bytes) {
      Err(@errors.RosError::invalid_data("invalid test request"))
    },
    fn(_request : TestAddTwoIntsRequest, _writer : @cdr.Writer) { Ok(()) },
    fn(_reader : @cdr.Reader) {
      Err(@errors.RosError::invalid_data("invalid test request"))
    },
  ).unwrap()
  let response_type : @ros_types.RosMessageType[TestAddTwoIntsResponse] = @ros_types.RosMessageType::from_parts(
    "test_pkg",
    "srv",
    "Test_Response",
    "RIHS01_4444444444444444444444444444444444444444444444444444444444444444",
    fn(_response : TestAddTwoIntsResponse) { Ok(b"") },
    fn(_payload : Bytes) {
      Err(@errors.RosError::invalid_data("invalid test response"))
    },
    fn(_response : TestAddTwoIntsResponse, _writer : @cdr.Writer) { Ok(()) },
    fn(_reader : @cdr.Reader) {
      Err(@errors.RosError::invalid_data("invalid test response"))
    },
  ).unwrap()
  let mismatched_body_type = @ros_types.RosServiceType::from_name(
    "/service_correlation", "test_pkg", "Test", request_type, response_type,
  ).unwrap()
  match server.take_request_for(mismatched_body_type) {
    Err(error) => assert_eq(error.kind(), InvalidData)
    Ok(_) => fail("expected typed request decoding to fail")
  }
  assert_eq(server.middleware.unwrap().pending_payload_headers.length(), 0)
  server.close().unwrap()
}

///|
async test "CycloneDdsPayload service server rejects unknown and duplicate request tokens" {
  let local_prefix = service_correlation_prefix(0, 1)
  let remote_prefix = service_correlation_prefix(11, 10)
  let server_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_socket.close()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let config = service_correlation_server_config(
    local_prefix,
    remote_prefix,
    server_socket,
    receiver.local_unicast_locator().unwrap(),
    sender.local_unicast_locator().unwrap(),
  )
  let writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let message = service_correlation_request_message(
    config, remote_prefix, writer_id, 1L, 6666UL, 606L, 3L,
  )
  let server = DdsServiceServer::new(config, wire_format=CycloneDdsPayload).unwrap()
  let unknown = @core.SampleIdentity::new(
    @core.Guid::new(remote_prefix, writer_id),
    99L,
  ).unwrap()
  match server.respond(unknown, service_correlation_body(99L)) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("Cyclone DDS server accepted an unknown request token")
  }
  server.handle_message(message, sender.local_addr()).unwrap()
  let (_, identity, _) = server.take_request().unwrap().unwrap()
  server.respond(identity, service_correlation_body(33L)).unwrap()
  match server.respond(identity, service_correlation_body(44L)) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("Cyclone DDS server accepted a duplicate response")
  }
  let responses = service_correlation_receive_responses(receiver, 1)
  assert_eq(responses[0].2, service_correlation_body(33L))
  server.close().unwrap()
}
