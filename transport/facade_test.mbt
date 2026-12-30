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
    service_type_hash="",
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
  let _publisher : &@transport.Publisher? = None
  let _subscription : &@transport.Subscription? = None
  let _client : &@transport.Client? = None
  let _service : &@transport.Service? = None
  let _type_support : &@transport.TypeSupport? = None
}

///|
test "transport facade names callback and endpoint signature types" {
  let policy : @transport.CallbackErrorPolicy = Continue
  assert_eq(policy, Continue)
  let source : @transport.CallbackErrorSource = Timer(1)
  assert_eq(source, Timer(1))
  let executor = @transport.Executor::new()
  let callback_errors : Array[@transport.CallbackError] = executor.take_callback_errors()
  assert_eq(callback_errors.length(), 0)

  let error = @transport.RosError::invalid_state("x")
  assert_eq(error.kind(), InvalidState)

  let name = @transport.RosName::new("/chatter").unwrap()
  assert_eq(name.value(), "/chatter")
  let dds_kind : @transport.DdsTopicKind = Topic
  assert_eq(name.to_dds_topic_name(dds_kind), "rt/chatter")
  let identity = @transport.RosTypeIdentity::new(
    "rcl_interfaces", "msg", "ParameterDescriptor",
  ).unwrap()
  assert_eq(identity.to_type_path(), "rcl_interfaces/msg/ParameterDescriptor")
  let message_type = @transport.RosParameterDescriptor::type_support().unwrap()
  let typed_message_type : @transport.RosMessageType[
    @transport.RosParameterDescriptor,
  ] = message_type
  assert_eq(typed_message_type.identity(), identity)
  let hash = @transport.RosTypeHash::new(typed_message_type.hash().value()).unwrap()
  assert_eq(hash, typed_message_type.hash())

  let topic = @transport.RosTopic::new(name, identity)
  assert_eq(topic.ros_name(), "/chatter")
  let topic_from_name = @transport.RosTopic::from_name(
    "/chatter", "rcl_interfaces", "msg", "ParameterDescriptor",
  ).unwrap()
  assert_eq(topic_from_name, topic)
  let topic_type = @transport.RosTopicType::from_name(
    "/chatter", typed_message_type,
  ).unwrap()
  assert_eq(topic_type.topic().ros_name(), "/chatter")
  let service = @transport.RosService::from_name(
    "/add", "example_interfaces", "AddTwoInts",
  ).unwrap()
  assert_eq(service.ros_name(), "/add")
  let action = @transport.RosAction::from_name(
    "/fib", "example_interfaces", "Fibonacci",
  ).unwrap()
  assert_eq(action.ros_name(), "/fib")

  let goal_info = @transport.RosActionGoalInfo::new(b"0123456789abcdef", 1, 2U)
  assert_eq(goal_info.goal_id(), b"0123456789abcdef")
  let goal_status = @transport.RosActionGoalStatus::new(
    goal_info,
    @transport.ROS_ACTION_GOAL_STATUS_EXECUTING,
  )
  assert_eq(goal_status.status(), @transport.ROS_ACTION_GOAL_STATUS_EXECUTING)
  assert_eq(goal_status.goal_info(), goal_info)
  let cancel_request = @transport.RosCancelGoalRequest::new(goal_info)
  assert_eq(cancel_request.goal_info(), goal_info)
  let cancel_response = @transport.RosCancelGoalResponse::new(0, [goal_info])
  assert_eq(cancel_response.goals_canceling().length(), 1)

  let floating_point_range = @transport.RosParameterFloatingPointRange::new(
    0.0, 1.0, 0.5,
  )
  assert_eq(floating_point_range.from_value(), 0.0)
  let integer_range = @transport.RosParameterIntegerRange::new(0L, 10L, 2UL)
  assert_eq(integer_range.to_value(), 10L)
  let parameter_value = @transport.RosParameterValue::IntegerValue(1L)
  assert_true(!parameter_value.is_unset())
  let descriptor = @transport.RosParameterDescriptor::new(
    "p",
    @transport.ROS_PARAMETER_TYPE_INTEGER,
    "",
    "",
    false,
    false,
    floating_point_range~,
    integer_range~,
  )
  assert_eq(descriptor.name(), "p")
  assert_eq(descriptor.parameter_type(), @transport.ROS_PARAMETER_TYPE_INTEGER)
  assert_eq(descriptor.floating_point_range(), Some(floating_point_range))
  assert_eq(descriptor.integer_range(), Some(integer_range))
  let list_result = @transport.RosParameterListResult::new(["a"], ["b"])
  assert_eq(list_result.names(), ["a"])
  let set_result = @transport.RosParameterSetResult::new(true, "")
  assert_true(set_result.successful())

  let topic_types : Array[
    @transport.RosTopicType[@transport.RosParameterDescriptor],
  ] = []
  let service_types : Array[@transport.RosServiceType[Int32, Int32]] = []
  let action_types : Array[@transport.RosActionType[Int32, Int32, Int32]] = []
  let action_hashes : Array[@transport.RosActionTypeHashes] = []
  let status_constants : Array[Int32] = [
    @transport.ROS_ACTION_GOAL_STATUS_ABORTED,
    @transport.ROS_ACTION_GOAL_STATUS_ACCEPTED,
    @transport.ROS_ACTION_GOAL_STATUS_CANCELED,
    @transport.ROS_ACTION_GOAL_STATUS_CANCELING,
    @transport.ROS_ACTION_GOAL_STATUS_EXECUTING,
    @transport.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
    @transport.ROS_ACTION_GOAL_STATUS_UNKNOWN,
  ]
  let parameter_type_constants : Array[Int32] = [
    @transport.ROS_PARAMETER_TYPE_BOOL,
    @transport.ROS_PARAMETER_TYPE_BOOL_ARRAY,
    @transport.ROS_PARAMETER_TYPE_BYTE_ARRAY,
    @transport.ROS_PARAMETER_TYPE_DOUBLE,
    @transport.ROS_PARAMETER_TYPE_DOUBLE_ARRAY,
    @transport.ROS_PARAMETER_TYPE_INTEGER,
    @transport.ROS_PARAMETER_TYPE_INTEGER_ARRAY,
    @transport.ROS_PARAMETER_TYPE_NOT_SET,
    @transport.ROS_PARAMETER_TYPE_STRING,
    @transport.ROS_PARAMETER_TYPE_STRING_ARRAY,
  ]
  assert_eq(topic_types.length(), 0)
  assert_eq(service_types.length(), 0)
  assert_eq(action_types.length(), 0)
  assert_eq(action_hashes.length(), 0)
  assert_eq(status_constants.length(), 7)
  assert_eq(parameter_type_constants.length(), 10)
  assert_eq(@transport.ROS_ACTION_GOAL_STATUS_EXECUTING, 2)
  assert_eq(@transport.ROS_PARAMETER_TYPE_INTEGER, 2)

  let node_constructor = async fn(node_namespace : String, node_name : String) {
    @transport.RosNode::new(node_namespace, node_name)
  }
  ignore(node_constructor)
}

