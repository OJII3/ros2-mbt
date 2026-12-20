///|
suberror BagExecutorFailure {
  BagExecutorFailure(@errors.RosError)
}

///|
priv struct BagPlaybackPublisher {
  topic_name : String
  publisher : @transport.RosNodePublisher[Bytes]
}

///|
fn parse_rate_milli(value : String) -> Result[UInt32, @errors.RosError] {
  let (whole_text, fractional_text) = match value.split(".").collect() {
    [whole] => (whole.to_owned(), "")
    [whole, fractional] => (whole.to_owned(), fractional.to_owned())
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "option --rate must be a positive decimal number",
        ),
      )
  }
  let whole = if whole_text.length() == 0 {
    0
  } else {
    @string.parse_int(whole_text) catch {
      err =>
        return Err(
          @errors.RosError::wrap(
            @errors.RosError::new(InvalidArgument, Error::to_string(err)),
            InvalidArgument,
            "option --rate must be a positive decimal number",
          ),
        )
    }
  }
  if fractional_text.length() > 3 {
    return Err(
      @errors.RosError::invalid_argument(
        "option --rate supports at most three decimal places",
      ),
    )
  }
  let fractional = if fractional_text.length() == 0 {
    0
  } else {
    @string.parse_int(fractional_text) catch {
      err =>
        return Err(
          @errors.RosError::wrap(
            @errors.RosError::new(InvalidArgument, Error::to_string(err)),
            InvalidArgument,
            "option --rate must be a positive decimal number",
          ),
        )
    }
  }
  if whole < 0 || fractional < 0 || whole > 2_147_483 {
    return Err(
      @errors.RosError::invalid_argument(
        "option --rate must be a positive decimal number",
      ),
    )
  }
  let fractional_milli = match fractional_text.length() {
    0 => 0
    1 => fractional * 100
    2 => fractional * 10
    _ => fractional
  }
  let rate_milli = whole * 1000 + fractional_milli
  if rate_milli <= 0 || rate_milli > 2_147_483_647 {
    return Err(
      @errors.RosError::invalid_argument(
        "option --rate must be positive and within the supported range",
      ),
    )
  }
  Ok(rate_milli.reinterpret_as_uint())
}

