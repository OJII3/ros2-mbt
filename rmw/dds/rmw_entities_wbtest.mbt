///|
fn[C : @rmw.Context] rmw_context_graph(context : C) -> @rmw.Graph {
  context.graph()
}

///|
fn[C : @rmw.Context] rmw_context_close(context : C) -> Unit {
  context.close()
}

///|
async fn[N : @rmw.Node] rmw_node_set_identity(
  node : N,
  node_namespace : String,
  node_name : String,
) -> Result[Unit, @errors.RosError] {
  node.set_node_identity(node_namespace, node_name)
}

///|
fn[N : @rmw.Node] rmw_node_graph(node : N) -> @rmw.Graph {
  node.graph()
}

///|
fn[N : @rmw.Node] rmw_node_close(node : N) -> Unit {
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
fn[P : @rmw.Publisher] rmw_publisher_close(publisher : P) -> Unit {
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
async fn[S : @rmw.Subscription] rmw_subscription_take(
  subscription : S,
) -> Result[Bytes?, @errors.RosError] {
  subscription.take()
}

///|
fn[S : @rmw.Subscription] rmw_subscription_close(subscription : S) -> Unit {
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
async fn[C : @rmw.Client] rmw_client_close(
  client : C,
) -> Result[Unit, @errors.RosError] {
  client.close()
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
  rmw_context_close(context.participant)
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
  rmw_node_set_identity(middleware, "/demo", "trait_node").unwrap()
  let graph = rmw_node_graph(middleware)
  assert_eq(graph.node_names().length(), 1)
  assert_eq(graph.node_names()[0].full_name(), "/demo/trait_node")
  rmw_node_close(middleware)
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
  rmw_node_set_identity(middleware, "/demo", "publisher_node").unwrap()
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
  rmw_publisher_close(publisher)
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
  rmw_node_set_identity(middleware, "/demo", "invalid_qos_node").unwrap()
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
  rmw_node_set_identity(middleware, "/demo", "xcdr2_node").unwrap()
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
  rmw_subscription_close(subscription)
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
  let publication = ros_topic_to_sedp(
    topic,
    Publication,
    @core.Guid::new(prefix, writer_id),
    qos~,
  ).unwrap()
  publication.add_unicast_locator(sender.local_unicast_locator().unwrap())
  let subscription = ros_topic_to_sedp(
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
  publisher.publish(b"hello").unwrap()
  let payload = match
    @async.with_timeout(5_000, async fn() { rmw_subscription_take(subscriber) }) {
    Ok(Some(payload)) => payload
    Ok(None) => fail("the subscription returned no payload")
    Err(message) => fail(message.to_string())
  }
  assert_eq(payload, b"hello")
  rmw_subscription_close(subscriber)
}

///|
async test "rmw Client and Service are implemented for service endpoints" {
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let client = RosServiceClient::new(
    dispatch_test_client_config(
      dispatch_test_prefix(0, 1),
      dispatch_test_prefix(2, 3),
      socket,
    ),
  ).unwrap()
  let server = RosServiceServer::new(
    dispatch_test_server_config(
      dispatch_test_prefix(4, 5),
      dispatch_test_prefix(6, 7),
      socket,
    ),
  ).unwrap()
  assert_eq(rmw_client_service(client), "/dispatch_test")
  assert_eq(rmw_client_type(client), "test_pkg/srv/Test")
  assert_eq(rmw_service_name(server), "/dispatch_test")
  assert_eq(rmw_service_type(server), "test_pkg/srv/Test")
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
  let _ = rmw_service_respond(
    server,
    @rmw.ServiceRequest::new(b"request", identity.to_bytes()),
    b"response",
  )
  rmw_client_close(client).unwrap()
  rmw_service_close(server).unwrap()
}
