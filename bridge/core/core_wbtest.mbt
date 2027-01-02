///|
fn test_core_config() -> BridgeCoreConfig {
  {
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: true,
    all_tracks: false,
  }
}

///|
fn test_endpoint(ros_name : String) -> DdsEndpointInfo {
  let dds_type = @ros.ros_type_to_dds("std_msgs", "msg", "String").unwrap()
  test_endpoint_with_type(ros_name, dds_type)
}

///|
fn test_endpoint_with_type(
  ros_name : String,
  dds_type : String,
) -> DdsEndpointInfo {
  let dds_topic = @ros.ros_topic_to_dds(ros_name).unwrap()
  {
    topic_name: dds_topic,
    type_name: dds_type,
    type_hash: Ok("hash"),
    qos: Ok(@rmw.Qos::default()),
  }
}

///|
fn empty_snapshot() -> DdsGraphSnapshot {
  { publications: [], subscriptions: [], }
}

///|
fn add_ros_publisher(core : BridgeCore, topic : String) -> Unit {
  core.ros_to_moq.push({
    topic,
    track: track_name_for_topic("ros2", topic).unwrap(),
    dynamic: false,
    queue: [],
    request_stream: None,
    publish_accepted: true,
    forwarding_enabled: true,
    terminal: false,
    retry_after_ms: 0L,
    republish_after_ms: 0L,
    generation: 0UL,
    object_failure_reported: false,
    drop_reported: false,
    rejected: false,
  })
}

///|
fn add_moq_entry(core : BridgeCore, track_name : String) -> Unit {
  core.moq_to_ros.push({
    track_name,
    track: @protocol.TrackName::from_utf8_field("ros2", track_name),
    active: true,
    dynamic: false,
    queue: [],
    retry_after_ms: 0L,
    subscribe_after_ms: 0L,
    failure_reported: false,
    drop_reported: false,
    generation: 0UL,
    rejected: false,
  })
}

///|
fn ready_ros_core() -> BridgeCore {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(core, "/chatter")
  core.ros_to_moq[0].request_stream = Some(StreamId(5L))
  core
}

///|
fn begin_send(core : BridgeCore) -> UInt64 {
  core.in_flight.push({
    publisher_index: 0,
    generation: 0UL,
    token: ObjectStreamToken(9UL),
    payload: b"payload",
    object_stream: None,
    deadline_ms: 10L + BRIDGE_OBJECT_TIMEOUT_MS,
  })
  let commands = core.handle(
    MoqStreamOpened(10L, Object(ObjectStreamToken(9UL)), StreamId(6L)),
  )
  match commands[0] {
    SendObject(command_id, _, _, _) => command_id
    _ => 0UL
  }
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
  let state = BridgeCore::new(test_core_config())
  assert_eq(find_moq_to_ros_index(state, "chatter"), None)
  assert_eq(state.next_moq_to_ros_slot(), Some(0))
  assert_true(!subscribe_requests_has_index(state, 0))
  state.subscribe_requests.set(1UL, 0)
  assert_true(subscribe_requests_has_index(state, 0))
}

///|
test "enqueue_payload drops the oldest payload when the queue is full" {
  let queue : Array[Bytes] = []
  for index in 0..<BRIDGE_QUEUE_LIMIT {
    ignore(enqueue_payload(queue, @utf8.encode(index.to_string())))
  }
  ignore(enqueue_payload(queue, b"overflow"))
  assert_eq(queue.length(), BRIDGE_QUEUE_LIMIT)
  assert_eq(queue[0], @utf8.encode("1"))
  assert_eq(queue[queue.length() - 1], b"overflow")
}

