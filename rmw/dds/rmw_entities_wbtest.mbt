///|
fn[C : @rmw.Context] rmw_context_graph(context : C) -> @rmw.Graph {
  context.graph()
}

///|
async fn[C : @rmw.Context] rmw_context_close(
  context : C,
) -> Result[Unit, @errors.RosError] {
  context.close()
}

///|
async fn[N : @rmw.Node] rmw_node_set_identity(
  node : N,
  node_name : String,
  node_namespace : String,
) -> Result[Unit, @errors.RosError] {
  node.set_node_identity(node_name, node_namespace)
}

///|
fn[N : @rmw.Node] rmw_node_graph(node : N) -> @rmw.Graph {
  node.graph()
}

///|
async fn[N : @rmw.Node] rmw_node_close(
  node : N,
) -> Result[Unit, @errors.RosError] {
  node.close()
}

///|
fn[P : @rmw.Publisher] rmw_publisher_topic(publisher : P) -> String {
  publisher.topic_name()
}

///|
fn[P : @rmw.Publisher] rmw_publisher_type(publisher : P) -> String {
  publisher.type_name()
}

///|
fn[P : @rmw.Publisher] rmw_publisher_hash(publisher : P) -> String {
  publisher.type_hash()
}

///|
fn[P : @rmw.Publisher] rmw_publisher_qos(publisher : P) -> @rmw.Qos {
  publisher.qos()
}

///|
async fn[P : @rmw.Publisher] rmw_publisher_publish(
  publisher : P,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  publisher.publish(payload)
}

///|
async fn[P : @rmw.Publisher] rmw_publisher_close(
  publisher : P,
) -> Result[Unit, @errors.RosError] {
  publisher.close()
}

///|
fn[S : @rmw.Subscription] rmw_subscription_topic(subscription : S) -> String {
  subscription.topic_name()
}

///|
fn[S : @rmw.Subscription] rmw_subscription_type(subscription : S) -> String {
  subscription.type_name()
}

///|
fn[S : @rmw.Subscription] rmw_subscription_hash(subscription : S) -> String {
  subscription.type_hash()
}

///|
fn[S : @rmw.Subscription] rmw_subscription_qos(subscription : S) -> @rmw.Qos {
  subscription.qos()
}

///|
async fn[S : @rmw.Subscription] rmw_subscription_take(
  subscription : S,
) -> Result[Bytes?, @errors.RosError] {
  subscription.take()
}

///|
async fn[S : @rmw.Subscription] rmw_subscription_close(
  subscription : S,
) -> Result[Unit, @errors.RosError] {
  subscription.close()
}

///|
fn[C : @rmw.Client] rmw_client_service(client : C) -> String {
  client.service_name()
}

///|
fn[C : @rmw.Client] rmw_client_type(client : C) -> String {
  client.type_name()
}

///|
fn[C : @rmw.Client] rmw_client_qos(client : C) -> @rmw.Qos {
  client.qos()
}

///|
async fn[C : @rmw.Client] rmw_client_close(
  client : C,
) -> Result[Unit, @errors.RosError] {
  client.close()
}

///|
async fn[C : @rmw.Client] rmw_client_request(
  client : C,
  payload : Bytes,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  client.request(payload)
}

///|
async fn[C : @rmw.Client] rmw_client_receive_response(
  client : C,
  token : @rmw.RequestToken,
) -> Result[Bytes, @errors.RosError] {
  client.receive_response(token)
}

///|
async fn[F : @rmw.ContextFactory] rmw_context_factory_create_node(
  factory : F,
  node_name : String,
  node_namespace : String,
) -> Result[&@rmw.Node, @errors.RosError] {
  factory.create_node(node_name, node_namespace)
}

///|
fn[S : @rmw.Service] rmw_service_take(
  service : S,
) -> Result[@rmw.ServiceRequest?, @errors.RosError] {
  service.take_request()
}

///|
fn[S : @rmw.Service] rmw_service_name(service : S) -> String {
  service.service_name()
}

///|
fn[S : @rmw.Service] rmw_service_type(service : S) -> String {
  service.type_name()
}

///|
fn[S : @rmw.Service] rmw_service_qos(service : S) -> @rmw.Qos {
  service.qos()
}

///|
async fn[S : @rmw.Service] rmw_service_close(
  service : S,
) -> Result[Unit, @errors.RosError] {
  service.close()
}

///|
async fn[S : @rmw.Service] rmw_service_respond(
  service : S,
  request : @rmw.ServiceRequest,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  service.respond(request, payload)
}

///|
async test "rmw Context is implemented for RosParticipant" {
  let context = dispatch_test_participant()
  defer context.close()
  let graph = rmw_context_graph(context.participant)
  assert_eq(graph.node_names().length(), 0)
  rmw_context_close(context.participant).unwrap()
}

///|
async test "rmw ContextFactory creates a node for RosParticipant" {
  let context = dispatch_test_participant()
  defer context.close()
  let node = rmw_context_factory_create_node(
    context.participant,
    "factory_node",
    "/demo",
  ).unwrap()
  let graph = node.graph()
  assert_eq(graph.node_names().length(), 1)
  assert_eq(graph.node_names()[0].full_name(), "/demo/factory_node")
  // The context handle is consumed by create_node.
  match context.participant.ensure_open() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a consumed context handle must reject ensure_open")
  }
  match rmw_context_close(context.participant) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a consumed context handle must reject close")
  }
  node.close().unwrap()
  // Closing the node closes the shared participant.
  assert_eq(context.participant.local_endpoints().length(), 0)
  assert_true(context.participant.allocate_endpoint_id(0x03) is Err(_))
}

