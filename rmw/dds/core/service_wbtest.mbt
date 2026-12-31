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
    service_type_hash="",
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
fn core_service_test_has_request_expired(
  events : Array[Event],
  id : UInt64,
  token : @rmw.RequestToken,
) -> Bool {
  for event in events {
    match event {
      RequestExpired(value, event_token) =>
        if value == id && event_token == token {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn core_service_test_has_late_response_dropped(
  events : Array[Event],
  id : UInt64,
  token : @rmw.RequestToken,
) -> Bool {
  for event in events {
    match event {
      LateResponseDropped(value, event_token) =>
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
  assert_true(server.core.take_request_now(service_id, 0L).unwrap() is None)
  let request_payload = b"request body"
  let token = client.core.request(client_id, request_payload, 0L).unwrap()
  assert_true(
    client.core.take_response_now(client_id, token, 0L).unwrap() is None,
  )
  core_test_pump(client, server, 0L)
  let server_events = server.core.take_events()
  assert_true(
    core_service_test_has_request_available(server_events, service_id),
  )
  assert_eq(
    server.core.service_pending_request_count(service_id, 0L).unwrap(),
    1,
  )
  let request = match server.core.take_request_now(service_id, 0L).unwrap() {
    Some(value) => value
    None => fail("expected a buffered service request")
  }
  assert_eq(request.payload(), request_payload)
  assert_true(server.core.take_request_now(service_id, 0L).unwrap() is None)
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
  assert_eq(
    client.core.client_pending_response_count(client_id, 0L).unwrap(),
    1,
  )
  assert_eq(
    client.core.take_response_now(client_id, token, 0L).unwrap(),
    Some(response_payload),
  )
  match client.core.take_response_now(client_id, token, 0L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a consumed service response token must be rejected")
  }
  let malformed = @rmw.RequestToken::new(b"short")
  match client.core.take_response_now(client_id, malformed, 0L) {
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
  let request = match server.core.take_request_now(service_id, 0L).unwrap() {
    Some(value) => value
    None => fail("expected a buffered service request")
  }
  assert_eq(request.payload(), request_payload)
  let response_payload = b"\x00\x01\x00\x00response"
  server.core.respond(service_id, request, response_payload, 0L).unwrap()
  core_test_pump(server, client, 0L)
  assert_eq(
    client.core.take_response_now(client_id, token, 0L).unwrap(),
    Some(response_payload),
  )
}

///|
test "DdsCore service requests fail immediately when no server is matched" {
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
  match client.core.request(client_id, b"lost request", 0L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("an unmatched service request must not issue a token or send")
  }
  core_test_pump(client, server, 0L)
  let service_id = server.core.create_service(options, 0L).unwrap()
  core_test_pump(client, server, 0L)
  assert_eq(server.core.service_matched_client_count(service_id).unwrap(), 1)
  assert_eq(client.core.client_matched_server_count(client_id).unwrap(), 1)
  assert_true(server.core.take_request_now(service_id, 0L).unwrap() is None)
  let token = client.core.request(client_id, b"matched request", 0L).unwrap()
  core_test_pump(client, server, 0L)
  let request = match server.core.take_request_now(service_id, 0L).unwrap() {
    Some(value) => value
    None => fail("expected the matched request to reach the service server")
  }
  assert_eq(request.payload(), b"matched request")
  server.core.respond(service_id, request, b"response", 0L).unwrap()
  core_test_pump(server, client, 0L)
  assert_eq(
    client.core.take_response_now(client_id, token, 0L).unwrap(),
    Some(b"response"),
  )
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
  match client_core.core.request(client_id, b"request", 0L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) =>
      fail("a request with only the request side matched must be rejected")
  }
  core_test_pump(client_core, peer, 0L)
  assert_true(peer.core.take_now(request_sub_id, 0L).unwrap() is None)
  peer.core.publish(request_pub_id, b"request2".exact_view(), 0L).unwrap()
  core_test_pump(peer, client_core, 0L)
  let request = match
    client_core.core.take_request_now(service_id, 0L).unwrap() {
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
  assert_eq(peer.core.take_now(response_sub_id, 0L).unwrap(), Some(b"response"))
  peer.core.publish(request_pub_id, b"request3".exact_view(), 0L).unwrap()
  core_test_pump(peer, client_core, 0L)
  let pending_request = match
    client_core.core.take_request_now(service_id, 0L).unwrap() {
    Some(value) => value
    None => fail("expected a request before closing the request publisher")
  }
  assert_eq(pending_request.payload(), b"request3")
  peer.core.close_publisher(request_pub_id, 0L).unwrap()
  core_test_pump(peer, client_core, 0L)
  assert_eq(
    client_core.core.service_matched_client_count(service_id).unwrap(),
    0,
  )
  assert_eq(
    peer.core.subscription_matched_publication_count(response_sub_id).unwrap(),
    1,
  )
  match
    client_core.core.respond(service_id, pending_request, b"response3", 0L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("responding with only the response side matched must fail")
  }
  let _replacement_pub_id = peer.core
    .create_internal_publisher(
      service.dds_request_name(),
      service.dds_request_type_name(),
      qos,
      @rtps_core.EntityId::new(b"tsx", 0x03).unwrap(),
      0L,
    )
    .unwrap()
  core_test_pump(peer, client_core, 0L)
  assert_eq(
    client_core.core.service_matched_client_count(service_id).unwrap(),
    1,
  )
  client_core.core
  .respond(service_id, pending_request, b"response3", 0L)
  .unwrap()
  core_test_pump(client_core, peer, 0L)
  assert_eq(
    peer.core.take_now(response_sub_id, 0L).unwrap(),
    Some(b"response3"),
  )
}

///|
test "DdsCore service responses match only their request token" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  let token_one = client.core.request(client_id, b"one", 0L).unwrap()
  let token_two = client.core.request(client_id, b"two", 0L).unwrap()
  core_test_pump(client, server, 0L)
  let first = match server.core.take_request_now(service_id, 0L).unwrap() {
    Some(value) => value
    None => fail("expected the first service request")
  }
  let second = match server.core.take_request_now(service_id, 0L).unwrap() {
    Some(value) => value
    None => fail("expected the second service request")
  }
  assert_eq(first.payload(), b"one")
  assert_eq(second.payload(), b"two")
  server.core.respond(service_id, second, b"two response", 0L).unwrap()
  core_test_pump(server, client, 0L)
  assert_true(
    client.core.take_response_now(client_id, token_one, 0L).unwrap() is None,
  )
  assert_eq(
    client.core.take_response_now(client_id, token_two, 0L).unwrap(),
    Some(b"two response"),
  )
  server.core.respond(service_id, first, b"one response", 0L).unwrap()
  core_test_pump(server, client, 0L)
  assert_eq(
    client.core.take_response_now(client_id, token_one, 0L).unwrap(),
    Some(b"one response"),
  )
}

///|
test "DdsCore service close disposes endpoints and rejects later operations" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  client.core.close_client(client_id, 0L).unwrap()
  core_test_pump(client, server, 0L)
  assert_eq(client.core.local_endpoints().length(), 0)
  assert_eq(server.core.service_matched_client_count(service_id).unwrap(), 0)
  assert_eq(server.core.graph().count_clients("/add_two_ints"), 0)
  match client.core.request(client_id, b"late", 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("requesting from a closed service client must fail")
  }
  match
    client.core.take_response_now(
      client_id,
      @rmw.RequestToken::new(b"short"),
      0L,
    ) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("taking from a closed service client must fail")
  }
  match client.core.close_client(client_id, 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("closing a closed service client must report NotFound")
  }
  server.core.close_service(service_id, 0L).unwrap()
  core_test_pump(client, server, 0L)
  assert_eq(server.core.local_endpoints().length(), 0)
  match client.core.client_matched_server_count(client_id) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying a closed service client must fail")
  }
  assert_eq(client.core.graph().count_services("/add_two_ints"), 0)
  match
    server.core.respond(
      service_id,
      @rmw.ServiceRequest::new(b"payload", @rmw.RequestToken::new(b"short")),
      b"response",
      0L,
    ) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("responding from a closed service server must fail")
  }
  match server.core.take_request_now(service_id, 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("taking from a closed service server must fail")
  }
  match server.core.close_service(service_id, 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("closing a closed service server must report NotFound")
  }
  match server.core.service_matched_client_count(service_id) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying a closed service server must fail")
  }
  match server.core.service_pending_request_count(service_id, 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying a closed service server must fail")
  }
  match client.core.client_pending_response_count(client_id, 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying a closed service client must fail")
  }
  match client.core.client_matched_server_count(99UL) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying an unknown service client must fail")
  }
  match server.core.service_matched_client_count(99UL) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying an unknown service server must fail")
  }
  match client.core.close_client(99UL, 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("closing an unknown service client must fail")
  }
  match server.core.close_service(99UL, 0L) {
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
    service_type_hash="",
  )
  match peer.core.create_client(bad_qos, 0L) {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) => fail("a non-default service QoS must be rejected")
  }
  let parameters_options = @rmw.ServiceOptions::new(
    "/add_two_ints",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    @rmw.Qos::new(Reliable, Volatile, KeepLast, 1000),
    service_type_hash="",
  )
  match peer.core.create_client(parameters_options, 0L) {
    Ok(_) => ()
    Err(error) =>
      fail("the parameters QoS profile must be accepted: " + error.to_string())
  }
  let bad_hash = @rmw.ServiceOptions::new(
    "/add_two_ints",
    "example_interfaces/srv/AddTwoInts",
    "not-a-rihs01-hash",
    "",
    @rmw.Qos::services_default(),
    service_type_hash="",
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
    service_type_hash="",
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
    service_type_hash="",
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
  match peer.core.take_request_now(99UL, 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("taking from an unknown server must fail")
  }
  match
    peer.core.take_response_now(client_id, @rmw.RequestToken::new(b"short"), 0L) {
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

///|
test "DdsCore service options validate the service type hash and expose it in the graph" {
  let peer = core_service_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
    @rtps_core.VendorId::new(1, 15),
  )
  let bad_service_hash = @rmw.ServiceOptions::new(
    "/add_two_ints",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    @rmw.Qos::services_default(),
    service_type_hash="not-a-rihs01-hash",
  )
  match peer.core.create_client(bad_service_hash, 0L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("an invalid service type hash must be rejected")
  }
  match peer.core.create_service(bad_service_hash, 0L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("an invalid service type hash must be rejected")
  }
  let service_hash = "RIHS01_e118de6bf5eeb66a2491b5bda11202e7b68f198d6f67922cf30364858239c81a"
  let client_options = @rmw.ServiceOptions::new(
    "/add_two_ints",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    @rmw.Qos::services_default(),
    service_type_hash=service_hash,
  )
  let service_options = @rmw.ServiceOptions::new(
    "/add_two_ints",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    @rmw.Qos::services_default(),
    service_type_hash=service_hash,
  )
  let client_id = peer.core.create_client(client_options, 0L).unwrap()
  let service_id = peer.core.create_service(service_options, 0L).unwrap()
  let local_endpoints = peer.core.local_endpoints()
  assert_eq(local_endpoints.length(), 4)
  for endpoint in local_endpoints {
    assert_eq(endpoint.service_type_hash(), Ok(Some(service_hash)))
  }
  let graph = peer.core.graph()
  let clients = graph.clients_info_by_service("/add_two_ints")
  assert_eq(clients.length(), 1)
  assert_eq(clients[0].type_hash(), service_hash)
  let services = graph.services_info_by_service("/add_two_ints")
  assert_eq(services.length(), 1)
  assert_eq(services[0].type_hash(), service_hash)
  peer.core.close_client(client_id, 0L).unwrap()
  peer.core.close_service(service_id, 0L).unwrap()
  peer.core.close(1000L).unwrap()
}

///|
test "DdsCore service request deadline expiry emits an event and drops late responses" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  ignore(client.core.take_events())
  ignore(server.core.take_events())
  let token = client.core
    .request(client_id, b"request", 0L, deadline_ms=100L)
    .unwrap()
  match client.core.next_deadline_ms() {
    Some(deadline) => assert_true(deadline <= 100L)
    None => fail("the service request deadline must be scheduled")
  }
  client.core.on_deadline(100L).unwrap()
  let client_events = client.core.take_events()
  assert_true(
    core_service_test_has_request_expired(client_events, client_id, token),
  )
  core_test_pump(client, server, 100L)
  let request = match server.core.take_request_now(service_id, 100L).unwrap() {
    Some(value) => value
    None => fail("expected the request to reach the service server")
  }
  server.core.respond(service_id, request, b"late response", 150L).unwrap()
  core_test_pump(server, client, 150L)
  let late_events = client.core.take_events()
  assert_true(
    core_service_test_has_late_response_dropped(late_events, client_id, token),
  )
  assert_eq(
    client.core.client_pending_response_count(client_id, 150L).unwrap(),
    0,
  )
  match client.core.take_response_now(client_id, token, 150L) {
    Err(error) => assert_eq(error.kind(), Timeout)
    Ok(_) => fail("an expired service request must report a timeout")
  }
  match client.core.take_response_now(client_id, token, 150L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) =>
      fail("an expired token must not stay valid after reporting timeout")
  }
}

