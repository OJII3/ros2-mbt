///|
fn core_service_test_peer(
  prefix : @rtps_core.GuidPrefix,
  participant_id : UInt32,
  destination : @rtps_core.Locator,
  lease_seconds : Int32,
  vendor_id : @rtps_core.VendorId,
) -> CoreTestPeer {
  let participant = @rtps_discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id,
    domain_id: 0U,
    participant_id,
    ip: 0x7F000001U,
    lease_seconds,
  }).unwrap()
  let discovery_locator = core_test_discovery_locator(participant_id)
  let user_locator = core_test_user_locator(participant_id)
  let config = DdsCoreConfig::new(
    participant~,
    discovery_destination=destination,
    user_locator~,
  ).unwrap()
  { core: DdsCore::new(config).unwrap(), discovery_locator, user_locator, }
}

///|
fn core_service_test_options() -> @rmw.ServiceOptions {
  @rmw.ServiceOptions::new(
    "/add_two_ints",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    @rmw.Qos::services_default(),
  )
}

///|
fn core_service_test_matched(
  vendor_id : @rtps_core.VendorId,
) -> (CoreTestPeer, CoreTestPeer, UInt64, UInt64) raise {
  let client = core_service_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
    vendor_id,
  )
  let server = core_service_test_peer(
    core_test_subscriber_prefix(),
    2U,
    core_test_discovery_locator(1U),
    60,
    vendor_id,
  )
  client.core.start(0L).unwrap()
  server.core.start(0L).unwrap()
  core_test_pump(client, server, 0L)
  let options = core_service_test_options()
  let client_id = client.core.create_client(options, 0L).unwrap()
  let service_id = server.core.create_service(options, 0L).unwrap()
  core_test_pump(client, server, 0L)
  (client, server, client_id, service_id)
}

///|
fn core_service_test_has_request_available(
  events : Array[Event],
  id : UInt64,
) -> Bool {
  for event in events {
    match event {
      RequestAvailable(value) => if value == id { return true }
      _ => ()
    }
  }
  false
}

///|
fn core_service_test_has_response_available(
  events : Array[Event],
  id : UInt64,
  token : @rmw.RequestToken,
) -> Bool {
  for event in events {
    match event {
      ResponseAvailable(value, event_token) =>
        if value == id && event_token == token {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
test "DdsCore service client and server exchange request and response with DdsRpcInline" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  assert_eq(client.core.discovered_participant_count(), 1)
  assert_eq(server.core.discovered_participant_count(), 1)
  assert_eq(client.core.client_matched_server_count(client_id).unwrap(), 1)
  assert_eq(server.core.service_matched_client_count(service_id).unwrap(), 1)
  assert_eq(client.core.graph().count_clients("/add_two_ints"), 1)
  assert_eq(client.core.graph().count_services("/add_two_ints"), 1)
  assert_eq(server.core.graph().count_clients("/add_two_ints"), 1)
  assert_eq(server.core.graph().count_services("/add_two_ints"), 1)
  ignore(client.core.take_events())
  ignore(server.core.take_events())
  assert_true(server.core.take_request_now(service_id).unwrap() is None)
  let request_payload = b"request body"
  let token = client.core.request(client_id, request_payload, 0L).unwrap()
  assert_true(client.core.take_response_now(client_id, token).unwrap() is None)
  core_test_pump(client, server, 0L)
  let server_events = server.core.take_events()
  assert_true(
    core_service_test_has_request_available(server_events, service_id),
  )
  assert_eq(server.core.service_pending_request_count(service_id).unwrap(), 1)
  let request = match server.core.take_request_now(service_id).unwrap() {
    Some(value) => value
    None => fail("expected a buffered service request")
  }
  assert_eq(request.payload(), request_payload)
  assert_true(server.core.take_request_now(service_id).unwrap() is None)
  let response_payload = b"response body"
  server.core.respond(service_id, request, response_payload, 0L).unwrap()
  match server.core.respond(service_id, request, response_payload, 0L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a duplicate service response must be rejected")
  }
  core_test_pump(server, client, 0L)
  let client_events = client.core.take_events()
  assert_true(
    core_service_test_has_response_available(client_events, client_id, token),
  )
  assert_eq(client.core.client_pending_response_count(client_id).unwrap(), 1)
  assert_eq(
    client.core.take_response_now(client_id, token).unwrap(),
    Some(response_payload),
  )
  match client.core.take_response_now(client_id, token) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a consumed service response token must be rejected")
  }
  let malformed = @rmw.RequestToken::new(b"short")
  match client.core.take_response_now(client_id, malformed) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("a malformed service response token must be rejected")
  }
}

///|
test "DdsCore service client and server exchange request and response with CycloneDdsPayload" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 16),
  )
  assert_eq(client.core.client_matched_server_count(client_id).unwrap(), 1)
  assert_eq(server.core.service_matched_client_count(service_id).unwrap(), 1)
  let request_payload = b"\x00\x01\x00\x00request"
  let token = client.core.request(client_id, request_payload, 0L).unwrap()
  core_test_pump(client, server, 0L)
  let request = match server.core.take_request_now(service_id).unwrap() {
    Some(value) => value
    None => fail("expected a buffered service request")
  }
  assert_eq(request.payload(), request_payload)
  let response_payload = b"\x00\x01\x00\x00response"
  server.core.respond(service_id, request, response_payload, 0L).unwrap()
  core_test_pump(server, client, 0L)
  assert_eq(
    client.core.take_response_now(client_id, token).unwrap(),
    Some(response_payload),
  )
}