///|
async test "rmw ContextFactory concurrent create_node allows one node" {
  let context = dispatch_test_participant()
  defer context.close()
  let mut first : Result[&@rmw.Node, @errors.RosError] = Err(
    @errors.RosError::invalid_state("first create_node did not run"),
  )
  let mut second : Result[&@rmw.Node, @errors.RosError] = Err(
    @errors.RosError::invalid_state("second create_node did not run"),
  )
  @async.with_task_group() <| group => {
    group.spawn_bg() <| () => {
      first = rmw_context_factory_create_node(
        context.participant,
        "first_node",
        "/demo",
      )
    }
    group.spawn_bg() <| () => {
      second = rmw_context_factory_create_node(
        context.participant,
        "second_node",
        "/demo",
      )
    }
  }
  let mut successes = 0
  let mut failures = 0
  for result in [first, second] {
    match result {
      Ok(node) => {
        successes += 1
        node.close().unwrap()
      }
      Err(error) => {
        failures += 1
        assert_eq(error.kind(), InvalidState)
      }
    }
  }
  assert_eq(successes, 1)
  assert_eq(failures, 1)
}

///|
async test "rmw ContextFactory rejects a second node for one participant" {
  let context = dispatch_test_participant()
  defer context.close()
  let first = rmw_context_factory_create_node(
    context.participant,
    "first_node",
    "/demo",
  ).unwrap()
  match
    rmw_context_factory_create_node(context.participant, "second_node", "/demo") {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a context must create at most one node")
  }
  let graph = first.graph()
  assert_eq(graph.node_names().length(), 1)
  assert_eq(graph.node_names()[0].full_name(), "/demo/first_node")
  first.close().unwrap()
}

///|
async test "rmw ContextFactory rejects a closed participant without creating a node" {
  let context = dispatch_test_participant()
  defer context.close()
  context.participant.close()
  match
    rmw_context_factory_create_node(context.participant, "closed_node", "/demo") {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a closed participant must not create a node")
  }
  assert_eq(rmw_context_graph(context.participant).node_names().length(), 0)
  assert_eq(context.participant.local_endpoints().length(), 0)
}

///|
async test "rmw Node is implemented for RosMiddleware" {
  let context = dispatch_test_participant()
  defer context.close()
  let middleware = RosMiddleware::new(
    context.participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  rmw_node_set_identity(middleware, "trait_node", "/demo").unwrap()
  let graph = rmw_node_graph(middleware)
  assert_eq(graph.node_names().length(), 1)
  assert_eq(graph.node_names()[0].full_name(), "/demo/trait_node")
  rmw_node_close(middleware).unwrap()
}

///|
async test "rmw Node returned by ContextFactory upcasts to NodeFactory" {
  let context = dispatch_test_participant()
  defer context.close()
  let node = rmw_context_factory_create_node(
    context.participant,
    "upcast_node",
    "/demo",
  ).unwrap()
  let factory : &@rmw.NodeFactory = node
  let publisher = factory
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/upcast_topic",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(),
      ),
    )
    .unwrap()
  assert_eq(publisher.topic_name(), "/upcast_topic")
  publisher.close().unwrap()
  node.close().unwrap()
}

