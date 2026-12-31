///|
priv struct CoreTestPeer {
  core : DdsCore
  discovery_locator : @rtps_core.Locator
  user_locator : @rtps_core.Locator
}

///|
fn core_test_publisher_prefix() -> @rtps_core.GuidPrefix {
  @rtps_core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]).unwrap()
}

///|
fn core_test_subscriber_prefix() -> @rtps_core.GuidPrefix {
  @rtps_core.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]).unwrap()
}

///|
fn core_test_discovery_locator(participant_id : UInt32) -> @rtps_core.Locator {
  @rtps_core.ddsi_default_spdp_unicast_locator(0U, participant_id, 0x7F000001U).unwrap()
}

///|
fn core_test_user_locator(participant_id : UInt32) -> @rtps_core.Locator {
  @rtps_core.ddsi_default_user_unicast_locator(0U, participant_id, 0x7F000001U).unwrap()
}

///|
fn core_test_peer(
  prefix : @rtps_core.GuidPrefix,
  participant_id : UInt32,
  destination : @rtps_core.Locator,
  lease_seconds : Int32,
) -> CoreTestPeer {
  let participant = @rtps_discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @rtps_core.VendorId::new(1, 15),
    domain_id: 0U,
    participant_id,
    ip: 0x7F000001U,
    lease_seconds,
  }).unwrap()
  let discovery_locator = core_test_discovery_locator(participant_id)
  let user_locator = core_test_user_locator(participant_id)
  let config = DdsCoreConfig::new(
    participant~,
    discovery_destination=destination,
    user_locator~,
  ).unwrap()
  { core: DdsCore::new(config).unwrap(), discovery_locator, user_locator, }
}

///|
fn core_test_deliver_effects(
  sender : CoreTestPeer,
  receiver : CoreTestPeer,
  effects : Array[Effect],
  now_ms : Int64,
) -> Unit raise {
  for effect in effects {
    match effect.kind() {
      SendDatagram(socket, destination, bytes) => {
        if !receiver.core.is_closed() {
          let (source, expected) = match socket {
            Discovery => (sender.discovery_locator, receiver.discovery_locator)
            User => (sender.user_locator, receiver.user_locator)
          }
          assert_eq(destination, expected)
          receiver.core.on_datagram(socket, source, bytes, now_ms).unwrap()
        }
        sender.core.on_effect_result(effect.id(), Ok(()), now_ms)
      }
    }
  }
}

///|
fn core_test_deliver(
  sender : CoreTestPeer,
  receiver : CoreTestPeer,
  now_ms : Int64,
) -> Unit raise {
  let effects = sender.core.take_effects()
  core_test_deliver_effects(sender, receiver, effects, now_ms)
}

///|
fn core_test_pump(
  a : CoreTestPeer,
  b : CoreTestPeer,
  now_ms : Int64,
) -> Unit raise {
  let mut rounds = 0
  while rounds < 32 {
    let a_effects = a.core.take_effects()
    let b_effects = b.core.take_effects()
    if a_effects.length() == 0 && b_effects.length() == 0 {
      break
    }
    core_test_deliver_effects(a, b, a_effects, now_ms)
    core_test_deliver_effects(b, a, b_effects, now_ms)
    rounds += 1
  }
}

///|
fn core_test_matched(
  publisher_qos : @rmw.Qos,
  subscription_qos : @rmw.Qos,
  lease_seconds : Int32,
) -> (CoreTestPeer, CoreTestPeer, UInt64, UInt64) raise {
  let a = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    lease_seconds,
  )
  let b = core_test_peer(
    core_test_subscriber_prefix(),
    2U,
    core_test_discovery_locator(1U),
    lease_seconds,
  )
  a.core.start(0L).unwrap()
  b.core.start(0L).unwrap()
  core_test_pump(a, b, 0L)
  let pub_id = a.core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/chatter", "std_msgs/msg/String", "", publisher_qos,
      ),
      0L,
    )
    .unwrap()
  let sub_id = b.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/chatter", "std_msgs/msg/String", "", subscription_qos,
      ),
      0L,
    )
    .unwrap()
  core_test_pump(a, b, 0L)
  (a, b, pub_id, sub_id)
}

///|
fn core_test_take_now(core : DdsCore, id : UInt64, now_ms : Int64) -> Bytes? {
  core.take_now(id, now_ms).unwrap()
}

///|
fn core_test_has_sample_available(events : Array[Event], id : UInt64) -> Bool {
  for event in events {
    match event {
      SampleAvailable(value) => if value == id { return true }
      _ => ()
    }
  }
  false
}

///|
fn core_test_has_endpoint_error(events : Array[Event], id : UInt64) -> Bool {
  for event in events {
    match event {
      EndpointError(value, _) => if value == id { return true }
      _ => ()
    }
  }
  false
}

///|
fn core_test_has_closed(events : Array[Event]) -> Bool {
  for event in events {
    match event {
      Closed => return true
      _ => ()
    }
  }
  false
}

///|
fn core_test_has_matched(
  events : Array[Event],
  id : UInt64,
  count : Int32,
) -> Bool {
  for event in events {
    match event {
      Matched(value, matched) =>
        if value == id && matched == count {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
test "DdsCore discovers a reliable publisher and subscriber and delivers a sample" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    @rmw.Qos::reliable(depth=4),
    60,
  )
  assert_eq(a.core.discovered_participant_count(), 1)
  assert_eq(b.core.discovered_participant_count(), 1)
  assert_eq(a.core.publisher_matched_subscription_count(pub_id).unwrap(), 1)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 1)
  assert_eq(a.core.graph().count_publishers("/chatter"), 1)
  assert_eq(a.core.graph().count_subscribers("/chatter"), 1)
  assert_eq(b.core.graph().count_publishers("/chatter"), 1)
  assert_eq(b.core.graph().count_subscribers("/chatter"), 1)
  let publishers = a.core.graph().publishers_info_by_topic("/chatter")
  assert_eq(publishers.length(), 1)
  assert_eq(publishers[0].name(), "/chatter")
  assert_eq(publishers[0].type_name(), "std_msgs/msg/String")
  assert_eq(publishers[0].kind(), Publisher)
  assert_eq(publishers[0].gid().length(), 16)
  let payload = b"hello from the pure core"
  a.core.publish(pub_id, payload.exact_view(), 0L).unwrap()
  let effects = a.core.take_effects()
  let mut saw_user_datagram = false
  for effect in effects {
    match effect.kind() {
      SendDatagram(User, destination, _) =>
        if destination == b.user_locator {
          saw_user_datagram = true
        }
      _ => ()
    }
  }
  assert_true(saw_user_datagram)
  core_test_deliver_effects(a, b, effects, 0L)
  let events = b.core.take_events()
  assert_true(core_test_has_sample_available(events, sub_id))
  assert_eq(core_test_take_now(b.core, sub_id, 0L), Some(payload))
  assert_true(b.core.take_now(sub_id, 0L).unwrap() is None)
}

///|
test "DdsCore retransmits a reliable sample after heartbeat and ACKNACK" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    @rmw.Qos::reliable(depth=4),
    60,
  )
  let payload = b"retransmitted"
  a.core.publish(pub_id, payload.exact_view(), 0L).unwrap()
  let dropped = a.core.take_effects()
  assert_true(dropped.length() > 0)
  assert_true(a.core.next_deadline_ms() is Some(_))
  a.core.on_deadline(1000L).unwrap()
  core_test_pump(a, b, 1000L)
  assert_eq(core_test_take_now(b.core, sub_id, 1000L), Some(payload))
}

///|
test "DdsCore continuous publishes do not postpone the heartbeat deadline" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=16),
    @rmw.Qos::reliable(depth=16),
    60,
  )
  let payloads : Array[Bytes] = [b"p0", b"p1", b"p2", b"p3", b"p4"]
  for index, payload in payloads {
    a.core
    .publish(pub_id, payload.exact_view(), index.to_int64() * 200L)
    .unwrap()
    ignore(a.core.take_effects())
  }
  a.core.on_deadline(1000L).unwrap()
  assert_eq(a.core.next_deadline_ms().unwrap(), 2000L)
  core_test_pump(a, b, 1000L)
  for payload in payloads {
    assert_eq(core_test_take_now(b.core, sub_id, 1000L), Some(payload))
  }
}

///|
test "DdsCore matches a publisher registered after the subscription is discovered" {
  let a = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
  )
  let b = core_test_peer(
    core_test_subscriber_prefix(),
    2U,
    core_test_discovery_locator(1U),
    60,
  )
  a.core.start(0L).unwrap()
  b.core.start(0L).unwrap()
  core_test_pump(a, b, 0L)
  let sub_id = b.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  core_test_pump(a, b, 0L)
  let pub_id = a.core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  assert_eq(a.core.publisher_matched_subscription_count(pub_id).unwrap(), 1)
  let payload = b"late publisher"
  a.core.publish(pub_id, payload.exact_view(), 0L).unwrap()
  core_test_deliver(a, b, 0L)
  assert_eq(core_test_take_now(b.core, sub_id, 0L), Some(payload))
}