///|
test "DdsCore service response before the deadline survives expiry" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  ignore(client.core.take_events())
  let token = client.core
    .request(client_id, b"request", 0L, deadline_ms=100L)
    .unwrap()
  core_test_pump(client, server, 0L)
  let request = match server.core.take_request_now(service_id, 0L).unwrap() {
    Some(value) => value
    None => fail("expected the request to reach the service server")
  }
  server.core.respond(service_id, request, b"early response", 50L).unwrap()
  core_test_pump(server, client, 50L)
  assert_eq(
    client.core.client_pending_response_count(client_id, 50L).unwrap(),
    1,
  )
  client.core.on_deadline(200L).unwrap()
  let events = client.core.take_events()
  assert_true(!core_service_test_has_request_expired(events, client_id, token))
  assert_eq(
    client.core.take_response_now(client_id, token, 200L).unwrap(),
    Some(b"early response"),
  )
}

///|
test "DdsCore service cancel is idempotent and discards buffered responses" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  let token = client.core.request(client_id, b"request", 0L).unwrap()
  core_test_pump(client, server, 0L)
  let request = match server.core.take_request_now(service_id, 0L).unwrap() {
    Some(value) => value
    None => fail("expected the request to reach the service server")
  }
  server.core.respond(service_id, request, b"response", 0L).unwrap()
  core_test_pump(server, client, 0L)
  assert_eq(
    client.core.client_pending_response_count(client_id, 0L).unwrap(),
    1,
  )
  client.core.cancel_request(client_id, token).unwrap()
  client.core.cancel_request(client_id, token).unwrap()
  assert_eq(
    client.core.client_pending_response_count(client_id, 0L).unwrap(),
    0,
  )
  match client.core.take_response_now(client_id, token, 0L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("a cancelled token must not deliver a response")
  }
  match
    client.core.cancel_request(client_id, @rmw.RequestToken::new(b"short")) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("a malformed token must not be cancelled")
  }
}