///|
test "DdsCore service requests and responses stay non-blocking when unmatched" {
  let client = core_service_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
    @rtps_core.VendorId::new(1, 15),
  )
  let server = core_service_test_peer(
    core_test_subscriber_prefix(),
    2U,
    core_test_discovery_locator(1U),
    60,
    @rtps_core.VendorId::new(1, 15),
  )
  client.core.start(0L).unwrap()
  server.core.start(0L).unwrap()
  core_test_pump(client, server, 0L)
  let options = core_service_test_options()
  let client_id = client.core.create_client(options, 0L).unwrap()
  assert_eq(client.core.client_matched_server_count(client_id).unwrap(), 0)
  let token = client.core.request(client_id, b"lost request", 0L).unwrap()
  assert_true(client.core.take_response_now(client_id, token).unwrap() is None)
  core_test_pump(client, server, 0L)
  let service_id = server.core.create_service(options, 0L).unwrap()
  core_test_pump(client, server, 0L)
  assert_eq(server.core.service_matched_client_count(service_id).unwrap(), 1)
  assert_eq(client.core.client_matched_server_count(client_id).unwrap(), 1)
  assert_true(server.core.take_request_now(service_id).unwrap() is None)
  assert_true(client.core.take_response_now(client_id, token).unwrap() is None)
}

///|
test "DdsCore service matched counts require both request and response endpoints" {
  let client_core = core_service_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
    @rtps_core.VendorId::new(1, 15),
  )
  let peer = core_service_test_peer(
    core_test_subscriber_prefix(),
    2U,
    core_test_discovery_locator(1U),
    60,
    @rtps_core.VendorId::new(1, 15),
  )
  client_core.core.start(0L).unwrap()
  peer.core.start(0L).unwrap()
  core_test_pump(client_core, peer, 0L)
  let options = core_service_test_options()
  let client_id = client_core.core.create_client(options, 0L).unwrap()
  let service_id = client_core.core.create_service(options, 0L).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let qos = sedp_qos_from_rmw(@rmw.Qos::services_default()).unwrap()
  let request_sub_id = peer.core
    .create_internal_subscription(
      service.dds_request_name(),
      service.dds_request_type_name(),
      qos,
      @rtps_core.EntityId::new(b"tsq", 0x04).unwrap(),
      0L,
    )
    .unwrap()
  let request_pub_id = peer.core
    .create_internal_publisher(
      service.dds_request_name(),
      service.dds_request_type_name(),
      qos,
      @rtps_core.EntityId::new(b"tsp", 0x03).unwrap(),
      0L,
    )
    .unwrap()
  core_test_pump(client_core, peer, 0L)
  assert_eq(client_core.core.client_matched_server_count(client_id).unwrap(), 0)
  assert_eq(
    client_core.core.service_matched_client_count(service_id).unwrap(),
    0,
  )
  let token = client_core.core.request(client_id, b"request", 0L).unwrap()
  core_test_pump(client_core, peer, 0L)
  assert_eq(peer.core.take_now(request_sub_id).unwrap(), Some(b"request"))
  assert_true(
    client_core.core.take_response_now(client_id, token).unwrap() is None,
  )
  peer.core.publish(request_pub_id, b"request2", 0L).unwrap()
  core_test_pump(peer, client_core, 0L)
  let request = match client_core.core.take_request_now(service_id).unwrap() {
    Some(value) => value
    None => fail("expected the one-sided request to reach the service server")
  }
  assert_eq(request.payload(), b"request2")
  match client_core.core.respond(service_id, request, b"response", 0L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("responding without a matched response endpoint must fail")
  }
  let response_sub_id = peer.core
    .create_internal_subscription(
      service.dds_response_name(),
      service.dds_response_type_name(),
      qos,
      @rtps_core.EntityId::new(b"tsr", 0x04).unwrap(),
      0L,
    )
    .unwrap()
  core_test_pump(peer, client_core, 0L)
  assert_eq(
    client_core.core.service_matched_client_count(service_id).unwrap(),
    1,
  )
  client_core.core.respond(service_id, request, b"response", 0L).unwrap()
  core_test_pump(client_core, peer, 0L)
  assert_eq(peer.core.take_now(response_sub_id).unwrap(), Some(b"response"))
}