///|
test "DdsCore updates writer target destinations when remote locators change" {
  let (a, b, pub_id, _sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    @rmw.Qos::reliable(depth=4),
    60,
  )
  let remote = b.core.local_endpoints()[0]
  let new_locator = core_test_user_locator(9U)
  let updated = remote.with_unicast_locators([new_locator])
  a.core.handle_discovery_events([Subscription(updated)], 0L).unwrap()
  a.core.publish(pub_id, b"updated destination".exact_view(), 0L).unwrap()
  let effects = a.core.take_effects()
  let mut saw_new = false
  let mut saw_old = false
  for effect in effects {
    match effect.kind() {
      SendDatagram(User, destination, _) => {
        if destination == new_locator {
          saw_new = true
        }
        if destination == b.user_locator {
          saw_old = true
        }
      }
      _ => ()
    }
  }
  assert_true(saw_new)
  assert_true(!saw_old)
}

///|
test "DdsCore KEEP_LAST subscription drops the oldest queued sample" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::best_effort(depth=2),
    @rmw.Qos::best_effort(depth=2),
    60,
  )
  let first = b"one"
  let second = b"two"
  let third = b"three"
  for payload in [first, second, third] {
    a.core.publish(pub_id, payload.exact_view(), 0L).unwrap()
    core_test_deliver(a, b, 0L)
  }
  assert_eq(b.core.subscription_queue_length(sub_id, 0L).unwrap(), 2)
  assert_eq(core_test_take_now(b.core, sub_id, 0L), Some(second))
  assert_eq(core_test_take_now(b.core, sub_id, 0L), Some(third))
  assert_true(b.core.take_now(sub_id, 0L).unwrap() is None)
}

///|
test "DdsCore KEEP_ALL subscription reports overflow without dropping" {
  let keep_all : @rmw.Qos = @rmw.Qos::new(BestEffort, Volatile, KeepAll, 0)
  let (a, b, pub_id, sub_id) = core_test_matched(keep_all, keep_all, 60)
  ignore(b.core.take_events())
  let payload = b"keep-all"
  for _ in 0..<65 {
    a.core.publish(pub_id, payload.exact_view(), 0L).unwrap()
    core_test_deliver(a, b, 0L)
  }
  assert_eq(
    b.core.subscription_queue_length(sub_id, 0L).unwrap(),
    DDS_CORE_KEEP_ALL_SUBSCRIPTION_QUEUE_CAPACITY,
  )
  let events = b.core.take_events()
  assert_true(core_test_has_endpoint_error(events, sub_id))
  for _ in 0..<DDS_CORE_KEEP_ALL_SUBSCRIPTION_QUEUE_CAPACITY {
    assert_eq(core_test_take_now(b.core, sub_id, 0L), Some(payload))
  }
  assert_true(b.core.take_now(sub_id, 0L).unwrap() is None)
}

///|
test "DdsCore best-effort publisher matches a best-effort subscription" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::best_effort(depth=2),
    @rmw.Qos::best_effort(depth=2),
    60,
  )
  assert_eq(a.core.publisher_matched_subscription_count(pub_id).unwrap(), 1)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 1)
  let payload = b"best effort"
  a.core.publish(pub_id, payload.exact_view(), 0L).unwrap()
  core_test_deliver(a, b, 0L)
  assert_eq(core_test_take_now(b.core, sub_id, 0L), Some(payload))
}

///|
test "DdsCore best-effort publisher does not match a reliable subscription" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::best_effort(depth=2),
    @rmw.Qos::reliable(depth=4),
    60,
  )
  assert_eq(a.core.publisher_matched_subscription_count(pub_id).unwrap(), 0)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 0)
}

///|
test "DdsCore close disposes endpoints and the participant" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    @rmw.Qos::reliable(depth=4),
    60,
  )
  a.core.close_publisher(pub_id, 0L).unwrap()
  core_test_pump(a, b, 0L)
  assert_eq(a.core.local_endpoints().length(), 0)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 0)
  assert_eq(b.core.graph().count_publishers("/chatter"), 0)
  b.core.close_subscription(sub_id, 0L).unwrap()
  core_test_pump(a, b, 0L)
  assert_eq(b.core.local_endpoints().length(), 0)
  match a.core.publisher_matched_subscription_count(pub_id) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("a closed publisher must report NotFound")
  }
  assert_eq(a.core.graph().count_subscribers("/chatter"), 0)
  a.core.close(1000L).unwrap()
  core_test_pump(a, b, 1000L)
  assert_true(a.core.is_closed())
  assert_eq(b.core.discovered_participant_count(), 0)
  assert_true(core_test_has_closed(a.core.take_events()))
  assert_true(a.core.publish(pub_id, b"late".exact_view(), 0L) is Err(_))
  assert_true(
    a.core.create_publisher(
      @rmw.PublisherOptions::new(
        "/late",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    is Err(_),
  )
  a.core.close(2000L).unwrap()
}

///|
test "DdsCore participant lease expiry removes remote endpoints and matches" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    @rmw.Qos::reliable(depth=4),
    1,
  )
  assert_eq(a.core.discovered_participant_count(), 1)
  b.core.on_deadline(1001L).unwrap()
  assert_eq(b.core.discovered_participant_count(), 0)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 0)
  assert_eq(b.core.graph().count_publishers("/chatter"), 0)
  assert_eq(a.core.publisher_matched_subscription_count(pub_id).unwrap(), 1)
}

///|
test "DdsCore validates user topic options and unknown endpoint ids" {
  let peer = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
  )
  let transient = peer.core.create_publisher(
    @rmw.PublisherOptions::new(
      "/chatter",
      "std_msgs/msg/String",
      "",
      @rmw.Qos::transient_local(),
    ),
    0L,
  )
  match transient {
    Ok(id) => peer.core.close_publisher(id, 0L).unwrap()
    Err(error) =>
      fail("transient-local user topic must be accepted: " + error.to_string())
  }
  let finite_lifespan = peer.core.create_publisher(
    @rmw.PublisherOptions::new(
      "/chatter",
      "std_msgs/msg/String",
      "",
      @rmw.Qos::reliable(depth=4).with_lifespan(@rmw.Duration::from_seconds(1)),
    ),
    0L,
  )
  match finite_lifespan {
    Ok(id) => peer.core.close_publisher(id, 0L).unwrap()
    Err(error) => fail("finite lifespan must be accepted: " + error.to_string())
  }
  let invalid_hash = peer.core.create_publisher(
    @rmw.PublisherOptions::new(
      "/chatter",
      "std_msgs/msg/String",
      "not-a-rihs01-hash",
      @rmw.Qos::reliable(depth=4),
    ),
    0L,
  )
  match invalid_hash {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("an invalid type hash must be rejected")
  }
  match peer.core.publish(99UL, b"payload".exact_view(), 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("publishing an unknown publisher must fail")
  }
  match peer.core.take_now(99UL, 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("taking from an unknown subscription must fail")
  }
  match peer.core.close_publisher(99UL, 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("closing an unknown publisher must fail")
  }
  let pub_id = peer.core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  peer.core.close_publisher(pub_id, 0L).unwrap()
  match peer.core.publish(pub_id, b"payload".exact_view(), 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("publishing a closed publisher must fail")
  }
  match peer.core.publisher_matched_subscription_count(pub_id) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying a closed publisher must fail")
  }
  match peer.core.publisher_history_length(pub_id) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying a closed publisher must fail")
  }
  match peer.core.publisher_next_sequence_number(pub_id) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying a closed publisher must fail")
  }
  match peer.core.publisher_gid(pub_id) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying a closed publisher must fail")
  }
  match peer.core.publisher_matched_subscription_count(99UL) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying an unknown publisher must fail")
  }
  let sub_id = peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  peer.core.close_subscription(sub_id, 0L).unwrap()
  match peer.core.subscription_matched_publication_count(sub_id) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying a closed subscription must fail")
  }
  match peer.core.subscription_queue_length(sub_id, 0L) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying a closed subscription must fail")
  }
  match peer.core.subscription_gid(sub_id) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying a closed subscription must fail")
  }
  match peer.core.subscription_matched_publication_count(99UL) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("querying an unknown subscription must fail")
  }
}

///|
test "DdsCore reliable publisher retains only KEEP_LAST depth samples" {
  let (a, _b, pub_id, _sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=2),
    @rmw.Qos::reliable(depth=2),
    60,
  )
  for payload in [b"one", b"two", b"three"] {
    a.core.publish(pub_id, payload.exact_view(), 0L).unwrap()
  }
  assert_eq(a.core.publisher_history_length(pub_id).unwrap(), 2)
  assert_eq(a.core.publisher_next_sequence_number(pub_id).unwrap(), 4L)
}

