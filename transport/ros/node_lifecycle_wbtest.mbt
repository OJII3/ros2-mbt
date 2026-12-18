///|
priv struct LifecycleNode {
  node : RosNode
  participant : RosParticipant
  discovery_socket : @wire.Udp
  user_socket : @wire.Udp
  discovery_addr : @socket.Addr
  user_addr : @socket.Addr
}

///|
async fn lifecycle_node(name : String) -> LifecycleNode {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant_data = @wire.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let discovery_addr = discovery_socket.local_addr()
  let user_addr = user_socket.local_addr()
  let participant = RosParticipant::from_sockets({
    discovery_socket,
    user_socket,
    participant: participant_data,
    domain_id: 0,
    first_sequence_number: 1L,
  }).unwrap()
  let node = RosNode::new(participant, "/lifecycle", name).unwrap()
  {
    node,
    participant,
    discovery_socket,
    user_socket,
    discovery_addr,
    user_addr,
  }
}

///|
fn lifecycle_remote_prefix() -> @rtps.GuidPrefix {
  @rtps.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]).unwrap()
}

///|
fn lifecycle_topic() -> @ros_types.RosTopic {
  @ros_types.RosTopic::new("/chatter", "std_msgs", "msg", "String").unwrap()
}

///|
async fn lifecycle_ingest_sedp_endpoint(
  helper : LifecycleNode,
  sender : @wire.Udp,
  endpoint : @rtps.SedpEndpointData,
) -> Unit {
  let kind = endpoint.kind()
  let data = endpoint
    .to_data_submessage(
      kind.builtin_reader_id(),
      kind.builtin_writer_id(),
      1L,
      vendor_id=@rtps.VendorId::new(1, 15),
    )
    .unwrap()
  @wire.send_rtps_message(
    sender,
    data.to_message(lifecycle_remote_prefix(), @rtps.VendorId::new(1, 15)),
    helper.discovery_addr,
  ).unwrap()
  ignore(helper.participant.receive_discovery_once().unwrap())
}

///|
fn lifecycle_bad_locator() -> @rtps.Locator {
  @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 0U).unwrap()
}

///|
fn lifecycle_remote_publication(
  topic : @ros_types.RosTopic,
  qos : @rtps.SedpQos,
  locator : @rtps.Locator,
) -> @rtps.SedpEndpointData {
  let publication = topic
    .to_sedp(
      Publication,
      @rtps.Guid::new(
        lifecycle_remote_prefix(),
        @rtps.EntityId::new(b"pub", 0x03).unwrap(),
      ),
      qos~,
    )
    .unwrap()
  publication.add_unicast_locator(locator)
  publication
}

///|
async fn lifecycle_send_payload(
  sender : @wire.Udp,
  user_addr : @socket.Addr,
  reader_id : @rtps.EntityId,
  writer_id : @rtps.EntityId,
  sequence : Int64,
  payload : Bytes,
) -> Unit {
  let message = @rtps.DataSubmessage::new(
    reader_id, writer_id, sequence, payload,
  ).to_message(lifecycle_remote_prefix(), @rtps.VendorId::new(1, 15))
  @wire.send_rtps_message(sender, message, user_addr).unwrap()
}

///|
fn lifecycle_result_contains(
  result : Result[Unit, @errors.RosError],
  expected : String,
) -> Bool {
  match result {
    Err(message) => message.to_string().contains(expected)
    Ok(_) => false
  }
}

