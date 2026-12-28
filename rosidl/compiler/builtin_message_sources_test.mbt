///|
test "synthetic service message sources parse through the message parser" {
  let time = @compiler.parse_message(
    "builtin_interfaces",
    "msg",
    "Time",
    @compiler.builtin_message_source("builtin_interfaces", "Time").unwrap(),
  ).unwrap()
  assert_eq(time.fields().length(), 2)
  assert_eq(time.fields()[0].name(), "sec")
  assert_eq(time.fields()[1].name(), "nanosec")
  let info = @compiler.parse_message(
    "service_msgs",
    "msg",
    "ServiceEventInfo",
    @compiler.builtin_message_source("service_msgs", "ServiceEventInfo").unwrap(),
    nested_types=[
      @compiler.MessageTypeReference::new(
        "builtin_interfaces/msg/Time",
        @compiler.moon_message_type_name("Time"),
      ),
    ],
  ).unwrap()
  assert_eq(info.fields().length(), 4)
  assert_eq(info.fields()[1].type_name(), "builtin_interfaces/msg/Time")
  assert_eq(info.fields()[2].collection(), FixedArray(16))
}

///|
test "synthetic service message sources cover only the protocol messages" {
  assert_true(
    @compiler.builtin_message_source("builtin_interfaces", "Duration") is None,
  )
  assert_true(@compiler.builtin_message_source("std_msgs", "String") is None)
}