///|
test "insert_front_bounded keeps the newest payloads at the front" {
  let queue : Array[Bytes] = []
  for index in 0..<BRIDGE_QUEUE_LIMIT {
    ignore(enqueue_payload(queue, @utf8.encode(index.to_string())))
  }
  ignore(insert_front_bounded(queue, b"requeued"))
  assert_eq(queue.length(), BRIDGE_QUEUE_LIMIT)
  assert_eq(queue[0], b"requeued")
  assert_eq(queue[queue.length() - 1], @utf8.encode("62"))
  let short : Array[Bytes] = []
  ignore(insert_front_bounded(short, b"first"))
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
  let state = BridgeCore::new(test_core_config())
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

///|
test "initial auto discovery creates a subscription and polling enqueues samples" {
  let core = BridgeCore::new(test_core_config())
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let commands = core.handle(Start(0L, snapshot))
  assert_eq(commands.length(), 1)
  assert_true(core.setup_complete())
  match commands[0] {
    CreateSubscription(command_id, slot, options) => {
      assert_eq(slot, 0)
      assert_eq(options.topic_name(), "/chatter")
      let result = core.handle(DdsSubscriptionResult(0L, command_id, Ok(())))
      assert_eq(result.length(), 0)
      assert_eq(core.ros_to_moq.length(), 1)
      assert_eq(core.ros_to_moq[0].topic, "/chatter")
      assert_true(core.ros_to_moq[0].dynamic)
      let poll_commands = core.handle(PollSubscriptions)
      assert_eq(poll_commands.length(), 1)
      let poll_id = match poll_commands[0] {
        PollSubscription(command_id, poll_slot, max_samples) => {
          assert_eq(poll_slot, 0)
          assert_eq(max_samples, BRIDGE_MAX_SAMPLES_PER_PUBLISHER)
          command_id
        }
        _ => {
          assert_true(false)
          0UL
        }
      }
      ignore(core.handle(SubscriptionPolled(poll_id, Ok([b"sample"]))))
      assert_eq(core.ros_to_moq[0].queue.length(), 1)
      assert_eq(core.ros_to_moq[0].queue[0], b"sample")
    }
    _ => assert_true(false)
  }
  let between = core.handle(Tick(500L))
  assert_eq(between.length(), 1)
  match between[0] {
    AllocateTrackAlias(_, slot) => assert_eq(slot, 0)
    _ => assert_true(false)
  }
  let scan = core.handle(Tick(1000L))
  assert_eq(scan.length(), 1)
  match scan[0] {
    ScanDdsGraph(now_ms) => assert_eq(now_ms, 1000L)
    _ => assert_true(false)
  }
}

///|
test "explicit setup emits subscription then publisher commands" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: ["/chatter"],
    moq_tracks: ["cmd"],
    all_topics: false,
    all_tracks: false,
  })
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [test_endpoint("/cmd")],
  }
  let commands = core.handle(Start(0L, snapshot))
  assert_eq(commands.length(), 1)
  let subscription_id = match commands[0] {
    CreateSubscription(command_id, slot, options) => {
      assert_eq(slot, 0)
      assert_eq(options.topic_name(), "/chatter")
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  assert_true(!core.setup_complete())
  let next = core.handle(DdsSubscriptionResult(0L, subscription_id, Ok(())))
  assert_eq(next.length(), 1)
  let publisher_id = match next[0] {
    CreatePublisher(command_id, slot, options) => {
      assert_eq(slot, 0)
      assert_eq(options.topic_name(), "/cmd")
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  assert_true(!core.setup_complete())
  let done = core.handle(DdsPublisherResult(0L, publisher_id, Ok(())))
  assert_eq(done.length(), 0)
  assert_true(core.setup_complete())
  assert_eq(core.ros_to_moq.length(), 1)
  assert_eq(core.moq_to_ros.length(), 1)
  assert_true(!core.ros_to_moq[0].dynamic)
  assert_true(!core.moq_to_ros[0].dynamic)
}

///|
test "explicit setup failure surfaces the driver error" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: ["/chatter"],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  let commands = core.handle(Start(0L, empty_snapshot()))
  assert_eq(commands.length(), 1)
  match commands[0] {
    Fail(error) =>
      assert_true(
        error.to_string().contains("no publication was discovered for /chatter"),
      )
    _ => assert_true(false)
  }
}

///|
test "publish flow allocates alias, publishes track, and sends one object" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: ["/chatter"],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let start = core.handle(Start(0L, snapshot))
  let subscription_id = match start[0] {
    CreateSubscription(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(DdsSubscriptionResult(0L, subscription_id, Ok(()))))
  let tick = core.handle(Tick(100L))
  assert_eq(tick.length(), 1)
  let alias_id = match tick[0] {
    AllocateTrackAlias(command_id, slot) => {
      assert_eq(slot, 0)
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let publish_commands = core.handle(
    TrackAliasResult(100L, alias_id, Completed(TrackAlias(7UL))),
  )
  assert_eq(publish_commands.length(), 1)
  let publish_id = match publish_commands[0] {
    PublishTrack(command_id, slot, _, track_alias) => {
      assert_eq(slot, 0)
      assert_eq(track_alias.to_uint64(), 7UL)
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let after_publish = core.handle(
    PublishTrackResult(100L, publish_id, Completed(RequestId(11UL))),
  )
  assert_eq(after_publish.length(), 0)
  assert_eq(core.publish_requests.get(11UL), Some(0))
  let notice : @session.SessionNotice = Publish(
    LocalPublishAcceptedNotice(
      RequestId(11UL),
      @protocol.TrackName::from_utf8_field("ros2", "chatter"),
      TrackAlias(7UL),
    ),
  )
  let accepted = core.handle(MoqNotice(150L, notice, None))
  assert_eq(accepted.length(), 0)
  assert_true(core.ros_to_moq[0].publish_accepted)
  let opened = core.handle(
    MoqStreamOpened(200L, Request(RequestId(11UL)), StreamId(5L)),
  )
  assert_eq(opened.length(), 0)
  assert_eq(core.ros_to_moq[0].request_stream, Some(StreamId(5L)))
  let poll_commands = core.handle(PollSubscriptions)
  assert_eq(poll_commands.length(), 1)
  let poll_id = match poll_commands[0] {
    PollSubscription(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(SubscriptionPolled(poll_id, Ok([b"hello"]))))
  let open_commands = core.handle(Tick(300L))
  assert_eq(open_commands.length(), 1)
  let open_id = match open_commands[0] {
    OpenObjectGroup(command_id, slot, stream, payload) => {
      assert_eq(slot, 0)
      assert_eq(stream, StreamId(5L))
      assert_eq(payload, b"hello")
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let opened_object = core.handle(
    ObjectGroupOpened(300L, open_id, Completed(ObjectStreamToken(9UL))),
  )
  assert_eq(opened_object.length(), 0)
  assert_eq(core.in_flight.length(), 1)
  let send_commands = core.handle(
    MoqStreamOpened(310L, Object(ObjectStreamToken(9UL)), StreamId(6L)),
  )
  assert_eq(send_commands.length(), 1)
  let send_id = match send_commands[0] {
    SendObject(command_id, token, stream, payload) => {
      assert_eq(token.to_uint64(), 9UL)
      assert_eq(stream, StreamId(6L))
      assert_eq(payload, b"hello")
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let sent = core.handle(ObjectSendResult(310L, send_id, Sent))
  assert_eq(sent.length(), 0)
  assert_eq(core.in_flight.length(), 1)
  let finished_notice : @session.SessionNotice = Stream(
    ObjectStreamSendFinishedNotice(StreamId(6L)),
  )
  let finished = core.handle(MoqNotice(320L, finished_notice, None))
  assert_eq(finished.length(), 1)
  match finished[0] {
    ReleaseObjectWriter(token) => assert_eq(token.to_uint64(), 9UL)
    _ => assert_true(false)
  }
  assert_eq(core.in_flight.length(), 0)
}

///|
test "object open failure requeues and classifies errors" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(core, "/chatter")
  let publisher = core.ros_to_moq[0]
  publisher.request_stream = Some(StreamId(5L))
  publisher.queue.push(b"hello")
  let commands = core.handle(Tick(100L))
  assert_eq(commands.length(), 1)
  let open_id = match commands[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let failed = core.handle(
    ObjectGroupOpened(
      100L,
      open_id,
      Failed({ class: ObjectStreamNotReady, message: "not ready", }),
    ),
  )
  assert_eq(failed.length(), 0)
  assert_eq(publisher.queue.length(), 1)
  assert_eq(publisher.queue[0], b"hello")
  assert_eq(publisher.retry_after_ms, 350L)
  assert_true(publisher.forwarding_enabled)
  let retry_commands = core.handle(Tick(200L))
  assert_eq(retry_commands.length(), 0)
  let retry_commands = core.handle(Tick(350L))
  assert_eq(retry_commands.length(), 1)
  let open_id = match retry_commands[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(
    core.handle(
      ObjectGroupOpened(
        350L,
        open_id,
        Failed({ class: SubscriptionNotAccepted, message: "not accepted", }),
      ),
    ),
  )
  assert_eq(publisher.queue.length(), 1)
  assert_true(!publisher.forwarding_enabled)
  assert_eq(publisher.retry_after_ms, 0L)
}

///|
test "publish rejection logs and schedules a retry" {
  let core = BridgeCore::new(test_core_config())
  add_ros_publisher(core, "/chatter")
  core.publish_requests.set(11UL, 0)
  let notice : @session.SessionNotice = Publish(
    LocalPublishRejectedNotice(
      RequestId(11UL),
      @protocol.RequestErrorMessage::excessive_load(),
    ),
  )
  let commands = core.handle(MoqNotice(1000L, notice, None))
  assert_eq(commands.length(), 1)
  match commands[0] {
    Log(message) =>
      assert_true(
        message.has_prefix("bridge: MoQ publish rejected for /chatter: "),
      )
    _ => assert_true(false)
  }
  assert_eq(core.ros_to_moq[0].republish_after_ms, 6000L)
  assert_eq(core.next_deadline_ms(1000L), Some(6000L))
  assert_eq(core.next_deadline_ms(6000L), None)
}

///|
test "MoQ-to-ROS subscription forwards payloads and retries on publish error" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: ["cmd"],
    all_topics: false,
    all_tracks: false,
  })
  let snapshot = DdsGraphSnapshot::{
    publications: [],
    subscriptions: [test_endpoint("/cmd")],
  }
  let start = core.handle(Start(0L, snapshot))
  let publisher_id = match start[0] {
    CreatePublisher(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(DdsPublisherResult(0L, publisher_id, Ok(()))))
  let subscribe_commands = core.handle(Tick(10L))
  assert_eq(subscribe_commands.length(), 1)
  let subscribe_id = match subscribe_commands[0] {
    SubscribeTrack(command_id, slot, _, parameters) => {
      assert_eq(slot, 0)
      assert_eq(parameters.length(), 1)
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(
    core.handle(
      SubscribeTrackResult(10L, subscribe_id, Completed(RequestId(21UL))),
    ),
  )
  assert_eq(core.subscribe_requests.get(21UL), Some(0))
  let header = @protocol.SubgroupHeader::{
    track_alias: 1UL,
    group_id: 1UL,
    subgroup_id_mode: Zero,
    publisher_priority: None,
    end_of_group: false,
    first_object: true,
    has_properties: false,
  }
  let frame = @protocol.SubgroupFrame::{
    object_id: 0UL,
    status: Normal,
    properties: b"",
    payload: b"data",
  }
  let object_notice : @session.SessionNotice = Object(
    ObjectReceivedNotice(
      RequestId(21UL),
      StreamId(1L),
      @protocol.TrackName::from_utf8_field("ros2", "cmd"),
      header,
      [frame],
    ),
  )
  let enqueued = core.handle(MoqNotice(20L, object_notice, None))
  assert_eq(enqueued.length(), 0)
  assert_eq(core.moq_to_ros[0].queue.length(), 1)
  let publish_commands = core.handle(Tick(30L))
  assert_eq(publish_commands.length(), 1)
  let publish_id = match publish_commands[0] {
    PublishToRos(command_id, slot, payloads) => {
      assert_eq(slot, 0)
      assert_eq(payloads.length(), 1)
      assert_eq(payloads[0], b"data")
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let failed = core.handle(MoqToRosPublished(30L, publish_id, 0, Some("boom")))
  assert_eq(failed.length(), 1)
  match failed[0] {
    Log(message) =>
      assert_eq(message, "bridge: could not publish a MoQ Object to ROS: boom")
    _ => assert_true(false)
  }
  assert_eq(core.moq_to_ros[0].queue.length(), 1)
  assert_eq(core.moq_to_ros[0].retry_after_ms, 280L)
  assert_eq(core.handle(Tick(100L)).length(), 0)
  let retry_commands = core.handle(Tick(280L))
  assert_eq(retry_commands.length(), 1)
  let retry_id = match retry_commands[0] {
    PublishToRos(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let sent = core.handle(MoqToRosPublished(280L, retry_id, 1, None))
  assert_eq(sent.length(), 0)
  assert_eq(core.moq_to_ros[0].queue.length(), 0)
  assert_true(!core.moq_to_ros[0].failure_reported)
}

///|
test "MoQ-to-ROS queue drop is logged once until the queue drains" {
  let core = BridgeCore::new(test_core_config())
  add_moq_entry(core, "cmd")
  core.subscribe_requests.set(21UL, 0)
  let notice : @session.SessionNotice = Datagram(
    ObjectDatagramReceivedNotice(
      RequestId(21UL),
      @protocol.TrackName::from_utf8_field("ros2", "cmd"),
      {
        track_alias: 1UL,
        group_id: 1UL,
        object_id: 0UL,
        publisher_priority: None,
        end_of_group: false,
        properties: b"",
        status: Normal,
        payload: b"x",
      },
    ),
  )
  for _ in 0..<BRIDGE_QUEUE_LIMIT {
    ignore(core.handle(MoqNotice(0L, notice, None)))
  }
  let commands = core.handle(MoqNotice(0L, notice, None))
  assert_eq(commands.length(), 1)
  match commands[0] {
    Log(message) =>
      assert_eq(
        message, "bridge: dropping the oldest queued MoQ-to-ROS payload for cmd",
      )
    _ => assert_true(false)
  }
  assert_eq(core.moq_to_ros[0].queue.length(), BRIDGE_QUEUE_LIMIT)
}

///|
test "shutdown drain waits for queues and respects the deadline" {
  let core = BridgeCore::new(test_core_config())
  add_moq_entry(core, "cmd")
  core.subscribe_requests.set(21UL, 0)
  core.moq_to_ros[0].queue.push(b"data")
  ignore(core.handle(ShutdownRequested(1000L)))
  assert_true(!core.drain_finished(1000L))
  assert_true(!core.is_drain_complete())
  assert_true(core.drain_finished(1500L))
  let commands = core.handle(DrainTick(1000L))
  assert_eq(commands.length(), 1)
  let publish_id = match commands[0] {
    PublishToRos(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(MoqToRosPublished(1000L, publish_id, 1, None)))
  assert_true(core.is_drain_complete())
  assert_true(core.drain_finished(1000L))
  assert_eq(core.next_deadline_ms(1000L), None)
}

///|
test "peer publication request creates, accepts, and maps a ROS publisher" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  ignore(core.handle(Start(0L, empty_snapshot())))
  let request = @session.InboundRequest::new(RequestId(31UL), StreamId(2L))
  let track = @protocol.TrackName::from_utf8_field("ros2", "chatter")
  let notice : @session.SessionNotice = Publish(
    PeerPublicationRequestedNotice(request, track, [], b""),
  )
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let commands = core.handle(MoqNotice(100L, notice, Some(snapshot)))
  assert_eq(commands.length(), 1)
  let create_id = match commands[0] {
    CreatePublisher(command_id, slot, options) => {
      assert_eq(slot, 0)
      assert_eq(options.topic_name(), "/chatter")
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let accept_commands = core.handle(DdsPublisherResult(100L, create_id, Ok(())))
  assert_eq(accept_commands.length(), 1)
  let accept_id = match accept_commands[0] {
    AcceptPublication(command_id, accepted_request) => {
      assert_eq(accepted_request.request_id().to_uint64(), 31UL)
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let accepted = core.handle(PublicationAcceptResult(accept_id, Completed(())))
  assert_eq(accepted.length(), 0)
  assert_eq(core.subscribe_requests.get(31UL), Some(0))
  assert_eq(core.moq_to_ros.length(), 1)
  assert_true(core.moq_to_ros[0].active)
  assert_true(core.moq_to_ros[0].dynamic)
}

///|
test "peer publication request rejects tracks outside the namespace" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  ignore(core.handle(Start(0L, empty_snapshot())))
  let request = @session.InboundRequest::new(RequestId(32UL), StreamId(3L))
  let track = @protocol.TrackName::from_utf8_field("other", "chatter")
  let notice : @session.SessionNotice = Publish(
    PeerPublicationRequestedNotice(request, track, [], b""),
  )
  let commands = core.handle(MoqNotice(100L, notice, None))
  assert_eq(commands.length(), 1)
  match commands[0] {
    RejectPublication(command_id, rejected_request, _) => {
      assert_eq(rejected_request.request_id().to_uint64(), 32UL)
      let result = core.handle(
        PublicationRejectResult(command_id, Completed(())),
      )
      assert_eq(result.length(), 0)
    }
    _ => assert_true(false)
  }
}

///|
test "initial auto discovery wins over an earlier peer publication request" {
  let core = BridgeCore::new(test_core_config())
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let start = core.handle(Start(0L, snapshot))
  assert_eq(start.length(), 1)
  match start[0] {
    CreateSubscription(_, slot, options) => {
      assert_eq(slot, 0)
      assert_eq(options.topic_name(), "/chatter")
    }
    _ => assert_true(false)
  }
  let request = @session.InboundRequest::new(RequestId(31UL), StreamId(2L))
  let track = @protocol.TrackName::from_utf8_field("ros2", "chatter")
  let peer_notice : @session.SessionNotice = Publish(
    PeerPublicationRequestedNotice(request, track, [], b""),
  )
  let commands = core.handle(MoqNotice(50L, peer_notice, Some(snapshot)))
  assert_eq(commands.length(), 2)
  match commands[0] {
    Log(message) =>
      assert_true(message.contains("ROS topic is already bridged ROS-to-MoQ"))
    _ => assert_true(false)
  }
  match commands[1] {
    RejectPublication(_, rejected, _) =>
      assert_eq(rejected.request_id().to_uint64(), 31UL)
    _ => assert_true(false)
  }
}

///|
test "subscribe-tracks retries, establishes, and reacts to rejection notices" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: true,
  })
  let start = core.handle(Start(0L, empty_snapshot()))
  assert_eq(start.length(), 0)
  let tick = core.handle(Tick(0L))
  assert_eq(tick.length(), 1)
  let first_id = match tick[0] {
    SubscribeTracks(command_id, track_namespace) => {
      assert_eq(track_namespace.fields.length(), 1)
      assert_eq(track_namespace.fields[0], @utf8.encode("ros2"))
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let failed = core.handle(
    SubscribeTracksResult(
      100L,
      first_id,
      Failed({ class: Other, message: "no", }),
    ),
  )
  assert_eq(failed.length(), 1)
  match failed[0] {
    Log(message) =>
      assert_eq(
        message, "bridge: could not subscribe to MoQ tracks under the namespace: no",
      )
    _ => assert_true(false)
  }
  assert_eq(core.handle(Tick(100L)).length(), 0)
  let retry = core.handle(Tick(5100L))
  assert_eq(retry.length(), 1)
  let retry_id = match retry[0] {
    SubscribeTracks(command_id, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let completed = core.handle(
    SubscribeTracksResult(5100L, retry_id, Completed(())),
  )
  assert_eq(completed.length(), 0)
  assert_true(core.subscribe_tracks_active)
  assert_eq(core.handle(Tick(6000L)).length(), 0)
  let rejected_notice : @session.SessionNotice = SubscribeTracks(
    LocalSubscribeTracksRejectedNotice(
      RequestId(1UL),
      @protocol.RequestErrorMessage::excessive_load(),
    ),
  )
  let rejected = core.handle(MoqNotice(7000L, rejected_notice, None))
  assert_eq(rejected.length(), 1)
  match rejected[0] {
    Log(message) =>
      assert_true(
        message.has_prefix(
          "bridge: MoQ subscribe-tracks request was rejected: ",
        ),
      )
    _ => assert_true(false)
  }
  assert_true(!core.subscribe_tracks_active)
  assert_eq(core.handle(Tick(7000L)).length(), 0)
  let retry2 = core.handle(Tick(12000L))
  assert_eq(retry2.length(), 1)
  let established_notice : @session.SessionNotice = SubscribeTracks(
    LocalSubscribeTracksEstablishedNotice(RequestId(2UL)),
  )
  let established = core.handle(MoqNotice(12000L, established_notice, None))
  assert_eq(established.length(), 0)
  assert_true(core.subscribe_tracks_active)
}

///|
test "dynamic topic disappearance retires the subscription" {
  let core = BridgeCore::new(test_core_config())
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let start = core.handle(Start(0L, snapshot))
  let subscription_id = match start[0] {
    CreateSubscription(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(DdsSubscriptionResult(0L, subscription_id, Ok(()))))
  assert_true(!core.ros_to_moq[0].terminal)
  let empty = core.handle(DdsGraphSnapshot(2000L, empty_snapshot()))
  assert_eq(empty.length(), 1)
  match empty[0] {
    CloseSubscription(slot) => assert_eq(slot, 0)
    _ => assert_true(false)
  }
  assert_true(core.ros_to_moq[0].terminal)
}

///|
test "conflicting publication types are logged once per topic" {
  let core = BridgeCore::new(test_core_config())
  let string_type = @ros.ros_type_to_dds("std_msgs", "msg", "String").unwrap()
  let int_type = @ros.ros_type_to_dds("std_msgs", "msg", "Int32").unwrap()
  let snapshot = DdsGraphSnapshot::{
    publications: [
      test_endpoint_with_type("/chatter", string_type),
      test_endpoint_with_type("/chatter", int_type),
    ],
    subscriptions: [],
  }
  let start = core.handle(Start(0L, snapshot))
  assert_eq(start.length(), 1)
  match start[0] {
    Log(message) =>
      assert_eq(
        message, "bridge: skipping ROS topic with conflicting message types: /chatter",
      )
    _ => assert_true(false)
  }
  assert_eq(core.handle(DdsGraphSnapshot(2000L, snapshot)).length(), 0)
}

///|
test "stream terminal reset requeues in-flight payload and aborts writer" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  publisher.queue.push(b"queued")
  core.in_flight.push({
    publisher_index: 0,
    generation: 0UL,
    token: ObjectStreamToken(9UL),
    payload: b"inflight",
    object_stream: Some(StreamId(6L)),
    deadline_ms: 100L + BRIDGE_OBJECT_TIMEOUT_MS,
  })
  let notice : @session.SessionNotice = Stream(
    StreamSendFinishedNotice(StreamId(6L), Reset),
  )
  let commands = core.handle(MoqNotice(100L, notice, None))
  assert_eq(commands.length(), 1)
  match commands[0] {
    AbortInFlightObject(token, reset_code) => {
      assert_eq(token.to_uint64(), 9UL)
      assert_eq(reset_code, @protocol.stream_reset_cancelled)
    }
    _ => assert_true(false)
  }
  assert_eq(core.in_flight.length(), 0)
  assert_eq(publisher.queue.length(), 2)
  assert_eq(publisher.queue[0], b"inflight")
  assert_eq(publisher.queue[1], b"queued")
}

///|
test "stream terminal completion releases writer without requeue" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  publisher.queue.push(b"queued")
  core.in_flight.push({
    publisher_index: 0,
    generation: 0UL,
    token: ObjectStreamToken(9UL),
    payload: b"inflight",
    object_stream: Some(StreamId(6L)),
    deadline_ms: 100L + BRIDGE_OBJECT_TIMEOUT_MS,
  })
  let notice : @session.SessionNotice = Stream(
    ObjectStreamSendFinishedNotice(StreamId(6L)),
  )
  let commands = core.handle(MoqNotice(100L, notice, None))
  assert_eq(commands.length(), 1)
  match commands[0] {
    ReleaseObjectWriter(token) => assert_eq(token.to_uint64(), 9UL)
    _ => assert_true(false)
  }
  assert_eq(core.in_flight.length(), 0)
  assert_eq(publisher.queue.length(), 1)
  assert_eq(publisher.queue[0], b"queued")
}

///|
test "send failure requeues payload and classifies retry errors" {
  let core = ready_ros_core()
  let send_id = begin_send(core)
  let commands = core.handle(
    ObjectSendResult(500L, send_id, SendFailed(ObjectStreamNotReady, "busy")),
  )
  assert_eq(commands.length(), 2)
  match commands[0] {
    AbortInFlightObject(token, reset_code) => {
      assert_eq(token.to_uint64(), 9UL)
      assert_eq(reset_code, @protocol.stream_reset_cancelled)
    }
    _ => assert_true(false)
  }
  match commands[1] {
    ReleaseObjectWriter(token) => assert_eq(token.to_uint64(), 9UL)
    _ => assert_true(false)
  }
  assert_eq(core.in_flight.length(), 0)
  assert_eq(core.ros_to_moq[0].queue.length(), 1)
  assert_eq(core.ros_to_moq[0].queue[0], b"payload")
  assert_eq(core.ros_to_moq[0].retry_after_ms, 750L)

  let rejected_core = ready_ros_core()
  let rejected_id = begin_send(rejected_core)
  let rejected = rejected_core.handle(
    ObjectSendResult(
      500L,
      rejected_id,
      SendFailed(SubscriptionNotAccepted, "no"),
    ),
  )
  assert_eq(rejected.length(), 2)
  assert_true(!rejected_core.ros_to_moq[0].forwarding_enabled)
  assert_eq(rejected_core.ros_to_moq[0].retry_after_ms, 0L)
  assert_eq(rejected_core.ros_to_moq[0].queue.length(), 1)
}

///|
test "send and finish failures recover per topic without failing the session" {
  let core = ready_ros_core()
  let send_id = begin_send(core)
  let failed = core.handle(
    ObjectSendResult(600L, send_id, SendFailed(Other, "boom")),
  )
  assert_eq(failed.length(), 3)
  match failed[2] {
    Log(message) =>
      assert_eq(
        message, "bridge: could not send a MoQ Object for /chatter: boom",
      )
    _ => assert_true(false)
  }
  assert_eq(core.ros_to_moq[0].queue.length(), 1)
  assert_eq(core.ros_to_moq[0].retry_after_ms, 850L)
  assert_eq(core.in_flight.length(), 0)
  assert_true(core.ros_to_moq[0].object_failure_reported)

  let retry_tick = core.handle(Tick(850L))
  assert_eq(retry_tick.length(), 1)
  let retry_open_id = match retry_tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(
    core.handle(
      ObjectGroupOpened(850L, retry_open_id, Completed(ObjectStreamToken(10UL))),
    ),
  )
  let retry_send = core.handle(
    MoqStreamOpened(860L, Object(ObjectStreamToken(10UL)), StreamId(7L)),
  )
  assert_eq(retry_send.length(), 1)
  let retry_send_id = match retry_send[0] {
    SendObject(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let deduplicated = core.handle(
    ObjectSendResult(860L, retry_send_id, SendFailed(Other, "boom2")),
  )
  assert_eq(deduplicated.length(), 2)
  match deduplicated[0] {
    AbortInFlightObject(_, _) => ()
    _ => assert_true(false)
  }
  match deduplicated[1] {
    ReleaseObjectWriter(_) => ()
    _ => assert_true(false)
  }
  assert_eq(core.ros_to_moq[0].retry_after_ms, 1110L)

  let finish_core = ready_ros_core()
  let finish_id = begin_send(finish_core)
  let finish_failed = finish_core.handle(
    ObjectSendResult(700L, finish_id, FinishFailed("finish")),
  )
  assert_eq(finish_failed.length(), 3)
  match finish_failed[0] {
    AbortInFlightObject(_, reset_code) =>
      assert_eq(reset_code, @protocol.stream_reset_internal_error)
    _ => assert_true(false)
  }
  match finish_failed[2] {
    Log(message) =>
      assert_eq(
        message, "bridge: could not finish a MoQ Object stream for /chatter: finish",
      )
    _ => assert_true(false)
  }
  assert_eq(finish_core.ros_to_moq[0].queue.length(), 1)
  assert_eq(finish_core.ros_to_moq[0].retry_after_ms, 950L)
  assert_eq(finish_core.in_flight.length(), 0)
}

///|
test "peer subscription update applies forwarding state" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(core, "/chatter")
  core.publish_requests.set(11UL, 0)
  assert_true(core.ros_to_moq[0].forwarding_enabled)
  let update = @session.InboundRequestUpdate::new(
    RequestId(11UL),
    RequestId(12UL),
    StreamId(1L),
  )
  let notice : @session.SessionNotice = Subscribe(
    PeerSubscriptionUpdateRequestedNotice(update, [], [Forward(false)]),
  )
  let commands = core.handle(MoqNotice(100L, notice, None))
  assert_eq(commands.length(), 1)
  let command_id = match commands[0] {
    AcceptSubscriptionUpdate(id, _, _) => id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let accepted = core.handle(
    SubscriptionUpdateAcceptResult(command_id, Completed(())),
  )
  assert_eq(accepted.length(), 0)
  assert_true(!core.ros_to_moq[0].forwarding_enabled)
  let retry_commands = core.handle(MoqNotice(200L, notice, None))
  let retry_id = match retry_commands[0] {
    AcceptSubscriptionUpdate(id, _, _) => id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let failed = core.handle(
    SubscriptionUpdateAcceptResult(
      retry_id,
      Failed({ class: Other, message: "nope", }),
    ),
  )
  assert_eq(failed.length(), 1)
  match failed[0] {
    Log(message) =>
      assert_eq(
        message, "bridge: could not accept a MoQ subscription update: nope",
      )
    _ => assert_true(false)
  }
}

///|
test "multiple explicit topics and tracks are set up in order" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: ["/a", "/b"],
    moq_tracks: ["x", "y"],
    all_topics: false,
    all_tracks: false,
  })
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/a"), test_endpoint("/b")],
    subscriptions: [test_endpoint("/x"), test_endpoint("/y")],
  }
  let first = core.handle(Start(0L, snapshot))
  assert_eq(first.length(), 1)
  let first_id = match first[0] {
    CreateSubscription(command_id, slot, options) => {
      assert_eq(slot, 0)
      assert_eq(options.topic_name(), "/a")
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let second = core.handle(DdsSubscriptionResult(1L, first_id, Ok(())))
  assert_eq(second.length(), 1)
  let second_id = match second[0] {
    CreateSubscription(command_id, slot, options) => {
      assert_eq(slot, 1)
      assert_eq(options.topic_name(), "/b")
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let third = core.handle(DdsSubscriptionResult(2L, second_id, Ok(())))
  assert_eq(third.length(), 1)
  let third_id = match third[0] {
    CreatePublisher(command_id, slot, options) => {
      assert_eq(slot, 0)
      assert_eq(options.topic_name(), "/x")
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let fourth = core.handle(DdsPublisherResult(3L, third_id, Ok(())))
  assert_eq(fourth.length(), 1)
  let fourth_id = match fourth[0] {
    CreatePublisher(command_id, slot, options) => {
      assert_eq(slot, 1)
      assert_eq(options.topic_name(), "/y")
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let done = core.handle(DdsPublisherResult(4L, fourth_id, Ok(())))
  assert_eq(done.length(), 0)
  assert_true(core.setup_complete())
  assert_eq(core.ros_to_moq.length(), 2)
  assert_eq(core.ros_to_moq[0].topic, "/a")
  assert_eq(core.ros_to_moq[1].topic, "/b")
  assert_eq(core.moq_to_ros.length(), 2)
  assert_eq(core.moq_to_ros[0].track_name, "x")
  assert_eq(core.moq_to_ros[1].track_name, "y")
}

///|
test "delayed result timers use the result event now_ms" {
  let alias_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(alias_core, "/chatter")
  alias_core.ros_to_moq[0].publish_accepted = false
  let tick = alias_core.handle(Tick(100L))
  let alias_id = match tick[0] {
    AllocateTrackAlias(command_id, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(
    alias_core.handle(
      TrackAliasResult(
        1000L,
        alias_id,
        Failed({ class: Other, message: "no", }),
      ),
    ),
  )
  assert_eq(alias_core.ros_to_moq[0].republish_after_ms, 6000L)

  let subscribe_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_moq_entry(subscribe_core, "cmd")
  let subscribe_tick = subscribe_core.handle(Tick(100L))
  let subscribe_id = match subscribe_tick[0] {
    SubscribeTrack(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(
    subscribe_core.handle(
      SubscribeTrackResult(
        2000L,
        subscribe_id,
        Failed({ class: Other, message: "no", }),
      ),
    ),
  )
  assert_eq(subscribe_core.moq_to_ros[0].subscribe_after_ms, 7000L)

  let open_core = ready_ros_core()
  open_core.ros_to_moq[0].queue.push(b"x")
  let open_tick = open_core.handle(Tick(100L))
  let open_id = match open_tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(
    open_core.handle(
      ObjectGroupOpened(
        3000L,
        open_id,
        Failed({ class: ObjectStreamNotReady, message: "busy", }),
      ),
    ),
  )
  assert_eq(open_core.ros_to_moq[0].retry_after_ms, 3250L)

  let discovery_core = BridgeCore::new(test_core_config())
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let start = discovery_core.handle(Start(0L, snapshot))
  let discovery_id = match start[0] {
    CreateSubscription(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let failed = discovery_core.handle(
    DdsSubscriptionResult(
      4000L,
      discovery_id,
      Err(@errors.RosError::invalid_state("no")),
    ),
  )
  assert_eq(failed.length(), 1)
  assert_eq(discovery_core.auto_topic_retry_after.get("/chatter"), Some(9000L))
}

///|
test "pending subscription and publisher commands prevent duplicate creates" {
  let core = BridgeCore::new(test_core_config())
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let start = core.handle(Start(0L, snapshot))
  assert_eq(start.length(), 1)
  assert_eq(core.handle(DdsGraphSnapshot(100L, snapshot)).length(), 0)

  let publisher_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  ignore(publisher_core.handle(Start(0L, empty_snapshot())))
  let request1 = @session.InboundRequest::new(RequestId(41UL), StreamId(1L))
  let request2 = @session.InboundRequest::new(RequestId(42UL), StreamId(2L))
  let track = @protocol.TrackName::from_utf8_field("ros2", "chatter")
  let notice1 : @session.SessionNotice = Publish(
    PeerPublicationRequestedNotice(request1, track, [], b""),
  )
  let notice2 : @session.SessionNotice = Publish(
    PeerPublicationRequestedNotice(request2, track, [], b""),
  )
  let graph = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let first = publisher_core.handle(MoqNotice(100L, notice1, Some(graph)))
  assert_eq(first.length(), 1)
  match first[0] {
    CreatePublisher(_, slot, options) => {
      assert_eq(slot, 0)
      assert_eq(options.topic_name(), "/chatter")
    }
    _ => assert_true(false)
  }
  let second = publisher_core.handle(MoqNotice(110L, notice2, Some(graph)))
  assert_eq(second.length(), 1)
  match second[0] {
    RejectPublication(_, rejected, _) =>
      assert_eq(rejected.request_id().to_uint64(), 42UL)
    _ => assert_true(false)
  }
}

///|
test "SessionReset keeps DDS entries and requeues a pending OpenObject payload" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: ["cmd"],
    all_topics: false,
    all_tracks: false,
  })
  let snapshot = DdsGraphSnapshot::{
    publications: [],
    subscriptions: [test_endpoint("/cmd")],
  }
  let start = core.handle(Start(0L, snapshot))
  let publisher_id = match start[0] {
    CreatePublisher(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(DdsPublisherResult(0L, publisher_id, Ok(()))))
  let moq_entry = core.moq_to_ros[0]
  moq_entry.subscribe_after_ms = 500L
  moq_entry.retry_after_ms = 600L
  moq_entry.failure_reported = true
  moq_entry.queue.push(b"moq")
  let moq_generation = moq_entry.generation
  add_ros_publisher(core, "/chatter")
  let publisher = core.ros_to_moq[0]
  publisher.request_stream = Some(StreamId(5L))
  publisher.publish_accepted = true
  publisher.queue.push(b"queued")
  publisher.queue.push(b"pending")
  publisher.drop_reported = true
  publisher.object_failure_reported = true
  publisher.retry_after_ms = 77L
  publisher.republish_after_ms = 88L
  let open_commands = core.handle(Tick(100L))
  assert_eq(open_commands.length(), 1)
  let reset = core.handle(SessionReset(200L))
  assert_eq(reset.length(), 1)
  match reset[0] {
    AbandonCommand(_) => ()
    _ => assert_true(false)
  }
  assert_eq(core.ros_to_moq.length(), 1)
  assert_eq(core.moq_to_ros.length(), 1)
  assert_eq(publisher.queue.length(), 2)
  assert_eq(publisher.queue[0], b"queued")
  assert_eq(publisher.queue[1], b"pending")
  assert_eq(publisher.request_stream, None)
  assert_true(!publisher.publish_accepted)
  assert_true(publisher.forwarding_enabled)
  assert_eq(publisher.retry_after_ms, 0L)
  assert_eq(publisher.republish_after_ms, 0L)
  assert_true(!publisher.object_failure_reported)
  assert_true(!publisher.drop_reported)
  assert_eq(core.pending_commands.to_array().length(), 0)
  assert_eq(moq_entry.generation, moq_generation)
  assert_true(moq_entry.active)
  assert_eq(moq_entry.queue.length(), 1)
  assert_eq(moq_entry.subscribe_after_ms, 0L)
  assert_eq(moq_entry.retry_after_ms, 0L)
  assert_true(!moq_entry.failure_reported)
  assert_true(core.setup_complete())
  let retry = core.handle(Tick(300L))
  assert_eq(retry.length(), 3)
  match retry[0] {
    PublishToRos(_, slot, payloads) => {
      assert_eq(slot, 0)
      assert_eq(payloads.length(), 1)
      assert_eq(payloads[0], b"moq")
    }
    _ => assert_true(false)
  }
  match retry[1] {
    AllocateTrackAlias(_, slot) => assert_eq(slot, 0)
    _ => assert_true(false)
  }
  match retry[2] {
    SubscribeTrack(_, slot, _, _) => assert_eq(slot, 0)
    _ => assert_true(false)
  }
}

///|
test "SessionReset requeues in-flight and pending SendObject payloads once" {
  let core = ready_ros_core()
  let send_id = begin_send(core)
  let publisher = core.ros_to_moq[0]
  publisher.object_failure_reported = true
  let reset = core.handle(SessionReset(1000L))
  assert_eq(reset.length(), 1)
  match reset[0] {
    AbandonCommand(command_id) => assert_eq(command_id, send_id)
    _ => assert_true(false)
  }
  assert_eq(core.in_flight.length(), 0)
  assert_eq(core.pending_commands.to_array().length(), 0)
  assert_eq(publisher.queue.length(), 1)
  assert_eq(publisher.queue[0], b"payload")
  assert_eq(publisher.request_stream, None)
  assert_true(!publisher.object_failure_reported)
  let stale = core.handle(
    ObjectSendResult(1000L, send_id, SendFailed(Other, "stale")),
  )
  assert_eq(stale.length(), 0)
  assert_eq(publisher.queue.length(), 1)
}

///|
test "stale delayed OpenObject result is ignored after slot reuse" {
  let core = BridgeCore::new(test_core_config())
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let start = core.handle(Start(0L, snapshot))
  let subscription_id = match start[0] {
    CreateSubscription(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(DdsSubscriptionResult(0L, subscription_id, Ok(()))))
  let old_generation = core.ros_to_moq[0].generation
  core.ros_to_moq[0].request_stream = Some(StreamId(5L))
  core.ros_to_moq[0].publish_accepted = true
  core.ros_to_moq[0].queue.push(b"old")
  let tick = core.handle(Tick(100L))
  let open_id = match tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let retired = core.handle(DdsGraphSnapshot(200L, empty_snapshot()))
  assert_eq(retired.length(), 2)
  match retired[0] {
    CloseSubscription(slot) => assert_eq(slot, 0)
    _ => assert_true(false)
  }
  match retired[1] {
    AbandonCommand(command_id) => assert_eq(command_id, open_id)
    _ => assert_true(false)
  }
  assert_true(core.ros_to_moq[0].terminal)
  let again = core.handle(DdsGraphSnapshot(300L, snapshot))
  let new_subscription_id = match again[0] {
    CreateSubscription(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(DdsSubscriptionResult(300L, new_subscription_id, Ok(()))))
  assert_true(core.ros_to_moq[0].generation != old_generation)
  let stale = core.handle(
    ObjectGroupOpened(400L, open_id, Completed(ObjectStreamToken(9UL))),
  )
  assert_eq(stale.length(), 1)
  match stale[0] {
    AbortInFlightObject(token, reset_code) => {
      assert_eq(token.to_uint64(), 9UL)
      assert_eq(reset_code, @protocol.stream_reset_cancelled)
    }
    _ => assert_true(false)
  }
  assert_eq(core.in_flight.length(), 0)
  assert_eq(core.ros_to_moq[0].queue.length(), 0)
}

///|
test "MoQ-to-ROS publish requeues unsent payloads ahead of new arrivals" {
  let core = BridgeCore::new(test_core_config())
  add_moq_entry(core, "cmd")
  core.subscribe_requests.set(21UL, 0)
  let entry = core.moq_to_ros[0]
  entry.queue.push(b"a")
  entry.queue.push(b"b")
  entry.queue.push(b"c")
  let tick = core.handle(Tick(10L))
  let publish_id = match tick[0] {
    PublishToRos(command_id, _, payloads) => {
      assert_eq(payloads.length(), 3)
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  assert_eq(entry.queue.length(), 0)
  entry.queue.push(b"d")
  entry.queue.push(b"e")
  let published = core.handle(MoqToRosPublished(20L, publish_id, 1, None))
  assert_eq(published.length(), 0)
  assert_eq(entry.queue.length(), 4)
  assert_eq(entry.queue[0], b"b")
  assert_eq(entry.queue[1], b"c")
  assert_eq(entry.queue[2], b"d")
  assert_eq(entry.queue[3], b"e")
}

///|
test "stale MoQ-to-ROS publish result is ignored after generation changes" {
  let core = BridgeCore::new(test_core_config())
  add_moq_entry(core, "cmd")
  core.subscribe_requests.set(21UL, 0)
  let entry = core.moq_to_ros[0]
  entry.queue.push(b"a")
  let tick = core.handle(Tick(10L))
  let publish_id = match tick[0] {
    PublishToRos(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  entry.generation = 99UL
  entry.queue.push(b"b")
  let stale = core.handle(MoqToRosPublished(20L, publish_id, 1, Some("old")))
  assert_eq(stale.length(), 0)
  assert_eq(entry.queue.length(), 1)
  assert_eq(entry.queue[0], b"b")
  assert_eq(entry.retry_after_ms, 0L)
}

///|
test "enqueue helpers enforce the per-queue byte limit" {
  let queue : Array[Bytes] = []
  let half = Bytes::make(BRIDGE_QUEUE_BYTE_LIMIT / 2, 1)
  assert_true(!enqueue_payload(queue, half))
  assert_true(!enqueue_payload(queue, half))
  assert_eq(queue.length(), 2)
  assert_true(enqueue_payload(queue, half))
  assert_eq(queue.length(), 2)
  let oversized = Bytes::make(BRIDGE_QUEUE_BYTE_LIMIT + 1, 2)
  assert_true(enqueue_payload(queue, oversized))
  assert_eq(queue.length(), 2)
  assert_true(insert_front_bounded(queue, oversized))
  assert_eq(queue.length(), 2)
  assert_eq(queue[0], half)
}

///|
test "ROS-to-MoQ byte overflow logs once per episode and resets when drained" {
  let core = ready_ros_core()
  let big = Bytes::make(BRIDGE_QUEUE_BYTE_LIMIT, 0)
  let poll_commands = core.handle(PollSubscriptions)
  let poll_id = match poll_commands[0] {
    PollSubscription(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let first = core.handle(SubscriptionPolled(poll_id, Ok([big, big])))
  assert_eq(first.length(), 1)
  match first[0] {
    Log(message) =>
      assert_eq(
        message, "bridge: dropping the oldest queued ROS-to-MoQ payload for /chatter",
      )
    _ => assert_true(false)
  }
  assert_true(core.ros_to_moq[0].drop_reported)
  let poll_commands = core.handle(PollSubscriptions)
  let poll_id = match poll_commands[0] {
    PollSubscription(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let second = core.handle(SubscriptionPolled(poll_id, Ok([big])))
  assert_eq(second.length(), 0)
  assert_eq(core.ros_to_moq[0].queue.length(), 1)
  let tick = core.handle(Tick(100L))
  assert_eq(tick.length(), 1)
  assert_eq(core.ros_to_moq[0].queue.length(), 0)
  assert_true(core.ros_to_moq[0].drop_reported)
  let open_id = match tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let poll_commands = core.handle(PollSubscriptions)
  let poll_id = match poll_commands[0] {
    PollSubscription(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let overflow = core.handle(SubscriptionPolled(poll_id, Ok([big, big])))
  assert_eq(overflow.length(), 0)
  assert_true(core.ros_to_moq[0].drop_reported)
  ignore(
    core.handle(
      ObjectGroupOpened(100L, open_id, Completed(ObjectStreamToken(9UL))),
    ),
  )
  let send_commands = core.handle(
    MoqStreamOpened(100L, Object(ObjectStreamToken(9UL)), StreamId(6L)),
  )
  let send_id = match send_commands[0] {
    SendObject(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  assert_true(core.ros_to_moq[0].drop_reported)
  ignore(core.handle(ObjectSendResult(100L, send_id, Sent)))
  assert_true(core.ros_to_moq[0].drop_reported)
  let finished : @session.SessionNotice = Stream(
    ObjectStreamSendFinishedNotice(StreamId(6L)),
  )
  ignore(core.handle(MoqNotice(100L, finished, None)))
  let second_tick = core.handle(Tick(200L))
  assert_eq(second_tick.length(), 1)
  let second_open_id = match second_tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(
    core.handle(
      ObjectGroupOpened(
        200L,
        second_open_id,
        Completed(ObjectStreamToken(10UL)),
      ),
    ),
  )
  let second_send = core.handle(
    MoqStreamOpened(200L, Object(ObjectStreamToken(10UL)), StreamId(7L)),
  )
  let second_send_id = match second_send[0] {
    SendObject(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(ObjectSendResult(200L, second_send_id, Sent)))
  assert_true(core.ros_to_moq[0].drop_reported)
  let second_finished : @session.SessionNotice = Stream(
    ObjectStreamSendFinishedNotice(StreamId(7L)),
  )
  ignore(core.handle(MoqNotice(200L, second_finished, None)))
  assert_true(!core.ros_to_moq[0].drop_reported)
}

///|
test "oversized MoQ-to-ROS payload is dropped and logged once" {
  let core = BridgeCore::new(test_core_config())
  add_moq_entry(core, "cmd")
  core.subscribe_requests.set(21UL, 0)
  let notice : @session.SessionNotice = Datagram(
    ObjectDatagramReceivedNotice(
      RequestId(21UL),
      @protocol.TrackName::from_utf8_field("ros2", "cmd"),
      {
        track_alias: 1UL,
        group_id: 1UL,
        object_id: 0UL,
        publisher_priority: None,
        end_of_group: false,
        properties: b"",
        status: Normal,
        payload: Bytes::make(BRIDGE_QUEUE_BYTE_LIMIT + 1, 0),
      },
    ),
  )
  let first = core.handle(MoqNotice(0L, notice, None))
  assert_eq(first.length(), 1)
  match first[0] {
    Log(message) =>
      assert_eq(
        message, "bridge: dropping an oversized MoQ-to-ROS payload for cmd",
      )
    _ => assert_true(false)
  }
  assert_eq(core.moq_to_ros[0].queue.length(), 0)
  let second = core.handle(MoqNotice(0L, notice, None))
  assert_eq(second.length(), 0)
  assert_eq(core.moq_to_ros[0].queue.length(), 0)
}

///|
test "in-flight object expires at its deadline and reports the deadline" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  publisher.queue.push(b"payload")
  let tick = core.handle(Tick(100L))
  let open_id = match tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  assert_eq(core.next_deadline_ms(100L), Some(100L + BRIDGE_OBJECT_TIMEOUT_MS))
  ignore(
    core.handle(
      ObjectGroupOpened(100L, open_id, Completed(ObjectStreamToken(9UL))),
    ),
  )
  assert_eq(core.in_flight.length(), 1)
  assert_eq(core.next_deadline_ms(100L), Some(100L + BRIDGE_OBJECT_TIMEOUT_MS))
  let send_commands = core.handle(
    MoqStreamOpened(200L, Object(ObjectStreamToken(9UL)), StreamId(6L)),
  )
  assert_eq(send_commands.length(), 1)
  let send_id = match send_commands[0] {
    SendObject(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  assert_eq(core.next_deadline_ms(200L), Some(200L + BRIDGE_OBJECT_TIMEOUT_MS))
  let deadline = 200L + BRIDGE_OBJECT_TIMEOUT_MS
  let expired = core.handle(Tick(deadline))
  assert_eq(expired.length(), 3)
  match expired[0] {
    AbortInFlightObject(token, reset_code) => {
      assert_eq(token.to_uint64(), 9UL)
      assert_eq(reset_code, @protocol.stream_reset_internal_error)
    }
    _ => assert_true(false)
  }
  match expired[1] {
    AbandonCommand(command_id) => assert_eq(command_id, send_id)
    _ => assert_true(false)
  }
  match expired[2] {
    Log(message) =>
      assert_true(
        message.has_prefix("bridge: timed out a MoQ Object stream for /chatter"),
      )
    _ => assert_true(false)
  }
  assert_eq(core.in_flight.length(), 0)
  assert_eq(publisher.queue.length(), 1)
  assert_eq(publisher.queue[0], b"payload")
  assert_eq(publisher.retry_after_ms, deadline + BRIDGE_RETRY_DELAY_MS)
  assert_eq(
    core.next_deadline_ms(deadline),
    Some(deadline + BRIDGE_RETRY_DELAY_MS),
  )
}

///|
test "pending OpenObject expires and ignores a delayed open result" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  publisher.queue.push(b"payload")
  let tick = core.handle(Tick(100L))
  let open_id = match tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let deadline = 100L + BRIDGE_OBJECT_TIMEOUT_MS
  assert_eq(core.next_deadline_ms(100L), Some(deadline))
  let expired = core.handle(Tick(deadline))
  assert_eq(expired.length(), 2)
  match expired[0] {
    AbandonCommand(command_id) => assert_eq(command_id, open_id)
    _ => assert_true(false)
  }
  match expired[1] {
    Log(message) =>
      assert_true(
        message.has_prefix(
          "bridge: timed out opening a MoQ Object stream for /chatter",
        ),
      )
    _ => assert_true(false)
  }
  assert_eq(publisher.queue.length(), 1)
  assert_eq(publisher.queue[0], b"payload")
  assert_eq(core.pending_commands.to_array().length(), 0)
  let stale = core.handle(
    ObjectGroupOpened(deadline, open_id, Completed(ObjectStreamToken(9UL))),
  )
  assert_eq(stale.length(), 1)
  match stale[0] {
    AbortInFlightObject(token, reset_code) => {
      assert_eq(token.to_uint64(), 9UL)
      assert_eq(reset_code, @protocol.stream_reset_cancelled)
    }
    _ => assert_true(false)
  }
  assert_eq(core.in_flight.length(), 0)
}

///|
test "open failure Other recovers per topic without failing the session" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  publisher.queue.push(b"payload")
  let tick = core.handle(Tick(100L))
  let open_id = match tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let failed = core.handle(
    ObjectGroupOpened(100L, open_id, Failed({ class: Other, message: "boom", })),
  )
  assert_eq(failed.length(), 1)
  match failed[0] {
    Log(message) =>
      assert_eq(
        message, "bridge: could not open a MoQ Object stream for /chatter: boom",
      )
    _ => assert_true(false)
  }
  assert_eq(publisher.queue.length(), 1)
  assert_eq(publisher.queue[0], b"payload")
  assert_eq(publisher.retry_after_ms, 350L)
  assert_true(publisher.object_failure_reported)
}

///|
test "SessionEndedNotice emits a retryable FailSession command" {
  let core = BridgeCore::new(test_core_config())
  let notice : @session.SessionNotice = Lifecycle(
    SessionEndedNotice(Local(1UL, b"")),
  )
  let commands = core.handle(MoqNotice(100L, notice, None))
  assert_eq(commands.length(), 1)
  match commands[0] {
    FailSession(error) =>
      assert_true(error.to_string().contains("MoQ session ended"))
    _ => assert_true(false)
  }
}

///|
test "SessionReset requeues pending PublishToRos payloads and preserves drain state" {
  let core = BridgeCore::new(test_core_config())
  add_moq_entry(core, "cmd")
  core.subscribe_requests.set(21UL, 0)
  let entry = core.moq_to_ros[0]
  entry.queue.push(b"a")
  entry.queue.push(b"b")
  let tick = core.handle(Tick(10L))
  let publish_id = match tick[0] {
    PublishToRos(command_id, _, payloads) => {
      assert_eq(payloads.length(), 2)
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  entry.queue.push(b"c")
  entry.drop_reported = true
  ignore(core.handle(ShutdownRequested(100L)))
  assert_true(core.shutting_down)
  let reset = core.handle(SessionReset(200L))
  assert_eq(reset.length(), 1)
  match reset[0] {
    AbandonCommand(command_id) => assert_eq(command_id, publish_id)
    _ => assert_true(false)
  }
  assert_true(core.shutting_down)
  assert_eq(core.shutdown_deadline_ms, 600L)
  assert_true(core.drain_finished(600L))
  assert_true(!entry.drop_reported)
  assert_eq(entry.queue.length(), 3)
  assert_eq(entry.queue[0], b"a")
  assert_eq(entry.queue[1], b"b")
  assert_eq(entry.queue[2], b"c")
  let stale = core.handle(MoqToRosPublished(200L, publish_id, 2, None))
  assert_eq(stale.length(), 0)
  assert_eq(entry.queue.length(), 3)
}

///|
test "stale send results release or abort the writer" {
  let sent_core = ready_ros_core()
  let sent_id = begin_send(sent_core)
  sent_core.ros_to_moq[0].generation = 5UL
  let sent = sent_core.handle(ObjectSendResult(500L, sent_id, Sent))
  assert_eq(sent.length(), 1)
  match sent[0] {
    ReleaseObjectWriter(token) => assert_eq(token.to_uint64(), 9UL)
    _ => assert_true(false)
  }

  let failed_core = ready_ros_core()
  let failed_id = begin_send(failed_core)
  failed_core.ros_to_moq[0].generation = 5UL
  let failed = failed_core.handle(
    ObjectSendResult(500L, failed_id, SendFailed(Other, "stale")),
  )
  assert_eq(failed.length(), 1)
  match failed[0] {
    AbortInFlightObject(token, reset_code) => {
      assert_eq(token.to_uint64(), 9UL)
      assert_eq(reset_code, @protocol.stream_reset_cancelled)
    }
    _ => assert_true(false)
  }

  let finish_core = ready_ros_core()
  let finish_id = begin_send(finish_core)
  finish_core.ros_to_moq[0].generation = 5UL
  let finished = finish_core.handle(
    ObjectSendResult(500L, finish_id, FinishFailed("stale")),
  )
  assert_eq(finished.length(), 1)
  match finished[0] {
    AbortInFlightObject(token, reset_code) => {
      assert_eq(token.to_uint64(), 9UL)
      assert_eq(reset_code, @protocol.stream_reset_cancelled)
    }
    _ => assert_true(false)
  }
}

///|
test "stale publish and poll results are ignored after generation changes" {
  let alias_core = BridgeCore::new(test_core_config())
  add_ros_publisher(alias_core, "/chatter")
  alias_core.ros_to_moq[0].generation = 5UL
  alias_core.pending_commands.set(1UL, PublishAlias(0, 0UL))
  let alias_commands = alias_core.handle(
    TrackAliasResult(100L, 1UL, Completed(TrackAlias(7UL))),
  )
  assert_eq(alias_commands.length(), 0)
  assert_eq(alias_core.pending_commands.to_array().length(), 0)

  let publish_core = BridgeCore::new(test_core_config())
  add_ros_publisher(publish_core, "/chatter")
  publish_core.ros_to_moq[0].generation = 5UL
  publish_core.pending_commands.set(2UL, PublishTrack(0, 0UL))
  let publish_commands = publish_core.handle(
    PublishTrackResult(100L, 2UL, Completed(RequestId(11UL))),
  )
  assert_eq(publish_commands.length(), 0)
  assert_eq(publish_core.publish_requests.get(11UL), None)

  let subscribe_core = BridgeCore::new(test_core_config())
  add_moq_entry(subscribe_core, "cmd")
  subscribe_core.moq_to_ros[0].generation = 5UL
  subscribe_core.pending_commands.set(3UL, SubscribeTrack(0, 0UL))
  let subscribe_commands = subscribe_core.handle(
    SubscribeTrackResult(100L, 3UL, Completed(RequestId(21UL))),
  )
  assert_eq(subscribe_commands.length(), 0)
  assert_eq(subscribe_core.subscribe_requests.get(21UL), None)

  let poll_core = ready_ros_core()
  poll_core.ros_to_moq[0].generation = 5UL
  poll_core.pending_commands.set(4UL, PollSubscription(0, 0UL))
  let poll_commands = poll_core.handle(SubscriptionPolled(4UL, Ok([b"x"])))
  assert_eq(poll_commands.length(), 0)
  assert_eq(poll_core.ros_to_moq[0].queue.length(), 0)
}

///|
test "in-flight object times out before its stream opens" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  publisher.queue.push(b"payload")
  let tick = core.handle(Tick(100L))
  let open_id = match tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(
    core.handle(
      ObjectGroupOpened(100L, open_id, Completed(ObjectStreamToken(9UL))),
    ),
  )
  assert_eq(core.in_flight.length(), 1)
  let deadline = 100L + BRIDGE_OBJECT_TIMEOUT_MS
  assert_eq(core.next_deadline_ms(100L), Some(deadline))
  let expired = core.handle(Tick(deadline))
  assert_eq(expired.length(), 2)
  match expired[0] {
    AbortInFlightObject(token, reset_code) => {
      assert_eq(token.to_uint64(), 9UL)
      assert_eq(reset_code, @protocol.stream_reset_internal_error)
    }
    _ => assert_true(false)
  }
  match expired[1] {
    Log(message) =>
      assert_true(
        message.has_prefix("bridge: timed out a MoQ Object stream for /chatter"),
      )
    _ => assert_true(false)
  }
  assert_eq(core.in_flight.length(), 0)
  assert_eq(publisher.queue.length(), 1)
  assert_eq(publisher.queue[0], b"payload")
}

///|
test "SessionReset deactivates dynamic MoQ-to-ROS entries and preserves static ones" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  ignore(core.handle(Start(0L, empty_snapshot())))
  add_moq_entry(core, "static")
  let static_entry = core.moq_to_ros[0]
  static_entry.queue.push(b"static")
  static_entry.subscribe_after_ms = 11L
  static_entry.retry_after_ms = 12L
  static_entry.failure_reported = true
  static_entry.drop_reported = true
  let request = @session.InboundRequest::new(RequestId(31UL), StreamId(2L))
  let track = @protocol.TrackName::from_utf8_field("ros2", "chatter")
  let notice : @session.SessionNotice = Publish(
    PeerPublicationRequestedNotice(request, track, [], b""),
  )
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let create = core.handle(MoqNotice(100L, notice, Some(snapshot)))
  let create_id = match create[0] {
    CreatePublisher(command_id, slot, _) => {
      assert_eq(slot, 1)
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let accept = core.handle(DdsPublisherResult(100L, create_id, Ok(())))
  let accept_id = match accept[0] {
    AcceptPublication(command_id, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(PublicationAcceptResult(accept_id, Completed(()))))
  let dynamic_entry = core.moq_to_ros[1]
  assert_true(dynamic_entry.dynamic)
  assert_true(dynamic_entry.active)
  dynamic_entry.queue.push(b"dynamic")
  dynamic_entry.subscribe_after_ms = 21L
  dynamic_entry.retry_after_ms = 22L
  dynamic_entry.failure_reported = true
  dynamic_entry.drop_reported = true
  let reset = core.handle(SessionReset(200L))
  assert_eq(reset.length(), 1)
  match reset[0] {
    ClosePublisher(slot) => assert_eq(slot, 1)
    _ => assert_true(false)
  }
  assert_true(!dynamic_entry.active)
  assert_eq(dynamic_entry.queue.length(), 0)
  assert_eq(dynamic_entry.subscribe_after_ms, 0L)
  assert_eq(dynamic_entry.retry_after_ms, 0L)
  assert_true(!dynamic_entry.failure_reported)
  assert_true(!dynamic_entry.drop_reported)
  assert_true(static_entry.active)
  assert_eq(static_entry.queue.length(), 1)
  assert_eq(static_entry.queue[0], b"static")
  assert_eq(static_entry.subscribe_after_ms, 0L)
  assert_eq(static_entry.retry_after_ms, 0L)
  assert_true(!static_entry.failure_reported)
  assert_true(!static_entry.drop_reported)
}

///|
test "requeue overflow logs newest drops once per topic" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  for _ in 0..<BRIDGE_QUEUE_LIMIT {
    publisher.queue.push(b"x")
  }
  let out : Array[BridgeCommand] = []
  core.requeue_ros_to_moq_payload(0, publisher.generation, b"new", out)
  assert_eq(out.length(), 1)
  match out[0] {
    Log(message) =>
      assert_eq(
        message, "bridge: dropping the newest queued ROS-to-MoQ payload for /chatter",
      )
    _ => assert_true(false)
  }
  assert_true(publisher.drop_reported)
  assert_eq(publisher.queue.length(), BRIDGE_QUEUE_LIMIT)
  assert_eq(publisher.queue[0], b"new")
  let again : Array[BridgeCommand] = []
  core.requeue_ros_to_moq_payload(0, publisher.generation, b"newer", again)
  assert_eq(again.length(), 0)
  let moq_core = BridgeCore::new(test_core_config())
  add_moq_entry(moq_core, "cmd")
  let entry = moq_core.moq_to_ros[0]
  for _ in 0..<BRIDGE_QUEUE_LIMIT {
    entry.queue.push(b"y")
  }
  let moq_out : Array[BridgeCommand] = []
  moq_core.requeue_moq_to_ros_payloads(0, entry.generation, [b"z"], moq_out)
  assert_eq(moq_out.length(), 1)
  match moq_out[0] {
    Log(message) =>
      assert_eq(
        message, "bridge: dropping the newest queued MoQ-to-ROS payload for cmd",
      )
    _ => assert_true(false)
  }
  assert_true(entry.drop_reported)
  let moq_again : Array[BridgeCommand] = []
  moq_core.requeue_moq_to_ros_payloads(0, entry.generation, [b"w"], moq_again)
  assert_eq(moq_again.length(), 0)
}

///|
test "MoQ-to-ROS drop reporting stays set while publish is pending" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_moq_entry(core, "cmd")
  core.subscribe_requests.set(21UL, 0)
  let entry = core.moq_to_ros[0]
  let notice : @session.SessionNotice = Datagram(
    ObjectDatagramReceivedNotice(
      RequestId(21UL),
      @protocol.TrackName::from_utf8_field("ros2", "cmd"),
      {
        track_alias: 1UL,
        group_id: 1UL,
        object_id: 0UL,
        publisher_priority: None,
        end_of_group: false,
        properties: b"",
        status: Normal,
        payload: b"x",
      },
    ),
  )
  for _ in 0..<BRIDGE_QUEUE_LIMIT {
    ignore(core.handle(MoqNotice(0L, notice, None)))
  }
  let overflow = core.handle(MoqNotice(0L, notice, None))
  assert_eq(overflow.length(), 1)
  let tick = core.handle(Tick(10L))
  assert_eq(tick.length(), 1)
  let publish_id = match tick[0] {
    PublishToRos(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  assert_eq(entry.queue.length(), BRIDGE_QUEUE_LIMIT - 16)
  assert_true(entry.drop_reported)
  for _ in 0..<17 {
    let extra = core.handle(MoqNotice(20L, notice, None))
    assert_eq(extra.length(), 0)
  }
  assert_eq(entry.queue.length(), BRIDGE_QUEUE_LIMIT)
  assert_true(entry.drop_reported)
  ignore(core.handle(MoqToRosPublished(20L, publish_id, 16, None)))
  assert_true(entry.drop_reported)
  for batch in 0..<4 {
    let now = 30L + batch.to_int64() * 10L
    let drain = core.handle(Tick(now))
    assert_eq(drain.length(), 1)
    let batch_id = match drain[0] {
      PublishToRos(command_id, _, _) => command_id
      _ => {
        assert_true(false)
        0UL
      }
    }
    ignore(core.handle(MoqToRosPublished(now, batch_id, 16, None)))
  }
  assert_eq(entry.queue.length(), 0)
  assert_true(!entry.drop_reported)
}

///|
test "duplicate or unknown Request streams are aborted" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  core.publish_requests.set(21UL, 0)
  let duplicate = core.handle(
    MoqStreamOpened(10L, Request(RequestId(21UL)), StreamId(7L)),
  )
  assert_eq(duplicate.length(), 1)
  match duplicate[0] {
    AbortUnusedObjectStream(stream, reset_code) => {
      assert_eq(stream, StreamId(7L))
      assert_eq(reset_code, @protocol.stream_reset_cancelled)
    }
    _ => assert_true(false)
  }
  assert_eq(publisher.request_stream, Some(StreamId(5L)))
  let unknown = core.handle(
    MoqStreamOpened(10L, Request(RequestId(99UL)), StreamId(8L)),
  )
  assert_eq(unknown.length(), 2)
  match unknown[0] {
    AbortUnusedObjectStream(stream, reset_code) => {
      assert_eq(stream, StreamId(8L))
      assert_eq(reset_code, @protocol.stream_reset_cancelled)
    }
    _ => assert_true(false)
  }
  match unknown[1] {
    CancelRequest(_, request_id) => assert_eq(request_id.to_uint64(), 99UL)
    _ => assert_true(false)
  }
  assert_eq(core.pending_commands.to_array().length(), 1)
}

///|
test "successful Object open extends the in-flight timeout deadline" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  publisher.queue.push(b"payload")
  let tick = core.handle(Tick(100L))
  let open_id = match tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  assert_eq(core.next_deadline_ms(100L), Some(100L + BRIDGE_OBJECT_TIMEOUT_MS))
  ignore(
    core.handle(
      ObjectGroupOpened(500L, open_id, Completed(ObjectStreamToken(9UL))),
    ),
  )
  assert_eq(core.in_flight.length(), 1)
  assert_eq(core.in_flight[0].deadline_ms, 500L + BRIDGE_OBJECT_TIMEOUT_MS)
  assert_eq(core.next_deadline_ms(500L), Some(500L + BRIDGE_OBJECT_TIMEOUT_MS))
  let early = core.handle(Tick(100L + BRIDGE_OBJECT_TIMEOUT_MS))
  assert_eq(early.length(), 0)
  assert_eq(core.in_flight.length(), 1)
  let expired = core.handle(Tick(500L + BRIDGE_OBJECT_TIMEOUT_MS))
  assert_eq(expired.length(), 2)
  assert_eq(core.in_flight.length(), 0)
}

///|
test "non-Object pending MoQ command times out and retries" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(core, "/chatter")
  let publisher = core.ros_to_moq[0]
  publisher.publish_accepted = false
  publisher.request_stream = None
  let first = core.handle(Tick(0L))
  assert_eq(first.length(), 1)
  let first_id = match first[0] {
    AllocateTrackAlias(command_id, slot) => {
      assert_eq(slot, 0)
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let deadline = BRIDGE_COMMAND_TIMEOUT_MS
  assert_eq(core.next_deadline_ms(0L), Some(deadline))
  assert_eq(core.handle(Tick(deadline - 1L)).length(), 0)
  let timed_out = core.handle(Tick(deadline))
  assert_eq(timed_out.length(), 1)
  match timed_out[0] {
    AbandonCommand(command_id) => assert_eq(command_id, first_id)
    _ => assert_true(false)
  }
  assert_eq(core.pending_commands.to_array().length(), 0)
  assert_eq(publisher.republish_after_ms, deadline + BRIDGE_RETRY_DELAY_MS)
  let retry = core.handle(Tick(deadline + BRIDGE_RETRY_DELAY_MS))
  assert_eq(retry.length(), 1)
  match retry[0] {
    AllocateTrackAlias(command_id, 0) => assert_true(command_id != first_id)
    _ => assert_true(false)
  }
}

///|
test "pending subscribe commands time out and retry" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_moq_entry(core, "cmd")
  let entry = core.moq_to_ros[0]
  let first = core.handle(Tick(0L))
  assert_eq(first.length(), 1)
  let first_id = match first[0] {
    SubscribeTrack(command_id, slot, _, _) => {
      assert_eq(slot, 0)
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let deadline = BRIDGE_COMMAND_TIMEOUT_MS
  let timed_out = core.handle(Tick(deadline))
  assert_eq(timed_out.length(), 1)
  match timed_out[0] {
    AbandonCommand(command_id) => assert_eq(command_id, first_id)
    _ => assert_true(false)
  }
  assert_eq(entry.subscribe_after_ms, deadline + BRIDGE_RETRY_DELAY_MS)
  assert_eq(core.pending_commands.to_array().length(), 0)
  let retry = core.handle(Tick(deadline + BRIDGE_RETRY_DELAY_MS))
  assert_eq(retry.length(), 1)
  match retry[0] {
    SubscribeTrack(_, 0, _, _) => ()
    _ => assert_true(false)
  }
  let tracks_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: true,
  })
  let tracks_first = tracks_core.handle(Tick(0L))
  assert_eq(tracks_first.length(), 1)
  let tracks_first_id = match tracks_first[0] {
    SubscribeTracks(command_id, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let tracks_timed_out = tracks_core.handle(Tick(deadline))
  assert_eq(tracks_timed_out.length(), 1)
  match tracks_timed_out[0] {
    AbandonCommand(command_id) => assert_eq(command_id, tracks_first_id)
    _ => assert_true(false)
  }
  assert_eq(
    tracks_core.subscribe_tracks_retry_after_ms,
    deadline + BRIDGE_RETRY_DELAY_MS,
  )
  let tracks_retry = tracks_core.handle(Tick(deadline + BRIDGE_RETRY_DELAY_MS))
  assert_eq(tracks_retry.length(), 1)
  match tracks_retry[0] {
    SubscribeTracks(_, _) => ()
    _ => assert_true(false)
  }
}

///|
test "stale pending commands do not block retired or reused slots" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(core, "/chatter")
  let publisher = core.ros_to_moq[0]
  publisher.publish_accepted = false
  publisher.request_stream = None
  core.pending_commands.set(900UL, PublishAlias(0, 0UL))
  publisher.generation = 5UL
  let commands = core.handle(Tick(0L))
  assert_eq(commands.length(), 1)
  match commands[0] {
    AllocateTrackAlias(_, 0) => ()
    _ => assert_true(false)
  }
  let out : Array[BridgeCommand] = []
  core.retire_ros_to_moq(0L, 0, out)
  assert_eq(core.pending_commands.to_array().length(), 0)
  assert_true(core.ros_to_moq[0].terminal)
  let moq_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_moq_entry(moq_core, "cmd")
  moq_core.moq_to_ros[0].generation = 5UL
  moq_core.pending_commands.set(901UL, SubscribeTrack(0, 0UL))
  let moq_commands = moq_core.handle(Tick(0L))
  assert_eq(moq_commands.length(), 1)
  match moq_commands[0] {
    SubscribeTrack(_, 0, _, _) => ()
    _ => assert_true(false)
  }
}

///|
test "pending PublishToRos times out, requeues, and retries" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_moq_entry(core, "cmd")
  core.subscribe_requests.set(21UL, 0)
  let entry = core.moq_to_ros[0]
  entry.queue.push(b"a")
  let tick = core.handle(Tick(10L))
  assert_eq(tick.length(), 1)
  let publish_id = match tick[0] {
    PublishToRos(command_id, 0, payloads) => {
      assert_eq(payloads.length(), 1)
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let deadline = 10L + BRIDGE_COMMAND_TIMEOUT_MS
  assert_eq(core.next_deadline_ms(10L), Some(deadline))
  let expired = core.handle(Tick(deadline))
  assert_eq(expired.length(), 2)
  match expired[0] {
    AbandonCommand(command_id) => assert_eq(command_id, publish_id)
    _ => assert_true(false)
  }
  match expired[1] {
    Log(message) =>
      assert_true(
        message.has_prefix(
          "bridge: timed out publishing a MoQ Object to ROS for cmd",
        ),
      )
    _ => assert_true(false)
  }
  assert_eq(entry.queue.length(), 1)
  assert_eq(entry.queue[0], b"a")
  assert_eq(entry.retry_after_ms, deadline + BRIDGE_RETRY_DELAY_MS)
  assert_eq(core.pending_commands.to_array().length(), 0)
  let retry = core.handle(Tick(deadline + BRIDGE_RETRY_DELAY_MS))
  assert_eq(retry.length(), 1)
  match retry[0] {
    PublishToRos(_, 0, payloads) => assert_eq(payloads[0], b"a")
    _ => assert_true(false)
  }
}

///|
test "global payload budget drops new payloads and releases on completion" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  let big = Bytes::make(BRIDGE_QUEUE_BYTE_LIMIT, 1)
  for index in 0..<15 {
    add_ros_publisher(core, "/t" + index.to_string())
    core.ros_to_moq[index].queue.push(big)
  }
  add_ros_publisher(core, "/target")
  add_moq_entry(core, "cmd")
  core.subscribe_requests.set(21UL, 0)
  core.moq_to_ros[0].queue.push(big)
  assert_eq(core.buffered_payload_bytes(), BRIDGE_GLOBAL_BYTE_LIMIT.to_int64())
  let poll_commands = core.handle(PollSubscriptions)
  let mut target_poll_id = 0UL
  for command in poll_commands {
    match command {
      PollSubscription(command_id, slot, _) =>
        if slot == 15 {
          target_poll_id = command_id
        }
      _ => ()
    }
  }
  let dropped = core.handle(SubscriptionPolled(target_poll_id, Ok([b"x"])))
  assert_eq(dropped.length(), 1)
  match dropped[0] {
    Log(message) =>
      assert_true(
        message.has_prefix(
          "bridge: dropping a ROS-to-MoQ payload for /target: global bridge payload budget exceeded",
        ),
      )
    _ => assert_true(false)
  }
  assert_eq(core.ros_to_moq[15].queue.length(), 0)
  let tick = core.handle(Tick(10L))
  assert_eq(tick.length(), 1)
  let publish_id = match tick[0] {
    PublishToRos(command_id, 0, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(MoqToRosPublished(10L, publish_id, 1, None)))
  assert_eq(core.moq_to_ros[0].queue.length(), 0)
  let poll_commands = core.handle(PollSubscriptions)
  let mut target_poll_id = 0UL
  for command in poll_commands {
    match command {
      PollSubscription(command_id, slot, _) =>
        if slot == 15 {
          target_poll_id = command_id
        }
      _ => ()
    }
  }
  let accepted = core.handle(SubscriptionPolled(target_poll_id, Ok([b"x"])))
  assert_eq(accepted.length(), 0)
  assert_eq(core.ros_to_moq[15].queue.length(), 1)
  assert_eq(core.ros_to_moq[15].queue[0], b"x")
}

///|
test "Moq failure classification maps session errors and dispositions" {
  let closed : @session.SessionError = SessionClosed
  let closed_failure = MoqFailure::from_session_error(closed)
  match closed_failure.disposition() {
    SessionFatal => ()
    _ => assert_true(false)
  }
  let rejected : @session.SessionError = ReservedNamespace
  let rejected_failure = MoqFailure::from_session_error(rejected)
  match rejected_failure.disposition() {
    PermanentRejection => ()
    _ => assert_true(false)
  }
  let not_ready : @session.SessionError = ObjectStreamNotReady
  let not_ready_failure = MoqFailure::from_session_error(not_ready)
  match not_ready_failure.class {
    ObjectStreamNotReady => ()
    _ => assert_true(false)
  }
  match not_ready_failure.disposition() {
    RetryableTopic => ()
    _ => assert_true(false)
  }
  let not_accepted : @session.SessionError = SubscriptionNotAccepted
  match MoqFailure::from_session_error(not_accepted).class {
    SubscriptionNotAccepted => ()
    _ => assert_true(false)
  }
}

///|
test "session-fatal MoQ failure emits FailSession and keeps payload" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  publisher.queue.push(b"payload")
  let tick = core.handle(Tick(100L))
  let open_id = match tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let failed = core.handle(
    ObjectGroupOpened(
      100L,
      open_id,
      Failed({ class: SessionFatal, message: "gone", }),
    ),
  )
  assert_eq(failed.length(), 1)
  match failed[0] {
    FailSession(error) => assert_true(error.to_string().contains("gone"))
    _ => assert_true(false)
  }
  assert_eq(publisher.queue.length(), 1)
  assert_eq(publisher.queue[0], b"payload")
}

///|
test "permanent MoQ rejections stop per-topic retry" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_moq_entry(core, "cmd")
  let entry = core.moq_to_ros[0]
  let tick = core.handle(Tick(10L))
  let subscribe_id = match tick[0] {
    SubscribeTrack(command_id, 0, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let failed = core.handle(
    SubscribeTrackResult(
      10L,
      subscribe_id,
      Failed({ class: PermanentRejection, message: "nope", }),
    ),
  )
  assert_eq(failed.length(), 1)
  match failed[0] {
    Log(message) =>
      assert_true(
        message.has_prefix(
          "bridge: permanently rejected a MoQ subscribe for cmd",
        ),
      )
    _ => assert_true(false)
  }
  assert_true(entry.rejected)
  let later = core.handle(Tick(10L + BRIDGE_TOPIC_RETRY_MS + 1000L))
  for command in later {
    match command {
      SubscribeTrack(_, _, _, _) => assert_true(false)
      _ => ()
    }
  }
  let ros_core = ready_ros_core()
  let publisher = ros_core.ros_to_moq[0]
  publisher.queue.push(b"payload")
  let open_tick = ros_core.handle(Tick(100L))
  let open_id = match open_tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let rejected = ros_core.handle(
    ObjectGroupOpened(
      100L,
      open_id,
      Failed({ class: PermanentRejection, message: "denied", }),
    ),
  )
  assert_eq(rejected.length(), 1)
  assert_true(publisher.rejected)
  assert_eq(publisher.queue.length(), 0)
  let later_ros = ros_core.handle(Tick(100L + BRIDGE_RETRY_DELAY_MS * 4L))
  for command in later_ros {
    match command {
      OpenObjectGroup(_, _, _, _) => assert_true(false)
      _ => ()
    }
  }
}

///|
test "shutdown drain ignores unsendable ROS-to-MoQ queues" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(core, "/chatter")
  let publisher = core.ros_to_moq[0]
  publisher.publish_accepted = false
  publisher.request_stream = None
  publisher.queue.push(b"stuck")
  ignore(core.handle(ShutdownRequested(1000L)))
  assert_true(core.is_drain_complete())
  assert_true(core.drain_finished(1000L))
  assert_eq(core.next_deadline_ms(1000L), None)
}

///|
test "shutdown drain waits for sendable ROS-to-MoQ payloads" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  publisher.queue.push(b"payload")
  ignore(core.handle(ShutdownRequested(1000L)))
  assert_true(!core.is_drain_complete())
  let drain = core.handle(DrainTick(1000L))
  assert_eq(drain.length(), 1)
  let open_id = match drain[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  assert_true(!core.is_drain_complete())
  ignore(
    core.handle(
      ObjectGroupOpened(1000L, open_id, Completed(ObjectStreamToken(9UL))),
    ),
  )
  let send_commands = core.handle(
    MoqStreamOpened(1000L, Object(ObjectStreamToken(9UL)), StreamId(6L)),
  )
  let send_id = match send_commands[0] {
    SendObject(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(ObjectSendResult(1000L, send_id, Sent)))
  assert_true(!core.is_drain_complete())
  let notice : @session.SessionNotice = Stream(
    ObjectStreamSendFinishedNotice(StreamId(6L)),
  )
  ignore(core.handle(MoqNotice(1000L, notice, None)))
  assert_true(core.is_drain_complete())
  assert_true(core.drain_finished(1000L))
}

///|
test "pending command removal emits AbandonCommand on retire and reset" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(core, "/chatter")
  let publisher = core.ros_to_moq[0]
  publisher.publish_accepted = false
  publisher.request_stream = None
  let tick = core.handle(Tick(0L))
  assert_eq(tick.length(), 1)
  let alias_id = match tick[0] {
    AllocateTrackAlias(command_id, 0) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let out : Array[BridgeCommand] = []
  core.retire_ros_to_moq(10L, 0, out)
  let mut abandoned = false
  for command in out {
    match command {
      AbandonCommand(command_id) =>
        if command_id == alias_id {
          abandoned = true
        }
      _ => ()
    }
  }
  assert_true(abandoned)
  assert_eq(core.pending_commands.to_array().length(), 0)
  let reset_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(reset_core, "/chatter")
  reset_core.ros_to_moq[0].publish_accepted = false
  reset_core.ros_to_moq[0].request_stream = None
  let reset_tick = reset_core.handle(Tick(0L))
  let reset_alias_id = match reset_tick[0] {
    AllocateTrackAlias(command_id, 0) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let reset = reset_core.handle(SessionReset(10L))
  let mut reset_abandoned = false
  for command in reset {
    match command {
      AbandonCommand(command_id) =>
        if command_id == reset_alias_id {
          reset_abandoned = true
        }
      _ => ()
    }
  }
  assert_true(reset_abandoned)
  assert_eq(reset_core.pending_commands.to_array().length(), 0)
}

///|
test "reset_publication abandons deferred SendObject and keeps budget exact" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  let token : @session.ObjectStreamToken = ObjectStreamToken(9UL)
  core.in_flight.push({
    publisher_index: 0,
    generation: publisher.generation,
    token,
    payload: b"payload",
    object_stream: Some(StreamId(6L)),
    deadline_ms: 100L + BRIDGE_OBJECT_TIMEOUT_MS,
  })
  core.pending_commands.set(
    77UL,
    SendObject(0, token, b"payload", StreamId(6L), publisher.generation),
  )
  assert_eq(core.buffered_payload_bytes(), b"payload".length().to_int64())
  let out : Array[BridgeCommand] = []
  core.reset_publication(0, 100L, BRIDGE_RETRY_DELAY_MS, false, out)
  let mut abandoned = false
  for command in out {
    match command {
      AbandonCommand(command_id) => if command_id == 77UL { abandoned = true }
      _ => ()
    }
  }
  assert_true(abandoned)
  assert_eq(core.pending_commands.to_array().length(), 0)
  assert_eq(core.in_flight.length(), 0)
  assert_eq(publisher.queue.length(), 1)
  assert_eq(publisher.queue[0], b"payload")
  assert_eq(core.buffered_payload_bytes(), b"payload".length().to_int64())
}

///|
test "drop_reported resets only after in-flight and pending sends finish" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  publisher.drop_reported = true
  publisher.queue.push(b"payload")
  let tick = core.handle(Tick(100L))
  let open_id = match tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  assert_true(publisher.drop_reported)
  ignore(
    core.handle(
      ObjectGroupOpened(100L, open_id, Completed(ObjectStreamToken(9UL))),
    ),
  )
  let send_commands = core.handle(
    MoqStreamOpened(100L, Object(ObjectStreamToken(9UL)), StreamId(6L)),
  )
  let send_id = match send_commands[0] {
    SendObject(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(core.handle(ObjectSendResult(100L, send_id, Sent)))
  assert_true(publisher.drop_reported)
  let finished : @session.SessionNotice = Stream(
    ObjectStreamSendFinishedNotice(StreamId(6L)),
  )
  ignore(core.handle(MoqNotice(100L, finished, None)))
  assert_true(!publisher.drop_reported)
  let reset_core = ready_ros_core()
  let reset_publisher = reset_core.ros_to_moq[0]
  reset_publisher.drop_reported = true
  reset_publisher.queue.push(b"payload")
  let reset_tick = reset_core.handle(Tick(100L))
  let reset_open_id = match reset_tick[0] {
    OpenObjectGroup(command_id, _, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  ignore(
    reset_core.handle(
      ObjectGroupOpened(100L, reset_open_id, Completed(ObjectStreamToken(9UL))),
    ),
  )
  ignore(
    reset_core.handle(
      MoqStreamOpened(100L, Object(ObjectStreamToken(9UL)), StreamId(6L)),
    ),
  )
  let reset_notice : @session.SessionNotice = Stream(
    StreamSendFinishedNotice(StreamId(6L), Reset),
  )
  ignore(reset_core.handle(MoqNotice(100L, reset_notice, None)))
  assert_eq(reset_publisher.queue.length(), 1)
  assert_true(reset_publisher.drop_reported)
}

///|
test "permanent peer publish rejection stops retry and clears queue" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(core, "/chatter")
  let publisher = core.ros_to_moq[0]
  publisher.publish_accepted = false
  publisher.request_stream = None
  publisher.queue.push(b"queued")
  core.publish_requests.set(11UL, 0)
  let notice : @session.SessionNotice = Publish(
    LocalPublishRejectedNotice(
      RequestId(11UL),
      @protocol.RequestErrorMessage::does_not_exist(),
    ),
  )
  let commands = core.handle(MoqNotice(1000L, notice, None))
  assert_eq(commands.length(), 1)
  match commands[0] {
    Log(message) =>
      assert_true(
        message.has_prefix("bridge: MoQ publish rejected for /chatter: "),
      )
    _ => assert_true(false)
  }
  assert_true(publisher.rejected)
  assert_eq(publisher.republish_after_ms, 0L)
  assert_eq(publisher.queue.length(), 0)
  let later = core.handle(Tick(1000L + BRIDGE_TOPIC_RETRY_MS + 1000L))
  assert_eq(later.length(), 0)
}

///|
test "permanent peer subscribe rejections stop retry and clear queues" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_moq_entry(core, "cmd")
  let entry = core.moq_to_ros[0]
  entry.queue.push(b"queued")
  core.subscribe_requests.set(21UL, 0)
  let notice : @session.SessionNotice = Subscribe(
    LocalSubscribeRejectedNotice(
      RequestId(21UL),
      @protocol.RequestErrorMessage::does_not_exist(),
    ),
  )
  let commands = core.handle(MoqNotice(1000L, notice, None))
  assert_eq(commands.length(), 1)
  match commands[0] {
    Log(message) =>
      assert_true(
        message.has_prefix("bridge: MoQ subscribe request was rejected: "),
      )
    _ => assert_true(false)
  }
  assert_true(entry.rejected)
  assert_eq(entry.queue.length(), 0)
  assert_eq(entry.subscribe_after_ms, 0L)
  let later = core.handle(Tick(1000L + BRIDGE_TOPIC_RETRY_MS + 1000L))
  assert_eq(later.length(), 0)
  let transient_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_moq_entry(transient_core, "cmd")
  transient_core.subscribe_requests.set(22UL, 0)
  let transient_notice : @session.SessionNotice = Subscribe(
    LocalSubscribeRejectedNotice(
      RequestId(22UL),
      @protocol.RequestErrorMessage::excessive_load(),
    ),
  )
  let transient = transient_core.handle(
    MoqNotice(1000L, transient_notice, None),
  )
  assert_eq(transient.length(), 1)
  assert_true(!transient_core.moq_to_ros[0].rejected)
  assert_eq(
    transient_core.moq_to_ros[0].subscribe_after_ms,
    1000L + BRIDGE_TOPIC_RETRY_MS,
  )
  let tracks_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: true,
  })
  ignore(tracks_core.handle(Start(0L, empty_snapshot())))
  let tracks_notice : @session.SessionNotice = SubscribeTracks(
    LocalSubscribeTracksRejectedNotice(
      RequestId(1UL),
      @protocol.RequestErrorMessage::does_not_exist(),
    ),
  )
  let tracks_rejected = tracks_core.handle(
    MoqNotice(1000L, tracks_notice, None),
  )
  assert_eq(tracks_rejected.length(), 1)
  assert_true(tracks_core.subscribe_tracks_rejected)
  assert_eq(tracks_core.subscribe_tracks_retry_after_ms, 0L)
  let tracks_later = tracks_core.handle(
    Tick(1000L + BRIDGE_TOPIC_RETRY_MS + 1000L),
  )
  assert_eq(tracks_later.length(), 0)
}

///|
test "Moq failure classification treats local permanent errors as non-retryable" {
  let request_exhausted : @session.SessionError = RequestIdExhausted
  match MoqFailure::from_session_error(request_exhausted).disposition() {
    PermanentRejection => ()
    _ => assert_true(false)
  }
  let group_exhausted : @session.SessionError = GroupIdExhausted
  match MoqFailure::from_session_error(group_exhausted).disposition() {
    PermanentRejection => ()
    _ => assert_true(false)
  }
  let buffer_limit : @session.SessionError = BufferLimitExceeded
  match MoqFailure::from_session_error(buffer_limit).disposition() {
    PermanentRejection => ()
    _ => assert_true(false)
  }
  let streams_open : @session.SessionError = Track(ObjectStreamsStillOpen)
  match MoqFailure::from_session_error(streams_open).disposition() {
    RetryableTopic => ()
    _ => assert_true(false)
  }
  let duplicate_stream : @session.SessionError = DuplicateStream
  match MoqFailure::from_session_error(duplicate_stream).disposition() {
    PermanentRejection => ()
    _ => assert_true(false)
  }
  let unknown_request : @session.SessionError = UnknownRequest
  match MoqFailure::from_session_error(unknown_request).disposition() {
    RetryableTopic => ()
    _ => assert_true(false)
  }
  let not_ready : @session.SessionError = ObjectStreamNotReady
  match MoqFailure::from_session_error(not_ready).disposition() {
    RetryableTopic => ()
    _ => assert_true(false)
  }
}

///|
test "shutdown discards unsendable ROS-to-MoQ queues with a log" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(core, "/stuck")
  let publisher = core.ros_to_moq[0]
  publisher.publish_accepted = false
  publisher.request_stream = None
  publisher.queue.push(b"a")
  publisher.queue.push(b"bb")
  let commands = core.handle(ShutdownRequested(1000L))
  assert_eq(commands.length(), 1)
  match commands[0] {
    Log(message) => {
      assert_true(message.contains("/stuck"))
      assert_true(message.contains("2"))
    }
    _ => assert_true(false)
  }
  assert_eq(publisher.queue.length(), 0)
  assert_true(core.is_drain_complete())
  assert_eq(core.buffered_payload_bytes(), 0L)
  let sendable = ready_ros_core()
  sendable.ros_to_moq[0].queue.push(b"keep")
  let sendable_commands = sendable.handle(ShutdownRequested(1000L))
  assert_eq(sendable_commands.length(), 0)
  assert_eq(sendable.ros_to_moq[0].queue.length(), 1)
}

///|
test "PollSubscription pending command times out" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(core, "/chatter")
  let poll = core.handle(PollSubscriptions)
  assert_eq(poll.length(), 1)
  let poll_id = match poll[0] {
    PollSubscription(command_id, 0, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let deadline = BRIDGE_COMMAND_TIMEOUT_MS
  assert_eq(core.next_deadline_ms(0L), Some(deadline))
  let expired = core.handle(Tick(deadline))
  assert_eq(expired.length(), 1)
  match expired[0] {
    AbandonCommand(command_id) => assert_eq(command_id, poll_id)
    _ => assert_true(false)
  }
  assert_eq(core.pending_commands.to_array().length(), 0)
  let again = core.handle(PollSubscriptions)
  assert_eq(again.length(), 1)
}

///|
test "setup subscription and publisher pending commands time out" {
  let sub_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: ["/chatter"],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let start = sub_core.handle(Start(0L, snapshot))
  let sub_id = match start[0] {
    CreateSubscription(command_id, 0, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let deadline = BRIDGE_COMMAND_TIMEOUT_MS
  let expired = sub_core.handle(Tick(deadline))
  assert_eq(expired.length(), 2)
  match expired[0] {
    AbandonCommand(command_id) => assert_eq(command_id, sub_id)
    _ => assert_true(false)
  }
  match expired[1] {
    Log(message) =>
      assert_true(
        message.has_prefix(
          "bridge: timed out creating a ROS-to-MoQ subscription for /chatter",
        ),
      )
    _ => assert_true(false)
  }
  assert_true(sub_core.setup_complete())
  let pub_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: ["cmd"],
    all_topics: false,
    all_tracks: false,
  })
  let pub_snapshot = DdsGraphSnapshot::{
    publications: [],
    subscriptions: [test_endpoint("/cmd")],
  }
  let pub_start = pub_core.handle(Start(0L, pub_snapshot))
  let pub_id = match pub_start[0] {
    CreatePublisher(command_id, 0, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let pub_expired = pub_core.handle(Tick(deadline))
  assert_eq(pub_expired.length(), 2)
  match pub_expired[0] {
    AbandonCommand(command_id) => assert_eq(command_id, pub_id)
    _ => assert_true(false)
  }
  match pub_expired[1] {
    Log(message) =>
      assert_true(
        message.has_prefix(
          "bridge: timed out creating a MoQ-to-ROS publisher for cmd",
        ),
      )
    _ => assert_true(false)
  }
  assert_true(pub_core.setup_complete())
}

///|
test "dynamic subscription and peer publisher create commands time out" {
  let dyn_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: true,
    all_tracks: false,
  })
  let snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let start = dyn_core.handle(Start(0L, snapshot))
  let dyn_id = match start[0] {
    CreateSubscription(command_id, 0, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let deadline = BRIDGE_COMMAND_TIMEOUT_MS
  let dyn_expired = dyn_core.handle(Tick(deadline))
  let mut abandoned = false
  let mut logged = false
  for command in dyn_expired {
    match command {
      AbandonCommand(command_id) => if command_id == dyn_id { abandoned = true }
      Log(message) =>
        if message.has_prefix(
            "bridge: timed out creating a ROS-to-MoQ subscription for /chatter",
          ) {
          logged = true
        }
      _ => ()
    }
  }
  assert_true(abandoned)
  assert_true(logged)
  assert_eq(
    dyn_core.auto_topic_retry_after.get("/chatter"),
    Some(deadline + BRIDGE_TOPIC_RETRY_MS),
  )
  let peer_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  ignore(peer_core.handle(Start(0L, empty_snapshot())))
  let request = @session.InboundRequest::new(RequestId(31UL), StreamId(2L))
  let track = @protocol.TrackName::from_utf8_field("ros2", "chatter")
  let notice : @session.SessionNotice = Publish(
    PeerPublicationRequestedNotice(request, track, [], b""),
  )
  let peer_snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let create = peer_core.handle(MoqNotice(100L, notice, Some(peer_snapshot)))
  let create_id = match create[0] {
    CreatePublisher(command_id, 0, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let peer_expired = peer_core.handle(Tick(100L + BRIDGE_COMMAND_TIMEOUT_MS))
  let mut peer_abandoned = false
  let mut peer_closed = false
  let mut peer_rejected = false
  for command in peer_expired {
    match command {
      AbandonCommand(command_id) =>
        if command_id == create_id {
          peer_abandoned = true
        }
      ClosePublisher(0) => peer_closed = true
      RejectPublication(_, rejected, _) =>
        if rejected.request_id().to_uint64() == 31UL {
          peer_rejected = true
        }
      _ => ()
    }
  }
  assert_true(peer_abandoned)
  assert_true(peer_closed)
  assert_true(peer_rejected)
}

///|
test "must-not-drop pending commands are reissued after timeout" {
  let cancel_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  let cancel_out : Array[BridgeCommand] = []
  cancel_core.emit_cancel_request(
    0L,
    RequestId(55UL),
    Some("/chatter"),
    cancel_out,
  )
  assert_eq(cancel_out.length(), 1)
  let cancel_id = match cancel_out[0] {
    CancelRequest(command_id, request_id) => {
      assert_eq(request_id.to_uint64(), 55UL)
      command_id
    }
    _ => {
      assert_true(false)
      0UL
    }
  }
  let deadline = BRIDGE_COMMAND_TIMEOUT_MS
  let cancel_retry = cancel_core.handle(Tick(deadline))
  assert_eq(cancel_retry.length(), 2)
  match cancel_retry[0] {
    AbandonCommand(command_id) => assert_eq(command_id, cancel_id)
    _ => assert_true(false)
  }
  match cancel_retry[1] {
    CancelRequest(command_id, request_id) => {
      assert_true(command_id != cancel_id)
      assert_eq(request_id.to_uint64(), 55UL)
    }
    _ => assert_true(false)
  }
  assert_eq(cancel_core.pending_commands.to_array().length(), 1)
  let reject_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  ignore(reject_core.handle(Start(0L, empty_snapshot())))
  let request = @session.InboundRequest::new(RequestId(31UL), StreamId(2L))
  let bad_track = @protocol.TrackName::from_utf8_field("other", "chatter")
  let reject_notice : @session.SessionNotice = Publish(
    PeerPublicationRequestedNotice(request, bad_track, [], b""),
  )
  let rejected = reject_core.handle(MoqNotice(100L, reject_notice, None))
  assert_eq(rejected.length(), 1)
  let reject_id = match rejected[0] {
    RejectPublication(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let reject_deadline = 100L + BRIDGE_COMMAND_TIMEOUT_MS
  let reject_retry = reject_core.handle(Tick(reject_deadline))
  assert_eq(reject_retry.length(), 2)
  match reject_retry[0] {
    AbandonCommand(command_id) => assert_eq(command_id, reject_id)
    _ => assert_true(false)
  }
  match reject_retry[1] {
    RejectPublication(command_id, rejected_request, _) => {
      assert_true(command_id != reject_id)
      assert_eq(rejected_request.request_id().to_uint64(), 31UL)
    }
    _ => assert_true(false)
  }
  let accept_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  ignore(accept_core.handle(Start(0L, empty_snapshot())))
  add_moq_entry(accept_core, "cmd")
  let reuse_request = @session.InboundRequest::new(
    RequestId(32UL),
    StreamId(3L),
  )
  let reuse_track = @protocol.TrackName::from_utf8_field("ros2", "cmd")
  let reuse_notice : @session.SessionNotice = Publish(
    PeerPublicationRequestedNotice(reuse_request, reuse_track, [], b""),
  )
  let accepted = accept_core.handle(MoqNotice(100L, reuse_notice, None))
  let reuse_id = match accepted[0] {
    AcceptPublication(command_id, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let reuse_deadline = 100L + BRIDGE_COMMAND_TIMEOUT_MS
  let reuse_retry = accept_core.handle(Tick(reuse_deadline))
  let mut reuse_abandoned = false
  let mut reuse_reissued = false
  for command in reuse_retry {
    match command {
      AbandonCommand(command_id) =>
        if command_id == reuse_id {
          reuse_abandoned = true
        }
      AcceptPublication(command_id, accepted_request) =>
        if command_id != reuse_id &&
          accepted_request.request_id().to_uint64() == 32UL {
          reuse_reissued = true
        }
      _ => ()
    }
  }
  assert_true(reuse_abandoned)
  assert_true(reuse_reissued)
  let peer_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  ignore(peer_core.handle(Start(0L, empty_snapshot())))
  let peer_request = @session.InboundRequest::new(RequestId(33UL), StreamId(4L))
  let peer_track = @protocol.TrackName::from_utf8_field("ros2", "chatter")
  let peer_notice : @session.SessionNotice = Publish(
    PeerPublicationRequestedNotice(peer_request, peer_track, [], b""),
  )
  let peer_snapshot = DdsGraphSnapshot::{
    publications: [test_endpoint("/chatter")],
    subscriptions: [],
  }
  let create = peer_core.handle(
    MoqNotice(100L, peer_notice, Some(peer_snapshot)),
  )
  let create_id = match create[0] {
    CreatePublisher(command_id, 0, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let accept_commands = peer_core.handle(
    DdsPublisherResult(100L, create_id, Ok(())),
  )
  let peer_accept_id = match accept_commands[0] {
    AcceptPublication(command_id, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let peer_deadline = 100L + BRIDGE_COMMAND_TIMEOUT_MS
  let peer_retry = peer_core.handle(Tick(peer_deadline))
  let mut peer_reissued = false
  let mut peer_abandoned = false
  for command in peer_retry {
    match command {
      AbandonCommand(command_id) =>
        if command_id == peer_accept_id {
          peer_abandoned = true
        }
      AcceptPublication(command_id, accepted_request) =>
        if command_id != peer_accept_id &&
          accepted_request.request_id().to_uint64() == 33UL {
          peer_reissued = true
        }
      ClosePublisher(_) | RejectPublication(_, _, _) => assert_true(false)
      _ => ()
    }
  }
  assert_true(peer_abandoned)
  assert_true(peer_reissued)
  let update_core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  add_ros_publisher(update_core, "/chatter")
  update_core.publish_requests.set(11UL, 0)
  let update = @session.InboundRequestUpdate::new(
    RequestId(11UL),
    RequestId(12UL),
    StreamId(1L),
  )
  let update_notice : @session.SessionNotice = Subscribe(
    PeerSubscriptionUpdateRequestedNotice(update, [], [Forward(false)]),
  )
  let update_commands = update_core.handle(MoqNotice(100L, update_notice, None))
  let update_id = match update_commands[0] {
    AcceptSubscriptionUpdate(command_id, _, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let update_deadline = 100L + BRIDGE_COMMAND_TIMEOUT_MS
  let update_retry = update_core.handle(Tick(update_deadline))
  assert_eq(update_retry.length(), 2)
  match update_retry[0] {
    AbandonCommand(command_id) => assert_eq(command_id, update_id)
    _ => assert_true(false)
  }
  match update_retry[1] {
    AcceptSubscriptionUpdate(command_id, _, _) =>
      assert_true(command_id != update_id)
    _ => assert_true(false)
  }
}

///|
test "repeatedly timed out must-not-drop command fails the session" {
  let core = BridgeCore::new({
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: false,
    all_tracks: false,
  })
  let out : Array[BridgeCommand] = []
  core.emit_cancel_request(0L, RequestId(55UL), None, out)
  let mut current_id = match out[0] {
    CancelRequest(command_id, _) => command_id
    _ => {
      assert_true(false)
      0UL
    }
  }
  let mut now = 0L
  for _ in 0..<BRIDGE_COMMAND_MAX_RETRIES {
    now += BRIDGE_COMMAND_TIMEOUT_MS
    let commands = core.handle(Tick(now))
    assert_eq(commands.length(), 2)
    match commands[0] {
      AbandonCommand(command_id) => assert_eq(command_id, current_id)
      _ => assert_true(false)
    }
    current_id = match commands[1] {
      CancelRequest(command_id, _) => {
        assert_true(command_id != current_id)
        command_id
      }
      _ => {
        assert_true(false)
        0UL
      }
    }
    assert_eq(core.pending_commands.to_array().length(), 1)
  }
  now += BRIDGE_COMMAND_TIMEOUT_MS
  let failed = core.handle(Tick(now))
  assert_eq(failed.length(), 2)
  match failed[0] {
    AbandonCommand(command_id) => assert_eq(command_id, current_id)
    _ => assert_true(false)
  }
  match failed[1] {
    FailSession(error) =>
      assert_true(error.to_string().contains("cancel request timed out"))
    _ => assert_true(false)
  }
  assert_eq(core.pending_commands.to_array().length(), 0)
}

///|
test "drain discards ROS-to-MoQ queues that become unsendable after shutdown" {
  let core = ready_ros_core()
  let publisher = core.ros_to_moq[0]
  publisher.queue.push(b"payload")
  let shutdown = core.handle(ShutdownRequested(1000L))
  assert_eq(shutdown.length(), 0)
  assert_eq(publisher.queue.length(), 1)
  assert_true(!core.is_drain_complete())
  let reset_notice : @session.SessionNotice = Stream(
    StreamSendFinishedNotice(StreamId(5L), Reset),
  )
  ignore(core.handle(MoqNotice(1000L, reset_notice, None)))
  assert_true(publisher.request_stream is None)
  assert_true(core.is_drain_complete())
  let drain = core.handle(DrainTick(1001L))
  assert_eq(drain.length(), 1)
  match drain[0] {
    Log(message) => {
      assert_true(message.contains("/chatter"))
      assert_true(message.contains("1"))
      assert_true(message.contains("during shutdown"))
    }
    _ => assert_true(false)
  }
  assert_eq(publisher.queue.length(), 0)
  assert_true(core.is_drain_complete())
  let second = core.handle(DrainTick(1002L))
  assert_eq(second.length(), 0)
}