///|
fn topic_ros_descriptor(
  topic : @rosbag.BagTopic,
) -> Result[@ros.RosTopic, @errors.RosError] {
  let identity = match @ros.RosTypeIdentity::parse(topic.type_name()) {
    Ok(value) => value
    Err(_) =>
      return Err(
        @errors.RosError::unsupported(
          "unsupported ROS topic type: " + topic.type_name(),
        ),
      )
  }
  if identity.interface_namespace() != "msg" {
    return Err(
      @errors.RosError::unsupported(
        "unsupported ROS topic type: " + topic.type_name(),
      ),
    )
  }
  let ros_name = match @ros.RosName::new(topic.name()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(@ros.RosTopic::new(ros_name, identity))
}

///|
async fn create_bag_publishers(
  node : @transport.RosNode,
  topics : Array[@rosbag.BagTopic],
) -> Result[Array[BagPlaybackPublisher], @errors.RosError] {
  let publishers : Array[BagPlaybackPublisher] = []
  for topic in topics {
    for qos_profile in topic.qos_profiles() {
      if qos_profile_uses_transient_local(qos_profile) {
        return Err(
          @errors.RosError::unsupported(
            "topic " +
            topic.name() +
            " uses transient_local durability, which the publisher transport does not support",
          ),
        )
      }
    }
    let ros_topic = match topic_ros_descriptor(topic) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let publisher = match
      node.create_publisher(ros_topic, topic.type_hash(), fn(payload : Bytes) {
        Ok(payload)
      }) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    publishers.push({ topic_name: topic.name(), publisher, })
  }
  Ok(publishers)
}

///|
fn qos_profile_uses_transient_local(profile : String) -> Bool {
  profile.contains("transient_local") ||
  profile.contains("TRANSIENT_LOCAL") ||
  profile.contains("durability: 1")
}

///|
async fn publish_bag_message(
  publishers : Array[BagPlaybackPublisher],
  topic_name : String,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  for target in publishers {
    if target.topic_name == topic_name {
      return target.publisher.publish_without_heartbeat(payload)
    }
  }
  Err(
    @errors.RosError::not_found(
      "no publisher was created for bag topic: " + topic_name,
    ),
  )
}

///|
const BAG_DRAIN_TIMEOUT_MS : Int64 = 10_000

///|
const BAG_DRAIN_POLL_MS : Int32 = 25

///|
const BAG_DRAIN_HEARTBEAT_MS : Int64 = 100

///|
fn pending_bag_messages(publishers : Array[BagPlaybackPublisher]) -> Int32 {
  let mut pending = 0
  for target in publishers {
    pending += target.publisher.pending_sample_count()
  }
  pending
}

///|
async fn drain_bag_publishers(
  node : @transport.RosNode,
  publishers : Array[BagPlaybackPublisher],
) -> Result[Unit, @errors.RosError] {
  let mut pending = pending_bag_messages(publishers)
  if pending == 0 {
    return Ok(())
  }
  match node.send_publisher_heartbeats() {
    Ok(_) => ()
    Err(message) =>
      return Err(
        message.with_context("failed to send bag publisher heartbeats"),
      )
  }
  let deadline_ms = @async.now() + BAG_DRAIN_TIMEOUT_MS
  let mut next_heartbeat_ms = @async.now() + BAG_DRAIN_HEARTBEAT_MS
  while pending > 0 && @async.now() < deadline_ms {
    @async.sleep(BAG_DRAIN_POLL_MS)
    pending = pending_bag_messages(publishers)
    if pending > 0 && @async.now() >= next_heartbeat_ms {
      match node.send_publisher_heartbeats() {
        Ok(_) => ()
        Err(message) =>
          return Err(
            message.with_context("failed to send bag publisher heartbeats"),
          )
      }
      next_heartbeat_ms = @async.now() + BAG_DRAIN_HEARTBEAT_MS
    }
  }
  Ok(())
}

///|
async fn play_bag_pass(
  recording : @rosbag.BagRecording,
  selection : @rosbag.BagTopicSelection,
  rate_milli : UInt32,
  publishers : Array[BagPlaybackPublisher],
) -> Result[UInt64, @errors.RosError] {
  @rosbag.play_with_selection(
    recording,
    selection,
    rate_milli,
    fn() { @async.now() },
    async fn(duration_ms) {
      @async.sleep(duration_ms)
      Ok(())
    },
    async fn(topic_name, payload) {
      publish_bag_message(publishers, topic_name, payload)
    },
  )
}

///|
async fn play_bag_with_node(
  node : @transport.RosNode,
  recording : @rosbag.BagRecording,
  selection : @rosbag.BagTopicSelection,
  rate_milli : UInt32,
  discovery_time_ms : Int32,
  loop_enabled : Bool,
) -> Result[UInt64, @errors.RosError] {
  let selected_topics = selection.topics()
  let publishers = match create_bag_publishers(node, selected_topics) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let executor = @transport.Executor::new()
  match executor.add_node(node) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let mut playback_result : Result[UInt64, @errors.RosError] = Ok(0)
  let mut drain_error : @errors.RosError? = None
  try
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        match executor.spin() {
          Ok(_) => ()
          Err(message) => raise BagExecutorFailure(message)
        }
      }
      defer executor.shutdown()
      @async.sleep(discovery_time_ms)
      if loop_enabled {
        println("looping playback; press Ctrl-C to stop")
      }
      playback_result = @rosbag.play_repeatedly(
        loop_enabled,
        async fn() {
          play_bag_pass(recording, selection, rate_milli, publishers)
        },
        async fn(_message_count) {
          match drain_bag_publishers(node, publishers) {
            Ok(_) => ()
            Err(message) =>
              if drain_error is None {
                drain_error = Some(message)
              }
          }
        },
      )
    }
  catch {
    BagExecutorFailure(message) => playback_result = Err(message)
    err =>
      playback_result = Err(
        @errors.RosError::wrap(
          @errors.RosError::new(InvalidState, Error::to_string(err)),
          InvalidState,
          "ROS executor failed while playing the bag",
        ),
      )
  }
  match (playback_result, drain_error) {
    (Err(message), _) => Err(message)
    (Ok(_), Some(message)) => Err(message)
    (Ok(message_count), None) => Ok(message_count)
  }
}

///|
async fn run_bag_play(
  path : String,
  requested_topics : Array[String],
  rate_milli : UInt32,
  discovery_time_ms : Int32,
  loop_enabled : Bool,
) -> Result[Unit, @errors.RosError] {
  let recording = match @rosbag.scan_bag(path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let selection = match recording.select_topics(requested_topics) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let config = match @config.load() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let node = match
    @transport.RosNode::new_ddsi(
      "/ros2_mbt",
      "bag_player",
      domain_id=config.domain_id,
      participant_id=91U,
      ip=config.ip,
      multicast_interface?=config.multicast_interface,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let playback_result = play_bag_with_node(
    node, recording, selection, rate_milli, discovery_time_ms, loop_enabled,
  )
  let dispose_result = node.dispose_and_close()
  match (playback_result, dispose_result) {
    (Err(message), _) => Err(message)
    (Ok(message_count), Ok(_)) => {
      println("played \{message_count} messages")
      Ok(())
    }
    (Ok(_), Err(message)) => Err(message)
  }
}
