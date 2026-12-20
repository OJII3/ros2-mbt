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
  @ros_types.RosTopic::from_name("/chatter", "std_msgs", "msg", "String").unwrap()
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
  let publication = ros_topic_to_sedp(
    topic,
    Publication,
    @rtps.Guid::new(
      lifecycle_remote_prefix(),
      @rtps.EntityId::new(b"pub", 0x03).unwrap(),
    ),
    qos~,
  ).unwrap()
  publication.add_unicast_locator(locator)
  publication
}

///|
fn lifecycle_remote_subscription(
  topic : @ros_types.RosTopic,
  qos : @rtps.SedpQos,
  locator : @rtps.Locator,
) -> @rtps.SedpEndpointData {
  let subscription = ros_topic_to_sedp(
    topic,
    Subscription,
    @rtps.Guid::new(
      lifecycle_remote_prefix(),
      @rtps.EntityId::new(b"sub", 0x04).unwrap(),
    ),
    qos~,
  ).unwrap()
  subscription.add_unicast_locator(locator)
  subscription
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
async test "publisher handle cancel unregisters endpoint and rejects publishing" {
  let helper = lifecycle_node("publisher_cancel")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let mut encode_calls = 0
  let publisher = helper.node
    .create_publisher(
      topic,
      "test_hash",
      fn(value : Bytes) {
        encode_calls += 1
        Ok(value)
      },
      qos=@rtps.SedpQos::reliable(),
    )
    .unwrap()
  assert_true(publisher.is_active())
  assert_eq(helper.node.publishers.length(), 1)
  assert_eq(helper.participant.local_endpoints().length(), 3)
  let writer_info_before = helper.participant
    .participant_entities_info("/lifecycle", "publisher_cancel")
    .unwrap()
  assert_eq(
    writer_info_before.node_entities_info_seq()[0].writer_gid_seq().length(),
    1,
  )
  let cached_before = match helper.participant.ros_graph.latest_graph_info {
    Some(value) => value
    None => fail("ROS graph information was not refreshed")
  }
  assert_eq(
    cached_before.node_entities_info_seq()[0].writer_gid_seq().length(),
    1,
  )
  helper.node
  .handle_discovery_event(
    Subscription(
      lifecycle_remote_subscription(
        topic,
        @rtps.SedpQos::reliable(),
        @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
      ),
    ),
  )
  .unwrap()
  assert_eq(publisher.subscriber_count(), 1)
  publisher.publish(b"payload").unwrap()
  assert_eq(publisher.pending_sample_count(), 1)
  assert_eq(encode_calls, 1)
  publisher.cancel().unwrap()
  assert_false(publisher.is_active())
  assert_eq(helper.node.publishers.length(), 0)
  assert_eq(helper.participant.local_endpoints().length(), 2)
  assert_eq(publisher.subscriber_count(), 0)
  assert_eq(publisher.pending_sample_count(), 0)
  let writer_info_after = helper.participant
    .participant_entities_info("/lifecycle", "publisher_cancel")
    .unwrap()
  assert_eq(
    writer_info_after.node_entities_info_seq()[0].writer_gid_seq().length(),
    0,
  )
  let cached_after = match helper.participant.ros_graph.latest_graph_info {
    Some(value) => value
    None => fail("ROS graph information was not refreshed after cancel")
  }
  assert_eq(
    cached_after.node_entities_info_seq()[0].writer_gid_seq().length(),
    0,
  )
  match publisher.publish(b"after_cancel") {
    Err(error) => {
      assert_eq(error.kind(), InvalidState)
      assert_eq(error.message(), "the ROS publisher is not active")
    }
    Ok(_) => fail("expected publishing after cancel to fail")
  }
  match publisher.publish_without_heartbeat(b"after_cancel") {
    Err(error) => {
      assert_eq(error.kind(), InvalidState)
      assert_eq(error.message(), "the ROS publisher is not active")
    }
    Ok(_) => fail("expected publishing without heartbeat after cancel to fail")
  }
  assert_eq(encode_calls, 1)
  publisher.cancel().unwrap()
  assert_eq(helper.participant.local_endpoints().length(), 2)
}

///|
async test "publisher cancel remains safe after executor shutdown" {
  let helper = lifecycle_node("publisher_cancel_after_spin")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let publisher = helper.node
    .create_publisher(
      topic,
      "test_hash",
      fn(value : Bytes) { Ok(value) },
      qos=@rtps.SedpQos::reliable(),
    )
    .unwrap()
  let executor = Executor::new()
  executor.add_node(helper.node).unwrap()
  let mut spin_done = false
  let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      while !executor.is_running() {
        @async.sleep(1)
      }
      publisher.publish(b"before_shutdown").unwrap()
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
  })
  assert_eq(spin_result, Ok(()))
  assert_true(publisher.is_active())
  publisher.cancel().unwrap()
  assert_false(publisher.is_active())
  publisher.cancel().unwrap()
  assert_eq(helper.participant.local_endpoints().length(), 2)
  assert_true(publisher.publish(b"after_shutdown") is Err(_))
}