///|
test "DdsCore replays user data that arrives before the remote publication is discovered" {
  let a = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
  )
  let b = core_test_peer(
    core_test_subscriber_prefix(),
    2U,
    core_test_discovery_locator(1U),
    60,
  )
  a.core.start(0L).unwrap()
  b.core.start(0L).unwrap()
  core_test_pump(a, b, 0L)
  let sub_id = b.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  core_test_pump(a, b, 0L)
  let pub_id = a.core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  let held_discovery : Array[Effect] = []
  let immediate : Array[Effect] = []
  for effect in a.core.take_effects() {
    match effect.kind() {
      SendDatagram(Discovery, _, _) => held_discovery.push(effect)
      SendDatagram(User, _, _) => immediate.push(effect)
    }
  }
  core_test_deliver_effects(a, b, immediate, 0L)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 0)
  let payload = b"first sample before publication discovery"
  a.core.publish(pub_id, payload.exact_view(), 0L).unwrap()
  core_test_deliver_effects(a, b, a.core.take_effects(), 0L)
  assert_eq(b.core.subscription_queue_length(sub_id, 0L).unwrap(), 0)
  assert_eq(b.core.pending_unmatched.length(), 1)
  core_test_deliver_effects(a, b, held_discovery, 0L)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 1)
  assert_eq(b.core.pending_unmatched.length(), 0)
  assert_eq(core_test_take_now(b.core, sub_id, 0L), Some(payload))
}

///|
test "DdsCore bounds pending unmatched user datagrams and drops the oldest" {
  let a = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
  )
  let b = core_test_peer(
    core_test_subscriber_prefix(),
    2U,
    core_test_discovery_locator(1U),
    60,
  )
  a.core.start(0L).unwrap()
  b.core.start(0L).unwrap()
  core_test_pump(a, b, 0L)
  let keep_all : @rmw.Qos = @rmw.Qos::new(BestEffort, Volatile, KeepAll, 0)
  let sub_id = b.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/chatter", "std_msgs/msg/String", "", keep_all,
      ),
      0L,
    )
    .unwrap()
  core_test_pump(a, b, 0L)
  let pub_id = a.core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/chatter", "std_msgs/msg/String", "", keep_all,
      ),
      0L,
    )
    .unwrap()
  let held_discovery : Array[Effect] = []
  for effect in a.core.take_effects() {
    match effect.kind() {
      SendDatagram(Discovery, _, _) => held_discovery.push(effect)
      SendDatagram(User, _, _) => ()
    }
  }
  for sequence in 1..<=65 {
    a.core
    .publish(pub_id, Bytes::from_array([sequence.to_byte()]).exact_view(), 0L)
    .unwrap()
    core_test_deliver_effects(a, b, a.core.take_effects(), 0L)
  }
  assert_eq(
    b.core.pending_unmatched.length(),
    DDS_CORE_PENDING_UNMATCHED_CAPACITY,
  )
  core_test_deliver_effects(a, b, held_discovery, 0L)
  assert_eq(
    b.core.subscription_queue_length(sub_id, 0L).unwrap(),
    DDS_CORE_PENDING_UNMATCHED_CAPACITY,
  )
  assert_eq(
    core_test_take_now(b.core, sub_id, 0L),
    Some(Bytes::from_array([2])),
  )
  for sequence in 3..<=65 {
    assert_eq(
      core_test_take_now(b.core, sub_id, 0L),
      Some(Bytes::from_array([sequence.to_byte()])),
    )
  }
  assert_eq(core_test_take_now(b.core, sub_id, 0L), None)
}

///|
test "DdsCore exposes publisher and subscription GIDs and sample metadata" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::best_effort(depth=4),
    @rmw.Qos::best_effort(depth=4),
    60,
  )
  let publisher_gid = a.core.publisher_gid(pub_id).unwrap()
  let subscription_gid = b.core.subscription_gid(sub_id).unwrap()
  assert_eq(publisher_gid.to_bytes().length(), 16)
  assert_true(publisher_gid != subscription_gid)
  assert_true(
    b.core
    .local_endpoints()
    .any(fn(endpoint) { endpoint.endpoint_guid() == subscription_gid }),
  )
  a.core.publish(pub_id, b"first".exact_view(), 1000L).unwrap()
  core_test_deliver(a, b, 2000L)
  let sample = match b.core.take_now_with_info(sub_id, 2000L).unwrap() {
    Some(value) => value
    None => fail("expected a buffered sample")
  }
  assert_eq(sample.payload(), b"first")
  let info = sample.info()
  assert_eq(info.writer_gid(), publisher_gid)
  assert_eq(info.sequence_number(), 1L)
  assert_eq(info.source_timestamp_ns(), 1000L * 1_000_000L)
  assert_eq(info.reception_timestamp_ns(), 2000L * 1_000_000L)
  assert_true(b.core.take_now_with_info(sub_id, 2000L).unwrap() is None)
  a.core.publish(pub_id, b"second".exact_view(), 3000L).unwrap()
  core_test_deliver(a, b, 4000L)
  let second = match b.core.take_now_with_info(sub_id, 4000L).unwrap() {
    Some(value) => value
    None => fail("expected a second buffered sample")
  }
  assert_eq(second.info().sequence_number(), 2L)
  match a.core.publisher_gid(99UL) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("an unknown publisher id must fail")
  }
  match b.core.subscription_gid(99UL) {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("an unknown subscription id must fail")
  }
  a.core.close(5000L).unwrap()
  b.core.close(5000L).unwrap()
}

///|
test "DdsCore sample metadata falls back to the matched writer for an invalid sample identity" {
  let fallback = @rtps_core.Guid::new(
    core_test_subscriber_prefix(),
    @rtps_core.EntityId::new(b"\x00\x00\x04", 0x02).unwrap(),
  )
  let writer_id = @rtps_core.EntityId::new(b"\x00\x00\x04", 0x03).unwrap()
  let reader_id = @rtps_core.EntityId::new(b"\x00\x00\x07", 0x07).unwrap()
  let malformed = @rtps_core.DataSubmessage::new(
    reader_id,
    writer_id,
    0L,
    b"payload".exact_view(),
  )
  let (gid, sequence_number) = sample_identity_or_target(malformed, fallback)
  assert_eq(gid, fallback)
  assert_eq(sequence_number, 0L)
  let valid = @rtps_core.DataSubmessage::new(
    reader_id,
    writer_id,
    7L,
    b"payload".exact_view(),
  )
  let (valid_gid, valid_sequence) = sample_identity_or_target(valid, fallback)
  assert_eq(valid_gid, @rtps_core.Guid::new(fallback.prefix(), writer_id))
  assert_eq(valid_sequence, 7L)
}

///|
test "DdsCore sample source timestamp comes from RTPS INFO_TS" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::best_effort(depth=4),
    @rmw.Qos::best_effort(depth=4),
    60,
  )
  let publisher_gid = a.core.publisher_gid(pub_id).unwrap()
  let subscription_gid = b.core.subscription_gid(sub_id).unwrap()
  let message = @rtps_core.Message::new(
    @rtps_core.Header::new(
      publisher_gid.prefix(),
      @rtps_core.VendorId::new(1, 15),
    ),
  )
  message.add(
    @rtps_core.InfoTimestampSubmessage::new(-2085977496, 0x80000000U).to_submessage(),
  )
  let data = @rtps_core.DataSubmessage::new(
    subscription_gid.entity_id(),
    publisher_gid.entity_id(),
    1L,
    b"timestamped".exact_view(),
  )
  message.add(data.to_submessage())
  b.core
  .on_datagram(User, a.user_locator, message.to_bytes().unwrap(), 5000L)
  .unwrap()
  let sample = match b.core.take_now_with_info(sub_id, 5000L).unwrap() {
    Some(value) => value
    None => fail("expected a buffered sample")
  }
  assert_eq(sample.payload(), b"timestamped")
  let info = sample.info()
  assert_eq(info.writer_gid(), publisher_gid)
  assert_eq(info.sequence_number(), 1L)
  assert_eq(info.source_timestamp_ns(), 1000L * 1_000_000_000L + 500_000_000L)
  assert_eq(info.reception_timestamp_ns(), 5000L * 1_000_000L)
  a.core.close(5000L).unwrap()
  b.core.close(5000L).unwrap()
}

///|
test "DdsCore transient-local user topics replay the last payload to a late subscriber" {
  let a = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
  )
  let b = core_test_peer(
    core_test_subscriber_prefix(),
    2U,
    core_test_discovery_locator(1U),
    60,
  )
  a.core.start(0L).unwrap()
  b.core.start(0L).unwrap()
  core_test_pump(a, b, 0L)
  let qos = @rmw.Qos::transient_local(depth=1)
  let pub_id = a.core
    .create_publisher(
      @rmw.PublisherOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  core_test_pump(a, b, 0L)
  a.core.publish(pub_id, b"retained".exact_view(), 1000L).unwrap()
  core_test_pump(a, b, 1000L)
  let sub_id = b.core
    .create_subscription(
      @rmw.SubscriptionOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      1000L,
    )
    .unwrap()
  core_test_pump(a, b, 1000L)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 1)
  assert_eq(b.core.subscription_queue_length(sub_id, 1000L).unwrap(), 1)
  assert_eq(core_test_take_now(b.core, sub_id, 1000L), Some(b"retained"))
  a.core.close(2000L).unwrap()
  b.core.close(2000L).unwrap()
}