///|
test "DdsCore service client rejects issued-table overflow without eviction" {
  let (client, _server, client_id, _service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  let mut first_token : @rmw.RequestToken? = None
  for index in 0..<256 {
    ignore(index)
    let token = client.core.request(client_id, b"request", 0L).unwrap()
    match first_token {
      None => first_token = Some(token)
      Some(_) => ()
    }
  }
  match client.core.request(client_id, b"overflow", 0L) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("the issued request table must reject overflow")
  }
  let first = match first_token {
    Some(value) => value
    None => fail("expected a first issued token")
  }
  assert_true(
    client.core.take_response_now(client_id, first, 0L).unwrap() is None,
  )
}

///|
test "DdsCore service server rejects issued-table overflow with an endpoint error" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  for index in 0..<256 {
    ignore(index)
    let _token = client.core.request(client_id, b"request", 0L).unwrap()
    core_test_pump(client, server, 0L)
    match server.core.take_request_now(service_id, 0L).unwrap() {
      Some(_) => ()
      None => fail("expected the request to reach the service server")
    }
  }
  let other_client_id = client.core
    .create_client(core_service_test_options(), 0L)
    .unwrap()
  core_test_pump(client, server, 0L)
  assert_eq(
    client.core.client_matched_server_count(other_client_id).unwrap(),
    1,
  )
  ignore(server.core.take_events())
  let _token = client.core.request(other_client_id, b"overflow", 0L).unwrap()
  core_test_pump(client, server, 0L)
  let mut capacity_error = false
  for event in server.core.take_events() {
    match event {
      EndpointError(id, error) if id == service_id &&
        error.kind() == CapacityExceeded => capacity_error = true
      _ => ()
    }
  }
  assert_true(capacity_error)
  assert_eq(
    server.core.service_pending_request_count(service_id, 0L).unwrap(),
    0,
  )
}

