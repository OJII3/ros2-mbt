///|
fn dispatch_test_prefix(first : Byte, second : Byte) -> @core.GuidPrefix {
  @core.GuidPrefix::from_array([first, second, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]).unwrap()
}

///|
fn dispatch_test_vendor() -> @core.VendorId {
  @core.VendorId::new(1, 15)
}

///|
fn dispatch_test_service() -> @ros_types.RosService {
  @ros_types.RosService::from_name("/dispatch_test", "test_pkg", "Test").unwrap()
}

///|
fn dispatch_test_add_locator(
  endpoint : @rtps_discovery.SedpEndpointData,
  socket : @wire.Udp,
) -> Unit {
  endpoint.add_unicast_locator(socket.local_unicast_locator().unwrap())
}

///|
fn dispatch_test_client_config(
  local_prefix : @core.GuidPrefix,
  remote_prefix : @core.GuidPrefix,
  socket : @wire.Udp,
) -> RosServiceClientConfig {
  let service = dispatch_test_service()
  let local_request_writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let local_response_reader_id = @core.EntityId::new(b"crs", 0xC7).unwrap()
  let remote_request_reader_id = @core.EntityId::new(b"srq", 0xC7).unwrap()
  let remote_response_writer_id = @core.EntityId::new(b"srs", 0xC2).unwrap()
  let request_subscription = @dds_core.ros_service_request_to_sedp(
    service,
    Subscription,
    @core.Guid::new(remote_prefix, remote_request_reader_id),
    related_endpoint=@core.Guid::new(remote_prefix, remote_response_writer_id),
  ).unwrap()
  dispatch_test_add_locator(request_subscription, socket)
  let response_publication = @dds_core.ros_service_response_to_sedp(
    service,
    Publication,
    @core.Guid::new(remote_prefix, remote_response_writer_id),
    related_endpoint=@core.Guid::new(remote_prefix, remote_request_reader_id),
  ).unwrap()
  dispatch_test_add_locator(response_publication, socket)
  {
    service,
    request_socket: socket,
    response_socket: socket,
    guid_prefix: local_prefix,
    vendor_id: dispatch_test_vendor(),
    request_writer_id: local_request_writer_id,
    request_subscription,
    response_reader_id: local_response_reader_id,
    response_publication,
    first_request_sequence_number: 1L,
  }
}

///|
fn dispatch_test_server_config(
  local_prefix : @core.GuidPrefix,
  remote_prefix : @core.GuidPrefix,
  socket : @wire.Udp,
) -> RosServiceServerConfig {
  let service = dispatch_test_service()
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
  dispatch_test_add_locator(request_publication, socket)
  let response_subscription = @dds_core.ros_service_response_to_sedp(
    service,
    Subscription,
    @core.Guid::new(remote_prefix, remote_response_reader_id),
    related_endpoint=@core.Guid::new(remote_prefix, remote_request_writer_id),
  ).unwrap()
  dispatch_test_add_locator(response_subscription, socket)
  {
    service,
    request_socket: socket,
    response_socket: socket,
    guid_prefix: local_prefix,
    vendor_id: dispatch_test_vendor(),
    request_reader_id: local_request_reader_id,
    request_publication,
    response_writer_id: local_response_writer_id,
    response_subscription,
    first_response_sequence_number: 1L,
  }
}

///|
fn dispatch_test_subscription(
  local_prefix : @core.GuidPrefix,
  remote_prefix : @core.GuidPrefix,
  socket : @wire.Udp,
) -> ReliableRosSubscription {
  let topic = @ros_types.RosTopic::from_name(
    "/dispatch_topic", "std_msgs", "msg", "String",
  ).unwrap()
  let publication = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @core.Guid::new(remote_prefix, @core.EntityId::new(b"pub", 0xC2).unwrap()),
    qos=@rtps_discovery.SedpQos::reliable(),
  ).unwrap()
  dispatch_test_add_locator(publication, socket)
  ReliableRosSubscription::new_for_publication({
    topic,
    socket,
    guid_prefix: local_prefix,
    vendor_id: dispatch_test_vendor(),
    reader_id: @core.EntityId::new(b"sub", 0xC7).unwrap(),
    publication,
  }).unwrap()
}

///|
async test "dispatcher routes by target reader id and remote guid only to matching consumers" {
  let dispatcher = RosEndpointDispatcher::new()
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_a = dispatch_test_prefix(11, 10)
  let remote_b = dispatch_test_prefix(12, 20)
  let reader_a = @core.EntityId::new(b"raa", 0xC7).unwrap()
  let reader_b = @core.EntityId::new(b"rbb", 0xC7).unwrap()
  let writer_remote = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  let mut a_calls = 0
  let mut b_calls = 0
  let _route_a = dispatcher.register(
    Reader,
    reader_a,
    @core.Guid::new(remote_a, writer_remote),
    async fn(_message, _source) {
      @async.pause()
      a_calls += 1
      Ok(())
    },
    fn() {  },
  )
  let _route_b = dispatcher.register(
    Reader,
    reader_b,
    @core.Guid::new(remote_b, writer_remote),
    async fn(_message, _source) {
      @async.pause()
      b_calls += 1
      Ok(())
    },
    fn() {  },
  )
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source_addr = source_socket.local_addr()
  let message_a = @core.DataSubmessage::new(reader_a, writer_remote, 1L, b"a").to_message(
    remote_a,
    dispatch_test_vendor(),
  )
  dispatcher.dispatch(message_a, source_addr).unwrap()
  assert_eq(a_calls, 1)
  assert_eq(b_calls, 0)
  // Matching local entity id but the wrong remote prefix must not reach A.
  let wrong_prefix = @core.DataSubmessage::new(
    reader_a, writer_remote, 2L, b"wrong",
  ).to_message(remote_b, dispatch_test_vendor())
  dispatcher.dispatch(wrong_prefix, source_addr).unwrap()
  assert_eq(a_calls, 1)
  assert_eq(b_calls, 0)
  let health = @core.DataSubmessage::new(
    @core.EntityId::new(b"zzz", 0xC7).unwrap(),
    writer_remote,
    1L,
    b"ignored",
  ).to_message(remote_a, dispatch_test_vendor())
  dispatcher.dispatch(health, source_addr).unwrap()
  assert_eq(a_calls, 1)
  assert_eq(b_calls, 0)
  ignore(local_prefix)
}

///|
async test "direct endpoints keep direct-socket mode while dispatched endpoints reject public handle_message" {
  let prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let config = dispatch_test_server_config(prefix, remote_prefix, socket)
  let direct = DdsServiceServer::new(config).unwrap()
  assert_false(direct.is_dispatched())
  let request_writer = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let message = @core.DataSubmessage::new(
    config.request_reader_id,
    request_writer,
    1L,
    b"first",
  ).to_message(remote_prefix, dispatch_test_vendor())
  direct.handle_message(message, source_socket.local_addr()).unwrap()
  assert_false(direct.is_dispatched())
  // A second direct injection still works and has not switched modes.
  direct.handle_message(message, source_socket.local_addr()).unwrap()
  assert_false(direct.is_dispatched())
  let (payload, _, _) = direct.take_request().unwrap().unwrap()
  assert_eq(payload, b"first")
  let dispatched = DdsServiceServer::new_with_dispatch(
    config,
    DdsRpcInline,
    Dispatched(RosEndpointDispatcher::new(), None),
  ).unwrap()
  assert_true(dispatched.is_dispatched())
  match dispatched.handle_message(message, source_socket.local_addr()) {
    Err(error) => {
      assert_eq(error.kind(), InvalidState)
      assert_true(error.message().contains("owned by an executor dispatcher"))
    }
    Ok(_) => fail("dispatched service server accepted public handle_message")
  }
}