///|
async test "subscription handle cancel stops callbacks and unregisters endpoint" {
  let helper = lifecycle_node("subscription_cancel")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let mut received = 0
  let subscription = helper.node
    .create_subscription(
      topic,
      "test_hash",
      fn(payload) { Ok(payload) },
      fn(_payload : Bytes) {
        received += 1
        Ok(())
      },
      qos=@rtps.SedpQos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @rtps.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rtps.SedpQos::best_effort(),
      @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  assert_eq(helper.participant.local_endpoints().length(), 3)
  let executor = Executor::new()
  executor.add_node(helper.node).unwrap()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let mut spin_done = false
  let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      lifecycle_send_payload(
        sender,
        helper.user_addr,
        reader_id,
        writer_id,
        1L,
        b"first",
      )
      while received < 1 {
        @async.sleep(5)
      }
      subscription.cancel().unwrap()
      assert_false(subscription.is_active())
      assert_eq(helper.participant.local_endpoints().length(), 2)
      subscription.cancel().unwrap()
      lifecycle_send_payload(
        sender,
        helper.user_addr,
        reader_id,
        writer_id,
        2L,
        b"second",
      )
      @async.sleep(50)
      assert_eq(received, 1)
      executor.shutdown()
      while !spin_done {
        @async.sleep(5)
      }
    }
  })
  assert_eq(spin_result, Ok(()))
  subscription.cancel().unwrap()
  assert_false(subscription.is_active())
}

///|
async test "subscription cancel from inside a callback stops remaining payloads" {
  let helper = lifecycle_node("cancel_in_callback")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let executor = Executor::new()
  let mut handle_holder : RosSubscriptionHandle? = None
  let mut received = 0
  let subscription = helper.node
    .create_subscription(topic, "test_hash", fn(payload) { Ok(payload) }, async fn(
      _payload : Bytes,
    ) {
      received += 1
      match handle_holder {
        Some(handle) => {
          handle.cancel().unwrap()
          executor.shutdown()
        }
        None => fail("subscription handle was not assigned")
      }
      Ok(())
    })
    .unwrap()
  handle_holder = Some(subscription)
  let reader_id = subscription.reader_id
  let writer_id = @rtps.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rtps.SedpQos::reliable(),
      @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let message = @rtps.Message::new(
    @rtps.Header::new(lifecycle_remote_prefix(), @rtps.VendorId::new(1, 15)),
  )
  message.add(
    @rtps.DataSubmessage::new(reader_id, writer_id, 1L, b"first").to_submessage(),
  )
  message.add(
    @rtps.DataSubmessage::new(reader_id, writer_id, 2L, b"second").to_submessage(),
  )
  @wire.send_rtps_message(sender, message, helper.user_addr).unwrap()
  executor.add_node(helper.node).unwrap()
  let result = @async.with_timeout(2000, () => executor.spin())
  assert_eq(result, Ok(()))
  assert_eq(received, 1)
  assert_false(subscription.is_active())
  assert_eq(helper.participant.local_endpoints().length(), 2)
}