///|
test "DdsCore service server discard_request releases the issued token" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  let _token = client.core.request(client_id, b"request", 0L).unwrap()
  core_test_pump(client, server, 0L)
  let request = match server.core.take_request_now(service_id, 0L).unwrap() {
    Some(value) => value
    None => fail("expected the request to reach the service server")
  }
  server.core.discard_request(service_id, request).unwrap()
  server.core.discard_request(service_id, request).unwrap()
  match server.core.respond(service_id, request, b"response", 0L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("a discarded request must not be answered")
  }
}

///|
test "DdsCore service take_response_now expires without on_deadline" {
  let (client, _server, client_id, _service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  ignore(client.core.take_events())
  let token = client.core
    .request(client_id, b"request", 0L, deadline_ms=100L)
    .unwrap()
  match client.core.take_response_now(client_id, token, 100L) {
    Err(error) => assert_eq(error.kind(), Timeout)
    Ok(_) =>
      fail("an expired request must report a timeout without on_deadline")
  }
  let events = client.core.take_events()
  assert_true(core_service_test_has_request_expired(events, client_id, token))
  match client.core.take_response_now(client_id, token, 100L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("a token released after timeout must not stay valid")
  }
}

///|
test "DdsCore service request rejects a deadline at or before now_ms" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  match client.core.request(client_id, b"equal", 100L, deadline_ms=100L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("a deadline equal to now_ms must be rejected")
  }
  match client.core.request(client_id, b"past", 100L, deadline_ms=99L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("a past deadline must be rejected")
  }
  core_test_pump(client, server, 100L)
  assert_true(server.core.take_request_now(service_id, 100L).unwrap() is None)
  let _token = client.core
    .request(client_id, b"future", 100L, deadline_ms=200L)
    .unwrap()
  core_test_pump(client, server, 100L)
  match server.core.take_request_now(service_id, 100L).unwrap() {
    Some(request) => assert_eq(request.payload(), b"future")
    None => fail("a future deadline must still send the request")
  }
}