///|
async test "service server pending request queue is bounded and reports CapacityExceeded" {
  let prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let config = dispatch_test_server_config(prefix, remote_prefix, socket)
  let server = DdsServiceServer::new(config).unwrap()
  let request_writer = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let source = source_socket.local_addr()
  for index in 0..<ROS_SERVICE_REQUEST_QUEUE_CAPACITY {
    let message = @core.DataSubmessage::new(
      config.request_reader_id,
      request_writer,
      (index + 1).to_int64(),
      b"req",
    ).to_message(remote_prefix, dispatch_test_vendor())
    server.handle_message(message, source).unwrap()
  }
  let overflow = @core.DataSubmessage::new(
    config.request_reader_id,
    request_writer,
    (ROS_SERVICE_REQUEST_QUEUE_CAPACITY + 1).to_int64(),
    b"overflow",
  ).to_message(remote_prefix, dispatch_test_vendor())
  match server.handle_message(overflow, source) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("service server request queue overflowed silently")
  }
  assert_eq(
    server.middleware.unwrap().request_reader.sample_count(),
    ROS_SERVICE_REQUEST_QUEUE_CAPACITY,
  )
  let (payload, _, _) = server.take_request().unwrap().unwrap()
  assert_eq(payload, b"req")
  server.handle_message(overflow, source).unwrap()
  assert_eq(
    server.middleware.unwrap().request_reader.sample_count(),
    ROS_SERVICE_REQUEST_QUEUE_CAPACITY + 1,
  )
  let mut last_payload = b""
  for _ in 0..<ROS_SERVICE_REQUEST_QUEUE_CAPACITY {
    let (payload, _, _) = server.take_request().unwrap().unwrap()
    last_payload = payload
  }
  assert_eq(last_payload, b"overflow")
}

///|
async test "service client response queue is bounded and reports CapacityExceeded" {
  let prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let config = dispatch_test_client_config(prefix, remote_prefix, socket)
  let client = DdsServiceClient::new(config).unwrap()
  let response_writer = @core.EntityId::new(b"srs", 0xC2).unwrap()
  let source = source_socket.local_addr()
  for index in 0..<ROS_SERVICE_RESPONSE_QUEUE_CAPACITY {
    let message = @core.DataSubmessage::new(
      config.response_reader_id,
      response_writer,
      (index + 1).to_int64(),
      b"resp",
    ).to_message(remote_prefix, dispatch_test_vendor())
    client.handle_message(message, source).unwrap()
  }
  let overflow = @core.DataSubmessage::new(
    config.response_reader_id,
    response_writer,
    (ROS_SERVICE_RESPONSE_QUEUE_CAPACITY + 1).to_int64(),
    b"overflow",
  ).to_message(remote_prefix, dispatch_test_vendor())
  match client.handle_message(overflow, source) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("service client response queue overflowed silently")
  }
  assert_eq(
    client.middleware.unwrap().response_reader.sample_count(),
    ROS_SERVICE_RESPONSE_QUEUE_CAPACITY,
  )
  ignore(client.middleware.unwrap().responses.remove(0))
  client.handle_message(overflow, source).unwrap()
  assert_eq(
    client.middleware.unwrap().response_reader.sample_count(),
    ROS_SERVICE_RESPONSE_QUEUE_CAPACITY + 1,
  )
  assert_eq(
    client.middleware.unwrap().responses[ROS_SERVICE_RESPONSE_QUEUE_CAPACITY - 1].data.serialized_payload(),
    b"overflow",
  )
}

///|
async test "reliable subscription dispatch queue is bounded and reports CapacityExceeded" {
  let prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let subscription = dispatch_test_subscription(prefix, remote_prefix, socket)
  let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let source = source_socket.local_addr()
  for index in 0..<ROS_SUBSCRIPTION_QUEUE_CAPACITY {
    let message = @core.DataSubmessage::new(
      reader_id,
      writer_id,
      (index + 1).to_int64(),
      b"sample",
    ).to_message(remote_prefix, dispatch_test_vendor())
    subscription.dispatch_queued_message(message, source).unwrap()
  }
  let overflow = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    (ROS_SUBSCRIPTION_QUEUE_CAPACITY + 1).to_int64(),
    b"overflow",
  ).to_message(remote_prefix, dispatch_test_vendor())
  match subscription.dispatch_queued_message(overflow, source) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("reliable subscription queue overflowed silently")
  }
  assert_eq(subscription.sample_count(), ROS_SUBSCRIPTION_QUEUE_CAPACITY)
  let (payload, _) = subscription.receive().unwrap()
  assert_eq(payload, b"sample")
  subscription.dispatch_queued_message(overflow, source).unwrap()
  assert_eq(subscription.sample_count(), ROS_SUBSCRIPTION_QUEUE_CAPACITY + 1)
  let mut last_payload = b""
  for _ in 0..<ROS_SUBSCRIPTION_QUEUE_CAPACITY {
    let (payload, _) = subscription.receive().unwrap()
    last_payload = payload
  }
  assert_eq(last_payload, b"overflow")
}

///|
priv struct DispatchTestParticipant {
  participant : RosParticipant
  discovery_socket : @wire.Udp
  user_socket : @wire.Udp
}

///|
async fn dispatch_test_participant() -> DispatchTestParticipant {
  let prefix = dispatch_test_prefix(0, 1)
  let data = @rtps_discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: dispatch_test_vendor(),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let participant = RosParticipant::from_sockets({
    discovery_socket,
    user_socket,
    participant: data,
    domain_id: 0,
    first_sequence_number: 1L,
  }).unwrap()
  { participant, discovery_socket, user_socket, }
}

///|
fn DispatchTestParticipant::close(self : DispatchTestParticipant) -> Unit {
  self.participant.close()
  self.discovery_socket.close()
  self.user_socket.close()
}

///|
async test "owned resources retain failed endpoints and retry release on close" {
  let context = dispatch_test_participant()
  defer context.close()
  let participant = context.participant
  let prefix = participant.participant().participant_guid().prefix()
  let first_id = @core.EntityId::new(b"own", 0x03).unwrap()
  let second_id = @core.EntityId::new(b"ont", 0x03).unwrap()
  let first = @dds_core.ros_topic_to_sedp(
    @ros_types.RosTopic::from_name("/owned_one", "std_msgs", "msg", "String").unwrap(),
    Publication,
    @core.Guid::new(prefix, first_id),
  ).unwrap()
  let second = @dds_core.ros_topic_to_sedp(
    @ros_types.RosTopic::from_name("/owned_two", "std_msgs", "msg", "String").unwrap(),
    Publication,
    @core.Guid::new(prefix, second_id),
  ).unwrap()
  participant.register_endpoint(first).unwrap()
  participant.register_endpoint(second).unwrap()
  let ownership = RosOwnedResources::new(participant)
  ownership.track_endpoint(first_id)
  ownership.track_endpoint(second_id)
  participant.fail_endpoint_unregisters = 2
  match ownership.close() {
    Ok(_) => fail("ownership close succeeded despite injected failures")
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_true(error.message().contains("injected endpoint unregister"))
    }
  }
  assert_eq(ownership.endpoints.length(), 2)
  assert_eq(participant.local_endpoints().length(), 2)
  ownership.close().unwrap()
  assert_eq(ownership.endpoints.length(), 0)
  assert_eq(participant.local_endpoints().length(), 0)
  ownership.close().unwrap()
}