///|
test "DdsCore emits Matched events when endpoint match counts change" {
  let a = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
  )
  let b = core_test_peer(
    core_test_subscriber_prefix(),
    2U,
    core_test_discovery_locator(1U),
    60,
  )
  a.core.start(0L).unwrap()
  b.core.start(0L).unwrap()
  core_test_pump(a, b, 0L)
  let pub_id = a.core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  core_test_pump(a, b, 0L)
  ignore(a.core.take_events())
  ignore(b.core.take_events())
  let sub_id = b.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  core_test_pump(a, b, 0L)
  assert_true(core_test_has_matched(a.core.take_events(), pub_id, 1))
  assert_true(core_test_has_matched(b.core.take_events(), sub_id, 1))
  b.core.close_subscription(sub_id, 0L).unwrap()
  core_test_pump(a, b, 0L)
  assert_true(core_test_has_matched(a.core.take_events(), pub_id, 0))
  a.core.close(1000L).unwrap()
  b.core.close(1000L).unwrap()
}

///|
fn transient_test_peer(
  prefix : @rtps_core.GuidPrefix,
  participant_id : UInt32,
  discovery_destination : @rtps_core.Locator,
) -> CoreTestPeer {
  let participant = @rtps_discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @rtps_core.VendorId::new(1, 15),
    domain_id: 0U,
    participant_id,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let user_locator = core_test_user_locator(participant_id)
  let config = DdsCoreConfig::new(
    participant~,
    discovery_destination~,
    user_locator~,
  ).unwrap()
  {
    core: DdsCore::new(config).unwrap(),
    discovery_locator: core_test_discovery_locator(participant_id),
    user_locator,
  }
}

///|
fn transient_test_pump(peers : Array[CoreTestPeer], now_ms : Int64) -> Unit {
  let mut rounds = 0
  while rounds < 64 {
    let mut any = false
    for sender_index in 0..<peers.length() {
      let sender = peers[sender_index]
      let effects = sender.core.take_effects()
      if effects.length() > 0 {
        any = true
      }
      for effect in effects {
        match effect.kind() {
          SendDatagram(socket, destination, bytes) =>
            for receiver_index in 0..<peers.length() {
              if receiver_index == sender_index {
                continue
              }
              let receiver = peers[receiver_index]
              if receiver.core.is_closed() {
                continue
              }
              let matches = match socket {
                Discovery => true
                User => destination == receiver.user_locator
              }
              if matches {
                let source = match socket {
                  Discovery => sender.discovery_locator
                  User => sender.user_locator
                }
                receiver.core
                .on_datagram(socket, source, bytes, now_ms)
                .unwrap()
              }
            }
        }
        sender.core.on_effect_result(effect.id(), Ok(()), now_ms)
      }
    }
    if !any {
      break
    }
    rounds += 1
  }
}

///|
test "DdsCore transient-local replay reaches only late-joining subscribers" {
  let multicast = @rtps_core.ddsi_default_spdp_multicast_locator(0U).unwrap()
  let publisher_peer = transient_test_peer(
    core_test_publisher_prefix(),
    1U,
    multicast,
  )
  let existing_peer = transient_test_peer(
    core_test_subscriber_prefix(),
    2U,
    multicast,
  )
  let late_prefix = @rtps_core.GuidPrefix::from_array([
    21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32,
  ]).unwrap()
  let late_peer = transient_test_peer(late_prefix, 3U, multicast)
  let peers = [publisher_peer, existing_peer, late_peer]
  for peer in peers {
    peer.core.start(0L).unwrap()
  }
  transient_test_pump(peers, 0L)
  let qos = @rmw.Qos::transient_local(depth=1)
  let pub_id = publisher_peer.core
    .create_publisher(
      @rmw.PublisherOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  transient_test_pump(peers, 0L)
  let existing_id = existing_peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  transient_test_pump(peers, 0L)
  assert_eq(
    publisher_peer.core.publisher_matched_subscription_count(pub_id).unwrap(),
    1,
  )
  publisher_peer.core.publish(pub_id, b"retained".exact_view(), 1000L).unwrap()
  transient_test_pump(peers, 1000L)
  assert_eq(
    existing_peer.core.subscription_queue_length(existing_id, 1000L).unwrap(),
    1,
  )
  assert_eq(
    core_test_take_now(existing_peer.core, existing_id, 1000L),
    Some(b"retained"),
  )
  let late_id = late_peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      1000L,
    )
    .unwrap()
  transient_test_pump(peers, 1000L)
  assert_eq(
    publisher_peer.core.publisher_matched_subscription_count(pub_id).unwrap(),
    2,
  )
  assert_eq(
    late_peer.core.subscription_queue_length(late_id, 1000L).unwrap(),
    1,
  )
  assert_eq(
    core_test_take_now(late_peer.core, late_id, 1000L),
    Some(b"retained"),
  )
  assert_eq(
    existing_peer.core.subscription_queue_length(existing_id, 1000L).unwrap(),
    0,
  )
  publisher_peer.core.publish(pub_id, b"next".exact_view(), 2000L).unwrap()
  transient_test_pump(peers, 2000L)
  assert_eq(
    existing_peer.core.subscription_queue_length(existing_id, 2000L).unwrap(),
    1,
  )
  assert_eq(
    core_test_take_now(existing_peer.core, existing_id, 2000L),
    Some(b"next"),
  )
  assert_eq(
    late_peer.core.subscription_queue_length(late_id, 2000L).unwrap(),
    1,
  )
  assert_eq(core_test_take_now(late_peer.core, late_id, 2000L), Some(b"next"))
  publisher_peer.core.close(3000L).unwrap()
  existing_peer.core.close(3000L).unwrap()
  late_peer.core.close(3000L).unwrap()
}

///|
test "DdsCore transient-local KEEP_LAST replay preserves original sequences" {
  let multicast = @rtps_core.ddsi_default_spdp_multicast_locator(0U).unwrap()
  let publisher_peer = transient_test_peer(
    core_test_publisher_prefix(),
    1U,
    multicast,
  )
  let late_peer = transient_test_peer(
    @rtps_core.GuidPrefix::from_array([
      31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42,
    ]).unwrap(),
    2U,
    multicast,
  )
  let peers = [publisher_peer, late_peer]
  for peer in peers {
    peer.core.start(0L).unwrap()
  }
  transient_test_pump(peers, 0L)
  let publisher_qos = @rmw.Qos::transient_local(depth=2)
  let pub_id = publisher_peer.core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/chatter", "std_msgs/msg/String", "", publisher_qos,
      ),
      0L,
    )
    .unwrap()
  transient_test_pump(peers, 0L)
  for (payload, time) in [(b"one", 1000L), (b"two", 1001L), (b"three", 1002L)] {
    publisher_peer.core.publish(pub_id, payload.exact_view(), time).unwrap()
  }
  let sub_id = late_peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/chatter", "std_msgs/msg/String", "", publisher_qos,
      ),
      2000L,
    )
    .unwrap()
  transient_test_pump(peers, 2000L)
  assert_eq(
    publisher_peer.core.publisher_matched_subscription_count(pub_id).unwrap(),
    1,
  )
  assert_eq(late_peer.core.subscription_queue_length(sub_id, 2000L).unwrap(), 2)
  let first = late_peer.core.take_now_with_info(sub_id, 2000L).unwrap().unwrap()
  assert_eq(first.payload(), b"two")
  assert_eq(first.info().sequence_number(), 2L)
  let second = late_peer.core
    .take_now_with_info(sub_id, 2000L)
    .unwrap()
    .unwrap()
  assert_eq(second.payload(), b"three")
  assert_eq(second.info().sequence_number(), 3L)
  assert_true(late_peer.core.take_now(sub_id, 2000L).unwrap() is None)
  publisher_peer.core.close(3000L).unwrap()
  late_peer.core.close(3000L).unwrap()
}