///|
test "DdsCore service request and response metadata carry request ids" {
  let (client, server, client_id, service_id) = core_service_test_matched(
    @rtps_core.VendorId::new(1, 15),
  )
  let client_request_writer = client.core
    .client_request_writer_gid(client_id)
    .unwrap()
  let client_response_reader = client.core
    .client_response_reader_gid(client_id)
    .unwrap()
  let service_request_reader = server.core
    .service_request_reader_gid(service_id)
    .unwrap()
  let service_response_writer = server.core
    .service_response_writer_gid(service_id)
    .unwrap()
  assert_true(client_request_writer != client_response_reader)
  assert_true(service_request_reader != service_response_writer)
  assert_true(
    client.core
    .local_endpoints()
    .any(fn(endpoint) { endpoint.endpoint_guid() == client_request_writer }),
  )
  assert_true(
    server.core
    .local_endpoints()
    .any(fn(endpoint) { endpoint.endpoint_guid() == service_response_writer }),
  )
  assert_true(core_test_has_matched(client.core.take_events(), client_id, 1))
  assert_true(core_test_has_matched(server.core.take_events(), service_id, 1))
  ignore(client.core.take_events())
  ignore(server.core.take_events())
  let token = client.core.request(client_id, b"request", 1000L).unwrap()
  core_test_pump(client, server, 2000L)
  let request_sample = match
    server.core.take_request_now_with_info(service_id, 2000L).unwrap() {
    Some(value) => value
    None => fail("expected a buffered service request")
  }
  assert_eq(request_sample.request().payload(), b"request")
  let request_id = request_sample.request_id()
  assert_eq(request_id.writer_gid(), client_request_writer)
  assert_eq(request_id.sequence_number(), 1L)
  let request_info = request_sample.info()
  assert_eq(request_info.writer_gid(), client_request_writer)
  assert_eq(request_info.sequence_number(), 1L)
  assert_eq(request_info.source_timestamp_ns(), 1000L * 1_000_000L)
  assert_eq(request_info.reception_timestamp_ns(), 2000L * 1_000_000L)
  server.core
  .respond(service_id, request_sample.request(), b"response", 3000L)
  .unwrap()
  core_test_pump(server, client, 4000L)
  let response = match
    client.core.take_response_now_with_info(client_id, token, 4000L).unwrap() {
    Some(value) => value
    None => fail("expected a buffered service response")
  }
  assert_eq(response.payload(), b"response")
  assert_eq(response.request_id().writer_gid(), client_request_writer)
  assert_eq(response.request_id().sequence_number(), 1L)
  let response_info = response.sample_info()
  assert_eq(response_info.writer_gid(), service_response_writer)
  assert_eq(response_info.sequence_number(), 1L)
  assert_eq(response_info.source_timestamp_ns(), 3000L * 1_000_000L)
  assert_eq(response_info.reception_timestamp_ns(), 4000L * 1_000_000L)
  match client.core.client_request_writer_gid(99UL) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("an unknown service client id must fail")
  }
  match server.core.service_response_writer_gid(99UL) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("an unknown service server id must fail")
  }
}