///|
async test "managed client close marks closed, retains failed ownership, and retries cleanup" {
  let context = dispatch_test_participant()
  defer context.close()
  let participant = context.participant
  let prefix = participant.participant().participant_guid().prefix()
  let endpoint_id = @core.EntityId::new(b"own", 0x03).unwrap()
  let endpoint = @dds_core.ros_topic_to_sedp(
    @ros_types.RosTopic::from_name("/owned_client", "std_msgs", "msg", "String").unwrap(),
    Publication,
    @core.Guid::new(prefix, endpoint_id),
  ).unwrap()
  participant.register_endpoint(endpoint).unwrap()
  let config = dispatch_test_client_config(
    prefix,
    dispatch_test_prefix(11, 10),
    context.user_socket,
  )
  let client = DdsServiceClient::new(config).unwrap()
  let ownership = RosOwnedResources::new(participant)
  ownership.track_endpoint(endpoint_id)
  client.ownership = Some(ownership)
  participant.fail_endpoint_unregisters = 1
  match client.close() {
    Ok(_) => fail("managed client close succeeded despite unregister failure")
    Err(error) => assert_eq(error.kind(), Io)
  }
  assert_true(client.closed)
  assert_true(client.ownership is Some(_))
  assert_true(client.request(b"request") is Err(_))
  assert_eq(participant.local_endpoints().length(), 1)
  client.close().unwrap()
  assert_true(client.ownership is None)
  assert_eq(participant.local_endpoints().length(), 0)
  client.close().unwrap()
}

///|
async test "participant close is idempotent and rejects ghost operations" {
  let context = dispatch_test_participant()
  let participant = context.participant
  participant.close()
  participant.close()
  assert_true(participant.allocate_endpoint_id(0x03) is Err(_))
  assert_true(participant.receive_user_message() is Err(_))
  assert_true(participant.announce_spdp_once() is Err(_))
  assert_true(
    participant.wait_for_discovery(fn(_) { true }, timeout_ms=10) is Err(_),
  )
  assert_true(
    participant.register_topic_endpoint(
      @ros_types.RosTopic::from_name("/closed", "std_msgs", "msg", "String").unwrap(),
      Publication,
      @core.EntityId::new(b"cln", 0x03).unwrap(),
      @rtps_discovery.SedpQos::reliable(),
    )
    is Err(_),
  )
  assert_eq(participant.local_endpoints().length(), 0)
  participant.dispose_and_close().unwrap()
  context.discovery_socket.close()
  context.user_socket.close()
}

///|
async test "participant into_parts transfers ownership once and closes stale handle as no-op" {
  let context = dispatch_test_participant()
  let participant = context.participant
  let (discovery, user_socket) = participant.into_parts().unwrap()
  assert_true(participant.into_parts() is Err(_))
  assert_true(participant.allocate_endpoint_id(0x03) is Err(_))
  assert_true(participant.dispose_and_close() is Err(_))
  // Stale close must not close the transferred socket.
  participant.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  sender.send_to(b"still open", user_socket.local_addr()).unwrap()
  let (payload, _) = @async.with_timeout(1000, () => user_socket.receive())
  assert_eq(payload, b"still open")
  discovery.close()
  user_socket.close()
  context.discovery_socket.close()
}

///|
async test "ros discovery endpoint registration rolls back new publication on duplicate subscription" {
  let context = dispatch_test_participant()
  defer context.close()
  let participant = context.participant
  let prefix = participant.participant().participant_guid().prefix()
  let publication_id = @core.EntityId::new(b"gph", 0x03).unwrap()
  let subscription_id = @core.EntityId::new(b"gph", 0x04).unwrap()
  let existing_subscription = @ros_types.ros_discovery_info_to_sedp(
    Subscription,
    @core.Guid::new(prefix, subscription_id),
  ).unwrap()
  participant.register_endpoint(existing_subscription).unwrap()
  match
    participant.register_ros_discovery_info(publication_id, subscription_id) {
    Ok(_) => fail("ros discovery registration accepted duplicate subscription")
    Err(_) => ()
  }
  let endpoints = participant.local_endpoints()
  assert_eq(endpoints.length(), 1)
  assert_eq(endpoints[0].kind(), Subscription)
  assert_true(participant.ros_graph.graph_publication_id is None)
  assert_true(participant.ros_graph.graph_subscription_id is None)
  participant
  .unregister_endpoint(existing_subscription.endpoint_guid())
  .unwrap()
  assert_eq(participant.local_endpoints().length(), 0)
  participant
  .register_ros_discovery_info(publication_id, subscription_id)
  .unwrap()
  assert_eq(participant.local_endpoints().length(), 2)
  assert_true(participant.ros_graph.graph_publication_id is Some(_))
  assert_true(participant.ros_graph.graph_subscription_id is Some(_))
}

///|
async test "service pair registration keeps an existing request endpoint on second failure" {
  let context = dispatch_test_participant()
  defer context.close()
  let participant = context.participant
  let prefix = participant.participant().participant_guid().prefix()
  let service = dispatch_test_service()
  let request_writer_id = @core.EntityId::new(b"req", 0xC2).unwrap()
  let response_reader_id = @core.EntityId::new(b"res", 0xC7).unwrap()
  let request_guid = @core.Guid::new(prefix, request_writer_id)
  let response_guid = @core.Guid::new(prefix, response_reader_id)
  let existing_request = @dds_core.ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
    related_endpoint=response_guid,
  ).unwrap()
  participant.register_endpoint(existing_request).unwrap()
  assert_true(
    participant.register_service_client(
      service, request_writer_id, response_reader_id,
    )
    is Err(_),
  )
  // The pre-existing request endpoint must not be rolled back by the failed
  // pair registration.
  assert_eq(participant.local_endpoints().length(), 1)
  assert_eq(participant.local_endpoints()[0].endpoint_guid(), request_guid)
}

///|
async test "dispatcher delivers unknown-reader RTPS submessages to matching reader routes" {
  let dispatcher = RosEndpointDispatcher::new()
  let remote_a = dispatch_test_prefix(11, 10)
  let remote_b = dispatch_test_prefix(12, 20)
  let reader_a = @core.EntityId::new(b"raa", 0xC7).unwrap()
  let reader_b = @core.EntityId::new(b"rbb", 0xC7).unwrap()
  let reader_c = @core.EntityId::new(b"rcc", 0xC7).unwrap()
  let writer_remote = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  let unknown = @core.EntityId::unknown()
  let vendor = dispatch_test_vendor()
  let mut a_calls = 0
  let mut b_calls = 0
  let mut c_calls = 0
  let _route_a = dispatcher.register(
    Reader,
    reader_a,
    @core.Guid::new(remote_a, writer_remote),
    async fn(_message, _source) {
      @async.pause()
      a_calls += 1
      Ok(())
    },
    fn() {  },
  )
  let _route_b = dispatcher.register(
    Reader,
    reader_b,
    @core.Guid::new(remote_a, writer_remote),
    async fn(_message, _source) {
      @async.pause()
      b_calls += 1
      Ok(())
    },
    fn() {  },
  )
  let _route_c = dispatcher.register(
    Reader,
    reader_c,
    @core.Guid::new(remote_b, writer_remote),
    async fn(_message, _source) {
      @async.pause()
      c_calls += 1
      Ok(())
    },
    fn() {  },
  )
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source_addr = source_socket.local_addr()
  let messages : Array[@core.Message] = [
    @core.DataSubmessage::new(unknown, writer_remote, 1L, b"data").to_message(
      remote_a, vendor,
    ),
    @core.DataFragSubmessage::new(
      unknown,
      writer_remote,
      2L,
      1U,
      1U.to_uint16(),
      4U.to_uint16(),
      4U,
      b"abcd",
    )
    .unwrap()
    .to_message(remote_a, vendor),
    @core.HeartbeatSubmessage::new(unknown, writer_remote, 1L, 2L, 1U)
    .unwrap()
    .to_message(remote_a, vendor),
    @core.HeartbeatFragSubmessage::new(unknown, writer_remote, 2L, 1U, 1U)
    .unwrap()
    .to_message(remote_a, vendor),
    @core.GapSubmessage::new(unknown, writer_remote, 1L, 2L, 0U, [])
    .unwrap()
    .to_message(remote_a, vendor),
  ]
  for message in messages {
    dispatcher.dispatch(message, source_addr).unwrap()
  }
  assert_eq(a_calls, messages.length())
  assert_eq(b_calls, messages.length())
  assert_eq(c_calls, 0)
}

