///|
test "cli normalizes and validates ros topic names" {
  assert_eq(normalize_ros_topic_name("chatter").unwrap(), "/chatter")
  assert_eq(normalize_ros_topic_name("/chatter").unwrap(), "/chatter")
  assert_true(normalize_ros_topic_name("") is Err(_))
  assert_true(normalize_ros_topic_name("bad topic") is Err(_))
  assert_true(normalize_ros_topic_name("/a//b") is Err(_))
}

///|
test "cli parses playback rate multipliers in thousandths" {
  assert_eq(parse_rate_milli("1.0").unwrap(), 1000U)
  assert_eq(parse_rate_milli("0.5").unwrap(), 500U)
  assert_eq(parse_rate_milli("2.25").unwrap(), 2250U)
  assert_true(parse_rate_milli("0") is Err(_))
  assert_true(parse_rate_milli("1.2345") is Err(_))
  assert_true(parse_rate_milli("abc") is Err(_))
}
