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

///|
test "BridgeConfig::new enables automatic discovery with defaults" {
  let config = BridgeConfig::new("127.0.0.1", 4443)
  assert_eq(config.relay_host, "127.0.0.1")
  assert_eq(config.relay_port, 4443)
  assert_eq(config.path, "/interop")
  assert_eq(config.namespace_field, "ros2")
  assert_eq(config.discovery_ms, 1000)
  assert_true(config.all_topics)
  assert_true(config.all_tracks)
  assert_eq(config.ros_topics.length(), 0)
  assert_eq(config.moq_tracks.length(), 0)
}

///|
test "BridgeConfig::from_relay parses relay endpoints" {
  let config = BridgeConfig::from_relay("[::1]:4443").unwrap()
  assert_eq(config.relay_host, "::1")
  assert_eq(config.relay_port, 4443)
  assert_true(BridgeConfig::from_relay("missing-port") is Err(_))
}

///|
test "driver wait picks the earliest deadline with the MoQ poll cap" {
  assert_eq(bridge_wait_ms(1000L, None, None, 10L, None), 10)
  assert_eq(bridge_wait_ms(1000L, Some(1004L), None, 10L, None), 4)
  assert_eq(bridge_wait_ms(1000L, None, Some(7L), 10L, None), 7)
  assert_eq(bridge_wait_ms(1000L, Some(1004L), Some(2L), 10L, None), 2)
  assert_eq(bridge_wait_ms(1000L, Some(1004L), Some(2L), 10L, Some(1001L)), 1)
  assert_eq(bridge_wait_ms(1000L, Some(900L), None, 10L, None), 0)
  assert_eq(bridge_wait_ms(1000L, None, Some(100L), 10L, None), 10)
  assert_eq(bridge_wait_ms(1000L, None, Some(0L), 10L, None), 0)
}

///|
test "client deadline remaining is relative to the monotonic clock" {
  assert_eq(bridge_client_remaining_ms(None, 5000UL), None)
  assert_eq(bridge_client_remaining_ms(Some(4000UL), 5000UL), Some(0L))
  assert_eq(bridge_client_remaining_ms(Some(5000UL), 5000UL), Some(0L))
  assert_eq(bridge_client_remaining_ms(Some(5007UL), 5000UL), Some(7L))
  assert_eq(
    bridge_client_remaining_ms(Some(9223372036854775807UL), 0UL),
    Some(2147483647L),
  )
}

///|
test "driver polls DDS only on version change, queued samples, or initially" {
  assert_true(bridge_should_poll_dds(None, 1UL, false))
  assert_true(bridge_should_poll_dds(Some(1UL), 1UL, true))
  assert_true(bridge_should_poll_dds(Some(1UL), 2UL, false))
  assert_true(!bridge_should_poll_dds(Some(1UL), 1UL, false))
}

///|
test "missing MoQ session operations are a terminal failure" {
  match require_operations(None) {
    Err(Terminal(error)) =>
      assert_eq(
        error.to_string(),
        "invalid state: the MoQ session is not connected",
      )
    _ => assert_true(false)
  }
}

///|
test "Fail is terminal while FailSession is retryable" {
  let error = @errors.RosError::io("session ended")
  assert_true(failure_command_result(error, false, true) is Err(Terminal(_)))
  assert_true(failure_command_result(error, true, true) is Err(Retryable(_)))
  assert_true(failure_command_result(error, true, false) is Ok(_))
}