///|
async test "rmw Publisher is implemented for MiddlewarePublisher" {
  let context = dispatch_test_participant()
  defer context.close()
  let middleware = RosMiddleware::new(
    context.participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  rmw_node_set_identity(middleware, "publisher_node", "/demo").unwrap()
  let writer_id = middleware.allocate_endpoint_id(0x03).unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let type_hash = "RIHS01_4444444444444444444444444444444444444444444444444444444444444444"
  let registration = middleware
    .begin_publisher_registration(
      topic,
      type_hash,
      MiddlewareQos::from_backend(@rtps_discovery.SedpQos::reliable(depth=5)),
      writer_id,
    )
    .unwrap()
  let publisher = registration.publisher
  assert_eq(rmw_publisher_topic(publisher), "/chatter")
  assert_eq(rmw_publisher_type(publisher), "std_msgs/msg/String")
  assert_eq(rmw_publisher_hash(publisher), type_hash)
  assert_eq(rmw_publisher_qos(publisher).depth(), 5)
  rmw_publisher_publish(publisher, b"hello").unwrap()
  rmw_publisher_close(publisher).unwrap()
  assert_eq(context.participant.local_endpoints().length(), 0)
  rmw_publisher_close(publisher).unwrap()
  registration.commit()
  middleware.close()
}

///|
async test "rmw Publisher rejects malformed DDS QoS at construction" {
  let context = dispatch_test_participant()
  defer context.close()
  let middleware = RosMiddleware::new(
    context.participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  rmw_node_set_identity(middleware, "invalid_qos_node", "/demo").unwrap()
  let writer_id = middleware.allocate_endpoint_id(0x03).unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let invalid_qos = MiddlewareQos::from_backend(
    @rtps_discovery.SedpQos::new(99U, 0U, 0U, 1),
  )
  let result = middleware.begin_publisher_registration(
    topic, "RIHS01_5555555555555555555555555555555555555555555555555555555555555555",
    invalid_qos, writer_id,
  )
  assert_true(result is Err(_))
  assert_false(middleware.has_local_endpoint(writer_id))
  middleware.close()
}

///|
async test "rmw Publisher rejects unsupported data representation at construction" {
  let context = dispatch_test_participant()
  defer context.close()
  let middleware = RosMiddleware::new(
    context.participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  rmw_node_set_identity(middleware, "xcdr2_node", "/demo").unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let xcdr2_id = middleware.allocate_endpoint_id(0x03).unwrap()
  let xcdr2_qos = MiddlewareQos::from_backend(
    @rtps_discovery.SedpQos::reliable(depth=5).with_data_representation([
      @rtps_discovery.DATA_REPRESENTATION_XCDR2,
    ]),
  )
  let xcdr2_result = middleware.begin_publisher_registration(
    topic, "RIHS01_6666666666666666666666666666666666666666666666666666666666666666",
    xcdr2_qos, xcdr2_id,
  )
  assert_true(xcdr2_result is Err(_))
  assert_false(middleware.has_local_endpoint(xcdr2_id))
  let unknown_id = middleware.allocate_endpoint_id(0x03).unwrap()
  let unknown_qos = MiddlewareQos::from_backend(
    @rtps_discovery.SedpQos::reliable(depth=5).with_data_representation([9]),
  )
  let unknown_result = middleware.begin_publisher_registration(
    topic, "RIHS01_7777777777777777777777777777777777777777777777777777777777777777",
    unknown_qos, unknown_id,
  )
  assert_true(unknown_result is Err(_))
  assert_false(middleware.has_local_endpoint(unknown_id))
  middleware.close()
}

///|
async test "rmw Subscription metadata is implemented for reliable subscriptions" {
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let subscription = dispatch_test_subscription(
    dispatch_test_prefix(0, 1),
    dispatch_test_prefix(2, 3),
    socket,
  )
  assert_eq(rmw_subscription_topic(subscription), "/dispatch_topic")
  assert_eq(rmw_subscription_type(subscription), "std_msgs/msg/String")
  assert_eq(rmw_subscription_hash(subscription), "")
  let reliable_qos = rmw_subscription_qos(subscription)
  assert_eq(reliable_qos.reliability(), Reliable)
  assert_eq(reliable_qos.durability(), Volatile)
  assert_eq(reliable_qos.history(), KeepLast)
  assert_eq(reliable_qos.depth(), 10)
  rmw_subscription_close(subscription).unwrap()
  match rmw_subscription_take(subscription) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a closed reliable subscription must reject take")
  }
}

///|
async test "rmw Subscription take is implemented for best-effort subscriptions" {
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let qos = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_BEST_EFFORT,
    @rtps_discovery.DURABILITY_VOLATILE,
    @rtps_discovery.HISTORY_KEEP_LAST,
    1,
  )
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let publication = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @core.Guid::new(prefix, writer_id),
    qos~,
  ).unwrap()
  publication.add_unicast_locator(sender.local_unicast_locator().unwrap())
  let subscription = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @core.Guid::new(prefix, reader_id),
    qos~,
  ).unwrap()
  subscription.add_unicast_locator(receiver.local_unicast_locator().unwrap())
  let publisher = ReliableRosPublisher::new(
    {
      topic,
      socket: sender,
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      writer_id,
      first_sequence_number: 1L,
    },
    subscription~,
  ).unwrap()
  let subscriber = RosSubscription::new_for_publication(
    topic, receiver, reader_id, publication,
  ).unwrap()
  assert_eq(rmw_subscription_hash(subscriber), "")
  let best_effort_qos = rmw_subscription_qos(subscriber)
  assert_eq(best_effort_qos.reliability(), BestEffort)
  assert_eq(best_effort_qos.durability(), Volatile)
  assert_eq(best_effort_qos.history(), KeepLast)
  assert_eq(best_effort_qos.depth(), 1)
  publisher.publish(b"hello").unwrap()
  let payload = match
    @async.with_timeout(5_000, async fn() { rmw_subscription_take(subscriber) }) {
    Ok(Some(payload)) => payload
    Ok(None) => fail("the subscription returned no payload")
    Err(message) => fail(message.to_string())
  }
  assert_eq(payload, b"hello")
  rmw_subscription_close(subscriber).unwrap()
  match rmw_subscription_take(subscriber) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a closed best-effort subscription must reject take")
  }
}

