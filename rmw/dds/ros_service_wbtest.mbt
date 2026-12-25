///|
fn service_test_prefix(values : Array[Byte]) -> @core.GuidPrefix {
  @core.GuidPrefix::from_array(values).unwrap()
}

///|
fn service_test_entity(key : Bytes, kind : Byte) -> @core.EntityId {
  @core.EntityId::new(key, kind).unwrap()
}

///|
fn service_test_endpoint_locator(socket : @wire.Udp) -> @core.Locator {
  socket.local_unicast_locator().unwrap()
}

///|
async test "reliable ROS service client and server correlate a response" {
  let client_prefix = service_test_prefix([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
  let server_prefix = service_test_prefix([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0])
  let vendor_id = @core.VendorId::new(1, 15)
  let service = match
    @ros_types.RosService::from_name(
      "/add_two_ints", "example_interfaces", "AddTwoInts",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }

  let client_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer client_socket.close()
  let server_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_socket.close()
  let client_address = client_socket.local_addr()
  let ack_sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer ack_sender.close()

  let client_request_id = service_test_entity(b"crq", 0xC2)
  let server_request_id = service_test_entity(b"srq", 0xC7)
  let server_response_id = service_test_entity(b"srs", 0xC2)
  let client_response_id = service_test_entity(b"crs", 0xC7)

  let client_request_guid = @core.Guid::new(client_prefix, client_request_id)
  let client_response_guid = @core.Guid::new(client_prefix, client_response_id)
  let server_request_guid = @core.Guid::new(server_prefix, server_request_id)
  let server_response_guid = @core.Guid::new(server_prefix, server_response_id)
  let client_request_publication = match
    @dds_core.ros_service_request_to_sedp(
      service,
      Publication,
      client_request_guid,
      related_endpoint=client_response_guid,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  client_request_publication.add_unicast_locator(
    service_test_endpoint_locator(client_socket),
  )
  let server_request_subscription = match
    @dds_core.ros_service_request_to_sedp(
      service,
      Subscription,
      server_request_guid,
      related_endpoint=server_response_guid,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  server_request_subscription.add_unicast_locator(
    service_test_endpoint_locator(server_socket),
  )
  let server_response_publication = match
    @dds_core.ros_service_response_to_sedp(
      service,
      Publication,
      server_response_guid,
      related_endpoint=server_request_guid,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  server_response_publication.add_unicast_locator(
    service_test_endpoint_locator(server_socket),
  )
  let client_response_subscription = match
    @dds_core.ros_service_response_to_sedp(
      service,
      Subscription,
      client_response_guid,
      related_endpoint=client_request_guid,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  client_response_subscription.add_unicast_locator(
    service_test_endpoint_locator(client_socket),
  )

  let client = match
    DdsServiceClient::new({
      service,
      request_socket: client_socket,
      response_socket: client_socket,
      guid_prefix: client_prefix,
      vendor_id,
      request_writer_id: client_request_id,
      request_subscription: server_request_subscription,
      response_reader_id: client_response_id,
      response_publication: server_response_publication,
      first_request_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let server = match
    DdsServiceServer::new({
      service,
      request_socket: server_socket,
      response_socket: server_socket,
      guid_prefix: server_prefix,
      vendor_id,
      request_reader_id: server_request_id,
      request_publication: client_request_publication,
      response_writer_id: server_response_id,
      response_subscription: client_response_subscription,
      first_response_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }

  let request_identity = match client.request(b"request") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let expected_request_identity = @core.SampleIdentity::new(
    @core.Guid::new(client_prefix, client_response_id),
    1L,
  ).unwrap()
  assert_eq(request_identity, expected_request_identity)
  let (request, received_identity, request_source) = match
    test_receive(() => server.receive_request()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(request, b"request")
  assert_eq(received_identity, request_identity)
  assert_eq(request_source.ip, @socket.IpAddr::v4(0x7F000001U))
  let request_acknack = @core.AckNackSubmessage::new(
    server_request_id,
    client_request_id,
    1L,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  match
    send_acknack(
      ack_sender, request_acknack, server_prefix, vendor_id, client_address,
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  test_receive(() => client.receive_request_control()).unwrap()
  let unknown_identity = @core.SampleIdentity::new(
    @core.Guid::new(client_prefix, client_response_id),
    99L,
  ).unwrap()
  match server.respond(unknown_identity, b"unknown response") {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("server accepted an unknown request token")
  }
  match server.respond(request_identity, b"response") {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match server.respond(request_identity, b"duplicate response") {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("server accepted a duplicate response for a request token")
  }
  let (response, response_source) = match
    test_receive(() => client.receive_response(request_identity)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(response, b"response")
  assert_eq(response_source.ip, @socket.IpAddr::v4(0x7F000001U))
  let second_request_identity = match client.request(b"request-2") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (second_request, second_received_identity, _) = match
    test_receive(() => server.receive_request()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(second_request, b"request-2")
  assert_eq(second_received_identity, second_request_identity)
  match server.respond(second_request_identity, b"response-2") {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (second_response, _) = match
    test_receive(() => client.receive_response(second_request_identity)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(second_response, b"response-2")
}

///|
async test "direct service client queues out-of-order responses and validates tokens" {
  let client_prefix = service_test_prefix([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
  let server_prefix = service_test_prefix([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0])
  let vendor_id = @core.VendorId::new(1, 15)
  let service = @ros_types.RosService::from_name(
    "/direct_parallel", "test_pkg", "Test",
  ).unwrap()
  let client_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer client_socket.close()
  let sink_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sink_socket.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let client_request_id = service_test_entity(b"crq", 0xC2)
  let client_response_id = service_test_entity(b"crs", 0xC7)
  let server_request_id = service_test_entity(b"srq", 0xC7)
  let server_response_id = service_test_entity(b"srs", 0xC2)
  let request_subscription = @dds_core.ros_service_request_to_sedp(
    service,
    Subscription,
    @core.Guid::new(server_prefix, server_request_id),
    related_endpoint=@core.Guid::new(server_prefix, server_response_id),
  ).unwrap()
  request_subscription.add_unicast_locator(
    service_test_endpoint_locator(sink_socket),
  )
  let response_publication = @dds_core.ros_service_response_to_sedp(
    service,
    Publication,
    @core.Guid::new(server_prefix, server_response_id),
    related_endpoint=@core.Guid::new(server_prefix, server_request_id),
  ).unwrap()
  response_publication.add_unicast_locator(
    service_test_endpoint_locator(sink_socket),
  )
  let client = DdsServiceClient::new(
    RosServiceClientConfig::new(
      service~,
      request_socket=client_socket,
      response_socket=client_socket,
      guid_prefix=client_prefix,
      vendor_id~,
      request_writer_id=client_request_id,
      request_subscription~,
      response_reader_id=client_response_id,
      response_publication~,
      first_request_sequence_number=1L,
    ),
  ).unwrap()
  let token1 = client.request(b"one").unwrap()
  let token2 = client.request(b"two").unwrap()
  let send_response = async fn(
    identity : @core.SampleIdentity,
    payload : Bytes,
    sequence : Int64,
  ) {
    let message = @core.DataSubmessage::new(
        client_response_id, server_response_id, sequence, payload,
      )
      .with_related_sample_identity(identity)
      .to_message(server_prefix, vendor_id)
    @wire.send_rtps_message(sender, message, client_socket.local_addr())
  }
  send_response(token2, b"resp2", 1L).unwrap()
  send_response(token1, b"resp1", 2L).unwrap()
  let (response1, _) = @async.with_timeout(1000, async fn() {
    client.receive_response(token1)
  }).unwrap()
  assert_eq(response1, b"resp1")
  let (response2, _) = @async.with_timeout(1000, async fn() {
    client.receive_response(token2)
  }).unwrap()
  assert_eq(response2, b"resp2")
  match client.receive_response(token1) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("client accepted an already consumed request token")
  }
  let unknown = @core.SampleIdentity::new(
    @core.Guid::new(client_prefix, client_response_id),
    99L,
  ).unwrap()
  match client.receive_response(unknown) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("client accepted an unknown request token")
  }
  client.close().unwrap()
}

///|
async test "ROS action SendGoal endpoint uses service request reply transport" {
  let client_prefix = service_test_prefix([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
  let server_prefix = service_test_prefix([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0])
  let vendor_id = @core.VendorId::new(1, 15)
  let action = @ros_types.RosAction::from_name(
    "/fibonacci", "example_interfaces", "Fibonacci",
  ).unwrap()
  let service = action.send_goal_service()
  let client_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer client_socket.close()
  let server_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_socket.close()
  let client_address = client_socket.local_addr()
  let ack_sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer ack_sender.close()
  let client_request_id = service_test_entity(b"crq", 0xC2)
  let client_response_id = service_test_entity(b"crs", 0xC7)
  let server_request_id = service_test_entity(b"srq", 0xC7)
  let server_response_id = service_test_entity(b"srs", 0xC2)
  let client_request_guid = @core.Guid::new(client_prefix, client_request_id)
  let client_response_guid = @core.Guid::new(client_prefix, client_response_id)
  let server_request_guid = @core.Guid::new(server_prefix, server_request_id)
  let server_response_guid = @core.Guid::new(server_prefix, server_response_id)
  let client_request = @dds_core.ros_service_request_to_sedp(
    service,
    Publication,
    client_request_guid,
    related_endpoint=client_response_guid,
  ).unwrap()
  client_request.add_unicast_locator(
    service_test_endpoint_locator(client_socket),
  )
  let server_request = @dds_core.ros_service_request_to_sedp(
    service,
    Subscription,
    server_request_guid,
    related_endpoint=server_response_guid,
  ).unwrap()
  server_request.add_unicast_locator(
    service_test_endpoint_locator(server_socket),
  )
  let server_response = @dds_core.ros_service_response_to_sedp(
    service,
    Publication,
    server_response_guid,
    related_endpoint=server_request_guid,
  ).unwrap()
  server_response.add_unicast_locator(
    service_test_endpoint_locator(server_socket),
  )
  let client_response = @dds_core.ros_service_response_to_sedp(
    service,
    Subscription,
    client_response_guid,
    related_endpoint=client_request_guid,
  ).unwrap()
  client_response.add_unicast_locator(
    service_test_endpoint_locator(client_socket),
  )
  let client = DdsServiceClient::new({
    service,
    request_socket: client_socket,
    response_socket: client_socket,
    guid_prefix: client_prefix,
    vendor_id,
    request_writer_id: client_request_id,
    request_subscription: server_request,
    response_reader_id: client_response_id,
    response_publication: server_response,
    first_request_sequence_number: 1L,
  }).unwrap()
  let server = DdsServiceServer::new({
    service,
    request_socket: server_socket,
    response_socket: server_socket,
    guid_prefix: server_prefix,
    vendor_id,
    request_reader_id: server_request_id,
    request_publication: client_request,
    response_writer_id: server_response_id,
    response_subscription: client_response,
    first_response_sequence_number: 1L,
  }).unwrap()
  let request_identity = client.request(b"serialized Fibonacci goal").unwrap()
  let (request, received_identity, _) = test_receive(() => {
    server.receive_request()
  }).unwrap()
  assert_eq(request, b"serialized Fibonacci goal")
  assert_eq(received_identity, request_identity)
  let request_acknack = @core.AckNackSubmessage::new(
    server_request_id,
    client_request_id,
    1L,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  send_acknack(
    ack_sender, request_acknack, server_prefix, vendor_id, client_address,
  ).unwrap()
  test_receive(() => client.receive_request_control()).unwrap()
  server.respond(request_identity, b"accepted goal response").unwrap()
  let (response, _) = test_receive(() => {
    client.receive_response(request_identity)
  }).unwrap()
  assert_eq(response, b"accepted goal response")
}

///|
async test "ROS service rejects mismatched related endpoint metadata" {
  let prefix = service_test_prefix([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let request_id = service_test_entity(b"req", 0xC2)
  let response_id = service_test_entity(b"res", 0xC7)
  let wrong_response_id = service_test_entity(b"bad", 0xC7)
  let request_guid = @core.Guid::new(prefix, request_id)
  let response_guid = @core.Guid::new(prefix, response_id)
  let wrong_response_guid = @core.Guid::new(prefix, wrong_response_id)
  let request = @dds_core.ros_service_request_to_sedp(
    service,
    Subscription,
    request_guid,
    related_endpoint=wrong_response_guid,
  ).unwrap()
  let response = @dds_core.ros_service_response_to_sedp(
    service,
    Publication,
    response_guid,
    related_endpoint=request_guid,
  ).unwrap()
  let request_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer request_socket.close()
  let response_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer response_socket.close()
  assert_true(
    DdsServiceClient::new({
      service,
      request_socket,
      response_socket,
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      request_writer_id: service_test_entity(b"cli", 0xC2),
      request_subscription: request,
      response_reader_id: service_test_entity(b"cl2", 0xC7),
      response_publication: response,
      first_request_sequence_number: 1L,
    })
    is Err(_),
  )
  let probe = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer probe.close()
  probe.send_to(b"request open", request_socket.local_addr()).unwrap()
  probe.send_to(b"response open", response_socket.local_addr()).unwrap()
  let (request_probe, _) = test_receive(() => request_socket.receive())
  assert_eq(request_probe, b"request open")
  let (response_probe, _) = test_receive(() => response_socket.receive())
  assert_eq(response_probe, b"response open")
}

///|
async test "service client and server use separate request and response sockets" {
  let client_prefix = service_test_prefix([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12])
  let server_prefix = service_test_prefix([12, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0])
  let vendor_id = @core.VendorId::new(1, 15)
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let client_request_socket = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer client_request_socket.close()
  let client_response_socket = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer client_response_socket.close()
  let server_request_socket = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer server_request_socket.close()
  let server_response_socket = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer server_response_socket.close()
  let ack_sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer ack_sender.close()
  let client_request_address = client_request_socket.local_addr()
  let client_request_id = service_test_entity(b"crq", 0xC2)
  let server_request_id = service_test_entity(b"srq", 0xC7)
  let server_response_id = service_test_entity(b"srs", 0xC2)
  let client_response_id = service_test_entity(b"crs", 0xC7)
  let client_request_guid = @core.Guid::new(client_prefix, client_request_id)
  let client_response_guid = @core.Guid::new(client_prefix, client_response_id)
  let server_request_guid = @core.Guid::new(server_prefix, server_request_id)
  let server_response_guid = @core.Guid::new(server_prefix, server_response_id)
  let client_request_publication = @dds_core.ros_service_request_to_sedp(
    service,
    Publication,
    client_request_guid,
    related_endpoint=client_response_guid,
  ).unwrap()
  client_request_publication.add_unicast_locator(
    service_test_endpoint_locator(client_request_socket),
  )
  let server_request_subscription = @dds_core.ros_service_request_to_sedp(
    service,
    Subscription,
    server_request_guid,
    related_endpoint=server_response_guid,
  ).unwrap()
  server_request_subscription.add_unicast_locator(
    service_test_endpoint_locator(server_request_socket),
  )
  let server_response_publication = @dds_core.ros_service_response_to_sedp(
    service,
    Publication,
    server_response_guid,
    related_endpoint=server_request_guid,
  ).unwrap()
  server_response_publication.add_unicast_locator(
    service_test_endpoint_locator(server_response_socket),
  )
  let client_response_subscription = @dds_core.ros_service_response_to_sedp(
    service,
    Subscription,
    client_response_guid,
    related_endpoint=client_request_guid,
  ).unwrap()
  client_response_subscription.add_unicast_locator(
    service_test_endpoint_locator(client_response_socket),
  )
  let client = DdsServiceClient::new({
    service,
    request_socket: client_request_socket,
    response_socket: client_response_socket,
    guid_prefix: client_prefix,
    vendor_id,
    request_writer_id: client_request_id,
    request_subscription: server_request_subscription,
    response_reader_id: client_response_id,
    response_publication: server_response_publication,
    first_request_sequence_number: 1L,
  }).unwrap()
  let server = DdsServiceServer::new({
    service,
    request_socket: server_request_socket,
    response_socket: server_response_socket,
    guid_prefix: server_prefix,
    vendor_id,
    request_reader_id: server_request_id,
    request_publication: client_request_publication,
    response_writer_id: server_response_id,
    response_subscription: client_response_subscription,
    first_response_sequence_number: 1L,
  }).unwrap()
  let request_identity = client.request(b"separate request").unwrap()
  let (request, received_identity, _) = test_receive(() => {
    server.receive_request()
  }).unwrap()
  assert_eq(request, b"separate request")
  assert_eq(received_identity, request_identity)
  let request_acknack = @core.AckNackSubmessage::new(
    server_request_id,
    client_request_id,
    1L,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  send_acknack(
    ack_sender, request_acknack, server_prefix, vendor_id, client_request_address,
  ).unwrap()
  test_receive(() => client.receive_request_control()).unwrap()
  server.respond(request_identity, b"separate response").unwrap()
  let (response, _) = match
    test_receive(() => client.receive_response(request_identity)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(response, b"separate response")
  client_request_socket.close()
  client_response_socket.close()
  server_request_socket.close()
  server_response_socket.close()
}

///|
async test "typed ROS service round trips through client and server helpers" {
  let client_prefix = service_test_prefix([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
  let server_prefix = service_test_prefix([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0])
  let vendor_id = @core.VendorId::new(1, 15)
  let service_type = test_add_two_ints_service_type()
  let service = service_type.service()

  let client_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer client_socket.close()
  let server_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_socket.close()
  let ack_sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer ack_sender.close()

  let client_request_id = service_test_entity(b"trq", 0xC2)
  let server_request_id = service_test_entity(b"tsq", 0xC7)
  let server_response_id = service_test_entity(b"trs", 0xC2)
  let client_response_id = service_test_entity(b"tcs", 0xC7)

  let client_request_guid = @core.Guid::new(client_prefix, client_request_id)
  let client_response_guid = @core.Guid::new(client_prefix, client_response_id)
  let server_request_guid = @core.Guid::new(server_prefix, server_request_id)
  let server_response_guid = @core.Guid::new(server_prefix, server_response_id)
  let client_request_publication = @dds_core.ros_service_request_to_sedp(
    service,
    Publication,
    client_request_guid,
    related_endpoint=client_response_guid,
  ).unwrap()
  client_request_publication.add_unicast_locator(
    service_test_endpoint_locator(client_socket),
  )
  let server_request_subscription = @dds_core.ros_service_request_to_sedp(
    service,
    Subscription,
    server_request_guid,
    related_endpoint=server_response_guid,
  ).unwrap()
  server_request_subscription.add_unicast_locator(
    service_test_endpoint_locator(server_socket),
  )
  let server_response_publication = @dds_core.ros_service_response_to_sedp(
    service,
    Publication,
    server_response_guid,
    related_endpoint=server_request_guid,
  ).unwrap()
  server_response_publication.add_unicast_locator(
    service_test_endpoint_locator(server_socket),
  )
  let client_response_subscription = @dds_core.ros_service_response_to_sedp(
    service,
    Subscription,
    client_response_guid,
    related_endpoint=client_request_guid,
  ).unwrap()
  client_response_subscription.add_unicast_locator(
    service_test_endpoint_locator(client_socket),
  )
  let client = DdsServiceClient::new({
    service,
    request_socket: client_socket,
    response_socket: client_socket,
    guid_prefix: client_prefix,
    vendor_id,
    request_writer_id: client_request_id,
    request_subscription: server_request_subscription,
    response_reader_id: client_response_id,
    response_publication: server_response_publication,
    first_request_sequence_number: 1L,
  }).unwrap()
  let server = DdsServiceServer::new({
    service,
    request_socket: server_socket,
    response_socket: server_socket,
    guid_prefix: server_prefix,
    vendor_id,
    request_reader_id: server_request_id,
    request_publication: client_request_publication,
    response_writer_id: server_response_id,
    response_subscription: client_response_subscription,
    first_response_sequence_number: 1L,
  }).unwrap()

  let request = TestAddTwoIntsRequest::{ a: 2L, b: 3L, }
  let expected_response = TestAddTwoIntsResponse::{ sum: 5L, }
  let other_service_type = @ros_types.RosServiceType::from_name(
    "/other_service",
    "example_interfaces",
    "AddTwoInts",
    service_type.request_type(),
    service_type.response_type(),
  ).unwrap()
  assert_true(client.call(other_service_type, request) is Err(_))

  let mut call_result : Result[TestAddTwoIntsResponse, @errors.RosError] = Err(
    @errors.RosError::invalid_state("the typed service call did not run"),
  )
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      let (received_request, identity, source) = test_receive(() => {
        server.receive_request_for(service_type)
      }).unwrap()
      assert_eq(received_request, request)
      let request_acknack = @core.AckNackSubmessage::new(
        server_request_id,
        client_request_id,
        1L,
        1U,
        [0x80000000U],
        1U,
      ).unwrap()
      send_acknack(
        ack_sender, request_acknack, server_prefix, vendor_id, source,
      ).unwrap()
      server.respond_for(service_type, identity, expected_response).unwrap()
    }
    call_result = test_receive(() => client.call(service_type, request))
  }
  assert_eq(call_result, Ok(expected_response))
}
