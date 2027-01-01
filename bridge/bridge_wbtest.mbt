///|
test "relay endpoint parsing accepts host and bracketed IPv6" {
  assert_eq(
    parse_relay_endpoint("127.0.0.1:4443").unwrap(),
    ("127.0.0.1", 4443),
  )
  assert_eq(
    parse_relay_endpoint("relay.example:443").unwrap(),
    ("relay.example", 443),
  )
  assert_eq(parse_relay_endpoint("[::1]:4443").unwrap(), ("::1", 4443))
  assert_true(parse_relay_endpoint("localhost") is Err(_))
  assert_true(parse_relay_endpoint("localhost:0") is Err(_))
  assert_true(parse_relay_endpoint("localhost:65536") is Err(_))
  assert_true(parse_relay_endpoint(":4443") is Err(_))
  assert_true(parse_relay_endpoint("::1:4443") is Err(_))
  assert_true(parse_relay_endpoint("[::1]") is Err(_))
  assert_true(parse_relay_endpoint("[::1]:abc") is Err(_))
}

///|
test "bridge format parsing accepts json and cdr only" {
  assert_true(parse_bridge_format("json") is Ok(Json))
  assert_true(parse_bridge_format("cdr") is Ok(Cdr))
  assert_true(parse_bridge_format("JSON") is Err(_))
  assert_true(parse_bridge_format("xml") is Err(_))
  assert_true(parse_bridge_format("") is Err(_))
}

///|
test "namespace validation rejects empty and reserved fields" {
  assert_eq(validate_namespace("ros2"), Ok(()))
  assert_true(validate_namespace("") is Err(_))
  assert_true(validate_namespace(".") is Err(_))
  assert_true(validate_namespace(".session") is Err(_))
}

///|
test "ros topics map to normalized MoQ track names" {
  let chatter = track_name_for_topic("ros2", "/chatter").unwrap()
  assert_eq(chatter.namespace_fields.length(), 1)
  assert_eq(chatter.namespace_fields[0], @utf8.encode("ros2"))
  assert_eq(chatter.name, @utf8.encode("chatter"))
  let relative = track_name_for_topic("ros2", "chatter").unwrap()
  assert_eq(relative.name, @utf8.encode("chatter"))
  let nested = track_name_for_topic("ros2", "/robot/status").unwrap()
  assert_eq(nested.name, @utf8.encode("robot/status"))
  assert_true(track_name_for_topic("", "/chatter") is Err(_))
  assert_true(track_name_for_topic(".", "/chatter") is Err(_))
  assert_true(track_name_for_topic(".session", "/chatter") is Err(_))
  assert_true(track_name_for_topic("ros2", "/") is Err(_))
  assert_true(track_name_for_topic("ros2", "/a//b") is Err(_))
  assert_true(track_name_for_topic("ros2", "bad topic") is Err(_))
}

///|
test "MoQ track names map back to absolute ROS topics" {
  assert_eq(ros_topic_for_track("chatter").unwrap(), "/chatter")
  assert_eq(ros_topic_for_track("robot/status").unwrap(), "/robot/status")
  assert_true(ros_topic_for_track("/chatter") is Err(_))
  assert_true(ros_topic_for_track("") is Err(_))
  assert_true(ros_topic_for_track("a//b") is Err(_))
  assert_true(ros_topic_for_track("bad topic") is Err(_))
}

///|
test "decoded values convert to JSON without truncation" {
  assert_eq(Json::stringify(value_to_json(BoolValue(true))), "true")
  assert_eq(
    Json::stringify(value_to_json(SignedValue(9007199254740993L))),
    "9007199254740993",
  )
  assert_eq(
    Json::stringify(value_to_json(UnsignedValue(18446744073709551615UL))),
    "18446744073709551615",
  )
  assert_eq(Json::stringify(value_to_json(FloatValue(1.5))), "1.5")
  assert_eq(
    Json::stringify(value_to_json(FloatValue(@double.not_a_number))),
    "null",
  )
  assert_eq(
    Json::stringify(value_to_json(FloatValue(@double.infinity))),
    "null",
  )
  assert_eq(Json::stringify(value_to_json(StringValue("hi"))), "\"hi\"")
  assert_eq(
    Json::stringify(
      value_to_json(ArrayValue([SignedValue(1L), StringValue("x")])),
    ),
    "[1,\"x\"]",
  )
  assert_eq(
    Json::stringify(value_to_json(ObjectValue([("a", SignedValue(1L))]))),
    "{\"a\":1}",
  )
}