///|
async test "rmw Client and Service are implemented for service endpoints" {
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let client = DdsServiceClient::new(
    dispatch_test_client_config(
      dispatch_test_prefix(0, 1),
      dispatch_test_prefix(2, 3),
      socket,
    ),
  ).unwrap()
  let server = DdsServiceServer::new(
    dispatch_test_server_config(
      dispatch_test_prefix(4, 5),
      dispatch_test_prefix(6, 7),
      socket,
    ),
  ).unwrap()
  assert_eq(rmw_client_service(client), "/dispatch_test")
  assert_eq(rmw_client_type(client), "test_pkg/srv/Test")
  assert_eq(rmw_client_qos(client).reliability(), Reliable)
  assert_eq(rmw_client_qos(client).durability(), Volatile)
  assert_eq(rmw_client_qos(client).depth(), 10)
  assert_eq(rmw_service_name(server), "/dispatch_test")
  assert_eq(rmw_service_type(server), "test_pkg/srv/Test")
  assert_eq(rmw_service_qos(server).reliability(), Reliable)
  assert_eq(rmw_service_qos(server).durability(), Volatile)
  assert_eq(rmw_service_qos(server).depth(), 10)
  match rmw_service_take(server) {
    Ok(None) => ()
    Ok(Some(_)) => fail("expected no pending service request")
    Err(message) => fail(message.to_string())
  }
  let identity = @core.SampleIdentity::new(
    @core.Guid::new(
      dispatch_test_prefix(2, 3),
      @core.EntityId::new(b"srq", 0xC7).unwrap(),
    ),
    1L,
  ).unwrap()
  match
    rmw_service_respond(
      server,
      @rmw.ServiceRequest::new(
        b"request",
        @rmw.RequestToken::new(identity.to_bytes()),
      ),
      b"response",
    ) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("a fabricated service request token must be rejected")
  }
  rmw_client_close(client).unwrap()
  rmw_service_close(server).unwrap()
}

///|
async test "rmw Client request and receive_response convert request tokens" {
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let client = DdsServiceClient::new(
    dispatch_test_client_config(
      dispatch_test_prefix(2, 3),
      dispatch_test_prefix(0, 1),
      socket,
    ),
  ).unwrap()
  let token = rmw_client_request(client, b"request").unwrap()
  let expected = @core.SampleIdentity::new(
    @core.Guid::new(
      dispatch_test_prefix(2, 3),
      @core.EntityId::new(b"crs", 0xC7).unwrap(),
    ),
    1L,
  ).unwrap()
  assert_eq(token.to_bytes(), expected.to_bytes())
  let invalid_length = rmw_client_receive_response(
    client,
    @rmw.RequestToken::new(b"short"),
  )
  match invalid_length {
    Err(error) => {
      assert_eq(error.kind(), InvalidArgument)
      assert_eq(error.message(), "the service response token is invalid")
    }
    Ok(_) => fail("a malformed request token must be rejected")
  }
  let invalid_bytes = rmw_client_receive_response(
    client,
    @rmw.RequestToken::new(
      Bytes::from_array([
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
      ]),
    ),
  )
  match invalid_bytes {
    Err(error) => {
      assert_eq(error.kind(), InvalidArgument)
      assert_eq(error.message(), "the service response token is invalid")
    }
    Ok(_) => fail("an invalid request token must be rejected")
  }
  rmw_client_close(client).unwrap()
}

///|
async test "rmw Client request and Service response round trip through receive_response" {
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let client_prefix = dispatch_test_prefix(0, 1)
  let server_prefix = dispatch_test_prefix(2, 3)
  let client = DdsServiceClient::new(
    dispatch_test_client_config(client_prefix, server_prefix, socket),
  ).unwrap()
  let server = DdsServiceServer::new(
    dispatch_test_server_config(server_prefix, client_prefix, socket),
  ).unwrap()
  let token = rmw_client_request(client, b"request").unwrap()
  let (request_message, request_source) = test_receive(() => {
    receive_message(socket)
  }).unwrap()
  server.handle_message(request_message, request_source).unwrap()
  let (request_heartbeat, request_heartbeat_source) = test_receive(() => {
    receive_message(socket)
  }).unwrap()
  server.handle_message(request_heartbeat, request_heartbeat_source).unwrap()
  let request = match rmw_service_take(server).unwrap() {
    Some(value) => value
    None => fail("the service server did not receive the request")
  }
  assert_eq(request.payload(), b"request")
  assert_eq(request.token(), token)
  rmw_service_respond(server, request, b"response").unwrap()
  let (response_message, response_source) = test_receive(() => {
    receive_message(socket)
  }).unwrap()
  client.handle_message(response_message, response_source).unwrap()
  let (response_heartbeat, response_heartbeat_source) = test_receive(() => {
    receive_message(socket)
  }).unwrap()
  client.handle_message(response_heartbeat, response_heartbeat_source).unwrap()
  let response = test_receive(() => rmw_client_receive_response(client, token)).unwrap()
  assert_eq(response, b"response")
  rmw_client_close(client).unwrap()
  rmw_service_close(server).unwrap()
}

///|
async test "dispatched service client receive wakes on close without an external pump" {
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
  let identity = client.request(b"request").unwrap()
  let mut blocked : Result[(Bytes, @socket.Addr), @errors.RosError] = Err(
    @errors.RosError::invalid_state("service client receive did not run"),
  )
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => { blocked = client.receive_response(identity) }
      @async.pause()
      @async.sleep(20)
      client.close().unwrap()
    }
  })
  match blocked {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("service client close did not wake blocked receive")
  }
  assert_eq(dispatcher.route_count(), 0)
  client.close().unwrap()
}