///|
test "DdsCore transient-local KEEP_ALL replay returns every retained sample" {
  let multicast = @rtps_core.ddsi_default_spdp_multicast_locator(0U).unwrap()
  let publisher_peer = transient_test_peer(
    core_test_publisher_prefix(),
    1U,
    multicast,
  )
  let late_peer = transient_test_peer(
    @rtps_core.GuidPrefix::from_array([
      41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52,
    ]).unwrap(),
    2U,
    multicast,
  )
  let peers = [publisher_peer, late_peer]
  for peer in peers {
    peer.core.start(0L).unwrap()
  }
  transient_test_pump(peers, 0L)
  let qos = @rmw.Qos::new(Reliable, TransientLocal, KeepAll, 0)
  let pub_id = publisher_peer.core
    .create_publisher(
      @rmw.PublisherOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  transient_test_pump(peers, 0L)
  let payloads = [b"one", b"two", b"three", b"four", b"five"]
  for payload in payloads {
    publisher_peer.core.publish(pub_id, payload.exact_view(), 1000L).unwrap()
  }
  let sub_id = late_peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      2000L,
    )
    .unwrap()
  transient_test_pump(peers, 2000L)
  assert_eq(late_peer.core.subscription_queue_length(sub_id, 2000L).unwrap(), 5)
  for index in 0..<payloads.length() {
    let sample = late_peer.core
      .take_now_with_info(sub_id, 2000L)
      .unwrap()
      .unwrap()
    assert_eq(sample.payload(), payloads[index])
    assert_eq(sample.info().sequence_number(), index.to_int64() + 1L)
  }
  publisher_peer.core.close(3000L).unwrap()
  late_peer.core.close(3000L).unwrap()
}

///|
test "DdsCore transient-local best-effort replay returns every retained sample" {
  let multicast = @rtps_core.ddsi_default_spdp_multicast_locator(0U).unwrap()
  let publisher_peer = transient_test_peer(
    core_test_publisher_prefix(),
    1U,
    multicast,
  )
  let late_peer = transient_test_peer(
    @rtps_core.GuidPrefix::from_array([
      51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62,
    ]).unwrap(),
    2U,
    multicast,
  )
  let peers = [publisher_peer, late_peer]
  for peer in peers {
    peer.core.start(0L).unwrap()
  }
  transient_test_pump(peers, 0L)
  let qos = @rmw.Qos::new(BestEffort, TransientLocal, KeepLast, 2)
  let pub_id = publisher_peer.core
    .create_publisher(
      @rmw.PublisherOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  transient_test_pump(peers, 0L)
  for payload in [b"first", b"second", b"third"] {
    publisher_peer.core.publish(pub_id, payload.exact_view(), 1000L).unwrap()
  }
  let sub_id = late_peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      2000L,
    )
    .unwrap()
  transient_test_pump(peers, 2000L)
  assert_eq(late_peer.core.subscription_queue_length(sub_id, 2000L).unwrap(), 2)
  let first = late_peer.core.take_now_with_info(sub_id, 2000L).unwrap().unwrap()
  assert_eq(first.payload(), b"second")
  assert_eq(first.info().sequence_number(), 2L)
  let second = late_peer.core
    .take_now_with_info(sub_id, 2000L)
    .unwrap()
    .unwrap()
  assert_eq(second.payload(), b"third")
  assert_eq(second.info().sequence_number(), 3L)
  publisher_peer.core.close(3000L).unwrap()
  late_peer.core.close(3000L).unwrap()
}

///|
test "DdsCore volatile publishers do not replay history to late subscribers" {
  let multicast = @rtps_core.ddsi_default_spdp_multicast_locator(0U).unwrap()
  let publisher_peer = transient_test_peer(
    core_test_publisher_prefix(),
    1U,
    multicast,
  )
  let late_peer = transient_test_peer(
    @rtps_core.GuidPrefix::from_array([
      61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72,
    ]).unwrap(),
    2U,
    multicast,
  )
  let peers = [publisher_peer, late_peer]
  for peer in peers {
    peer.core.start(0L).unwrap()
  }
  transient_test_pump(peers, 0L)
  let qos = @rmw.Qos::reliable(depth=4)
  let pub_id = publisher_peer.core
    .create_publisher(
      @rmw.PublisherOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  transient_test_pump(peers, 0L)
  publisher_peer.core.publish(pub_id, b"volatile".exact_view(), 1000L).unwrap()
  let sub_id = late_peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      2000L,
    )
    .unwrap()
  transient_test_pump(peers, 2000L)
  assert_eq(
    publisher_peer.core.publisher_matched_subscription_count(pub_id).unwrap(),
    1,
  )
  assert_eq(late_peer.core.subscription_queue_length(sub_id, 2000L).unwrap(), 0)
  publisher_peer.core.close(3000L).unwrap()
  late_peer.core.close(3000L).unwrap()
}

///|
test "DdsCore transient-local KEEP_ALL overflow rejects without advancing sequence" {
  let peer = transient_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
  )
  let qos = @rmw.Qos::new(Reliable, TransientLocal, KeepAll, 0)
  let pub_id = peer.core
    .create_publisher(
      @rmw.PublisherOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  let limit = @rtps_core.RELIABLE_WRITER_DEFAULT_MAX_HISTORY_SAMPLES
  for _ in 0..<limit {
    peer.core.publish(pub_id, b"sample".exact_view(), 0L).unwrap()
  }
  assert_eq(
    peer.core.publisher_next_sequence_number(pub_id).unwrap(),
    limit.to_int64() + 1L,
  )
  match peer.core.publish(pub_id, b"overflow".exact_view(), 0L) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("KEEP_ALL overflow must fail")
  }
  assert_eq(
    peer.core.publisher_next_sequence_number(pub_id).unwrap(),
    limit.to_int64() + 1L,
  )
  peer.core.close_publisher(pub_id, 0L).unwrap()
}

///|
test "DdsCore finite publisher lifespan expires retained samples without clearing reader queue" {
  let pub_qos = @rmw.Qos::reliable(depth=4).with_lifespan(
    @rmw.Duration::from_seconds(1),
  )
  let (a, b, pub_id, sub_id) = core_test_matched(
    pub_qos,
    @rmw.Qos::reliable(depth=4),
    60,
  )
  a.core.publish(pub_id, b"fresh".exact_view(), 1000L).unwrap()
  core_test_deliver(a, b, 1500L)
  assert_eq(b.core.subscription_queue_length(sub_id, 1500L).unwrap(), 1)
  assert_eq(core_test_take_now(b.core, sub_id, 1500L), Some(b"fresh"))
  a.core.publish(pub_id, b"stale".exact_view(), 2000L).unwrap()
  core_test_deliver(a, b, 2000L)
  b.core.on_deadline(3000L).unwrap()
  a.core.on_deadline(3000L).unwrap()
  assert_eq(b.core.subscription_queue_length(sub_id, 3000L).unwrap(), 1)
  assert_eq(core_test_take_now(b.core, sub_id, 3000L), Some(b"stale"))
  assert_eq(a.core.publisher_history_length(pub_id).unwrap(), 0)
  a.core.close(4000L).unwrap()
  b.core.close(4000L).unwrap()
}

///|
test "DdsCore finite subscription lifespan drops samples by source timestamp" {
  let sub_qos = @rmw.Qos::reliable(depth=4).with_lifespan(
    @rmw.Duration::from_seconds(1),
  )
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    sub_qos,
    60,
  )
  a.core.publish(pub_id, b"gone".exact_view(), 1000L).unwrap()
  core_test_deliver(a, b, 2500L)
  assert_eq(b.core.subscription_queue_length(sub_id, 2500L).unwrap(), 0)
  a.core.publish(pub_id, b"fresh".exact_view(), 3000L).unwrap()
  core_test_deliver(a, b, 3500L)
  assert_eq(b.core.subscription_queue_length(sub_id, 3500L).unwrap(), 1)
  b.core.on_deadline(3999L).unwrap()
  assert_eq(b.core.subscription_queue_length(sub_id, 3999L).unwrap(), 1)
  assert_eq(core_test_take_now(b.core, sub_id, 3999L), Some(b"fresh"))
  a.core.publish(pub_id, b"expiring".exact_view(), 5000L).unwrap()
  core_test_deliver(a, b, 5100L)
  b.core.on_deadline(6000L).unwrap()
  assert_eq(b.core.subscription_queue_length(sub_id, 6000L).unwrap(), 0)
  assert_true(b.core.take_now(sub_id, 6000L).unwrap() is None)
  a.core.close(7000L).unwrap()
  b.core.close(7000L).unwrap()
}

///|
test "DdsCore finite subscription lifespan drops late-arriving samples" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    @rmw.Qos::reliable(depth=4).with_lifespan(@rmw.Duration::from_seconds(1)),
    60,
  )
  a.core.publish(pub_id, b"expired".exact_view(), 1000L).unwrap()
  core_test_deliver(a, b, 2500L)
  assert_eq(b.core.subscription_queue_length(sub_id, 2500L).unwrap(), 0)
  a.core.close(3000L).unwrap()
  b.core.close(3000L).unwrap()
}

///|
test "DdsCore remote finite publisher lifespan does not expire subscription cache" {
  let pub_qos = @rmw.Qos::reliable(depth=4).with_lifespan(
    @rmw.Duration::from_seconds(1),
  )
  let (a, b, pub_id, sub_id) = core_test_matched(
    pub_qos,
    @rmw.Qos::reliable(depth=4),
    60,
  )
  a.core.publish(pub_id, b"late".exact_view(), 1000L).unwrap()
  core_test_deliver(a, b, 2500L)
  assert_eq(b.core.subscription_queue_length(sub_id, 2500L).unwrap(), 1)
  assert_eq(core_test_take_now(b.core, sub_id, 2500L), Some(b"late"))
  a.core.close(3000L).unwrap()
  b.core.close(3000L).unwrap()
}