///|
async test "buffering dispatcher retains unmatched datagrams until a route exists" {
  let dispatcher = RosEndpointDispatcher::new_buffering_unmatched()
  let remote_a = dispatch_test_prefix(11, 10)
  let reader_a = @core.EntityId::new(b"raa", 0xC7).unwrap()
  let writer_remote = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  let mut calls = 0
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source_addr = source_socket.local_addr()
  let message = @core.DataSubmessage::new(reader_a, writer_remote, 1L, b"first").to_message(
    remote_a,
    dispatch_test_vendor(),
  )
  dispatcher.dispatch(message, source_addr).unwrap()
  assert_eq(calls, 0)
  let pending = dispatcher.take_pending_unmatched()
  assert_eq(pending.length(), 1)
  // Replaying before the route exists must keep the datagram pending.
  dispatcher.dispatch(pending[0].0, pending[0].1).unwrap()
  assert_eq(calls, 0)
  let pending = dispatcher.take_pending_unmatched()
  assert_eq(pending.length(), 1)
  let _route = dispatcher.register(
    Reader,
    reader_a,
    @core.Guid::new(remote_a, writer_remote),
    async fn(_message, _source) {
      @async.pause()
      calls += 1
      Ok(())
    },
    fn() {  },
  )
  dispatcher.dispatch(pending[0].0, pending[0].1).unwrap()
  assert_eq(calls, 1)
  assert_eq(dispatcher.take_pending_unmatched().length(), 0)
}

///|
async test "non-buffering dispatcher drops unmatched datagrams" {
  let dispatcher = RosEndpointDispatcher::new()
  let remote_a = dispatch_test_prefix(11, 10)
  let reader_a = @core.EntityId::new(b"raa", 0xC7).unwrap()
  let writer_remote = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  dispatcher
  .dispatch(
    @core.DataSubmessage::new(reader_a, writer_remote, 1L, b"first").to_message(
      remote_a,
      dispatch_test_vendor(),
    ),
    source_socket.local_addr(),
  )
  .unwrap()
  assert_eq(dispatcher.take_pending_unmatched().length(), 0)
}

///|
async test "buffering dispatcher bounds unmatched datagrams" {
  let dispatcher = RosEndpointDispatcher::new_buffering_unmatched()
  let remote_a = dispatch_test_prefix(11, 10)
  let reader_a = @core.EntityId::new(b"raa", 0xC7).unwrap()
  let writer_remote = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source_addr = source_socket.local_addr()
  for sequence in 1L..<=64L {
    dispatcher
    .dispatch(
      @core.DataSubmessage::new(reader_a, writer_remote, sequence, b"x").to_message(
        remote_a,
        dispatch_test_vendor(),
      ),
      source_addr,
    )
    .unwrap()
  }
  assert_eq(
    dispatcher.take_pending_unmatched().length(),
    ROS_DISPATCH_PENDING_MATCH_CAPACITY,
  )
}

///|
async test "dispatcher runs every matching route and returns the first error" {
  let dispatcher = RosEndpointDispatcher::new()
  let remote_a = dispatch_test_prefix(11, 10)
  let reader_a = @core.EntityId::new(b"raa", 0xC7).unwrap()
  let reader_b = @core.EntityId::new(b"rbb", 0xC7).unwrap()
  let writer_remote = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  let mut b_calls = 0
  let _route_a = dispatcher.register(
    Reader,
    reader_a,
    @core.Guid::new(remote_a, writer_remote),
    async fn(_message, _source) {
      @async.pause()
      Err(@errors.RosError::capacity_exceeded("first route failed"))
    },
    fn() {  },
  )
  let _route_b = dispatcher.register(
    Reader,
    reader_b,
    @core.Guid::new(remote_a, writer_remote),
    async fn(_message, _source) {
      @async.pause()
      b_calls += 1
      Ok(())
    },
    fn() {  },
  )
  let message = @core.Message::new(
    @core.Header::new(remote_a, dispatch_test_vendor()),
  )
  message.add(
    @core.DataSubmessage::new(reader_a, writer_remote, 1L, b"first").to_submessage(),
  )
  message.add(
    @core.DataSubmessage::new(reader_b, writer_remote, 2L, b"second").to_submessage(),
  )
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  match dispatcher.dispatch(message, source_socket.local_addr()) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("dispatcher swallowed the first route error")
  }
  assert_eq(b_calls, 1)
}

///|
fn dispatch_test_message_with_submessage(
  prefix : @core.GuidPrefix,
  submessage : @core.Submessage,
) -> @core.Message {
  let message = @core.Message::new(
    @core.Header::new(prefix, dispatch_test_vendor()),
  )
  message.add(submessage)
  message
}

///|
async test "dispatcher routes control submessages parsed directly from payload bytes" {
  let dispatcher = RosEndpointDispatcher::new()
  let remote_prefix = dispatch_test_prefix(11, 10)
  let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let local_writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let remote_writer_id = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  let remote_reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let mut reader_calls = 0
  let mut writer_calls = 0
  let _reader_route = dispatcher.register(
    Reader,
    reader_id,
    @core.Guid::new(remote_prefix, remote_writer_id),
    async fn(_message, _source) {
      @async.pause()
      reader_calls += 1
      Ok(())
    },
    fn() {  },
  )
  let _writer_route = dispatcher.register(
    Writer,
    local_writer_id,
    @core.Guid::new(remote_prefix, remote_reader_id),
    async fn(_message, _source) {
      @async.pause()
      writer_calls += 1
      Ok(())
    },
    fn() {  },
  )
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source = source_socket.local_addr()
  let vendor = dispatch_test_vendor()
  let messages : Array[@core.Message] = [
    @core.HeartbeatSubmessage::new(reader_id, remote_writer_id, 1L, 2L, 1U)
    .unwrap()
    .to_message(remote_prefix, vendor),
    @core.HeartbeatFragSubmessage::new(reader_id, remote_writer_id, 2L, 1U, 1U)
    .unwrap()
    .to_message(remote_prefix, vendor),
    @core.GapSubmessage::new(reader_id, remote_writer_id, 1L, 2L, 0U, [])
    .unwrap()
    .to_message(remote_prefix, vendor),
    @core.AckNackSubmessage::new(
      remote_reader_id,
      local_writer_id,
      1L,
      0U,
      [],
      1U,
    )
    .unwrap()
    .to_message(remote_prefix, vendor),
    @core.NackFragSubmessage::new(
      remote_reader_id,
      local_writer_id,
      1L,
      1U,
      0U,
      [],
      1U,
    )
    .unwrap()
    .to_message(remote_prefix, vendor),
  ]
  for message in messages {
    dispatcher.dispatch(message, source).unwrap()
  }
  assert_eq(reader_calls, 3)
  assert_eq(writer_calls, 2)
}