///|
async test "node close deactivates and clears publishers" {
  let helper = lifecycle_node("publisher_node_close")
  defer {
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let mut encode_calls = 0
  let publisher = helper.node
    .create_publisher(
      topic,
      "test_hash",
      fn(value : Bytes) {
        encode_calls += 1
        Ok(value)
      },
      qos=@rtps.SedpQos::reliable(),
    )
    .unwrap()
  let second = helper.node
    .create_publisher(
      topic,
      "test_hash",
      fn(value : Bytes) { Ok(value) },
      qos=@rtps.SedpQos::best_effort(),
    )
    .unwrap()
  helper.node
  .handle_discovery_event(
    Subscription(
      lifecycle_remote_subscription(
        topic,
        @rtps.SedpQos::reliable(),
        @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
      ),
    ),
  )
  .unwrap()
  publisher.publish(b"payload").unwrap()
  assert_eq(encode_calls, 1)
  assert_eq(publisher.subscriber_count(), 1)
  assert_eq(publisher.pending_sample_count(), 1)
  assert_true(publisher.is_active())
  assert_true(second.is_active())
  assert_eq(helper.node.publishers.length(), 2)
  helper.node.close()
  assert_eq(helper.node.publishers.length(), 0)
  assert_false(publisher.is_active())
  assert_false(second.is_active())
  assert_eq(publisher.subscriber_count(), 0)
  assert_eq(publisher.pending_sample_count(), 0)
  match publisher.publish(b"after_close") {
    Err(error) => {
      assert_eq(error.kind(), InvalidState)
      assert_eq(error.message(), "the ROS node is closed")
    }
    Ok(_) => fail("expected publishing after node close to fail")
  }
  match second.publish_without_heartbeat(b"after_close") {
    Err(error) => {
      assert_eq(error.kind(), InvalidState)
      assert_eq(error.message(), "the ROS node is closed")
    }
    Ok(_) => fail("expected publishing after node close to fail")
  }
  assert_eq(encode_calls, 1)
  publisher.cancel().unwrap()
  publisher.cancel().unwrap()
  assert_true(
    helper.node.create_publisher(topic, "test_hash", fn(value : Bytes) {
      Ok(value)
    })
    is Err(_),
  )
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
  match result {
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_eq(error.message(), "decoder rejected payload")
    }
    Ok(_) => fail("expected the decoder error to propagate")
  }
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
  match result {
    Err(error) => {
      assert_eq(error.kind(), InvalidState)
      assert_eq(error.message(), "subscription callback failed")
    }
    Ok(_) => fail("expected the subscription callback error to propagate")
  }
}