///|
test "DdsCore relaxed request accepts an unmatched request and later matches" {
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
  match client.core.request(client_id, b"strict", 0L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("the strict request must still require a matched server")
  }
  match
    client.core.request_relaxed(client_id, b"past", 100L, deadline_ms=100L) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("a relaxed request must still validate its deadline")
  }
  let relaxed = client.core.request_relaxed(client_id, b"relaxed", 0L).unwrap()
  assert_true(
    client.core.take_response_now(client_id, relaxed, 0L).unwrap() is None,
  )
  let service_id = server.core.create_service(options, 0L).unwrap()
  core_test_pump(client, server, 0L)
  assert_eq(client.core.client_matched_server_count(client_id).unwrap(), 1)
  assert_true(server.core.take_request_now(service_id, 0L).unwrap() is None)
  let token = client.core.request(client_id, b"matched", 0L).unwrap()
  core_test_pump(client, server, 0L)
  let request = match server.core.take_request_now(service_id, 0L).unwrap() {
    Some(value) => value
    None => fail("expected the matched request to reach the service server")
  }
  assert_eq(request.payload(), b"matched")
  server.core.respond(service_id, request, b"response", 0L).unwrap()
  core_test_pump(server, client, 0L)
  assert_eq(
    client.core.take_response_now(client_id, token, 0L).unwrap(),
    Some(b"response"),
  )
}

///|
test "DdsCore relaxed requests respect the issued request capacity" {
  let client = core_service_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
    @rtps_core.VendorId::new(1, 15),
  )
  client.core.start(0L).unwrap()
  let client_id = client.core
    .create_client(core_service_test_options(), 0L)
    .unwrap()
  for _ in 0..<DDS_CORE_SERVICE_ISSUED_REQUEST_CAPACITY {
    ignore(client.core.request_relaxed(client_id, b"relaxed", 0L).unwrap())
  }
  match client.core.request_relaxed(client_id, b"overflow", 0L) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("the issued request table must stay bounded")
  }
}

