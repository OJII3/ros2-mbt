///|
test "ros facade re-exports data-model and message APIs" {
  let name = @ros.RosName::new("/chatter").unwrap()
  assert_eq(name.value(), "/chatter")
  let kind : @ros.DdsTopicKind = Topic
  assert_eq(@ros.ros_name_to_dds("/chatter", kind).unwrap(), "rt/chatter")
  let support = @ros.StringMessage::type_support().unwrap()
  assert_true(@ros.ros_type_hash_is_valid(support.type_hash()))
  let topic = @ros.RosTopicType::from_name("/chatter", support).unwrap()
  assert_eq(topic.topic().ros_name(), "/chatter")
  assert_eq(@ros.FLOAT32, 7)
  assert_eq(@ros.STATUS_FIX, 0)
  assert_true(@ros.ros_parameter_type_is_valid(@ros.ROS_PARAMETER_TYPE_STRING))
}