///|
test "DdsCore expired transient-local samples are not replayed to late subscribers" {
  let multicast = @rtps_core.ddsi_default_spdp_multicast_locator(0U).unwrap()
  let publisher_peer = transient_test_peer(
    core_test_publisher_prefix(),
    1U,
    multicast,
  )
  let late_peer = transient_test_peer(
    @rtps_core.GuidPrefix::from_array([
      71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82,
    ]).unwrap(),
    2U,
    multicast,
  )
  let peers = [publisher_peer, late_peer]
  for peer in peers {
    peer.core.start(0L).unwrap()
  }
  transient_test_pump(peers, 0L)
  let publisher_qos = @rmw.Qos::transient_local(depth=2).with_lifespan(
    @rmw.Duration::from_seconds(1),
  )
  let pub_id = publisher_peer.core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/chatter", "std_msgs/msg/String", "", publisher_qos,
      ),
      0L,
    )
    .unwrap()
  transient_test_pump(peers, 0L)
  publisher_peer.core.publish(pub_id, b"stale".exact_view(), 1000L).unwrap()
  let sub_id = late_peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::transient_local(depth=2),
      ),
      2000L,
    )
    .unwrap()
  transient_test_pump(peers, 2000L)
  assert_eq(
    publisher_peer.core.publisher_matched_subscription_count(pub_id).unwrap(),
    1,
  )
  assert_eq(late_peer.core.subscription_queue_length(sub_id, 2000L).unwrap(), 0)
  publisher_peer.core.publish(pub_id, b"fresh".exact_view(), 3000L).unwrap()
  transient_test_pump(peers, 3000L)
  assert_eq(late_peer.core.subscription_queue_length(sub_id, 3000L).unwrap(), 1)
  assert_eq(core_test_take_now(late_peer.core, sub_id, 3000L), Some(b"fresh"))
  publisher_peer.core.close(4000L).unwrap()
  late_peer.core.close(4000L).unwrap()
}

///|
test "DdsCore expired reliable history is not retransmitted on ACKNACK" {
  let qos = @rmw.Qos::reliable(depth=4).with_lifespan(
    @rmw.Duration::from_seconds(1),
  )
  let (a, b, pub_id, sub_id) = core_test_matched(
    qos,
    @rmw.Qos::reliable(depth=4),
    60,
  )
  a.core.publish(pub_id, b"expired".exact_view(), 1000L).unwrap()
  core_test_deliver(a, b, 1000L)
  ignore(b.core.take_now(sub_id, 1000L))
  ignore(a.core.take_effects())
  a.core.on_deadline(3000L).unwrap()
  assert_eq(a.core.publisher_history_length(pub_id).unwrap(), 0)
  let pub_gid = a.core.publisher_gid(pub_id).unwrap()
  let sub_gid = b.core.subscription_gid(sub_id).unwrap()
  let ack = @rtps_core.AckNackSubmessage::new(
    sub_gid.entity_id(),
    pub_gid.entity_id(),
    1L,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  let message = ack.to_message(
    sub_gid.prefix(),
    @rtps_core.VendorId::new(1, 15),
  )
  a.core
  .on_datagram(User, b.user_locator, message.to_bytes().unwrap(), 3000L)
  .unwrap()
  let mut found_gap = false
  let mut found_data = false
  for effect in a.core.take_effects() {
    match effect.kind() {
      SendDatagram(User, _, bytes) => {
        let reply = @rtps_core.Message::from_bytes(bytes).unwrap()
        for submessage in reply.submessages() {
          if @rtps_core.GapSubmessage::from_submessage(submessage) is Ok(_) {
            found_gap = true
          }
          if @rtps_core.DataSubmessage::from_submessage(submessage) is Ok(_) ||
            @rtps_core.DataFragSubmessage::from_submessage(submessage) is Ok(_) {
            found_data = true
          }
        }
      }
      _ => ()
    }
  }
  assert_true(found_gap)
  assert_false(found_data)
  a.core.close(4000L).unwrap()
  b.core.close(4000L).unwrap()
}

///|
test "DdsCore recycles publisher ids and entity keys across create and close" {
  let peer = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
  )
  let options = @rmw.PublisherOptions::new(
    "/chatter",
    "std_msgs/msg/String",
    "",
    @rmw.Qos::reliable(depth=4),
  )
  let first_id = peer.core.create_publisher(options, 0L).unwrap()
  let first_gid = peer.core.publisher_gid(first_id).unwrap()
  assert_eq(peer.core.publishers.length(), 1)
  assert_eq(peer.core.local_endpoints().length(), 1)
  peer.core.close_publisher(first_id, 0L).unwrap()
  assert_eq(peer.core.publishers.length(), 0)
  assert_eq(peer.core.local_endpoints().length(), 0)
  assert_eq(peer.core.free_entity_ids.length(), 1)
  assert_eq(peer.core.free_entity_keys.length(), 1)
  let keys_after_first = peer.core.next_entity_key
  for _ in 0..<200 {
    let id = peer.core.create_publisher(options, 0L).unwrap()
    assert_eq(id, first_id)
    assert_eq(peer.core.publisher_gid(id).unwrap(), first_gid)
    assert_eq(peer.core.publishers.length(), 1)
    assert_eq(peer.core.local_endpoints().length(), 1)
    assert_eq(peer.core.free_entity_ids.length(), 0)
    assert_eq(peer.core.free_entity_keys.length(), 0)
    peer.core.close_publisher(id, 0L).unwrap()
    assert_eq(peer.core.publishers.length(), 0)
    assert_eq(peer.core.local_endpoints().length(), 0)
  }
  assert_eq(peer.core.next_entity_key, keys_after_first)
  assert_eq(peer.core.free_entity_ids.length(), 1)
  assert_eq(peer.core.free_entity_keys.length(), 1)
}

///|
test "DdsCore reuses a released entity key after identifier exhaustion" {
  let peer = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
  )
  let options = @rmw.PublisherOptions::new(
    "/chatter",
    "std_msgs/msg/String",
    "",
    @rmw.Qos::reliable(depth=4),
  )
  peer.core.next_entity_key = 0xFFFFFFU
  let first_id = peer.core.create_publisher(options, 0L).unwrap()
  let first_gid = peer.core.publisher_gid(first_id).unwrap()
  match peer.core.create_publisher(options, 0L) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("an exhausted entity key space must reject a new endpoint")
  }
  peer.core.close_publisher(first_id, 0L).unwrap()
  let second_id = peer.core.create_publisher(options, 0L).unwrap()
  assert_eq(second_id, first_id)
  assert_eq(peer.core.publisher_gid(second_id).unwrap(), first_gid)
}

///|
test "DdsCore drops pending events when an entity id is reused" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    @rmw.Qos::reliable(depth=4),
    60,
  )
  a.core.publish(pub_id, b"stale".exact_view(), 0L).unwrap()
  core_test_pump(a, b, 0L)
  assert_true(core_test_has_sample_available(b.core.events, sub_id))
  let old_gid = b.core.subscription_gid(sub_id).unwrap()
  b.core.close_subscription(sub_id, 0L).unwrap()
  assert_true(core_test_has_sample_available(b.core.events, sub_id))
  let new_sub_id = b.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  assert_eq(new_sub_id, sub_id)
  assert_eq(b.core.subscription_gid(new_sub_id).unwrap(), old_gid)
  assert_false(core_test_has_sample_available(b.core.events, new_sub_id))
}

///|
test "DdsCore endpoint creation agrees with rmw QoS validation" {
  let peer = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
  )
  let profiles : Array[(@rmw.Qos, String)] = [
    (@rmw.Qos::default(), "default"),
    (@rmw.Qos::new(Reliable, Volatile, KeepAll, 0), "keep all"),
    (@rmw.Qos::new(Reliable, Volatile, KeepLast, 0), "keep last zero depth"),
    (
      @rmw.Qos::reliable().with_data_representation([
        @rmw.DATA_REPRESENTATION_XCDR2,
      ]),
      "xcdr2",
    ),
    (
      @rmw.Qos::reliable().with_data_representation([
        @rmw.DATA_REPRESENTATION_XCDR1,
        @rmw.DATA_REPRESENTATION_XCDR2,
      ]),
      "mixed representations",
    ),
    (
      @rmw.Qos::reliable().with_data_representation([99]),
      "unknown representation",
    ),
    (@rmw.Qos::reliable().with_data_representation([]), "empty representation"),
    (
      @rmw.Qos::reliable().with_deadline(
        @rmw.Duration::new(1UL, 1_000_000_000UL),
      ),
      "malformed deadline",
    ),
  ]
  for qos_and_label in profiles {
    let (qos, label) = qos_and_label
    let validated = qos.validate()
    let publisher = peer.core.create_publisher(
      @rmw.PublisherOptions::new(
        "/qos_agreement", "std_msgs/msg/String", "", qos,
      ),
      0L,
    )
    let subscription = peer.core.create_subscription(
      @rmw.SubscriptionOptions::new(
        "/qos_agreement", "std_msgs/msg/String", "", qos,
      ),
      0L,
    )
    match (validated, publisher, subscription) {
      (Ok(_), Ok(publisher_id), Ok(subscription_id)) => {
        peer.core.close_publisher(publisher_id, 0L).unwrap()
        peer.core.close_subscription(subscription_id, 0L).unwrap()
      }
      (Err(_), Err(_), Err(_)) => ()
      _ => fail("QoS validation and endpoint creation disagree for " + label)
    }
  }
}

