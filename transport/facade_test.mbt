///|
test "transport facade exposes the curated high-level ROS transport API" {
  let executor = @transport.Executor::new()
  assert_true(!executor.is_running())
  let _node : @transport.RosNode? = None
  let _publisher : @transport.RosNodePublisher[Bytes]? = None
  let _subscription : @transport.RosSubscriptionHandle? = None
  let _timer : @transport.RosTimerHandle? = None
  let _service_client : @transport.RosServiceClient? = None
  let _service_server : @transport.RosServiceServer? = None
  let _action_client : @transport.RosActionClient? = None
  let _action_server : @transport.RosActionServer? = None
  let _action_goal : @transport.RosActionGoalHandle? = None
  let _action_result : @transport.RosActionResult[Int32]? = None
  let _action_payload : @transport.RosActionSendGoalPayload? = None
  let _action_request : @transport.RosActionSendGoalRequest[Int32]? = None
  let _parameter_client : @transport.RosParameterClient? = None
  let _node_graph = fn(node : @transport.RosNode) { node.graph() }
}

///|
test "transport facade re-exports RMW contracts and data types" {
  let qos = @transport.Qos::reliable(depth=3)
  assert_eq(qos.depth(), 3)
  let options = @transport.PublisherOptions::new(
    "/topic", "std_msgs/msg/String", "", qos,
  )
  assert_eq(options.topic_name(), "/topic")
  let subscription_options = @transport.SubscriptionOptions::new(
    "/topic", "std_msgs/msg/String", "", qos,
  )
  assert_eq(subscription_options.topic_name(), "/topic")
  let service_options = @transport.ServiceOptions::new(
    "/svc",
    "std_srvs/srv/Empty",
    "",
    "",
    @transport.Qos::services_default(),
  )
  assert_eq(service_options.service_name(), "/svc")
  let token = @transport.RequestToken::new(b"token")
  assert_eq(token.to_bytes(), b"token")
  let request = @transport.ServiceRequest::new(b"request", token)
  assert_eq(request.payload(), b"request")
  assert_eq(@transport.NodeInfo::new("n", "/ns").full_name(), "/ns/n")
  assert_eq(@transport.TopicInfo::new("/t", ["pkg/msg/T"]).name(), "/t")
  assert_eq(@transport.ServiceInfo::new("/s", ["pkg/srv/S"]).name(), "/s")
  let _endpoint : @transport.EndpointInfo? = None
  let _service_endpoint : @transport.ServiceEndpointInfo? = None
  let _graph : @transport.Graph? = None
  let _graph_builder : @transport.GraphBuilder? = None
  assert_true(@transport.Duration::infinite().is_infinite())
  let _reliability = @transport.Reliability::Reliable
  let _durability = @transport.Durability::Volatile
  let _history = @transport.History::KeepLast
  let _liveliness = @transport.Liveliness::Automatic
  let _kind = @transport.EndpointKind::Publisher
  let _node : &@transport.Node? = None
  let _factory : &@transport.NodeFactory? = None
  let _publisher : &@transport.Publisher? = None
  let _subscription : &@transport.Subscription? = None
  let _client : &@transport.Client? = None
  let _service : &@transport.Service? = None
  let _context : &@transport.Context? = None
  let _context_factory : &@transport.ContextFactory? = None
  let _type_support : &@transport.TypeSupport? = None
}