///|
async test "dispatched service server receive wakes on close without an external pump" {
  let context = dispatch_test_participant()
  defer context.close()
  let dispatcher = RosEndpointDispatcher::new()
  let server = DdsServiceServer::new_with_dispatch(
    dispatch_test_server_config(
      dispatch_test_prefix(0, 1),
      dispatch_test_prefix(2, 3),
      context.user_socket,
    ),
    DdsRpcInline,
    Dispatched(dispatcher, Some(context.participant)),
  ).unwrap()
  let mut blocked : Result[
    (Bytes, @core.SampleIdentity, @socket.Addr),
    @errors.RosError,
  ] = Err(@errors.RosError::invalid_state("service server receive did not run"))
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => { blocked = server.receive_request() }
      @async.pause()
      @async.sleep(20)
      server.close().unwrap()
    }
  })
  match blocked {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("service server close did not wake blocked receive")
  }
  assert_eq(dispatcher.route_count(), 0)
  server.close().unwrap()
}

///|
async test "dispatched reliable subscription receives and wakes on close without an external pump" {
  let context = dispatch_test_participant()
  defer context.close()
  let topic = @ros_types.RosTopic::from_name(
    "/dispatch_topic", "std_msgs", "msg", "String",
  ).unwrap()
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(2, 3)
  let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let publication = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @core.Guid::new(remote_prefix, writer_id),
    qos=@rtps_discovery.SedpQos::reliable(),
  ).unwrap()
  dispatch_test_add_locator(publication, source_socket)
  let dispatcher = RosEndpointDispatcher::new()
  let subscription = ReliableRosSubscription::new_with_dispatch(
    {
      topic,
      socket: context.user_socket,
      guid_prefix: local_prefix,
      vendor_id: dispatch_test_vendor(),
      reader_id,
      publication,
    },
    Dispatched(dispatcher, Some(context.participant)),
  ).unwrap()
  let message = @core.DataSubmessage::new(reader_id, writer_id, 1L, b"sample").to_message(
    remote_prefix,
    dispatch_test_vendor(),
  )
  @wire.send_rtps_message(
    source_socket,
    message,
    context.user_socket.local_addr(),
  ).unwrap()
  let received = @async.with_timeout(1000, async fn() { subscription.receive() }).unwrap()
  assert_eq(received.0, b"sample")
  let mut blocked : Result[(Bytes, @socket.Addr), @errors.RosError] = Err(
    @errors.RosError::invalid_state("subscription receive did not run"),
  )
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => { blocked = subscription.receive() }
      @async.pause()
      @async.sleep(20)
      subscription.abort_dispatch()
    }
  })
  match blocked {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("reliable subscription close did not wake blocked receive")
  }
  assert_eq(dispatcher.route_count(), 0)
}

///|
async test "rmw Publisher close rejects publish and clears targets and routes" {
  let context = dispatch_test_participant()
  defer context.close()
  let middleware = RosMiddleware::new(
    context.participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  rmw_node_set_identity(middleware, "publisher_close_node", "/demo").unwrap()
  let writer_id = middleware.allocate_endpoint_id(0x03).unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let type_hash = "RIHS01_9999999999999999999999999999999999999999999999999999999999999999"
  let registration = middleware
    .begin_publisher_registration(
      topic,
      type_hash,
      MiddlewareQos::from_backend(@rtps_discovery.SedpQos::reliable(depth=5)),
      writer_id,
    )
    .unwrap()
  let publisher = registration.publisher
  let subscription = reliable_ros_wbtest_subscription(
    topic,
    dispatch_test_prefix(11, 10),
    @core.EntityId::new(b"sub", 0xC7).unwrap(),
    @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
  )
  publisher.add_subscription(subscription).unwrap()
  assert_eq(publisher.subscriber_count(), 1)
  assert_eq(middleware.dispatcher.route_count(), 1)
  registration.commit()
  rmw_publisher_close(publisher).unwrap()
  assert_eq(publisher.subscriber_count(), 0)
  assert_eq(middleware.dispatcher.route_count(), 0)
  assert_eq(context.participant.local_endpoints().length(), 0)
  match rmw_publisher_publish(publisher, b"after") {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a closed publisher must reject publish")
  }
  rmw_publisher_close(publisher).unwrap()
  middleware.close()
}

///|
async test "node close wakes a pending subscription take" {
  let context = dispatch_test_participant()
  defer context.close()
  let middleware = RosMiddleware::new(
    context.participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  let subscription = rmw_factory_create_subscription(
    middleware,
    @rmw.SubscriptionOptions::new(
      "/chatter",
      "std_msgs/msg/String",
      "",
      @rmw.Qos::reliable(),
    ),
  ).unwrap()
  middleware.begin_external_user_pump()
  let mut take_result : Result[Bytes?, @errors.RosError] = Err(
    @errors.RosError::invalid_state("subscription take did not run"),
  )
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        take_result = rmw_subscription_take(subscription)
      }
      @async.pause()
      @async.sleep(20)
      middleware.close()
    }
  })
  match take_result {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("node close did not wake the pending subscription take")
  }
  assert_eq(middleware.route_count(), 0)
  rmw_subscription_close(subscription).unwrap()
}

