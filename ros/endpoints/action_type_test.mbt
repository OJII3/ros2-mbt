///|
fn fibonacci_action_message_type(
  package_name : String,
  type_name : String,
  hash : String,
) -> @message_type.RosMessageType[Int32] {
  @message_type.RosMessageType::from_parts(
    package_name,
    "action",
    type_name,
    hash,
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
          @errors.RosError::invalid_data("trailing bytes after action test"),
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
fn fibonacci_goal_type() -> @message_type.RosMessageType[Int32] {
  fibonacci_action_message_type(
    "example_interfaces", "Fibonacci_Goal", "RIHS01_0000000000000000000000000000000000000000000000000000000000000001",
  )
}

///|
fn fibonacci_result_type() -> @message_type.RosMessageType[Int32] {
  fibonacci_action_message_type(
    "example_interfaces", "Fibonacci_Result", "RIHS01_0000000000000000000000000000000000000000000000000000000000000002",
  )
}

///|
fn fibonacci_feedback_type() -> @message_type.RosMessageType[Int32] {
  fibonacci_action_message_type(
    "example_interfaces", "Fibonacci_Feedback", "RIHS01_0000000000000000000000000000000000000000000000000000000000000003",
  )
}

///|
test "typed ROS action descriptor validates and encodes all messages" {
  let goal_type = fibonacci_goal_type()
  let result_type = fibonacci_result_type()
  let feedback_type = fibonacci_feedback_type()
  let action_type = @endpoints.RosActionType::from_name(
    "/fibonacci", "example_interfaces", "Fibonacci", goal_type, result_type, feedback_type,
  ).unwrap()
  assert_eq(action_type.action().ros_name(), "/fibonacci")
  assert_eq(action_type.action().package_name(), "example_interfaces")
  assert_eq(action_type.action().action_name(), "Fibonacci")
  assert_eq(action_type.goal_type().type_name(), "Fibonacci_Goal")
  assert_eq(action_type.result_type().type_name(), "Fibonacci_Result")
  assert_eq(action_type.feedback_type().type_name(), "Fibonacci_Feedback")
  assert_eq(action_type.decode_goal(action_type.encode_goal(5).unwrap()), Ok(5))
  assert_eq(
    action_type.decode_result(action_type.encode_result(6).unwrap()),
    Ok(6),
  )
  assert_eq(
    action_type.decode_feedback(action_type.encode_feedback(7).unwrap()),
    Ok(7),
  )
}

///|
test "typed ROS action descriptor rejects mismatched message identities" {
  let action = @endpoints.RosAction::from_name(
    "/fibonacci", "example_interfaces", "Fibonacci",
  ).unwrap()
  let goal_type = fibonacci_goal_type()
  let result_type = fibonacci_result_type()
  let feedback_type = fibonacci_feedback_type()
  assert_true(
    @endpoints.RosActionType::new(action, result_type, goal_type, feedback_type)
    is Err(_),
  )
  let wrong_namespace = fibonacci_action_message_type(
    "example_interfaces", "Fibonacci_Goal", "RIHS01_0000000000000000000000000000000000000000000000000000000000000004",
  )
  let wrong_namespace_type = @message_type.RosMessageType::from_parts(
    "example_interfaces",
    "msg",
    "Fibonacci_Goal",
    "RIHS01_0000000000000000000000000000000000000000000000000000000000000004",
    fn(value) { wrong_namespace.encode(value) },
    fn(payload) { wrong_namespace.decode(payload) },
    fn(value, writer) { wrong_namespace.write_body(writer, value) },
    fn(reader) { wrong_namespace.read_body(reader) },
  ).unwrap()
  assert_true(
    @endpoints.RosActionType::new(
      action, wrong_namespace_type, result_type, feedback_type,
    )
    is Err(_),
  )
  let wrong_package_type = fibonacci_action_message_type(
    "other_interfaces", "Fibonacci_Feedback", "RIHS01_0000000000000000000000000000000000000000000000000000000000000005",
  )
  assert_true(
    @endpoints.RosActionType::new(
      action, goal_type, result_type, wrong_package_type,
    )
    is Err(_),
  )
}

///|
test "action type hashes validate RIHS01 strings" {
  let valid = "RIHS01_0000000000000000000000000000000000000000000000000000000000000001"
  assert_true(
    @endpoints.RosActionTypeHashes::from_parts(
      valid, valid, valid, valid, valid, valid, valid, valid,
    )
    is Ok(_),
  )
  assert_true(
    @endpoints.RosActionTypeHashes::from_parts(
      "RIHS01_short", valid, valid, valid, valid, valid, valid, valid,
    )
    is Err(_),
  )
}
