///|
test "ROS topic descriptor maps names into SEDP identity" {
  let topic = match
    @endpoints.RosTopic::from_name("/chatter", "std_msgs", "msg", "String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(topic.ros_name(), "/chatter")
  assert_eq(topic.dds_name(), "rt/chatter")
  assert_eq(topic.dds_type_name(), "std_msgs::msg::dds_::String_")
  assert_eq(topic.package_name(), "std_msgs")
  assert_eq(topic.interface_namespace(), "msg")
  assert_eq(topic.type_name(), "String")
  assert_eq(topic.name().value(), "/chatter")
  assert_eq(
    topic.type_identity(),
    @names.RosTypeIdentity::new("std_msgs", "msg", "String").unwrap(),
  )
}

///|
test "ROS topic descriptor accepts a discovered DDS identity" {
  let topic = match
    @endpoints.RosTopic::from_dds(
      "/chatter", "rt/chatter", "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(topic.ros_name(), "/chatter")
  assert_eq(topic.dds_name(), "rt/chatter")
  assert_eq(topic.dds_type_name(), "std_msgs::msg::dds_::String_")
  assert_true(
    @endpoints.RosTopic::from_dds(
      "/chatter", "rt/other", "std_msgs::msg::dds_::String_",
    )
    is Err(_),
  )
  assert_true(
    @endpoints.RosTopic::from_dds(
      "/chatter", "rt/chatter", "std_msgs::msg::String",
    )
    is Err(_),
  )
}

///|
test "ROS topic descriptors normalize relative names" {
  let relative = match
    @endpoints.RosTopic::from_name("chatter", "std_msgs", "msg", "String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let absolute = match
    @endpoints.RosTopic::from_name("/chatter", "std_msgs", "msg", "String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(relative, absolute)
  assert_eq(relative.ros_name(), "/chatter")
  assert_eq(relative.dds_name(), "rt/chatter")
  assert_eq(
    @endpoints.RosTopic::from_dds(
      "chatter", "rt/chatter", "std_msgs::msg::dds_::String_",
    ),
    Ok(absolute),
  )
}

///|
test "ROS topic descriptors reject malformed names and type identities" {
  assert_true(
    @endpoints.RosTopic::from_name("", "std_msgs", "msg", "String") is Err(_),
  )
  assert_true(
    @endpoints.RosTopic::from_name("/bad//name", "std_msgs", "msg", "String")
    is Err(_),
  )
  assert_true(
    @endpoints.RosTopic::from_name("/chatter", "std-msgs", "msg", "String")
    is Err(_),
  )
  assert_true(
    @endpoints.RosTopic::from_name("/chatter", "std_msgs", "topic", "String")
    is Err(_),
  )
  assert_true(
    @endpoints.RosTopic::from_type_path("/chatter", "std_msgs/msg/String")
    is Ok(_),
  )
  assert_true(
    @endpoints.RosTopic::from_type_path("/chatter", "std_msgs/String") is Err(_),
  )
}

///|
fn topic_test_message_type(
  package_name : String,
  interface_namespace : String,
  type_name : String,
) -> @message_type.RosMessageType[Int32] {
  @message_type.RosMessageType::from_parts(
    package_name,
    interface_namespace,
    type_name,
    "RIHS01_0000000000000000000000000000000000000000000000000000000000000001",
    fn(value) {
      let writer = @cdr.Writer::new()
      writer.write_i32(value)
      Ok(writer.to_bytes())
    },
    fn(payload) {
      let reader = match @cdr.Reader::from_bytes(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let value = match reader.read_i32() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if !reader.remaining_is_zero_filled() {
        return Err(
          @errors.RosError::invalid_data("trailing bytes after topic test"),
        )
      }
      Ok(value)
    },
    fn(value, writer) {
      writer.write_i32(value)
      Ok(())
    },
    fn(reader) { reader.read_i32() },
  ).unwrap()
}

///|
test "typed ROS topic descriptor validates identity and encodes messages" {
  let message_type = topic_test_message_type("std_msgs", "msg", "String")
  let topic_type = @endpoints.RosTopicType::from_name("/chatter", message_type).unwrap()
  assert_eq(topic_type.topic().dds_name(), "rt/chatter")
  assert_eq(topic_type.message_type().type_name(), "String")
  let payload = topic_type.encode(42).unwrap()
  assert_eq(topic_type.decode(payload), Ok(42))

  let mismatched_topic = @endpoints.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "Other",
  ).unwrap()
  assert_true(
    @endpoints.RosTopicType::new(mismatched_topic, message_type) is Err(_),
  )
  assert_true(
    @endpoints.RosTopicType::from_name("/bad//name", message_type) is Err(_),
  )
}
