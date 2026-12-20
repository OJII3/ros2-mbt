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
      qos=@rtps_discovery.SedpQos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @core.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rtps_discovery.SedpQos::best_effort(),
      @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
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
      qos=@rtps_discovery.SedpQos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @core.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rtps_discovery.SedpQos::best_effort(),
      @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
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
      qos=@rtps_discovery.SedpQos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @core.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rtps_discovery.SedpQos::best_effort(),
      @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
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
      qos=@rtps_discovery.SedpQos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @core.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rtps_discovery.SedpQos::best_effort(),
      @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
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