///|
async test "timer handle cancel and executor shutdown with active timers" {
  let helper = lifecycle_node("timer_cancel")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let string_support = @ros_types.StringMessage::type_support().unwrap()
  let unused_topic = @ros_types.RosTopicType::from_name(
    "/unused", string_support,
  ).unwrap()
  let active_subscription = helper.node
    .create_subscription_for(unused_topic, fn(_) { Ok(()) })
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
  match result {
    Err(error) => {
      assert_eq(error.kind(), InvalidState)
      assert_eq(error.message(), "timer callback failed")
    }
    Ok(_) => fail("expected the timer callback error to propagate")
  }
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
  let publication = ros_topic_to_sedp(
    topic,
    Publication,
    @rtps.Guid::new(
      lifecycle_remote_prefix(),
      @rtps.EntityId::new(b"bad", 0x03).unwrap(),
    ),
    qos=@rtps.SedpQos::reliable(),
  ).unwrap()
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
  let subscription = ros_topic_to_sedp(
    topic,
    Subscription,
    @rtps.Guid::new(
      lifecycle_remote_prefix(),
      @rtps.EntityId::new(b"bad", 0x04).unwrap(),
    ),
    qos=@rtps.SedpQos::reliable(),
  ).unwrap()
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
async test "failed publisher registration rolls back new endpoint" {
  let helper = lifecycle_node("publisher_registration_rollback")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let spdp_writer_id = @rtps.EntityId::new(
    b"\x00\x01\x00",
    @rtps.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let spdp_reader_id = @rtps.EntityId::new(
    b"\x00\x01\x00",
    @rtps.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let vendor_id = @rtps.VendorId::new(1, 15)
  let remote = @rtps.SpdpParticipantData::new(
    @rtps.Guid::new(lifecycle_remote_prefix(), spdp_writer_id),
    vendor_id,
    0U,
    60,
    0U,
    3U,
  )
  remote.add_metatraffic_unicast(sender.local_unicast_locator().unwrap())
  @wire.send_rtps_message(
    sender,
    remote
    .to_data_submessage(spdp_reader_id, spdp_writer_id, 1L)
    .to_message(lifecycle_remote_prefix(), vendor_id),
    helper.discovery_addr,
  ).unwrap()
  ignore(helper.participant.receive_discovery_once().unwrap())
  assert_eq(helper.participant.graph().participant_count(), 1)
  assert_eq(helper.participant.local_endpoints().length(), 2)
  helper.discovery_socket.close()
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
  sender.send_to(b"malformed RTPS", helper.discovery_addr).unwrap()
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
  helper.participant.next_entity_key = 1U
  let result = helper.node.create_publisher(topic, "test_hash", fn(
    _value : String,
  ) {
    Ok(b"data")
  })
  assert_true(result is Err(_))
  assert_eq(helper.node.publishers.length(), 1)
  assert_eq(helper.participant.local_endpoints().length(), 3)
}

///|
async test "executor preserves subscription callback Io error kind and message" {
  let helper = lifecycle_node("callback_io_error")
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
        Err(@errors.RosError::io("subscription callback io failure"))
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
  match result {
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_eq(error.message(), "subscription callback io failure")
    }
    Ok(_) => fail("expected the subscription callback error to propagate")
  }
}

///|
async test "executor preserves timer callback protocol error kind and message" {
  let helper = lifecycle_node("timer_protocol_error")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let _timer = helper.node
    .create_timer(5, fn() {
      Err(@errors.RosError::protocol("timer protocol failure"))
    })
    .unwrap()
  let executor = Executor::new()
  executor.add_node(helper.node).unwrap()
  let result = @async.with_timeout(1000, () => executor.spin())
  match result {
    Err(error) => {
      assert_eq(error.kind(), Protocol)
      assert_eq(error.message(), "timer protocol failure")
    }
    Ok(_) => fail("expected the timer callback error to propagate")
  }
}

///|
async test "executor preserves pump receive Io error kind and message" {
  let helper = lifecycle_node("pump_receive_error")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  helper.user_socket.close()
  let executor = Executor::new()
  executor.add_node(helper.node).unwrap()
  let result = @async.with_timeout(2000, () => executor.spin())
  match result {
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_eq(error.message(), "could not receive an RTPS datagram")
    }
    Ok(_) => fail("expected the datagram pump receive failure to propagate")
  }
}

///|
async test "publisher send failures return structured Io errors" {
  let helper = lifecycle_node("publish_closed_socket")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let publisher = helper.node
    .create_publisher(
      topic,
      "test_hash",
      fn(value : Bytes) { Ok(value) },
      qos=@rtps.SedpQos::reliable(),
    )
    .unwrap()
  helper.node
  .handle_discovery_event(
    Subscription(
      lifecycle_remote_subscription(
        topic,
        @rtps.SedpQos::reliable(),
        @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
      ),
    ),
  )
  .unwrap()
  helper.user_socket.close()
  match publisher.publish(b"payload") {
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_true(error.message().contains("UDP"))
    }
    Ok(_) => fail("expected publishing on a closed user socket to fail")
  }
}