///|
test "sample JSON envelope keeps the documented key order" {
  let json = encode_sample_json(
    "/chatter",
    "std_msgs/msg/String",
    123L,
    ObjectValue([("data", StringValue("hello"))]),
  )
  assert_eq(
    json, "{\"topic\":\"/chatter\",\"type\":\"std_msgs/msg/String\",\"source_timestamp_ns\":123,\"value\":{\"data\":\"hello\"}}",
  )
}

///|
test "TLS trust options follow moq-mbt exclusivity rules" {
  assert_true(build_trust(true, [], [], false) is Ok(Insecure))
  assert_true(build_trust(false, [], [], false) is Ok(System))
  assert_true(build_trust(true, ["00"], [], false) is Err(_))
  assert_true(build_trust(true, [], ["root.pem"], false) is Err(_))
  assert_true(build_trust(true, [], [], true) is Err(_))
  assert_true(build_trust(false, [], [], true) is Err(_))
  assert_true(build_trust(false, ["zz"], [], false) is Err(_))
  assert_true(build_trust(false, ["00"], ["root.pem"], false) is Err(_))
}

///|
test "bridge mappings reject duplicates and bidirectional track conflicts" {
  assert_eq(
    validate_bridge_mappings("ros2", ["chatter", "/robot/status"], ["cmd"]),
    Ok(["/chatter", "/robot/status"]),
  )
  assert_true(
    validate_bridge_mappings("ros2", ["chatter", "/chatter"], []) is Err(_),
  )
  assert_true(validate_bridge_mappings("ros2", [], ["a", "a"]) is Err(_))
  assert_true(
    validate_bridge_mappings("ros2", ["/chatter"], ["chatter"]) is Err(_),
  )
  assert_true(validate_bridge_mappings("", ["/chatter"], []) is Err(_))
  assert_true(validate_bridge_mappings("ros2", [], ["/chatter"]) is Err(_))
}

///|
test "round-robin index wraps and tolerates an empty publisher list" {
  assert_eq(round_robin_index(0, 3, 0), 0)
  assert_eq(round_robin_index(2, 3, 1), 0)
  assert_eq(round_robin_index(1, 3, 2), 0)
  assert_eq(round_robin_index(0, 0, 0), 0)
}

///|
test "forwarding parameters only change state when FORWARD is present" {
  assert_eq(forwarding_parameter([Forward(true)]), Some(true))
  assert_eq(forwarding_parameter([Forward(false)]), Some(false))
  assert_eq(forwarding_parameter([]), None)
  assert_eq(forwarding_parameter([LargestObject(1UL, 2UL)]), None)
}

///|
test "only Normal object status is forwarded to ROS" {
  assert_true(object_status_is_normal(Normal))
  assert_true(!object_status_is_normal(EndOfGroup))
  assert_true(!object_status_is_normal(EndOfTrack))
}

///|
test "discovered QoS mirrors reliability, durability, history, and depth" {
  let profile = @rtps.SedpQos::new(
    @rtps.RELIABILITY_RELIABLE,
    @rtps.DURABILITY_TRANSIENT_LOCAL,
    @rtps.HISTORY_KEEP_ALL,
    7,
  )
  let qos = qos_from_sedp(profile)
  assert_eq(qos.reliability(), Reliable)
  assert_eq(qos.durability(), TransientLocal)
  assert_eq(qos.history(), KeepAll)
  assert_eq(qos.depth(), 7)
}