///|
test "DdsCore service responses match only their request token" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  let token_one = client.core.request(client_id, b"one", 0L).unwrap()
  let token_two = client.core.request(client_id, b"two", 0L).unwrap()
  core_test_pump(client, server, 0L)
  let first = match server.core.take_request_now(service_id).unwrap() {
    Some(value) => value
    None => fail("expected the first service request")
  }
  let second = match server.core.take_request_now(service_id).unwrap() {
    Some(value) => value
    None => fail("expected the second service request")
  }
  assert_eq(first.payload(), b"one")
  assert_eq(second.payload(), b"two")
  server.core.respond(service_id, second, b"two response", 0L).unwrap()
  core_test_pump(server, client, 0L)
  assert_true(
    client.core.take_response_now(client_id, token_one).unwrap() is None,
  )
  assert_eq(
    client.core.take_response_now(client_id, token_two).unwrap(),
    Some(b"two response"),
  )
  server.core.respond(service_id, first, b"one response", 0L).unwrap()
  core_test_pump(server, client, 0L)
  assert_eq(
    client.core.take_response_now(client_id, token_one).unwrap(),
    Some(b"one response"),
  )
}

///|
test "DdsCore service close disposes endpoints and rejects later operations" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  client.core.close_client(client_id).unwrap()
  core_test_pump(client, server, 0L)
  assert_eq(client.core.local_endpoints().length(), 0)
  assert_eq(server.core.service_matched_client_count(service_id).unwrap(), 0)
  assert_eq(server.core.graph().count_clients("/add_two_ints"), 0)
  match client.core.request(client_id, b"late", 0L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("requesting from a closed service client must fail")
  }
  match
    client.core.take_response_now(client_id, @rmw.RequestToken::new(b"short")) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("taking from a closed service client must fail")
  }
  client.core.close_client(client_id).unwrap()
  server.core.close_service(service_id).unwrap()
  core_test_pump(client, server, 0L)
  assert_eq(server.core.local_endpoints().length(), 0)
  assert_eq(client.core.client_matched_server_count(client_id).unwrap(), 0)
  assert_eq(client.core.graph().count_services("/add_two_ints"), 0)
  match
    server.core.respond(
      service_id,
      @rmw.ServiceRequest::new(b"payload", @rmw.RequestToken::new(b"short")),
      b"response",
      0L,
    ) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("responding from a closed service server must fail")
  }
  match server.core.take_request_now(service_id) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("taking from a closed service server must fail")
  }
  server.core.close_service(service_id).unwrap()
  match client.core.close_client(99UL) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("closing an unknown service client must fail")
  }
  match server.core.close_service(99UL) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("closing an unknown service server must fail")
  }
}

///|
test "DdsCore service options and unknown ids are validated" {
  let peer = core_service_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
    @rtps_core.VendorId::new(1, 15),
  )
  let bad_qos = @rmw.ServiceOptions::new(
    "/add_two_ints",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    @rmw.Qos::reliable(depth=4),
  )
  match peer.core.create_client(bad_qos, 0L) {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) => fail("a non-default service QoS must be rejected")
  }
  let bad_hash = @rmw.ServiceOptions::new(
    "/add_two_ints",
    "example_interfaces/srv/AddTwoInts",
    "not-a-rihs01-hash",
    "",
    @rmw.Qos::services_default(),
  )
  match peer.core.create_service(bad_hash, 0L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("an invalid request type hash must be rejected")
  }
  let bad_type = @rmw.ServiceOptions::new(
    "/add_two_ints",
    "example_interfaces/AddTwoInts",
    "",
    "",
    @rmw.Qos::services_default(),
  )
  match peer.core.create_client(bad_type, 0L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("a malformed service type path must be rejected")
  }
  let bad_name = @rmw.ServiceOptions::new(
    "bad name",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    @rmw.Qos::services_default(),
  )
  match peer.core.create_service(bad_name, 0L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("an invalid service name must be rejected")
  }
  let valid = core_service_test_options()
  let client_id = peer.core.create_client(valid, 0L).unwrap()
  let service_id = peer.core.create_service(valid, 0L).unwrap()
  match peer.core.request(99UL, b"payload", 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("requesting through an unknown client must fail")
  }
  match peer.core.take_request_now(99UL) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("taking from an unknown server must fail")
  }
  match
    peer.core.take_response_now(client_id, @rmw.RequestToken::new(b"short")) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("an unissued token must be rejected")
  }
  match
    peer.core.respond(
      service_id,
      @rmw.ServiceRequest::new(b"payload", @rmw.RequestToken::new(b"short")),
      b"response",
      0L,
    ) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("responding to an unknown request token must fail")
  }
  peer.core.close(1000L).unwrap()
  match peer.core.create_client(valid, 0L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("creating a client on a closed core must fail")
  }
  match peer.core.create_service(valid, 0L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("creating a service on a closed core must fail")
  }
}