///|
test "transport facade re-exports name and type conversions with their types" {
  assert_eq(@transport.ros_name_to_dds("chatter", Topic).unwrap(), "rt/chatter")
  assert_eq(@transport.ros_topic_to_dds("/chatter").unwrap(), "rt/chatter")
  assert_eq(
    @transport.ros_service_request_to_dds("/add").unwrap(),
    "rq/addRequest",
  )
  assert_eq(
    @transport.ros_service_response_to_dds("/add").unwrap(),
    "rr/addReply",
  )
  let name = @transport.dds_topic_to_ros_name("rt/chatter").unwrap()
  assert_eq(name.value(), "/chatter")
  let identity = @transport.dds_type_to_ros_type("std_msgs::msg::dds_::String_").unwrap()
  assert_eq(identity.to_type_path(), "std_msgs/msg/String")
  assert_eq(
    @transport.ros_type_path_to_dds("std_msgs/msg/String").unwrap(),
    "std_msgs::msg::dds_::String_",
  )
  assert_eq(
    @transport.ros_type_to_dds("std_msgs", "msg", "String").unwrap(),
    "std_msgs::msg::dds_::String_",
  )
  let support = @transport.RosParameterDescriptor::type_support().unwrap()
  assert_true(@transport.ros_type_hash_is_valid(support.type_hash()))
  assert_eq(@transport.TYPE_HASH_HEX_LENGTH, 64)
  assert_true(support.type_hash().has_prefix(@transport.RIHS01_PREFIX))
  let reference = @transport.RosTypeReference::parse("std_msgs/msg/String").unwrap()
  assert_eq(reference.type_name(), "String")
}

///|
test "transport facade re-exports executor handlers and action goal tables" {
  let executor = @transport.Executor::new()
  let handler = @transport.RosExecutorHandler::new("h", fn() { Ok(false) })
  assert_eq(handler.name(), "h")
  assert_eq(executor.add_handler(handler), Ok(()))
  let table : @transport.RosActionGoalTable = @transport.RosActionGoalTable::new()
  assert_eq(table.length(), 0)
  let goal_id = @transport.generate_action_goal_id().unwrap()
  assert_eq(goal_id.length(), 16)
  let _goal : @transport.RosActionGoalHandle? = None
}
