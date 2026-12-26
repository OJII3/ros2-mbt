///|
#derive(Eq, Debug)
struct TestActionGoal {
  order : Int32
}

///|
#derive(Eq, Debug)
struct TestActionResult {
  total : Int64
}

///|
#derive(Eq, Debug)
struct TestActionFeedback {
  sequence : Array[Int32]
}

///|
fn test_action_goal_write(
  goal : TestActionGoal,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_i32(goal.order)
  Ok(())
}

///|
fn test_action_goal_read(
  reader : @cdr.Reader,
) -> Result[TestActionGoal, @errors.RosError] {
  let order = match reader.read_i32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ order, })
}

///|
fn test_action_result_write(
  result : TestActionResult,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_i64(result.total)
  Ok(())
}

///|
fn test_action_result_read(
  reader : @cdr.Reader,
) -> Result[TestActionResult, @errors.RosError] {
  let total = match reader.read_i64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ total, })
}

///|
fn test_action_feedback_write(
  feedback : TestActionFeedback,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_u32(feedback.sequence.length().reinterpret_as_uint())
  for value in feedback.sequence {
    writer.write_i32(value)
  }
  Ok(())
}

///|
fn test_action_feedback_read(
  reader : @cdr.Reader,
) -> Result[TestActionFeedback, @errors.RosError] {
  let length = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if length < 0 || length > reader.remaining() / 4 {
    return Err(
      @errors.RosError::invalid_data("truncated test action feedback sequence"),
    )
  }
  let sequence : Array[Int32] = []
  for _ in 0..<length {
    match reader.read_i32() {
      Ok(value) => sequence.push(value)
      Err(message) => return Err(message)
    }
  }
  Ok({ sequence, })
}

///|
fn[T] test_action_message_type(
  type_name : String,
  write : (T, @cdr.Writer) -> Result[Unit, @errors.RosError],
  read : (@cdr.Reader) -> Result[T, @errors.RosError],
) -> @message_type.RosMessageType[T] {
  @message_type.RosMessageType::from_parts(
    "example_interfaces",
    "action",
    type_name,
    "RIHS01_5555555555555555555555555555555555555555555555555555555555555555",
    fn(value) {
      let writer = @cdr.Writer::new()
      match write(value, writer) {
        Ok(_) => Ok(writer.to_bytes())
        Err(message) => Err(message)
      }
    },
    fn(payload) {
      let reader = match @cdr.Reader::from_bytes(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let value = match read(reader) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if !reader.remaining_is_zero_filled() {
        return Err(
          @errors.RosError::invalid_data(
            "trailing bytes after test action message",
          ),
        )
      }
      Ok(value)
    },
    write,
    read,
  ).unwrap()
}

///|
fn test_action_type() -> @ros_endpoints.RosActionType[
  TestActionGoal,
  TestActionResult,
  TestActionFeedback,
] {
  @ros_endpoints.RosActionType::from_name(
    "/test_action",
    "example_interfaces",
    "TestAction",
    test_action_message_type(
      "TestAction_Goal", test_action_goal_write, test_action_goal_read,
    ),
    test_action_message_type(
      "TestAction_Result", test_action_result_write, test_action_result_read,
    ),
    test_action_message_type(
      "TestAction_Feedback", test_action_feedback_write, test_action_feedback_read,
    ),
  ).unwrap()
}

///|
test "typed action result response preserves alignment for int64 results" {
  let action_type = test_action_type()
  let result = TestActionResult::{ total: 123_456_789_012L, }
  let payload = ros_action_typed_get_result_response(
    action_type,
    @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
    result,
  ).unwrap()
  assert_eq(payload[4], @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED.to_byte())
  assert_eq(payload[5], 0)
  assert_eq(payload[11], 0)
  assert_eq(payload[12], 0x14)
  let decoded = ros_action_decode_get_result_response(action_type, payload).unwrap()
  assert_eq(decoded.status(), @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED)
  assert_eq(decoded.result(), result)
  assert_true(decoded.succeeded())

  let canceled = ros_action_decode_get_result_response(
    action_type,
    ros_action_typed_get_result_response(
      action_type,
      @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED,
      { total: -1L, },
    ).unwrap(),
  ).unwrap()
  assert_eq(canceled.status(), @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED)
  assert_eq(canceled.result(), { total: -1L, })
  assert_false(canceled.succeeded())
  assert_true(
    ros_action_typed_get_result_response(action_type, 128, result) is Err(_),
  )
}

///|
test "typed action goal and feedback envelopes preserve protocol framing" {
  let action_type = test_action_type()
  let goal_id = Bytes::from_array([
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
  ])
  let goal = TestActionGoal::{ order: 6, }
  let encoded_goal = action_type.encode_goal(goal).unwrap()
  let request = ros_action_send_goal_request(goal_id, encoded_goal).unwrap()
  let (parsed_goal_id, goal_payload) = ros_action_parse_send_goal_request(
    request,
  ).unwrap()
  assert_eq(parsed_goal_id, goal_id)
  assert_eq(action_type.decode_goal(goal_payload).unwrap(), goal)

  let feedback = TestActionFeedback::{ sequence: [0, 1, 1, 2], }
  let payload = ros_action_typed_feedback_message(
    action_type, goal_id, feedback,
  ).unwrap()
  let reader = @cdr.Reader::from_bytes(payload).unwrap()
  assert_eq(reader.read_byte_array(16).unwrap(), goal_id)
  assert_eq(action_type.feedback_type().read_body(reader).unwrap(), feedback)
  assert_true(reader.remaining_is_zero_filled())
  assert_true(
    ros_action_typed_feedback_message(
      action_type,
      Bytes::from_array([1]),
      feedback,
    )
    is Err(_),
  )
}

///|
test "typed action response decoding rejects malformed payloads" {
  let action_type = test_action_type()
  let result = TestActionResult::{ total: 5L, }
  let payload = ros_action_typed_get_result_response(
    action_type,
    @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
    result,
  ).unwrap()
  for length in 4..<payload.length() {
    assert_true(
      ros_action_decode_get_result_response(
        action_type,
        payload[:length].to_owned(),
      )
      is Err(_),
    )
  }
  let trailing = payload + Bytes::from_array([0, 0, 1, 0])
  assert_true(
    ros_action_decode_get_result_response(action_type, trailing) is Err(_),
  )
}