///|
async test "node close wakes a pending service client receive_response" {
  let context = dispatch_test_participant()
  defer context.close()
  let middleware = RosMiddleware::new(
    context.participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  let client = DdsServiceClient::new_with_dispatch(
    dispatch_test_client_config(
      dispatch_test_prefix(0, 1),
      dispatch_test_prefix(2, 3),
      context.user_socket,
    ),
    DdsRpcInline,
    Dispatched(middleware.dispatcher(), Some(context.participant)),
  ).unwrap()
  let identity = client.request(b"request").unwrap()
  let mut result : Result[(Bytes, @socket.Addr), @errors.RosError] = Err(
    @errors.RosError::invalid_state("service client receive did not run"),
  )
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => { result = client.receive_response(identity) }
      @async.pause()
      @async.sleep(20)
      middleware.close()
    }
  })
  match result {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("node close did not wake the pending service client receive")
  }
  client.close().unwrap()
  assert_eq(middleware.route_count(), 0)
}

///|
async test "participant close wakes a pending service server receive_request" {
  let context = dispatch_test_participant()
  defer context.close()
  let middleware = RosMiddleware::new(
    context.participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  let server = DdsServiceServer::new_with_dispatch(
    dispatch_test_server_config(
      dispatch_test_prefix(0, 1),
      dispatch_test_prefix(2, 3),
      context.user_socket,
    ),
    DdsRpcInline,
    Dispatched(middleware.dispatcher(), Some(context.participant)),
  ).unwrap()
  let mut result : Result[
    (Bytes, @core.SampleIdentity, @socket.Addr),
    @errors.RosError,
  ] = Err(@errors.RosError::invalid_state("service server receive did not run"))
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => { result = server.receive_request() }
      @async.pause()
      @async.sleep(20)
      context.participant.close()
    }
  })
  match result {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("participant close did not wake the pending service receive")
  }
  middleware.close()
  server.close().unwrap()
}

///|
async test "participant close wakes a pending subscription take" {
  let context = dispatch_test_participant()
  defer context.close()
  let middleware = RosMiddleware::new(
    context.participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  let subscription = rmw_factory_create_subscription(
    middleware,
    @rmw.SubscriptionOptions::new(
      "/chatter",
      "std_msgs/msg/String",
      "",
      @rmw.Qos::reliable(),
    ),
  ).unwrap()
  middleware.begin_external_user_pump()
  let mut take_result : Result[Bytes?, @errors.RosError] = Err(
    @errors.RosError::invalid_state("subscription take did not run"),
  )
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        take_result = rmw_subscription_take(subscription)
      }
      @async.pause()
      @async.sleep(20)
      context.participant.close()
    }
  })
  match take_result {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) =>
      fail("participant close did not wake the pending subscription take")
  }
  middleware.close()
  rmw_subscription_close(subscription).unwrap()
}

///|
async test "managed service factories succeed without a discovered peer" {
  let context = dispatch_test_participant()
  defer context.close()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let client = context.participant
    .create_service_client(service, timeout_ms=20)
    .unwrap()
  let server = context.participant
    .create_service_server(service, timeout_ms=20)
    .unwrap()
  assert_eq(context.participant.local_endpoints().length(), 4)
  match client.request(b"request") {
    Err(error) => assert_eq(error.kind(), Timeout)
    Ok(_) => fail("service client request succeeded without a peer")
  }
  match server.receive_request() {
    Err(error) => assert_eq(error.kind(), Timeout)
    Ok(_) => fail("service server receive succeeded without a peer")
  }
  client.close().unwrap()
  server.close().unwrap()
  assert_eq(context.participant.local_endpoints().length(), 0)
}

///|
async test "low-level reliable subscription close wakes a pending receive" {
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let subscription = dispatch_test_subscription(
    dispatch_test_prefix(0, 1),
    dispatch_test_prefix(2, 3),
    socket,
  )
  let mut result : Result[(Bytes, @socket.Addr), @errors.RosError] = Err(
    @errors.RosError::invalid_state("subscription receive did not run"),
  )
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => { result = subscription.receive() }
      @async.pause()
      @async.sleep(20)
      subscription.close().unwrap()
    }
  })
  match result {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) =>
      fail("low-level subscription close did not wake the pending receive")
  }
  match subscription.receive() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a closed low-level subscription must reject receive")
  }
}

///|
async test "RMW QoS getters return the configured local profile" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let topic_qos = @rmw.Qos::reliable(depth=3)
  let publisher = rmw_factory_create_publisher(
    pair.left_middleware,
    @rmw.PublisherOptions::new(
      "/qos_topic",
      "std_msgs/msg/String",
      rmw_factory_topic_hash(),
      topic_qos,
    ),
  ).unwrap()
  assert_eq(publisher.qos(), topic_qos)
  let subscription = rmw_factory_create_subscription(
    pair.right_middleware,
    @rmw.SubscriptionOptions::new(
      "/qos_topic",
      "std_msgs/msg/String",
      rmw_factory_topic_hash(),
      topic_qos,
    ),
  ).unwrap()
  assert_eq(subscription.qos(), topic_qos)
  let service_qos = @rmw.Qos::services_default()
  let client = rmw_factory_create_client(
    pair.left_middleware,
    @rmw.ServiceOptions::new(
      "/qos_service",
      "example_interfaces/srv/AddTwoInts",
      rmw_factory_request_hash(),
      rmw_factory_response_hash(),
      service_qos,
    ),
  ).unwrap()
  assert_eq(client.qos(), service_qos)
  let server = rmw_factory_create_service(
    pair.right_middleware,
    @rmw.ServiceOptions::new(
      "/qos_service",
      "example_interfaces/srv/AddTwoInts",
      rmw_factory_request_hash(),
      rmw_factory_response_hash(),
      service_qos,
    ),
  ).unwrap()
  assert_eq(server.qos(), service_qos)
  rmw_publisher_close(publisher).unwrap()
  rmw_subscription_close(subscription).unwrap()
  rmw_client_close(client).unwrap()
  rmw_service_close(server).unwrap()
}