///|
async test "dispatcher skips malformed direct-parsed submessages like full decoders" {
  let dispatcher = RosEndpointDispatcher::new_buffering_unmatched()
  let remote_prefix = dispatch_test_prefix(11, 10)
  let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let local_writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let remote_writer_id = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  let remote_reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let data_payload = @core.DataSubmessage::new(
      reader_id, remote_writer_id, 1L, b"x",
    )
    .to_payload()
    .to_array()
  data_payload[2] = 0
  let malformed_data = @core.Submessage::new(
    Data,
    @core.DATA_FLAG_LITTLE_ENDIAN | @core.DATA_FLAG_DATA,
    Bytes::from_array(data_payload),
  )
  assert_true(@core.DataSubmessage::from_submessage(malformed_data) is Err(_))
  let frag_payload = @core.DataFragSubmessage::new(
      reader_id,
      remote_writer_id,
      2L,
      1U,
      1U.to_uint16(),
      4U.to_uint16(),
      4U,
      b"abcd",
    )
    .unwrap()
    .to_payload()
    .to_array()
  frag_payload[2] = 0
  let malformed_frag = @core.Submessage::new(
    DataFrag,
    @core.DATA_FLAG_LITTLE_ENDIAN,
    Bytes::from_array(frag_payload),
  )
  assert_true(
    @core.DataFragSubmessage::from_submessage(malformed_frag) is Err(_),
  )
  let heartbeat_payload = @core.HeartbeatSubmessage::new(
      reader_id, remote_writer_id, 1L, 2L, 1U,
    )
    .unwrap()
    .to_payload()
    .to_array()
  for index in 8..<16 {
    heartbeat_payload[index] = 0
  }
  let malformed_heartbeat = @core.Submessage::new(
    Heartbeat,
    @core.HEARTBEAT_FLAG_LITTLE_ENDIAN,
    Bytes::from_array(heartbeat_payload),
  )
  assert_true(
    @core.HeartbeatSubmessage::from_submessage(malformed_heartbeat) is Err(_),
  )
  let heartbeat_frag_payload = @core.HeartbeatFragSubmessage::new(
      reader_id, remote_writer_id, 2L, 1U, 1U,
    )
    .unwrap()
    .to_payload()
    .to_array()
  heartbeat_frag_payload[16] = 0
  let malformed_heartbeat_frag = @core.Submessage::new(
    HeartbeatFrag,
    @core.HEARTBEAT_FRAG_FLAG_LITTLE_ENDIAN,
    Bytes::from_array(heartbeat_frag_payload),
  )
  assert_true(
    @core.HeartbeatFragSubmessage::from_submessage(malformed_heartbeat_frag)
    is Err(_),
  )
  let gap_payload = @core.GapSubmessage::new(
      reader_id,
      remote_writer_id,
      1L,
      2L,
      0U,
      [],
    )
    .unwrap()
    .to_payload()
    .to_array()
  gap_payload[8] = 3
  let malformed_gap = @core.Submessage::new(
    Gap,
    @core.GAP_FLAG_LITTLE_ENDIAN,
    Bytes::from_array(gap_payload),
  )
  assert_true(@core.GapSubmessage::from_submessage(malformed_gap) is Err(_))
  let acknack_payload = @core.AckNackSubmessage::new(
      remote_reader_id,
      local_writer_id,
      1L,
      0U,
      [],
      1U,
    )
    .unwrap()
    .to_payload()
    .to_array()
  acknack_payload[16] = 1
  let malformed_acknack = @core.Submessage::new(
    AckNack,
    @core.ACKNACK_FLAG_LITTLE_ENDIAN,
    Bytes::from_array(acknack_payload),
  )
  assert_true(
    @core.AckNackSubmessage::from_submessage(malformed_acknack) is Err(_),
  )
  let nackfrag_payload = @core.NackFragSubmessage::new(
      remote_reader_id,
      local_writer_id,
      1L,
      1U,
      0U,
      [],
      1U,
    )
    .unwrap()
    .to_payload()
    .to_array()
  nackfrag_payload[16] = 0
  let malformed_nackfrag = @core.Submessage::new(
    NackFrag,
    @core.NACK_FRAG_FLAG_LITTLE_ENDIAN,
    Bytes::from_array(nackfrag_payload),
  )
  assert_true(
    @core.NackFragSubmessage::from_submessage(malformed_nackfrag) is Err(_),
  )
  let malformed : Array[@core.Submessage] = [
    malformed_data, malformed_frag, malformed_heartbeat, malformed_heartbeat_frag,
    malformed_gap, malformed_acknack, malformed_nackfrag,
  ]
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source = source_socket.local_addr()
  for submessage in malformed {
    dispatcher
    .dispatch(
      dispatch_test_message_with_submessage(remote_prefix, submessage),
      source,
    )
    .unwrap()
  }
  assert_eq(dispatcher.take_pending_unmatched().length(), 0)
  let valid = @core.DataSubmessage::new(reader_id, remote_writer_id, 1L, b"ok").to_message(
    remote_prefix,
    dispatch_test_vendor(),
  )
  dispatcher.dispatch(valid, source).unwrap()
  assert_eq(dispatcher.take_pending_unmatched().length(), 1)
}

///|
async test "dispatcher routes DATA and DATA_FRAG with inline QoS through decoder fallback" {
  let dispatcher = RosEndpointDispatcher::new()
  let remote_prefix = dispatch_test_prefix(11, 10)
  let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let remote_writer_id = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  let mut calls = 0
  let _route = dispatcher.register(
    Reader,
    reader_id,
    @core.Guid::new(remote_prefix, remote_writer_id),
    async fn(_message, _source) {
      @async.pause()
      calls += 1
      Ok(())
    },
    fn() {  },
  )
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source = source_socket.local_addr()
  let vendor = dispatch_test_vendor()
  let inline_qos = @core.ParameterList::new()
  inline_qos.add(@core.Parameter::new(@core.PID_VENDOR_ID, b"\x01\x0F\x00\x00"))
  let inline_qos_bytes = inline_qos.to_bytes()
  let data = @core.DataSubmessage::new(
    reader_id, remote_writer_id, 1L, b"payload",
  ).with_inline_qos(inline_qos_bytes)
  dispatcher.dispatch(data.to_message(remote_prefix, vendor), source).unwrap()
  assert_eq(calls, 1)
  let frag = @core.DataFragSubmessage::new(
      reader_id,
      remote_writer_id,
      2L,
      1U,
      1U.to_uint16(),
      4U.to_uint16(),
      4U,
      b"abcd",
    )
    .unwrap()
    .with_inline_qos(inline_qos_bytes)
  dispatcher.dispatch(frag.to_message(remote_prefix, vendor), source).unwrap()
  assert_eq(calls, 2)
}

///|
async test "dispatcher deduplicates repeated targets with more than 64 routes" {
  let dispatcher = RosEndpointDispatcher::new()
  let remote_prefix = dispatch_test_prefix(11, 10)
  let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let local_writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let remote_writer_id = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  let remote_reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  for _ in 0..<64 {
    ignore(
      dispatcher.register(
        Writer,
        local_writer_id,
        @core.Guid::new(remote_prefix, remote_reader_id),
        async fn(_message, _source) {
          @async.pause()
          Ok(())
        },
        fn() {  },
      ),
    )
  }
  let mut calls = 0
  let _target_route = dispatcher.register(
    Reader,
    reader_id,
    @core.Guid::new(remote_prefix, remote_writer_id),
    async fn(_message, _source) {
      @async.pause()
      calls += 1
      Ok(())
    },
    fn() {  },
  )
  let message = @core.Message::new(
    @core.Header::new(remote_prefix, dispatch_test_vendor()),
  )
  message.add(
    @core.DataSubmessage::new(reader_id, remote_writer_id, 1L, b"one").to_submessage(),
  )
  message.add(
    @core.DataSubmessage::new(reader_id, remote_writer_id, 2L, b"two").to_submessage(),
  )
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  dispatcher.dispatch(message, source_socket.local_addr()).unwrap()
  assert_eq(calls, 1)
}

///|
async test "on-demand pump dispatch completes even when the bounded wait times out" {
  let context = dispatch_test_participant()
  defer context.close()
  let dispatcher = RosEndpointDispatcher::new()
  let remote_prefix = dispatch_test_prefix(11, 10)
  let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let mut handler_started = false
  let mut release_handler = false
  let mut delivered = false
  let _route = dispatcher.register(
    Reader,
    reader_id,
    @core.Guid::new(remote_prefix, writer_id),
    async fn(_message, _source) {
      handler_started = true
      while !release_handler {
        @async.sleep(1)
      }
      delivered = true
      Ok(())
    },
    fn() {  },
  )
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let message = @core.DataSubmessage::new(reader_id, writer_id, 1L, b"sample").to_message(
    remote_prefix,
    dispatch_test_vendor(),
  )
  @wire.send_rtps_message(
    source_socket,
    message,
    context.user_socket.local_addr(),
  ).unwrap()
  let mut result : Result[Unit, @errors.RosError]? = Some(Ok(()))
  @async.with_timeout(2000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        result = @async.with_timeout_opt(50, async fn() {
          context.participant.pump_user_message_once_to(dispatcher)
        })
      }
      while !handler_started {
        @async.pause()
      }
      @async.sleep(200)
      release_handler = true
    }
  })
  match result {
    None => ()
    Some(Ok(_)) => ()
    Some(Err(message)) => fail(message.to_string())
  }
  assert_true(delivered)
}

