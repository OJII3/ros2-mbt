///|
test "transport facade exposes the curated high-level ROS transport API" {
  let executor = @transport.Executor::new()
  assert_true(!executor.is_running())
  let graph = @transport.RosDiscoveryGraph::new()
  assert_eq(graph.participant_count(), 0)
  assert_eq(graph.publication_count(), 0)
  assert_eq(graph.subscription_count(), 0)
  let wire_format : @transport.RosServiceWireFormat = DdsRpcInline
  assert_eq(wire_format, DdsRpcInline)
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
  let _participant : @transport.RosParticipant? = None
  let _participant_config : @transport.RosParticipantDdsiConfig? = None
  let _node_graph = fn(node : @transport.RosNode) { node.graph() }
  let _factory_apis = facade_test_action_factory_apis
}

///|
async fn facade_test_action_factory_apis(
  participant : @transport.RosParticipant,
  action : @ros.RosAction,
  hashes : @ros.RosActionTypeHashes,
  typed : @ros.RosActionType[Int32, Int32, Int32],
) -> Unit {
  let _ = @transport.ros_participant_create_action_client(
    participant, action, hashes,
  )
  let _ = @transport.ros_participant_create_action_client_for(
    participant, typed, hashes,
  )
  let _ = @transport.ros_participant_create_action_server(
    participant, action, hashes,
  )
  let _ = @transport.ros_participant_create_action_server_for(
    participant, typed, hashes,
  )
  let _ = @transport.ros_participant_create_parameter_client(
    participant, "/node",
  )
  ()
}