///|
async test "subscription and timer handles stay safe after node close" {
  let helper = lifecycle_node("closed_handles")
  defer {
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let subscription = helper.node
    .create_subscription(topic, "test_hash", fn(payload) { Ok(payload) }, fn(
      _,
    ) {
      Ok(())
    })
    .unwrap()
  let timer = helper.node.create_timer(1000, fn() { Ok(()) }).unwrap()
  helper.node.close()
  assert_false(subscription.is_active())
  assert_false(timer.is_active())
  assert_true(subscription.cancel() is Ok(_))
  assert_true(subscription.cancel() is Ok(_))
  assert_true(timer.cancel() is Ok(_))
  assert_true(timer.cancel() is Ok(_))
  assert_true(
    helper.node.create_subscription(
      topic,
      "test_hash",
      fn(payload) { Ok(payload) },
      fn(_) { Ok(()) },
    )
    is Err(_),
  )
  assert_true(helper.node.create_timer(1000, fn() { Ok(()) }) is Err(_))
}

///|
async test "decoder and subscription callback errors propagate from spin" {
  let helper = lifecycle_node("decode_error")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let mut callback_calls = 0
  let subscription = helper.node
    .create_subscription(
      topic,
      "test_hash",
      fn(_payload) {
        Err(@errors.RosError::invalid_data("decoder rejected payload"))
      },
      fn(_payload : Bytes) {
        callback_calls += 1
        Ok(())
      },
      qos=@rtps.SedpQos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @rtps.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rtps.SedpQos::best_effort(),
      @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let executor = Executor::new()
  executor.add_node(helper.node).unwrap()
  lifecycle_send_payload(
    sender,
    helper.user_addr,
    reader_id,
    writer_id,
    1L,
    b"bad payload",
  )
  let result = @async.with_timeout(2000, () => executor.spin())
  assert_true(lifecycle_result_contains(result, "decoder rejected payload"))
  assert_eq(callback_calls, 0)
  assert_true(subscription.cancel() is Ok(_))
}

///|
async test "subscription callback error propagates from spin" {
  let helper = lifecycle_node("callback_error")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let subscription = helper.node
    .create_subscription(
      topic,
      "test_hash",
      fn(payload) { Ok(payload) },
      fn(_payload : Bytes) {
        Err(@errors.RosError::invalid_state("subscription callback failed"))
      },
      qos=@rtps.SedpQos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @rtps.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rtps.SedpQos::best_effort(),
      @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let executor = Executor::new()
  executor.add_node(helper.node).unwrap()
  lifecycle_send_payload(
    sender,
    helper.user_addr,
    reader_id,
    writer_id,
    1L,
    b"payload",
  )
  let result = @async.with_timeout(2000, () => executor.spin())
  assert_true(lifecycle_result_contains(result, "subscription callback failed"))
}

///|
async test "timer handle cancel and executor shutdown with active timers" {
  let helper = lifecycle_node("timer_cancel")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let string_support = @ros_types.StringMessage::type_support()
  let active_subscription = helper.node
    .create_subscription_for("/unused", string_support, fn(_) { Ok(()) })
    .unwrap()
  let executor = Executor::new()
  executor.add_node(helper.node).unwrap()
  let mut periodic_fired = 0
  let mut late_fired = 0
  let mut long_fired = 0
  let mut spin_done = false
  let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
  let periodic = helper.node
    .create_timer(10, fn() {
      periodic_fired += 1
      Ok(())
    })
    .unwrap()
  let long_timer = helper.node
    .create_timer(60_000, fn() {
      long_fired += 1
      Err(@errors.RosError::invalid_state("long timer should not fire"))
    })
    .unwrap()
  let mut late : RosTimerHandle? = None
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      while periodic_fired == 0 {
        @async.sleep(5)
      }
      let late_timer = helper.node
        .create_timer(10, fn() {
          late_fired += 1
          Ok(())
        })
        .unwrap()
      late = Some(late_timer)
      while late_fired == 0 {
        @async.sleep(5)
      }
      periodic.cancel().unwrap()
      late_timer.cancel().unwrap()
      assert_false(periodic.is_active())
      assert_false(late_timer.is_active())
      let snapshot = periodic_fired
      @async.sleep(40)
      assert_eq(periodic_fired, snapshot)
      assert_eq(long_fired, 0)
      executor.shutdown()
      while !spin_done {
        @async.sleep(5)
      }
    }
  })
  assert_eq(spin_result, Ok(()))
  assert_eq(long_fired, 0)
  assert_true(periodic.cancel() is Ok(_))
  assert_true(long_timer.cancel() is Ok(_))
  assert_false(long_timer.is_active())
  match late {
    Some(timer) => {
      assert_true(timer.cancel() is Ok(_))
      assert_false(timer.is_active())
    }
    None => fail("late timer was not created")
  }
  active_subscription.cancel().unwrap()
  assert_false(active_subscription.is_active())
}

///|
async test "timer callback error propagates from spin" {
  let helper = lifecycle_node("timer_error")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let _timer = helper.node
    .create_timer(5, fn() {
      Err(@errors.RosError::invalid_state("timer callback failed"))
    })
    .unwrap()
  let executor = Executor::new()
  executor.add_node(helper.node).unwrap()
  let result = @async.with_timeout(1000, () => executor.spin())
  assert_true(lifecycle_result_contains(result, "timer callback failed"))
}