///|
test "DdsCore service endpoints accept finite lifespan and keep profile limits" {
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
  let qos = @rmw.Qos::services_default().with_lifespan(
    @rmw.Duration::from_seconds(1),
  )
  let options = @rmw.ServiceOptions::new(
    "/finite_lifespan_service",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    qos,
    service_type_hash="",
  )
  let client_id = client.core.create_client(options, 0L).unwrap()
  let service_id = server.core.create_service(options, 0L).unwrap()
  core_test_pump(client, server, 0L)
  assert_eq(client.core.client_matched_server_count(client_id).unwrap(), 1)
  assert_eq(server.core.service_matched_client_count(service_id).unwrap(), 1)
  let request_gid = client.core.client_request_writer_gid(client_id).unwrap()
  let mut found_finite = false
  for endpoint in client.core.local_endpoints() {
    if endpoint.endpoint_guid() == request_gid {
      assert_eq(endpoint.qos().unwrap().lifespan_seconds(), 1)
      found_finite = true
    }
  }
  assert_true(found_finite)
  let bad_options = @rmw.ServiceOptions::new(
    "/finite_lifespan_service",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    @rmw.Qos::services_default().with_depth(11),
    service_type_hash="",
  )
  match server.core.create_service(bad_options, 0L) {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) => fail("a non-default service QoS profile must still fail")
  }
  client.core.close(1000L).unwrap()
  server.core.close(1000L).unwrap()
}

///|
test "DdsCore service finite lifespan drops expired requests and responses" {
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
  let qos = @rmw.Qos::services_default().with_lifespan(
    @rmw.Duration::from_seconds(1),
  )
  let options = @rmw.ServiceOptions::new(
    "/finite_lifespan_service",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    qos,
    service_type_hash="",
  )
  let client_id = client.core.create_client(options, 0L).unwrap()
  let service_id = server.core.create_service(options, 0L).unwrap()
  core_test_pump(client, server, 0L)
  ignore(client.core.take_events())
  ignore(server.core.take_events())
  let _stale_token = client.core
    .request(client_id, b"stale request", 1000L)
    .unwrap()
  core_test_pump(client, server, 2500L)
  assert_eq(
    server.core.service_pending_request_count(service_id, 2500L).unwrap(),
    0,
  )
  assert_true(
    server.core.take_request_now_with_info(service_id, 2500L).unwrap() is None,
  )
  let token = client.core.request(client_id, b"fresh request", 3000L).unwrap()
  core_test_pump(client, server, 3000L)
  let request = match
    server.core.take_request_now_with_info(service_id, 3000L).unwrap() {
    Some(value) => value
    None => fail("expected the fresh request to reach the service server")
  }
  assert_eq(request.request().payload(), b"fresh request")
  server.core
  .respond(service_id, request.request(), b"stale response", 3000L)
  .unwrap()
  core_test_pump(server, client, 4500L)
  assert_eq(
    client.core.client_pending_response_count(client_id, 4500L).unwrap(),
    0,
  )
  assert_true(
    client.core.take_response_now(client_id, token, 4500L).unwrap() is None,
  )
  client.core.close(5000L).unwrap()
  server.core.close(5000L).unwrap()
}