///|
async test "dispatched service client validates unknown and consumed response tokens" {
  let context = dispatch_test_participant()
  defer context.close()
  let dispatcher = RosEndpointDispatcher::new()
  let client = DdsServiceClient::new_with_dispatch(
    dispatch_test_client_config(
      dispatch_test_prefix(0, 1),
      dispatch_test_prefix(2, 3),
      context.user_socket,
    ),
    DdsRpcInline,
    Dispatched(dispatcher, Some(context.participant)),
  ).unwrap()
  let token = client.request(b"request").unwrap()
  let unknown = @core.SampleIdentity::new(
    @core.Guid::new(
      dispatch_test_prefix(0, 1),
      @core.EntityId::new(b"crs", 0xC7).unwrap(),
    ),
    99L,
  ).unwrap()
  match client.receive_response(unknown) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("dispatched client accepted an unknown request token")
  }
  let response = @core.DataSubmessage::new(
      @core.EntityId::new(b"crs", 0xC7).unwrap(),
      @core.EntityId::new(b"srs", 0xC2).unwrap(),
      1L,
      b"response",
    )
    .with_related_sample_identity(token)
    .to_message(dispatch_test_prefix(2, 3), dispatch_test_vendor())
  dispatcher.dispatch(response, context.user_socket.local_addr()).unwrap()
  let (payload, _) = @async.with_timeout(1000, async fn() {
    client.receive_response(token)
  }).unwrap()
  assert_eq(payload, b"response")
  match client.receive_response(token) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("dispatched client accepted a consumed request token")
  }
  client.close().unwrap()
  assert_eq(dispatcher.route_count(), 0)
}

///|
fn dispatch_test_malformed_related_data(
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  sequence : Int64,
  payload : Bytes,
) -> @core.DataSubmessage {
  let parameters = @core.ParameterList::new()
  parameters.add(
    @core.Parameter::new(@core.PID_RELATED_SAMPLE_IDENTITY, b"\x00"),
  )
  @core.DataSubmessage::new(reader_id, writer_id, sequence, payload).with_inline_qos(
    parameters.to_bytes(),
  )
}

///|
async test "direct service client receive_response skips malformed related identities" {
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(2, 3)
  let client_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer client_socket.close()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let config = dispatch_test_client_config(
    local_prefix, remote_prefix, client_socket,
  )
  let client = DdsServiceClient::new(config).unwrap()
  let token = @core.SampleIdentity::new(
    @core.Guid::new(local_prefix, config.response_reader_id),
    1L,
  ).unwrap()
  client.middleware.unwrap().record_issued_request(token)
  let response_writer = @core.EntityId::new(b"srs", 0xC2).unwrap()
  let malformed = dispatch_test_malformed_related_data(
    config.response_reader_id,
    response_writer,
    1L,
    b"malformed",
  ).to_message(remote_prefix, dispatch_test_vendor())
  @wire.send_rtps_message(source_socket, malformed, client_socket.local_addr()).unwrap()
  let valid = @core.DataSubmessage::new(
      config.response_reader_id,
      response_writer,
      2L,
      b"valid",
    )
    .with_related_sample_identity(token)
    .to_message(remote_prefix, dispatch_test_vendor())
  let mut result : Result[(Bytes, @socket.Addr), @errors.RosError] = Err(
    @errors.RosError::invalid_state("service response receive did not run"),
  )
  @async.with_timeout(2000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => { result = client.receive_response(token) }
      @async.pause()
      @async.sleep(25)
      @wire.send_rtps_message(source_socket, valid, client_socket.local_addr()).unwrap()
    }
  })
  let (payload, _) = result.unwrap()
  assert_eq(payload, b"valid")
  assert_eq(client.middleware.unwrap().responses.length(), 0)
  client.close().unwrap()
}

///|
async test "direct service client receive_response enforces response queue capacity" {
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(2, 3)
  let client_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer client_socket.close()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let config = dispatch_test_client_config(
    local_prefix, remote_prefix, client_socket,
  )
  let client = DdsServiceClient::new(config).unwrap()
  let token = @core.SampleIdentity::new(
    @core.Guid::new(local_prefix, config.response_reader_id),
    1L,
  ).unwrap()
  client.middleware.unwrap().record_issued_request(token)
  let response_writer = @core.EntityId::new(b"srs", 0xC2).unwrap()
  let source = source_socket.local_addr()
  for index in 0..<ROS_SERVICE_RESPONSE_QUEUE_CAPACITY {
    let message = @core.DataSubmessage::new(
      config.response_reader_id,
      response_writer,
      (index + 1).to_int64(),
      b"queued",
    ).to_message(remote_prefix, dispatch_test_vendor())
    client.handle_message(message, source).unwrap()
  }
  let overflow = @core.DataSubmessage::new(
    config.response_reader_id,
    response_writer,
    (ROS_SERVICE_RESPONSE_QUEUE_CAPACITY + 1).to_int64(),
    b"overflow",
  ).to_message(remote_prefix, dispatch_test_vendor())
  @wire.send_rtps_message(source_socket, overflow, client_socket.local_addr()).unwrap()
  match
    @async.with_timeout(2000, async fn() { client.receive_response(token) }) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("direct service response queue overflowed silently")
  }
  client.close().unwrap()
}

///|
async test "service endpoints bound issued request tokens" {
  let context = dispatch_test_participant()
  defer context.close()
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(2, 3)
  let client = DdsServiceClient::new(
    dispatch_test_client_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
  ).unwrap()
  let client_middleware = client.middleware.unwrap()
  let response_reader_guid = @core.Guid::new(
    local_prefix,
    client_middleware.response_reader_id,
  )
  let mut first_client_token : @core.SampleIdentity? = None
  let total = ROS_SERVICE_ISSUED_REQUEST_CAPACITY + 5
  for index in 0..<total {
    let token = @core.SampleIdentity::new(
      response_reader_guid,
      (index + 1).to_int64(),
    ).unwrap()
    if index == 0 {
      first_client_token = Some(token)
    }
    client_middleware.record_issued_request(token)
  }
  assert_eq(
    client_middleware.issued_requests.length(),
    ROS_SERVICE_ISSUED_REQUEST_CAPACITY,
  )
  assert_true(
    client_middleware.find_issued_request(first_client_token.unwrap()) is None,
  )
  client.close().unwrap()

  let server = DdsServiceServer::new(
    dispatch_test_server_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
  ).unwrap()
  let server_middleware = server.middleware.unwrap()
  let request_publication_guid = @core.Guid::new(
    local_prefix,
    server_middleware.request_reader_id,
  )
  let mut first_server_token : @core.SampleIdentity? = None
  for index in 0..<total {
    let token = @core.SampleIdentity::new(
      request_publication_guid,
      (index + 1).to_int64(),
    ).unwrap()
    if index == 0 {
      first_server_token = Some(token)
    }
    server_middleware.issue_request(token)
  }
  assert_eq(
    server_middleware.issued_requests.length(),
    ROS_SERVICE_ISSUED_REQUEST_CAPACITY,
  )
  assert_true(
    server_middleware.find_issued_request(first_server_token.unwrap()) is None,
  )
  server.close().unwrap()
}

