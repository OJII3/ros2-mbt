///|
fn fibonacci_action_message_type(
  type_name : String,
) -> @endpoints.RosMessageType[Int32] {
  @endpoints.RosMessageType::new(
    "example_interfaces",
    "action",
    type_name,
    "RIHS01_" + type_name,
    fn(value) {
      let writer = @cdr.Writer::new()
      writer.write_i32(value)
      Ok(writer.to_bytes())
    },
    fn(payload) {
      let reader = @cdr.Reader::from_bytes(payload).unwrap()
      reader.read_i32()
    },
  )
}

///|
test "typed ROS action descriptor validates and encodes all messages" {
  let goal_type = fibonacci_action_message_type("Fibonacci_Goal")
  let result_type = fibonacci_action_message_type("Fibonacci_Result")
  let feedback_type = fibonacci_action_message_type("Fibonacci_Feedback")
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
  let action = @endpoints.RosAction::new(
    "/fibonacci", "example_interfaces", "Fibonacci",
  ).unwrap()
  let goal_type = fibonacci_action_message_type("Fibonacci_Goal")
  let result_type = fibonacci_action_message_type("Fibonacci_Result")
  let feedback_type = fibonacci_action_message_type("Fibonacci_Feedback")
  assert_true(
    @endpoints.RosActionType::new(action, result_type, goal_type, feedback_type)
    is Err(_),
  )
  let wrong_namespace = @endpoints.RosMessageType::new(
    "example_interfaces",
    "msg",
    "Fibonacci_Goal",
    "RIHS01_goal",
    fn(value) { goal_type.encode(value) },
    fn(payload) { goal_type.decode(payload) },
  )
  assert_true(
    @endpoints.RosActionType::new(
      action, wrong_namespace, result_type, feedback_type,
    )
    is Err(_),
  )
  let wrong_package = @endpoints.RosMessageType::new(
    "other_interfaces",
    "action",
    "Fibonacci_Feedback",
    "RIHS01_feedback",
    fn(value) { feedback_type.encode(value) },
    fn(payload) { feedback_type.decode(payload) },
  )
  assert_true(
    @endpoints.RosActionType::new(action, goal_type, result_type, wrong_package)
    is Err(_),
  )
}