///|
test "DdsCore prunes a subscription queue at the time of the query" {
  let sub_qos = @rmw.Qos::reliable(depth=4).with_lifespan(
    @rmw.Duration::from_seconds(1),
  )
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    sub_qos,
    60,
  )
  a.core.publish(pub_id, b"stale".exact_view(), 1000L).unwrap()
  core_test_deliver(a, b, 1000L)
  assert_eq(b.core.subscription_queue_length(sub_id, 1000L).unwrap(), 1)
  assert_eq(b.core.subscription_queue_length(sub_id, 2500L).unwrap(), 0)
  assert_true(b.core.take_now(sub_id, 2500L).unwrap() is None)
  a.core.close(3000L).unwrap()
  b.core.close(3000L).unwrap()
}

///|
fn core_test_acknack_counts(effects : Array[Effect]) -> Array[UInt32] {
  let counts : Array[UInt32] = []
  for effect in effects {
    match effect.kind() {
      SendDatagram(User, _, bytes) =>
        match @rtps_core.Message::from_bytes(bytes) {
          Ok(message) =>
            for submessage in message.submessages() {
              match @rtps_core.AckNackSubmessage::from_submessage(submessage) {
                Ok(acknack) => counts.push(acknack.count())
                Err(_) => ()
              }
            }
          Err(_) => ()
        }
      _ => ()
    }
  }
  counts
}

///|
test "DdsCore retries a failed discovery datagram within its retry budget" {
  let peer = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
  )
  peer.core.start(0L).unwrap()
  let effects = peer.core.take_effects()
  assert_true(effects.length() > 0)
  let (destination, bytes) = match effects[0].kind() {
    SendDatagram(Discovery, destination, bytes) => (destination, bytes)
    _ => fail("the SPDP announcement is a discovery datagram")
  }
  peer.core.on_effect_result(
    effects[0].id(),
    Err(@errors.RosError::io("send failed")),
    10L,
  )
  assert_eq(peer.core.failed_effect_count(), 1UL)
  assert_true(peer.core.last_effect_error() is Some(_))
  assert_eq(peer.core.take_effects().length(), 0)
  assert_eq(peer.core.next_deadline_ms().unwrap(), 110L)
  peer.core.on_deadline(110L).unwrap()
  let retried = peer.core.take_effects()
  assert_eq(retried.length(), 1)
  match retried[0].kind() {
    SendDatagram(Discovery, retry_destination, retry_bytes) => {
      assert_eq(retry_destination, destination)
      assert_eq(retry_bytes, bytes)
    }
    _ => fail("the retry keeps the discovery socket")
  }
  peer.core.on_effect_result(
    retried[0].id(),
    Err(@errors.RosError::io("send failed")),
    120L,
  )
  peer.core.on_deadline(220L).unwrap()
  let last_retry = peer.core.take_effects()
  assert_eq(last_retry.length(), 1)
  peer.core.on_effect_result(
    last_retry[0].id(),
    Err(@errors.RosError::io("send failed")),
    230L,
  )
  assert_eq(peer.core.failed_effect_count(), 3UL)
  peer.core.on_deadline(330L).unwrap()
  assert_eq(peer.core.take_effects().length(), 0)
  assert_eq(peer.core.next_deadline_ms().unwrap(), 1000L)
  peer.core.on_effect_result(9999UL, Err(@errors.RosError::io("unknown")), 0L)
  assert_eq(peer.core.failed_effect_count(), 3UL)
  peer.core.close(4000L).unwrap()
}

///|
test "DdsCore re-arms a reliable writer heartbeat when its send fails" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    @rmw.Qos::reliable(depth=4),
    60,
  )
  a.core.on_deadline(0L).unwrap()
  core_test_pump(a, b, 0L)
  a.core.publish(pub_id, b"failed send".exact_view(), 0L).unwrap()
  let effects = a.core.take_effects()
  assert_true(effects.length() > 0)
  assert_eq(a.core.next_deadline_ms().unwrap(), 1000L)
  a.core.on_effect_result(
    effects[0].id(),
    Err(@errors.RosError::io("send failed")),
    50L,
  )
  assert_eq(a.core.failed_effect_count(), 1UL)
  assert_eq(a.core.next_deadline_ms().unwrap(), 150L)
  a.core.on_deadline(150L).unwrap()
  core_test_pump(a, b, 150L)
  assert_eq(core_test_take_now(b.core, sub_id, 150L), Some(b"failed send"))
  a.core.close(2000L).unwrap()
  b.core.close(2000L).unwrap()
}

///|
test "DdsCore records a failed best-effort send without retrying it" {
  let (a, b, pub_id, _sub_id) = core_test_matched(
    @rmw.Qos::best_effort(depth=4),
    @rmw.Qos::best_effort(depth=4),
    60,
  )
  a.core.publish(pub_id, b"best effort".exact_view(), 0L).unwrap()
  let effects = a.core.take_effects()
  assert_true(effects.length() > 0)
  a.core.on_effect_result(
    effects[0].id(),
    Err(@errors.RosError::io("send failed")),
    0L,
  )
  assert_eq(a.core.failed_effect_count(), 1UL)
  a.core.on_deadline(100L).unwrap()
  let mut retried_user_datagram = false
  for effect in a.core.take_effects() {
    match effect.kind() {
      SendDatagram(User, _, _) => retried_user_datagram = true
      _ => ()
    }
  }
  assert_false(retried_user_datagram)
  a.core.close(2000L).unwrap()
  b.core.close(2000L).unwrap()
}

///|
test "DdsCore keeps a reader control plan uncommitted when its ACKNACK send fails" {
  let (a, b, pub_id, _sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    @rmw.Qos::reliable(depth=4),
    60,
  )
  a.core.publish(pub_id, b"lost".exact_view(), 0L).unwrap()
  ignore(a.core.take_effects())
  ignore(b.core.take_effects())
  a.core.on_deadline(1000L).unwrap()
  core_test_deliver(a, b, 1000L)
  let first = b.core.take_effects()
  let first_counts = core_test_acknack_counts(first)
  assert_eq(first_counts.length(), 1)
  for effect in first {
    match effect.kind() {
      SendDatagram(User, _, _) =>
        b.core.on_effect_result(
          effect.id(),
          Err(@errors.RosError::io("send failed")),
          1000L,
        )
      _ => b.core.on_effect_result(effect.id(), Ok(()), 1000L)
    }
  }
  assert_eq(b.core.failed_effect_count(), 1UL)
  a.core.on_deadline(2000L).unwrap()
  core_test_deliver(a, b, 2000L)
  let second_counts = core_test_acknack_counts(b.core.take_effects())
  assert_eq(second_counts.length(), 1)
  assert_eq(second_counts[0], first_counts[0])
  a.core.close(3000L).unwrap()
  b.core.close(3000L).unwrap()
}

///|
test "DdsCore commits a reader control plan after its ACKNACK was sent" {
  let (a, b, pub_id, _sub_id) = core_test_matched(
    @rmw.Qos::reliable(depth=4),
    @rmw.Qos::reliable(depth=4),
    60,
  )
  a.core.publish(pub_id, b"lost".exact_view(), 0L).unwrap()
  ignore(a.core.take_effects())
  ignore(b.core.take_effects())
  a.core.on_deadline(1000L).unwrap()
  core_test_deliver(a, b, 1000L)
  let first = b.core.take_effects()
  let first_counts = core_test_acknack_counts(first)
  assert_eq(first_counts.length(), 1)
  for effect in first {
    b.core.on_effect_result(effect.id(), Ok(()), 1000L)
  }
  a.core.on_deadline(2000L).unwrap()
  core_test_deliver(a, b, 2000L)
  let second_counts = core_test_acknack_counts(b.core.take_effects())
  assert_eq(second_counts.length(), 1)
  assert_eq(second_counts[0], first_counts[0] + 1U)
  a.core.close(3000L).unwrap()
  b.core.close(3000L).unwrap()
}