///|
async test "middleware matching rejects remote transient and persistent durability" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let topic = @ros_types.RosTopic::from_name(
    "/durability_topic", "std_msgs", "msg", "String",
  ).unwrap()
  let hash = rmw_factory_topic_hash()
  let writer_id = pair.left_middleware.allocate_endpoint_id(0x03).unwrap()
  let registration = pair.left_middleware
    .begin_publisher_registration(
      topic,
      hash,
      MiddlewareQos::from_rmw(@rmw.Qos::reliable()).unwrap(),
      writer_id,
    )
    .unwrap()
  let locator = pair.right_user_socket.local_unicast_locator().unwrap()
  let remote_prefix = dispatch_test_prefix(2, 3)
  let transient_qos = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_TRANSIENT,
    @rtps_discovery.HISTORY_KEEP_LAST,
    10,
  )
  let persistent_qos = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_PERSISTENT,
    @rtps_discovery.HISTORY_KEEP_LAST,
    10,
  )
  let volatile_qos = @rtps_discovery.SedpQos::reliable()
  let remote_subscription_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let remote_publication_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let transient_subscription = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @core.Guid::new(remote_prefix, remote_subscription_id),
    qos=transient_qos,
    type_hash=hash,
  ).unwrap()
  transient_subscription.add_unicast_locator(locator)
  let persistent_subscription = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @core.Guid::new(remote_prefix, remote_subscription_id),
    qos=persistent_qos,
    type_hash=hash,
  ).unwrap()
  persistent_subscription.add_unicast_locator(locator)
  let volatile_subscription = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @core.Guid::new(remote_prefix, remote_subscription_id),
    qos=volatile_qos,
    type_hash=hash,
  ).unwrap()
  volatile_subscription.add_unicast_locator(locator)
  assert_false(registration.publisher.matches(transient_subscription))
  assert_false(registration.publisher.matches(persistent_subscription))
  assert_true(registration.publisher.matches(volatile_subscription))
  match registration.publisher.add_subscription(transient_subscription) {
    Err(error) => assert_eq(error.kind(), Protocol)
    Ok(_) => fail("publisher accepted a transient-durability subscription")
  }
  match registration.publisher.add_subscription(persistent_subscription) {
    Err(error) => assert_eq(error.kind(), Protocol)
    Ok(_) => fail("publisher accepted a persistent-durability subscription")
  }
  let transient_publication = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @core.Guid::new(remote_prefix, remote_publication_id),
    qos=transient_qos,
    type_hash=hash,
  ).unwrap()
  transient_publication.add_unicast_locator(locator)
  let persistent_publication = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @core.Guid::new(remote_prefix, remote_publication_id),
    qos=persistent_qos,
    type_hash=hash,
  ).unwrap()
  persistent_publication.add_unicast_locator(locator)
  let volatile_publication = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @core.Guid::new(remote_prefix, remote_publication_id),
    qos=volatile_qos,
    type_hash=hash,
  ).unwrap()
  volatile_publication.add_unicast_locator(locator)
  let reader_qos = MiddlewareQos::from_rmw(@rmw.Qos::reliable()).unwrap()
  assert_false(
    middleware_matches_reader(topic, reader_qos, transient_publication),
  )
  assert_false(
    middleware_matches_reader(topic, reader_qos, persistent_publication),
  )
  assert_true(
    middleware_matches_reader(topic, reader_qos, volatile_publication),
  )
  registration.publisher.stop_dispatch()
  registration.rollback(pair.left_middleware)
}

///|
async test "participant registration centrally rejects finite lifespan" {
  let context = dispatch_test_participant()
  defer context.close()
  let topic = @ros_types.RosTopic::from_name(
    "/lifespan_endpoint", "std_msgs", "msg", "String",
  ).unwrap()
  let endpoint_id = context.participant.allocate_endpoint_id(0x03).unwrap()
  let finite_qos = @rmw.Qos::reliable().with_lifespan(
    @rmw.Duration::from_seconds(1),
  )
  match
    context.participant.register_topic_endpoint_with_qos(
      topic,
      Publication,
      endpoint_id,
      finite_qos,
    ) {
    Err(error) => {
      assert_eq(error.kind(), Unsupported)
      assert_true(error.message().contains("does not enforce lifespan"))
    }
    Ok(_) => fail("participant accepted a finite-lifespan endpoint")
  }
  let finite_sedp = @rtps_discovery.SedpQos::default()
    .with_lifespan(1, 0)
    .unwrap()
  match
    context.participant.register_topic_endpoint(
      topic,
      Publication,
      endpoint_id,
      finite_sedp,
    ) {
    Err(error) => {
      assert_eq(error.kind(), Unsupported)
      assert_true(error.message().contains("does not enforce lifespan"))
    }
    Ok(_) => fail("participant accepted a raw finite-lifespan endpoint")
  }
  assert_eq(context.participant.local_endpoints().length(), 0)
  let transient_qos = @rmw.Qos::transient_local()
  context.participant
  .register_topic_endpoint_with_qos(
    topic,
    Publication,
    endpoint_id,
    transient_qos,
  )
  .unwrap()
  assert_eq(context.participant.local_endpoints().length(), 1)
  context.participant
  .unregister_endpoint(
    @core.Guid::new(
      context.participant.local_participant_guid().prefix(),
      endpoint_id,
    ),
  )
  .unwrap()
}

