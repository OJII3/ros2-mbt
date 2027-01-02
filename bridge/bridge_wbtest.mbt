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

///|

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
  assert_true(config.reconnect)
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
test "discovered publication tracks must use the configured namespace field" {
  let track = @protocol.TrackName::from_utf8_field("ros2", "chatter")
  assert_true(track_matches_namespace(track, "ros2"))
  assert_true(!track_matches_namespace(track, "other"))
  let nested = @protocol.TrackName::from_utf8_fields(
    ["ros2", "extra"],
    "chatter",
  )
  assert_true(!track_matches_namespace(nested, "ros2"))
}

///|
test "namespace helper and empty discovery state helpers behave" {
  let namespace_value = track_namespace_for_field("ros2")
  assert_eq(namespace_value.fields.length(), 1)
  assert_eq(namespace_value.fields[0], @utf8.encode("ros2"))
  let state = BridgeState::{
    ros_to_moq: [],
    moq_to_ros: [],
    publish_requests: {},
    subscribe_requests: {},
    in_flight: [],
    pending_terminal_streams: {},
    next_publisher: 0,
    reported_conflicts: {},
    auto_topic_retry_after: {},
    subscribe_tracks_active: false,
    subscribe_tracks_retry_after_ms: 0L,
    ros_to_moq_capacity_reported: false,
  }
  assert_eq(find_moq_to_ros_index(state, "chatter"), None)
  assert_eq(find_inactive_moq_to_ros_index(state), None)
  assert_true(!subscribe_requests_has_index(state, 0))
  state.subscribe_requests.set(1UL, 0)
  assert_true(subscribe_requests_has_index(state, 0))
}

///|
test "enqueue_payload drops the oldest payload when the queue is full" {
  let queue : Array[Bytes] = []
  for index in 0..<BRIDGE_QUEUE_LIMIT {
    enqueue_payload(queue, @utf8.encode(index.to_string()))
  }
  enqueue_payload(queue, b"overflow")
  assert_eq(queue.length(), BRIDGE_QUEUE_LIMIT)
  assert_eq(queue[0], @utf8.encode("1"))
  assert_eq(queue[queue.length() - 1], b"overflow")
}

///|
test "insert_front_bounded keeps the newest payloads at the front" {
  let queue : Array[Bytes] = []
  for index in 0..<BRIDGE_QUEUE_LIMIT {
    enqueue_payload(queue, @utf8.encode(index.to_string()))
  }
  insert_front_bounded(queue, b"requeued")
  assert_eq(queue.length(), BRIDGE_QUEUE_LIMIT)
  assert_eq(queue[0], b"requeued")
  assert_eq(queue[queue.length() - 1], @utf8.encode("62"))
  let short : Array[Bytes] = []
  insert_front_bounded(short, b"first")
  assert_eq(short.length(), 1)
  assert_eq(short[0], b"first")
}

///|
test "reconnect backoff doubles and caps without overflowing" {
  assert_eq(reconnect_delay_ms(0, 500L, 30000L), 500L)
  assert_eq(reconnect_delay_ms(1, 500L, 30000L), 1000L)
  assert_eq(reconnect_delay_ms(5, 500L, 30000L), 16000L)
  assert_eq(reconnect_delay_ms(6, 500L, 30000L), 30000L)
  assert_eq(reconnect_delay_ms(1000, 500L, 30000L), 30000L)
  assert_eq(
    reconnect_delay_ms(1000000000, 1L, 9223372036854775807L),
    9223372036854775807L,
  )
  assert_eq(reconnect_delay_ms(-1, 500L, 30000L), 500L)
  assert_eq(reconnect_delay_ms(3, 1000L, 500L), 500L)
  assert_eq(reconnect_delay_ms(3, 0L, 500L), 0L)
}

///|
test "remove_publish_requests_for_index removes only matching mappings" {
  let state = BridgeState::{
    ros_to_moq: [],
    moq_to_ros: [],
    publish_requests: {},
    subscribe_requests: {},
    in_flight: [],
    pending_terminal_streams: {},
    next_publisher: 0,
    reported_conflicts: {},
    auto_topic_retry_after: {},
    subscribe_tracks_active: false,
    subscribe_tracks_retry_after_ms: 0L,
    ros_to_moq_capacity_reported: false,
  }
  state.publish_requests.set(1UL, 0)
  state.publish_requests.set(2UL, 1)
  state.publish_requests.set(3UL, 0)
  assert_true(publish_requests_has_index(state, 0))
  assert_true(publish_requests_has_index(state, 1))
  assert_true(!publish_requests_has_index(state, 2))
  remove_publish_requests_for_index(state, 0)
  assert_eq(state.publish_requests.get(1UL), None)
  assert_eq(state.publish_requests.get(2UL), Some(1))
  assert_eq(state.publish_requests.get(3UL), None)
  assert_true(!publish_requests_has_index(state, 0))
  assert_true(publish_requests_has_index(state, 1))
}