///|
test "DdsCore fixes the subscription routing role at registration" {
  let peer = core_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
    60,
  )
  let user_id = peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/role_topic",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(),
      ),
      0L,
    )
    .unwrap()
  let internal_id = peer.core
    .create_internal_subscription(
      "internal/role_topic",
      "internal::msg::dds_::Thing_",
      @rtps_discovery.SedpQos::new(
        @rtps_discovery.RELIABILITY_RELIABLE,
        @rtps_discovery.DURABILITY_TRANSIENT_LOCAL,
        @rtps_discovery.HISTORY_KEEP_ALL,
        0,
      ),
      @rtps_core.EntityId::new(b"rol", 0x04).unwrap(),
      0L,
    )
    .unwrap()
  let options = @rmw.ServiceOptions::new(
    "/role_add",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    @rmw.Qos::services_default(),
    service_type_hash="",
  )
  let client_id = peer.core.create_client(options, 0L).unwrap()
  let server_id = peer.core.create_service(options, 0L).unwrap()
  peer.core.set_node_identity("/role", "node", 0L).unwrap()
  let graph_id = match peer.core.graph_subscription_core_id {
    Some(id) => id
    None => fail("set_node_identity must register a graph subscription")
  }
  let mut response_id = 0UL
  for client in peer.core.service_clients {
    if client.id == client_id {
      response_id = client.response_subscription_id
    }
  }
  let mut request_id = 0UL
  for server in peer.core.service_servers {
    if server.id == server_id {
      request_id = server.request_subscription_id
    }
  }
  assert_true(response_id != 0UL)
  assert_true(request_id != 0UL)
  let role_of = fn(id : UInt64) -> CoreSubscriptionRole {
    match peer.core.find_subscription_index(id) {
      Some(index) => peer.core.subscriptions[index].role
      None => abort("the subscription must be registered")
    }
  }
  assert_true(role_of(user_id) is UserTopic)
  assert_true(role_of(internal_id) is UserTopic)
  assert_true(role_of(response_id) is ClientResponse)
  assert_true(role_of(request_id) is ServerRequest)
  assert_true(role_of(graph_id) is Graph)
}

///|
test "DdsCore applies its heartbeat interval to the discovery engine" {
  let participant = @rtps_discovery.new_ddsi_participant({
    guid_prefix: core_test_publisher_prefix(),
    vendor_id: @rtps_core.VendorId::new(1, 15),
    domain_id: 0U,
    participant_id: 1U,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let config = DdsCoreConfig::new(
    participant~,
    discovery_destination=core_test_discovery_locator(2U),
    heartbeat_interval_ms=250L,
  ).unwrap()
  let core = DdsCore::new(config).unwrap()
  core.start(0L).unwrap()
  ignore(core.take_effects())
  let publisher_id = core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  assert_true(publisher_id != 0UL)
  ignore(core.take_effects())
  assert_eq(core.next_deadline_ms(), Some(0L))
  core.on_deadline(0L).unwrap()
  ignore(core.take_effects())
  assert_eq(core.next_deadline_ms(), Some(250L))
  core.close(1000L).unwrap()
}

///|
fn core_test_publish_backing(core : DdsCore, pub_id : UInt64) -> Unit {
  let backing = Bytes::make(1024, 0x5A)
  core.publish(pub_id, backing.exact_view(start=100, end=356), 1000L).unwrap()
}

///|
test "DdsCore publish retains transient-local backing after the source scope ends" {
  let multicast = @rtps_core.ddsi_default_spdp_multicast_locator(0U).unwrap()
  let publisher_peer = transient_test_peer(
    core_test_publisher_prefix(),
    1U,
    multicast,
  )
  let existing_peer = transient_test_peer(
    core_test_subscriber_prefix(),
    2U,
    multicast,
  )
  let late_prefix = @rtps_core.GuidPrefix::from_array([
    21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32,
  ]).unwrap()
  let late_peer = transient_test_peer(late_prefix, 3U, multicast)
  let peers = [publisher_peer, existing_peer, late_peer]
  for peer in peers {
    peer.core.start(0L).unwrap()
  }
  transient_test_pump(peers, 0L)
  let qos = @rmw.Qos::transient_local(depth=1)
  let pub_id = publisher_peer.core
    .create_publisher(
      @rmw.PublisherOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  transient_test_pump(peers, 0L)
  let existing_id = existing_peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  transient_test_pump(peers, 0L)
  assert_eq(
    publisher_peer.core.publisher_matched_subscription_count(pub_id).unwrap(),
    1,
  )
  core_test_publish_backing(publisher_peer.core, pub_id)
  transient_test_pump(peers, 1000L)
  let expected = Bytes::make(256, 0x5A)
  assert_eq(
    existing_peer.core.subscription_queue_length(existing_id, 1000L).unwrap(),
    1,
  )
  assert_eq(
    core_test_take_now(existing_peer.core, existing_id, 1000L),
    Some(expected),
  )
  let late_id = late_peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      1000L,
    )
    .unwrap()
  transient_test_pump(peers, 1000L)
  assert_eq(
    publisher_peer.core.publisher_matched_subscription_count(pub_id).unwrap(),
    2,
  )
  assert_eq(
    late_peer.core.subscription_queue_length(late_id, 1000L).unwrap(),
    1,
  )
  assert_eq(core_test_take_now(late_peer.core, late_id, 1000L), Some(expected))
  publisher_peer.core.close(3000L).unwrap()
  existing_peer.core.close(3000L).unwrap()
  late_peer.core.close(3000L).unwrap()
}

///|
test "DdsCore publish fans out fragmented payloads to multiple destinations" {
  let multicast = @rtps_core.ddsi_default_spdp_multicast_locator(0U).unwrap()
  let publisher_peer = transient_test_peer(
    core_test_publisher_prefix(),
    1U,
    multicast,
  )
  let first_peer = transient_test_peer(
    core_test_subscriber_prefix(),
    2U,
    multicast,
  )
  let second_prefix = @rtps_core.GuidPrefix::from_array([
    21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32,
  ]).unwrap()
  let second_peer = transient_test_peer(second_prefix, 3U, multicast)
  let peers = [publisher_peer, first_peer, second_peer]
  for peer in peers {
    peer.core.start(0L).unwrap()
  }
  transient_test_pump(peers, 0L)
  let qos = @rmw.Qos::reliable(depth=4)
  let pub_id = publisher_peer.core
    .create_publisher(
      @rmw.PublisherOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  transient_test_pump(peers, 0L)
  let first_id = first_peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  let second_id = second_peer.core
    .create_subscription(
      @rmw.SubscriptionOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  transient_test_pump(peers, 0L)
  assert_eq(
    publisher_peer.core.publisher_matched_subscription_count(pub_id).unwrap(),
    2,
  )
  let backing = Bytes::make(3000, 0x7A)
  let expected = backing[10:2990].to_owned()
  publisher_peer.core
  .publish(pub_id, backing.exact_view(start=10, end=2990), 1000L)
  .unwrap()
  transient_test_pump(peers, 1000L)
  assert_eq(
    first_peer.core.subscription_queue_length(first_id, 1000L).unwrap(),
    1,
  )
  assert_eq(
    core_test_take_now(first_peer.core, first_id, 1000L),
    Some(expected),
  )
  assert_eq(
    second_peer.core.subscription_queue_length(second_id, 1000L).unwrap(),
    1,
  )
  assert_eq(
    core_test_take_now(second_peer.core, second_id, 1000L),
    Some(expected),
  )
  publisher_peer.core.close(3000L).unwrap()
  first_peer.core.close(3000L).unwrap()
  second_peer.core.close(3000L).unwrap()
}

///|
test "DdsCore publish reports closed, missing, and history-limit errors" {
  let peer = transient_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
  )
  let qos = @rmw.Qos::new(Reliable, TransientLocal, KeepAll, 0)
  let pub_id = peer.core
    .create_publisher(
      @rmw.PublisherOptions::new("/chatter", "std_msgs/msg/String", "", qos),
      0L,
    )
    .unwrap()
  match peer.core.publish(pub_id + 1000UL, b"missing".exact_view(), 0L) {
    Ok(_) => fail("publishing to an unknown publisher must fail")
    Err(error) => assert_eq(error.kind(), NotFound)
  }
  let limit = @rtps_core.RELIABLE_WRITER_DEFAULT_MAX_HISTORY_BYTES
  let backing = Bytes::make(limit + 16, 0x11)
  match
    peer.core.publish(
      pub_id,
      backing.exact_view(start=8, end=8 + limit + 1),
      0L,
    ) {
    Ok(_) => fail("publishing beyond the history byte limit must fail")
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
  }
  assert_eq(peer.core.publisher_next_sequence_number(pub_id).unwrap(), 1L)
  peer.core.close(1000L).unwrap()
  match peer.core.publish(pub_id, b"closed".exact_view(), 1000L) {
    Ok(_) => fail("publishing on a closed core must fail")
    Err(error) => assert_eq(error.kind(), InvalidState)
  }
}
