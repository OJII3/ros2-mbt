///|
test "topic summaries skip non-ROS endpoints instead of failing the list" {
  let graph = @dds_core.RosDiscoveryGraph::new()
  let prefix = @rtps.GuidPrefix::from_array([
    12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23,
  ]).unwrap()
  let valid = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, @rtps.EntityId::new(b"pub", 0xC2).unwrap()),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let non_ros_type = @rtps.SedpEndpointData::new(
    Subscription,
    @rtps.Guid::new(prefix, @rtps.EntityId::new(b"sub", 0xC7).unwrap()),
    "rt/chatter",
    "not_a_ros_type",
  ).unwrap()
  let non_ros_topic = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, @rtps.EntityId::new(b"bad", 0xC2).unwrap()),
    "not_a_ros_topic",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  graph.ingest(Publication(valid))
  graph.ingest(Subscription(non_ros_type))
  graph.ingest(Publication(non_ros_topic))
  let topics = topic_summaries(graph, true).unwrap()
  assert_eq(topics.length(), 1)
  assert_eq(topics[0].ros_name, "/chatter")
  assert_eq(topics[0].type_names, ["std_msgs/msg/String"])
  assert_eq(topics[0].publishers, 1)
  assert_eq(topics[0].subscriptions, 0)
}