///|
async test "service token history keeps consumed and responded tokens up to the issued cap" {
  let context = dispatch_test_participant()
  defer context.close()
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(2, 3)
  let client = DdsServiceClient::new(
    dispatch_test_client_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
  ).unwrap()
  let client_middleware = client.middleware.unwrap()
  let response_reader_guid = @core.Guid::new(
    local_prefix,
    client_middleware.response_reader_id,
  )
  let total = ROS_SERVICE_ISSUED_REQUEST_CAPACITY + 5
  let client_tokens : Array[@core.SampleIdentity] = []
  for index in 0..<total {
    let token = @core.SampleIdentity::new(
      response_reader_guid,
      (index + 1).to_int64(),
    ).unwrap()
    client_tokens.push(token)
    client_middleware.record_issued_request(token)
    client_middleware.consume_request_token(token)
  }
  assert_eq(
    client_middleware.consumed_requests.length(),
    ROS_SERVICE_ISSUED_REQUEST_CAPACITY,
  )
  match client_middleware.validate_request_token(client_tokens[total - 1]) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("recently consumed client token was accepted")
  }
  match client_middleware.validate_request_token(client_tokens[0]) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("evicted client token was accepted")
  }
  client.close().unwrap()

  let server = DdsServiceServer::new(
    dispatch_test_server_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
  ).unwrap()
  let server_middleware = server.middleware.unwrap()
  let request_publication_guid = @core.Guid::new(
    local_prefix,
    server_middleware.request_reader_id,
  )
  let server_tokens : Array[@core.SampleIdentity] = []
  for index in 0..<total {
    let token = @core.SampleIdentity::new(
      request_publication_guid,
      (index + 1).to_int64(),
    ).unwrap()
    server_tokens.push(token)
    server_middleware.issue_request(token)
    server_middleware.complete_request(token)
  }
  assert_eq(
    server_middleware.responded_requests.length(),
    ROS_SERVICE_ISSUED_REQUEST_CAPACITY,
  )
  match server_middleware.respond(server_tokens[total - 1], b"duplicate") {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("recently responded server token was accepted")
  }
  match server_middleware.respond(server_tokens[0], b"evicted") {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("evicted server token was accepted")
  }
  server.close().unwrap()
}

///|
async test "closed service endpoints reject tokens without registering them" {
  let context = dispatch_test_participant()
  defer context.close()
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(2, 3)
  let client = DdsServiceClient::new(
    dispatch_test_client_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
  ).unwrap()
  client.close().unwrap()
  match client.request(b"request") {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("closed service client accepted a request")
  }
  assert_eq(client.middleware.unwrap().issued_requests.length(), 0)

  let server = DdsServiceServer::new(
    dispatch_test_server_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
  ).unwrap()
  let server_middleware = server.middleware.unwrap()
  let token = @core.SampleIdentity::new(
    @core.Guid::new(local_prefix, @core.EntityId::new(b"crq", 0xC2).unwrap()),
    1L,
  ).unwrap()
  server_middleware.issue_request(token)
  server.close().unwrap()
  match server.respond(token, b"response") {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("closed service server accepted a response")
  }
  assert_eq(server_middleware.responded_requests.length(), 0)
}

///|
async test "closing dispatched service endpoints untracks dispatcher signals" {
  let context = dispatch_test_participant()
  defer context.close()
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(2, 3)
  let dispatcher = RosEndpointDispatcher::new_buffering_unmatched()
  let client = DdsServiceClient::new_with_dispatch(
    dispatch_test_client_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
    DdsRpcInline,
    Dispatched(dispatcher, Some(context.participant)),
  ).unwrap()
  assert_eq(dispatcher.signals.length(), 1)
  client.close().unwrap()
  assert_eq(dispatcher.signals.length(), 0)
  let server = DdsServiceServer::new_with_dispatch(
    dispatch_test_server_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
    DdsRpcInline,
    Dispatched(dispatcher, Some(context.participant)),
  ).unwrap()
  assert_eq(dispatcher.signals.length(), 1)
  server.close().unwrap()
  assert_eq(dispatcher.signals.length(), 0)
}

///|
async test "participant receive completes dispatch after cancellation" {
  let context = dispatch_test_participant()
  defer context.close()
  let participant = context.participant
  let remote_prefix = dispatch_test_prefix(11, 10)
  let vendor_id = dispatch_test_vendor()
  let reader_a = @core.EntityId::new(b"rda", 0x04).unwrap()
  let reader_b = @core.EntityId::new(b"rdb", 0x04).unwrap()
  let writer_id = @core.EntityId::new(b"wrw", 0x03).unwrap()
  let remote_guid = @core.Guid::new(remote_prefix, writer_id)
  let release = @async.Cond()
  let mut started = false
  let mut released = false
  let mut second_called = false
  let _route_a = participant.dispatcher.register(
    Reader,
    reader_a,
    remote_guid,
    async fn(_message, _source) {
      started = true
      while !released {
        release.wait()
      }
      Ok(())
    },
    fn() {  },
  )
  let _route_b = participant.dispatcher.register(
    Reader,
    reader_b,
    remote_guid,
    async fn(_message, _source) {
      @async.pause()
      second_called = true
      Ok(())
    },
    fn() {  },
  )
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let message = @core.Message::new(@core.Header::new(remote_prefix, vendor_id))
  message.add(
    @core.DataSubmessage::new(reader_a, writer_id, 1L, b"first").to_submessage(),
  )
  message.add(
    @core.DataSubmessage::new(reader_b, writer_id, 2L, b"second").to_submessage(),
  )
  @wire.send_rtps_message(sender, message, context.user_socket.local_addr()).unwrap()
  let cancel_signal = RosDispatchSignal::new()
  let mut receive_result : Result[
    (@core.Message, @socket.Addr),
    @errors.RosError,
  ]? = None
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        let waits : Array[async () -> Bool] = [
          async fn() {
            receive_result = Some(participant.receive_user_message())
            true
          },
          async fn() {
            cancel_signal.wait_until_closed()
            false
          },
        ]
        ignore(@async.any(waits))
      }
      while !started {
        @async.sleep(1)
      }
      cancel_signal.close()
      @async.sleep(20)
      assert_false(second_called)
      released = true
      release.broadcast()
      while receive_result is None {
        @async.sleep(1)
      }
    }
  })
  assert_true(second_called)
}

///|
async test "sync service flush re-buffers mixed DATA and HEARTBEAT for async handling" {
  let context = dispatch_test_participant()
  defer context.close()
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let dispatcher = RosEndpointDispatcher::new_buffering_unmatched()
  let server = DdsServiceServer::new_with_dispatch(
    dispatch_test_server_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
    DdsRpcInline,
    Dispatched(dispatcher, Some(context.participant)),
  ).unwrap()
  let middleware = server.middleware.unwrap()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source = source_socket.local_addr()
  let remote_writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let message = @core.Message::new(
    @core.Header::new(remote_prefix, dispatch_test_vendor()),
  )
  message.add(
    @core.DataSubmessage::new(
      middleware.request_reader_id,
      remote_writer_id,
      1L,
      b"mixed",
    ).to_submessage(),
  )
  message.add(
    @core.HeartbeatSubmessage::new(
      middleware.request_reader_id,
      remote_writer_id,
      1L,
      1L,
      1U,
    )
    .unwrap()
    .to_submessage(),
  )
  dispatcher.buffer_pending_unmatched(message, source)
  middleware.flush_pending_incoming_sync().unwrap()
  assert_eq(middleware.pending_requests.length(), 1)
  assert_eq(dispatcher.pending_unmatched.length(), 1)
  middleware.flush_pending_incoming().unwrap()
  assert_eq(dispatcher.pending_unmatched.length(), 0)
  assert_eq(middleware.pending_requests.length(), 1)
  let (payload, _, _) = server.take_request().unwrap().unwrap()
  assert_eq(payload, b"mixed")
  server.close().unwrap()
}