///|
async test "failed subscription creation rolls back endpoint and node state" {
  let helper = lifecycle_node("subscription_rollback")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let topic = lifecycle_topic()
  let publication = topic
    .to_sedp(
      Publication,
      @rtps.Guid::new(
        lifecycle_remote_prefix(),
        @rtps.EntityId::new(b"bad", 0x03).unwrap(),
      ),
      qos=@rtps.SedpQos::reliable(),
    )
    .unwrap()
  publication.add_unicast_locator(lifecycle_bad_locator())
  lifecycle_ingest_sedp_endpoint(helper, sender, publication)
  assert_eq(helper.participant.graph().publication_count(), 1)
  assert_eq(helper.participant.local_endpoints().length(), 2)
  let result = helper.node.create_subscription(
    topic,
    "test_hash",
    fn(payload) { Ok(payload) },
    fn(_) { Ok(()) },
  )
  assert_true(result is Err(_))
  assert_eq(helper.node.subscriptions.length(), 0)
  assert_eq(helper.participant.local_endpoints().length(), 2)
}

///|
async test "failed publisher creation rolls back endpoint and node state" {
  let helper = lifecycle_node("publisher_rollback")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let topic = lifecycle_topic()
  let subscription = topic
    .to_sedp(
      Subscription,
      @rtps.Guid::new(
        lifecycle_remote_prefix(),
        @rtps.EntityId::new(b"bad", 0x04).unwrap(),
      ),
      qos=@rtps.SedpQos::reliable(),
    )
    .unwrap()
  subscription.add_unicast_locator(lifecycle_bad_locator())
  lifecycle_ingest_sedp_endpoint(helper, sender, subscription)
  assert_eq(helper.participant.graph().subscription_count(), 1)
  assert_eq(helper.participant.local_endpoints().length(), 2)
  let result = helper.node.create_publisher(topic, "test_hash", fn(
    _value : String,
  ) {
    Ok(b"data")
  })
  assert_true(result is Err(_))
  assert_eq(helper.node.publishers.length(), 0)
  assert_eq(helper.participant.local_endpoints().length(), 2)
}

///|
async test "malformed discovery datagram is discarded before a valid SEDP endpoint" {
  let helper = lifecycle_node("malformed_discovery")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  sender.send_to(b"malformed RTPS", helper.discovery_addr)
  let topic = lifecycle_topic()
  let publication = lifecycle_remote_publication(
    topic,
    @rtps.SedpQos::reliable(),
    @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
  )
  let kind = publication.kind()
  let data = publication
    .to_data_submessage(
      kind.builtin_reader_id(),
      kind.builtin_writer_id(),
      1L,
      vendor_id=@rtps.VendorId::new(1, 15),
    )
    .unwrap()
  @wire.send_rtps_message(
    sender,
    data.to_message(lifecycle_remote_prefix(), @rtps.VendorId::new(1, 15)),
    helper.discovery_addr,
  ).unwrap()
  let (_, event) = @async.with_timeout(1000, () => {
    helper.participant.receive_discovery_once()
  }).unwrap()
  match event {
    Publication(endpoint) => assert_eq(endpoint.topic_name(), "rt/chatter")
    _ => fail("expected the valid SEDP publication after malformed input")
  }
  assert_eq(helper.participant.graph().publication_count(), 1)
}

///|
async test "duplicate endpoint creation failure leaves no ghost publisher" {
  let helper = lifecycle_node("duplicate_rollback")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let _publisher = helper.node
    .create_publisher(topic, "test_hash", fn(_value : String) { Ok(b"data") })
    .unwrap()
  assert_eq(helper.node.publishers.length(), 1)
  assert_eq(helper.participant.local_endpoints().length(), 3)
  helper.node.next_entity_key = 1U
  let result = helper.node.create_publisher(topic, "test_hash", fn(
    _value : String,
  ) {
    Ok(b"data")
  })
  assert_true(result is Err(_))
  assert_eq(helper.node.publishers.length(), 1)
  assert_eq(helper.participant.local_endpoints().length(), 3)
}