///|
async test "participant registration centrally validates non-empty type hashes" {
  let context = dispatch_test_participant()
  defer context.close()
  let topic = @ros_types.RosTopic::from_name(
    "/hash_endpoint", "std_msgs", "msg", "String",
  ).unwrap()
  let bad_hash = "RIHS01_not_a_valid_hash"
  let endpoint_id = context.participant.allocate_endpoint_id(0x03).unwrap()
  match
    context.participant.register_topic_endpoint(
      topic,
      Publication,
      endpoint_id,
      @rtps_discovery.SedpQos::default(),
      type_hash=bad_hash,
    ) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("participant accepted a malformed type hash")
  }
  let raw = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @core.Guid::new(
      context.participant.local_participant_guid().prefix(),
      endpoint_id,
    ),
    type_hash=bad_hash,
  ).unwrap()
  match context.participant.register_endpoint(raw) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("participant accepted a raw malformed type hash")
  }
  let service = @ros_types.RosService::from_name(
    "/hash_service", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let request_writer_id = context.participant
    .allocate_endpoint_id(0x03)
    .unwrap()
  let response_reader_id = context.participant
    .allocate_endpoint_id(0x04)
    .unwrap()
  match
    context.participant.register_service_client(
      service,
      request_writer_id,
      response_reader_id,
      request_type_hash=bad_hash,
    ) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("participant accepted a malformed service type hash")
  }
  assert_eq(context.participant.local_endpoints().length(), 0)
  let valid_hash = "RIHS01_dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
  context.participant
  .register_topic_endpoint(
    topic,
    Publication,
    endpoint_id,
    @rtps_discovery.SedpQos::default(),
    type_hash=valid_hash,
  )
  .unwrap()
  assert_eq(
    context.participant.local_endpoints()[0].type_hash(),
    Ok(Some(valid_hash)),
  )
}

///|
async test "failed node identity refresh restores identity and context state" {
  let context = dispatch_test_participant()
  defer context.close()
  let publication_id = @core.EntityId::new(b"gph", 0x03).unwrap()
  let subscription_id = @core.EntityId::new(b"gph", 0x04).unwrap()
  let local_prefix = context.participant.local_participant_guid().prefix()
  let remote_prefix = dispatch_test_prefix(2, 3)
  let remote_subscription = @ros_types.ros_discovery_info_to_sedp(
    Subscription,
    @core.Guid::new(remote_prefix, subscription_id),
  ).unwrap()
  let dead_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  remote_subscription.add_unicast_locator(
    dead_socket.local_unicast_locator().unwrap(),
  )
  let failing_publisher = ReliableRosDiscoveryPublisher::new_for_subscription({
    socket: dead_socket,
    guid_prefix: local_prefix,
    vendor_id: context.participant.local_vendor_id(),
    writer_id: publication_id,
    subscription: remote_subscription,
    first_sequence_number: 1L,
  }).unwrap()
  context.participant.ros_graph.graph_publishers.push({
    guid: remote_subscription.endpoint_guid(),
    publisher: failing_publisher,
  })
  // Closing the publisher socket makes the next graph announcement fail.
  dead_socket.close()
  context.participant.ros_graph.set_graph_endpoint_ids(
    publication_id, subscription_id,
  )
  match context.participant.set_ros_node_identity("/demo", "talker") {
    Err(_) => ()
    Ok(_) => fail("identity refresh succeeded with a failing graph publisher")
  }
  assert_true(context.participant.ros_node_namespace() is None)
  assert_true(context.participant.ros_node_name() is None)
  match context.participant.claim_ros_node_identity("/demo", "talker") {
    Err(_) => ()
    Ok(_) => fail("node claim succeeded with a failing graph publisher")
  }
  assert_false(context.participant.is_context_consumed())
  assert_true(context.participant.ros_node_namespace() is None)
  assert_true(context.participant.ros_node_name() is None)
  context.participant.ros_graph.graph_publishers.clear()
  context.participant.ros_graph.clear_graph_endpoint_ids()
  context.participant.set_ros_node_identity("/demo", "talker").unwrap()
  assert_eq(context.participant.ros_node_namespace(), Some("/demo"))
  assert_eq(context.participant.ros_node_name(), Some("talker"))
}

///|
async test "closing an RmwSubscription untracks its dispatcher signal" {
  let context = dispatch_test_participant()
  defer context.close()
  let middleware = RosMiddleware::new(
    context.participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  let subscription = rmw_factory_create_subscription(
    middleware,
    @rmw.SubscriptionOptions::new(
      "/signal_topic",
      "std_msgs/msg/String",
      rmw_factory_topic_hash(),
      @rmw.Qos::reliable(),
    ),
  ).unwrap()
  assert_eq(middleware.dispatcher().signals.length(), 1)
  rmw_subscription_close(subscription).unwrap()
  assert_eq(middleware.dispatcher().signals.length(), 0)
  middleware.close()
}