///|
async test "sync service flush preserves DATA for other readers in a mixed datagram" {
  let context = dispatch_test_participant()
  defer context.close()
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let dispatcher = RosEndpointDispatcher::new_buffering_unmatched()
  let server = DdsServiceServer::new_with_dispatch(
    dispatch_test_server_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
    DdsRpcInline,
    Dispatched(dispatcher, Some(context.participant)),
  ).unwrap()
  let middleware = server.middleware.unwrap()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source = source_socket.local_addr()
  let remote_writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let other_reader_id = @core.EntityId::new(b"oth", 0xC7).unwrap()
  let mut other_calls = 0
  let _other_route = dispatcher.register(
    Reader,
    other_reader_id,
    @core.Guid::new(remote_prefix, remote_writer_id),
    async fn(_message, _source) {
      @async.pause()
      other_calls += 1
      Ok(())
    },
    fn() {  },
  )
  let message = @core.Message::new(
    @core.Header::new(remote_prefix, dispatch_test_vendor()),
  )
  message.add(
    @core.DataSubmessage::new(
      middleware.request_reader_id,
      remote_writer_id,
      1L,
      b"target",
    ).to_submessage(),
  )
  message.add(
    @core.DataSubmessage::new(other_reader_id, remote_writer_id, 1L, b"other").to_submessage(),
  )
  dispatcher.buffer_pending_unmatched(message, source)
  middleware.flush_pending_incoming_sync().unwrap()
  assert_eq(middleware.pending_requests.length(), 1)
  assert_eq(other_calls, 0)
  assert_eq(dispatcher.pending_unmatched.length(), 1)
  middleware.flush_pending_incoming().unwrap()
  assert_eq(dispatcher.pending_unmatched.length(), 0)
  assert_eq(other_calls, 1)
  assert_eq(middleware.pending_requests.length(), 1)
  let (payload, _, _) = server.take_request().unwrap().unwrap()
  assert_eq(payload, b"target")
  server.close().unwrap()
}

///|
async test "sync service flush re-buffers request datagram on capacity overflow" {
  let context = dispatch_test_participant()
  defer context.close()
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let dispatcher = RosEndpointDispatcher::new_buffering_unmatched()
  let server = DdsServiceServer::new_with_dispatch(
    dispatch_test_server_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
    DdsRpcInline,
    Dispatched(dispatcher, Some(context.participant)),
  ).unwrap()
  let middleware = server.middleware.unwrap()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source = source_socket.local_addr()
  let remote_writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  for index in 0..<ROS_SERVICE_REQUEST_QUEUE_CAPACITY {
    let message = @core.DataSubmessage::new(
      middleware.request_reader_id,
      remote_writer_id,
      (index + 1).to_int64(),
      b"fill",
    ).to_message(remote_prefix, dispatch_test_vendor())
    middleware.handle_message(message, source).unwrap()
  }
  assert_eq(
    middleware.pending_requests.length(),
    ROS_SERVICE_REQUEST_QUEUE_CAPACITY,
  )
  let overflow = @core.DataSubmessage::new(
    middleware.request_reader_id,
    remote_writer_id,
    (ROS_SERVICE_REQUEST_QUEUE_CAPACITY + 1).to_int64(),
    b"overflow",
  ).to_message(remote_prefix, dispatch_test_vendor())
  dispatcher.buffer_pending_unmatched(overflow, source)
  match middleware.flush_pending_incoming_sync() {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("sync flush accepted a request past queue capacity")
  }
  assert_eq(dispatcher.pending_unmatched.length(), 1)
  assert_eq(
    middleware.pending_requests.length(),
    ROS_SERVICE_REQUEST_QUEUE_CAPACITY,
  )
  let (payload, _, _) = server.take_request().unwrap().unwrap()
  assert_eq(payload, b"fill")
  middleware.flush_pending_incoming().unwrap()
  assert_eq(dispatcher.pending_unmatched.length(), 0)
  assert_eq(
    middleware.pending_requests.length(),
    ROS_SERVICE_REQUEST_QUEUE_CAPACITY,
  )
  let mut last = b""
  for _ in 0..<ROS_SERVICE_REQUEST_QUEUE_CAPACITY {
    let (payload, _, _) = server.take_request().unwrap().unwrap()
    last = payload
  }
  assert_eq(last, b"overflow")
  server.close().unwrap()
}

///|
async test "sync service client flush re-buffers mixed response DATA and ACKNACK" {
  let context = dispatch_test_participant()
  defer context.close()
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let dispatcher = RosEndpointDispatcher::new_buffering_unmatched()
  let client = DdsServiceClient::new_with_dispatch(
    dispatch_test_client_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
    DdsRpcInline,
    Dispatched(dispatcher, Some(context.participant)),
  ).unwrap()
  let middleware = client.middleware.unwrap()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source = source_socket.local_addr()
  let remote_response_writer_id = @core.EntityId::new(b"srs", 0xC2).unwrap()
  let remote_request_reader_id = @core.EntityId::new(b"srq", 0xC7).unwrap()
  let message = @core.Message::new(
    @core.Header::new(remote_prefix, dispatch_test_vendor()),
  )
  message.add(
    @core.DataSubmessage::new(
      middleware.response_reader_id,
      remote_response_writer_id,
      1L,
      b"response",
    ).to_submessage(),
  )
  message.add(
    @core.AckNackSubmessage::new(
      remote_request_reader_id,
      middleware.request_writer_id,
      1L,
      1U,
      [0x80000000U],
      1U,
    )
    .unwrap()
    .to_submessage(),
  )
  dispatcher.buffer_pending_unmatched(message, source)
  middleware.flush_pending_incoming_sync().unwrap()
  assert_eq(middleware.responses.length(), 1)
  assert_eq(dispatcher.pending_unmatched.length(), 1)
  middleware.flush_pending_incoming().unwrap()
  assert_eq(dispatcher.pending_unmatched.length(), 0)
  assert_eq(middleware.responses.length(), 1)
  assert_eq(middleware.control_pending, 1)
  client.close().unwrap()
}

///|
async test "sync service client flush re-buffers response datagram on capacity overflow" {
  let context = dispatch_test_participant()
  defer context.close()
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let dispatcher = RosEndpointDispatcher::new_buffering_unmatched()
  let client = DdsServiceClient::new_with_dispatch(
    dispatch_test_client_config(
      local_prefix,
      remote_prefix,
      context.user_socket,
    ),
    DdsRpcInline,
    Dispatched(dispatcher, Some(context.participant)),
  ).unwrap()
  let middleware = client.middleware.unwrap()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source = source_socket.local_addr()
  let remote_response_writer_id = @core.EntityId::new(b"srs", 0xC2).unwrap()
  for index in 0..<ROS_SERVICE_RESPONSE_QUEUE_CAPACITY {
    let message = @core.DataSubmessage::new(
      middleware.response_reader_id,
      remote_response_writer_id,
      (index + 1).to_int64(),
      b"fill",
    ).to_message(remote_prefix, dispatch_test_vendor())
    middleware.handle_message(message, source).unwrap()
  }
  assert_eq(middleware.responses.length(), ROS_SERVICE_RESPONSE_QUEUE_CAPACITY)
  let overflow = @core.DataSubmessage::new(
    middleware.response_reader_id,
    remote_response_writer_id,
    (ROS_SERVICE_RESPONSE_QUEUE_CAPACITY + 1).to_int64(),
    b"overflow",
  ).to_message(remote_prefix, dispatch_test_vendor())
  dispatcher.buffer_pending_unmatched(overflow, source)
  match middleware.flush_pending_incoming_sync() {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("sync flush accepted a response past queue capacity")
  }
  assert_eq(dispatcher.pending_unmatched.length(), 1)
  assert_eq(middleware.responses.length(), ROS_SERVICE_RESPONSE_QUEUE_CAPACITY)
  ignore(middleware.responses.remove(0))
  middleware.flush_pending_incoming().unwrap()
  assert_eq(dispatcher.pending_unmatched.length(), 0)
  assert_eq(middleware.responses.length(), ROS_SERVICE_RESPONSE_QUEUE_CAPACITY)
  assert_eq(
    middleware.responses[ROS_SERVICE_RESPONSE_QUEUE_CAPACITY - 1].data.serialized_payload(),
    b"overflow",
  )
  client.close().unwrap()
}