///|
async test "concurrent publishers serialize writer state and deliver every sample" {
  let helper = lifecycle_node("concurrent_publishers")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let publisher = helper.node
    .create_publisher(
      topic,
      "test_hash",
      fn(value : Bytes) { Ok(value) },
      qos=@rtps.SedpQos::reliable(),
    )
    .unwrap()
  let remote_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote_receiver.close()
  helper.node
  .handle_discovery_event(
    Subscription(
      lifecycle_remote_subscription(
        topic,
        @rtps.SedpQos::reliable(),
        remote_receiver.local_unicast_locator().unwrap(),
      ),
    ),
  )
  .unwrap()
  let local_publication = ros_topic_to_sedp(
    topic,
    Publication,
    @rtps.Guid::new(
      helper.participant.participant().participant_guid().prefix(),
      publisher.publisher.writer.writer_id,
    ),
    qos=@rtps.SedpQos::reliable(),
  ).unwrap()
  local_publication.add_unicast_locator(helper.participant.user_locator())
  let remote_subscription = ReliableRosSubscription::new_for_publication({
    topic,
    socket: remote_receiver,
    guid_prefix: lifecycle_remote_prefix(),
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id: @rtps.EntityId::new(b"sub", 0x04).unwrap(),
    publication: local_publication,
  }).unwrap()
  let task_count = 4
  let messages_per_task = 10
  let total = task_count * messages_per_task
  let seen = Array::make(total, false)
  let mut received_count = 0
  @async.with_timeout(5000, async fn() {
    @async.with_task_group() <| group => {
      for task_index in 0..<task_count {
        group.spawn_bg(no_wait=false) <| () => {
          for message_index in 0..<messages_per_task {
            let payload = Bytes::from_array([
              task_index.to_byte(),
              message_index.to_byte(),
            ])
            match publisher.publish(payload) {
              Ok(_) => ()
              Err(error) => fail(error.to_string())
            }
          }
        }
      }
      group.spawn_bg(no_wait=false) <| () => {
        for _ in 0..<20 {
          @async.pause()
          match helper.node.send_publisher_heartbeats() {
            Ok(_) => ()
            Err(error) => fail(error.to_string())
          }
        }
      }
      group.spawn_bg(no_wait=false) <| () => {
        for _ in 0..<total {
          let (payload, _) = @async.with_timeout(4000, () => {
            remote_subscription.receive()
          }).unwrap()
          assert_eq(payload.length(), 2)
          let task_index = payload[0].to_int()
          let message_index = payload[1].to_int()
          let index = task_index * messages_per_task + message_index
          assert_true(task_index >= 0 && task_index < task_count)
          assert_true(message_index >= 0 && message_index < messages_per_task)
          assert_false(seen[index])
          seen[index] = true
          received_count += 1
        }
      }
    }
  })
  assert_eq(received_count, total)
  for index in 0..<total {
    assert_true(seen[index])
  }
}