///|
test "DdsCore service lifespan prunes queues at query time and schedules deadline" {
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
  let qos = @rmw.Qos::services_default().with_lifespan(
    @rmw.Duration::new(0UL, 500_000_000UL),
  )
  let options = @rmw.ServiceOptions::new(
    "/finite_lifespan_service",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    qos,
    service_type_hash="",
  )
  let client_id = client.core.create_client(options, 0L).unwrap()
  let service_id = server.core.create_service(options, 0L).unwrap()
  core_test_pump(client, server, 0L)
  client.core.on_deadline(1000L).unwrap()
  server.core.on_deadline(1000L).unwrap()
  let _first_token = client.core
    .request(client_id, b"first request", 1100L)
    .unwrap()
  core_test_pump(client, server, 1100L)
  assert_eq(server.core.next_deadline_ms().unwrap(), 1600L)
  assert_eq(
    server.core.service_pending_request_count(service_id, 1599L).unwrap(),
    1,
  )
  assert_true(
    server.core.take_request_now_with_info(service_id, 1600L).unwrap() is None,
  )
  assert_eq(
    server.core.service_pending_request_count(service_id, 1600L).unwrap(),
    0,
  )
  let token = client.core.request(client_id, b"second request", 2000L).unwrap()
  core_test_pump(client, server, 2000L)
  let request = match
    server.core.take_request_now_with_info(service_id, 2000L).unwrap() {
    Some(value) => value
    None => fail("expected the second request to reach the service server")
  }
  server.core
  .respond(service_id, request.request(), b"response", 2000L)
  .unwrap()
  core_test_pump(server, client, 2000L)
  client.core.on_deadline(2000L).unwrap()
  client.core.on_deadline(2100L).unwrap()
  assert_eq(client.core.next_deadline_ms().unwrap(), 2500L)
  assert_eq(
    client.core.client_pending_response_count(client_id, 2499L).unwrap(),
    1,
  )
  assert_eq(
    client.core.client_pending_response_count(client_id, 2500L).unwrap(),
    0,
  )
  assert_true(
    client.core.take_response_now(client_id, token, 2500L).unwrap() is None,
  )
  client.core.close(3000L).unwrap()
  server.core.close(3000L).unwrap()
}

///|
test "DdsCore recycles service client and server ids and entity keys" {
  let peer = core_service_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
    @rtps_core.VendorId::new(1, 15),
  )
  let options = core_service_test_options()
  let first_client_id = peer.core.create_client(options, 0L).unwrap()
  let keys_after_first_client = peer.core.next_entity_key
  let ids_after_first_client = peer.core.next_id
  peer.core.close_client(first_client_id, 0L).unwrap()
  assert_eq(peer.core.service_clients.length(), 0)
  assert_eq(peer.core.publishers.length(), 0)
  assert_eq(peer.core.subscriptions.length(), 0)
  assert_eq(peer.core.local_endpoints().length(), 0)
  for _ in 0..<50 {
    let client_id = peer.core.create_client(options, 0L).unwrap()
    assert_eq(peer.core.service_clients.length(), 1)
    assert_eq(peer.core.publishers.length(), 1)
    assert_eq(peer.core.subscriptions.length(), 1)
    peer.core.close_client(client_id, 0L).unwrap()
    assert_eq(peer.core.service_clients.length(), 0)
    assert_eq(peer.core.publishers.length(), 0)
    assert_eq(peer.core.subscriptions.length(), 0)
  }
  assert_eq(peer.core.next_entity_key, keys_after_first_client)
  assert_eq(peer.core.next_id, ids_after_first_client)
  let service_id = peer.core.create_service(options, 0L).unwrap()
  let keys_after_first_service = peer.core.next_entity_key
  let ids_after_first_service = peer.core.next_id
  peer.core.close_service(service_id, 0L).unwrap()
  assert_eq(peer.core.service_servers.length(), 0)
  assert_eq(peer.core.publishers.length(), 0)
  assert_eq(peer.core.subscriptions.length(), 0)
  for _ in 0..<50 {
    let service_id = peer.core.create_service(options, 0L).unwrap()
    assert_eq(peer.core.service_servers.length(), 1)
    assert_eq(peer.core.publishers.length(), 1)
    assert_eq(peer.core.subscriptions.length(), 1)
    peer.core.close_service(service_id, 0L).unwrap()
    assert_eq(peer.core.service_servers.length(), 0)
    assert_eq(peer.core.publishers.length(), 0)
    assert_eq(peer.core.subscriptions.length(), 0)
  }
  assert_eq(peer.core.next_entity_key, keys_after_first_service)
  assert_eq(peer.core.next_id, ids_after_first_service)
}