///|
async test "pump gate allows next read only after event processing" {
  let gate = RosExecutorPumpGate::new()
  gate.wait_for_read_turn()
  let mut next_read_allowed = false
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        gate.wait_for_read_turn()
        next_read_allowed = true
      }
      @async.sleep(20)
      assert_false(next_read_allowed)
      gate.mark_event_processed()
      while !next_read_allowed {
        @async.sleep(1)
      }
    }
  })
  gate.mark_event_processed()
  gate.wait_for_read_turn()
  gate.mark_event_processed()
}

///|
async test "pump gate delays next datagram until previous callback completes" {
  let helper = lifecycle_node("pump_gate_backpressure")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let mut callback_started = false
  let mut release_first = false
  let release = @async.Cond()
  let mut callback_count = 0
  let subscription = helper.node
    .create_subscription(
      topic,
      "test_hash",
      fn(payload) { Ok(payload) },
      async fn(_payload : Bytes) {
        callback_count += 1
        if callback_count == 1 {
          callback_started = true
          while !release_first {
            release.wait()
          }
        }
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
      lifecycle_send_payload(
        sender,
        helper.user_addr,
        reader_id,
        writer_id,
        2L,
        b"second",
      )
      while !callback_started {
        @async.sleep(1)
      }
      @async.sleep(30)
      assert_eq(callback_count, 1)
      release_first = true
      release.broadcast()
      while callback_count < 2 {
        @async.sleep(1)
      }
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
  })
  assert_eq(spin_result, Ok(()))
  assert_eq(callback_count, 2)
}

///|
async test "executor applies bounded backpressure while a callback is blocked" {
  let helper = lifecycle_node("executor_backpressure")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let mut callback_started = false
  let mut released = false
  let release = @async.Cond()
  let subscription = helper.node
    .create_subscription(
      topic,
      "test_hash",
      fn(payload) { Ok(payload) },
      async fn(_payload : Bytes) {
        callback_started = true
        while !released {
          release.wait()
        }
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
  let mut spin_done = false
  let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      for sequence in 1..<21 {
        lifecycle_send_payload(
          sender,
          helper.user_addr,
          reader_id,
          writer_id,
          sequence.to_int64(),
          b"burst",
        )
      }
      while !callback_started {
        @async.sleep(1)
      }
      @async.sleep(50)
      executor.shutdown()
      released = true
      release.broadcast()
      while !spin_done {
        @async.sleep(5)
      }
    }
  })
  assert_eq(spin_result, Ok(()))
  let mut remaining = 0
  while remaining < 20 {
    let received = @async.with_timeout_opt(100, async fn() {
      match helper.participant.receive_user_message() {
        Ok(_) => true
        Err(_) => false
      }
    })
    match received {
      Some(true) => remaining += 1
      _ => break
    }
  }
  assert_true(remaining >= 10)
}

///|
async test "bounded executor processes a datagram burst without loss" {
  let helper = lifecycle_node("executor_burst")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let received_payloads : Array[Bytes] = []
  let executor = Executor::new()
  let subscription = helper.node
    .create_subscription(
      topic,
      "test_hash",
      fn(payload) { Ok(payload) },
      fn(payload : Bytes) {
        received_payloads.push(payload)
        if received_payloads.length() == 20 {
          executor.shutdown()
        }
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
  for sequence in 1..<21 {
    lifecycle_send_payload(
      sender,
      helper.user_addr,
      reader_id,
      writer_id,
      sequence.to_int64(),
      Bytes::from_array([sequence.to_byte()]),
    )
  }
  executor.add_node(helper.node).unwrap()
  let result = @async.with_timeout(3000, () => executor.spin())
  assert_eq(result, Ok(()))
  assert_eq(received_payloads.length(), 20)
  for index in 0..<20 {
    assert_eq(
      received_payloads[index],
      Bytes::from_array([(index + 1).to_byte()]),
    )
  }
}
