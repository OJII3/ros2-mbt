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
      TEST_TYPE_HASH,
      fn(payload) { Ok(payload) },
      fn(_payload : Bytes) {
        Err(@errors.RosError::io("subscription callback io failure"))
      },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rmw_dds.SedpQos::best_effort(),
      @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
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
async test "subscription take inside an executor callback pumps on demand" {
  let helper = lifecycle_node("take_in_callback")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let executor = Executor::new()
  let mut subscription_holder : RosSubscriptionHandle? = None
  let mut callback_started = false
  let mut taken : Result[Bytes?, @errors.RosError] = Err(
    @errors.RosError::invalid_state("callback take did not run"),
  )
  let subscription = helper.node
    .create_subscription(
      topic,
      TEST_TYPE_HASH,
      fn(payload) { Ok(payload) },
      async fn(payload : Bytes) {
        if payload == b"first" {
          let handle = match subscription_holder {
            Some(value) => value
            None =>
              return Err(
                @errors.RosError::invalid_state("missing subscription handle"),
              )
          }
          // Drain the callback's own payload, then wait for the next sample
          // while the executor loop is blocked inside this callback.
          match @rmw.Subscription::take(handle) {
            Ok(_) => ()
            Err(message) => return Err(message)
          }
          callback_started = true
          taken = @rmw.Subscription::take(handle)
          executor.shutdown()
        }
        Ok(())
      },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()
  subscription_holder = Some(subscription)
  let reader_id = subscription.reader_id
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rmw_dds.SedpQos::best_effort(),
      @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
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
      lifecycle_send_payload(
        sender,
        helper.user_addr,
        reader_id,
        writer_id,
        1L,
        b"first",
      )
      while !callback_started {
        @async.sleep(1)
      }
      lifecycle_send_payload(
        sender,
        helper.user_addr,
        reader_id,
        writer_id,
        2L,
        b"second",
      )
      while !spin_done {
        @async.sleep(1)
      }
    }
  })
  assert_eq(spin_result, Ok(()))
  assert_eq(taken, Ok(Some(b"second")))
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
      TEST_TYPE_HASH,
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
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rmw_dds.SedpQos::best_effort(),
      @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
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
      TEST_TYPE_HASH,
      fn(payload) { Ok(payload) },
      async fn(_payload : Bytes) {
        callback_started = true
        while !released {
          release.wait()
        }
        Ok(())
      },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rmw_dds.SedpQos::best_effort(),
      @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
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
      TEST_TYPE_HASH,
      fn(payload) { Ok(payload) },
      fn(payload : Bytes) {
        received_payloads.push(payload)
        if received_payloads.length() == 20 {
          executor.shutdown()
        }
        Ok(())
      },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rmw_dds.SedpQos::best_effort(),
      @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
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

///|
async test "node close wakes a pending user message receive on a borrowed socket" {
  let helper = lifecycle_node("close_wake_receive")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let mut receive_result : Result[
    (@rmw_dds.Message, @socket.Addr),
    @errors.RosError,
  ]? = None
  @async.with_timeout(2000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        receive_result = Some(helper.participant.receive_user_message())
      }
      @async.sleep(20)
      helper.node.close()
      while receive_result is None {
        @async.sleep(1)
      }
    }
  })
  match receive_result {
    Some(Err(error)) => assert_eq(error.kind(), InvalidState)
    Some(Ok(_)) => fail("receive_user_message succeeded after node close")
    None => fail("receive_user_message did not return after node close")
  }
}

///|
async test "executor spin unblocks when a node closes with a borrowed user socket" {
  let helper = lifecycle_node("close_wake_executor")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let executor = Executor::new()
  executor.add_node(helper.node).unwrap()
  let mut spin_done = false
  let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
  @async.with_timeout(2000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      while !executor.is_running() {
        @async.sleep(1)
      }
      @async.sleep(20)
      helper.node.close()
      while !spin_done {
        @async.sleep(1)
      }
    }
  })
  match spin_result {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("executor spin succeeded after node close")
  }
}

///|
async test "take inside a callback pumps a subscription on another node" {
  let fixture = managed_node_fixture()
  defer fixture.close()
  let executor = Executor::new()
  executor.add_node(fixture.client_node).unwrap()
  executor.add_node(fixture.server_node).unwrap()
  let topic = lifecycle_topic()
  let subscription = fixture.client_node
    .create_subscription(
      topic,
      TEST_TYPE_HASH,
      fn(payload) { Ok(payload) },
      fn(_payload : Bytes) { Ok(()) },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()
  let reader_id = subscription.reader_id
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  fixture.client_node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rmw_dds.SedpQos::best_effort(),
      @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let mut taken : Result[Bytes?, @errors.RosError] = Err(
    @errors.RosError::invalid_state("cross-node take did not run"),
  )
  let mut timer_called = false
  let _timer = fixture.server_node
    .create_timer(10, async fn() {
      if !timer_called {
        timer_called = true
        taken = @rmw.Subscription::take(subscription)
        executor.shutdown()
      }
      Ok(())
    })
    .unwrap()
  let spin = ManagedSpinState::new()
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin.result = executor.spin()
        spin.done = true
      }
      wait_executor_running(executor)
      lifecycle_send_payload(
        sender,
        fixture.client_user_socket.local_addr(),
        reader_id,
        writer_id,
        1L,
        b"cross-node",
      )
      while !spin.done {
        @async.sleep(1)
      }
    }
  })
  assert_eq(spin.result, Ok(()))
  assert_eq(taken, Ok(Some(b"cross-node")))
}

///|
async test "on-demand take preserves callbacks for other subscriptions in a bundled datagram" {
  let helper = lifecycle_node("bundled_take_callbacks")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let executor = Executor::new()
  let a_payloads : Array[Bytes] = []
  let b_payloads : Array[Bytes] = []
  let mut b_holder : RosSubscriptionHandle? = None
  let mut callback_started = false
  let mut callback_done = false
  let mut taken : Result[Bytes?, @errors.RosError] = Err(
    @errors.RosError::invalid_state("bundled take did not run"),
  )
  let subscription_a = helper.node
    .create_subscription(
      topic,
      TEST_TYPE_HASH,
      fn(payload) { Ok(payload) },
      async fn(payload : Bytes) {
        a_payloads.push(payload)
        if payload == b"first" {
          let handle = match b_holder {
            Some(value) => value
            None =>
              return Err(
                @errors.RosError::invalid_state("missing second subscription"),
              )
          }
          callback_started = true
          taken = @rmw.Subscription::take(handle)
          callback_done = true
        }
        Ok(())
      },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()
  let subscription_b = helper.node
    .create_subscription(
      topic,
      TEST_TYPE_HASH,
      fn(payload) { Ok(payload) },
      fn(payload : Bytes) {
        b_payloads.push(payload)
        Ok(())
      },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()
  b_holder = Some(subscription_b)
  let reader_a = subscription_a.reader_id
  let reader_b = subscription_b.reader_id
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rmw_dds.SedpQos::best_effort(),
      @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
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
      lifecycle_send_payload(
        sender,
        helper.user_addr,
        reader_a,
        writer_id,
        1L,
        b"first",
      )
      while !callback_started {
        @async.sleep(1)
      }
      let bundled = @rmw_dds.Message::new(
        @rmw_dds.Header::new(
          lifecycle_remote_prefix(),
          @rmw_dds.VendorId::new(1, 15),
        ),
      )
      bundled.add(
        @rmw_dds.DataSubmessage::new(reader_a, writer_id, 2L, b"a-second").to_submessage(),
      )
      bundled.add(
        @rmw_dds.DataSubmessage::new(reader_b, writer_id, 1L, b"b-first").to_submessage(),
      )
      @rmw_dds.send_rtps_message(sender, bundled, helper.user_addr).unwrap()
      while !callback_done {
        @async.sleep(1)
      }
      while a_payloads.length() < 2 {
        @async.sleep(1)
      }
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
  })
  assert_eq(spin_result, Ok(()))
  assert_eq(taken, Ok(Some(b"b-first")))
  assert_eq(a_payloads.length(), 2)
  assert_eq(a_payloads[0], b"first")
  assert_eq(a_payloads[1], b"a-second")
  assert_eq(b_payloads.length(), 0)
}

///|

///|
async test "bundled datagram delivers taken payload once and suppresses the other callback" {
  let helper = lifecycle_node("bundled_take_suppresses_callback")
  defer {
    helper.node.close()
    helper.user_socket.close()
    helper.discovery_socket.close()
  }
  let topic = lifecycle_topic()
  let executor = Executor::new()
  let a_payloads : Array[Bytes] = []
  let b_payloads : Array[Bytes] = []
  let mut b_holder : RosSubscriptionHandle? = None
  let mut callback_done = false
  let mut taken : Result[Bytes?, @errors.RosError] = Err(
    @errors.RosError::invalid_state("bundled take did not run"),
  )
  let subscription_a = helper.node
    .create_subscription(
      topic,
      TEST_TYPE_HASH,
      fn(payload) { Ok(payload) },
      async fn(payload : Bytes) {
        a_payloads.push(payload)
        if payload == b"a" {
          let handle = match b_holder {
            Some(value) => value
            None =>
              return Err(
                @errors.RosError::invalid_state("missing second subscription"),
              )
          }
          taken = @rmw.Subscription::take(handle)
          callback_done = true
        }
        Ok(())
      },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()
  let subscription_b = helper.node
    .create_subscription(
      topic,
      TEST_TYPE_HASH,
      fn(payload) { Ok(payload) },
      fn(payload : Bytes) {
        b_payloads.push(payload)
        Ok(())
      },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()
  b_holder = Some(subscription_b)
  let reader_a = subscription_a.reader_id
  let reader_b = subscription_b.reader_id
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  helper.node
  .add_publication(
    lifecycle_remote_publication(
      topic,
      @rmw_dds.SedpQos::best_effort(),
      @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
    ),
  )
  .unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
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
      let bundled = @rmw_dds.Message::new(
        @rmw_dds.Header::new(
          lifecycle_remote_prefix(),
          @rmw_dds.VendorId::new(1, 15),
        ),
      )
      bundled.add(
        @rmw_dds.DataSubmessage::new(reader_a, writer_id, 1L, b"a").to_submessage(),
      )
      bundled.add(
        @rmw_dds.DataSubmessage::new(reader_b, writer_id, 1L, b"b").to_submessage(),
      )
      @rmw_dds.send_rtps_message(sender, bundled, helper.user_addr).unwrap()
      while !callback_done {
        @async.sleep(1)
      }
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
  })
  assert_eq(spin_result, Ok(()))
  assert_eq(taken, Ok(Some(b"b")))
  assert_eq(a_payloads.length(), 1)
  assert_eq(a_payloads[0], b"a")
  assert_eq(b_payloads.length(), 0)
}

///|
async test "stray datagram for a lazy service does not stall executor spin" {
  let fixture = managed_node_fixture()
  defer fixture.close()
  let executor = Executor::new()
  executor.add_node(fixture.client_node).unwrap()
  executor.add_node(fixture.server_node).unwrap()
  let service_type = managed_add_service_type("/early_service")
  let service = service_type.service()
  let client = fixture.client_node
    .create_service_client_for(service_type, timeout_ms=3000)
    .unwrap()
  let server = fixture.server_node
    .create_service_server_for(service_type, timeout_ms=3000)
    .unwrap()
  let request_topic = service.dds_request_name()
  let mut client_writer_id : @rmw_dds.EntityId? = None
  for endpoint in fixture.client_node.middleware.participant().local_endpoints() {
    if endpoint.topic_name() == request_topic && endpoint.kind() == Publication {
      client_writer_id = Some(endpoint.endpoint_guid().entity_id())
    }
  }
  let mut server_reader_id : @rmw_dds.EntityId? = None
  for endpoint in fixture.server_node.middleware.participant().local_endpoints() {
    if endpoint.topic_name() == request_topic && endpoint.kind() == Subscription {
      server_reader_id = Some(endpoint.endpoint_guid().entity_id())
    }
  }
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let client_prefix = fixture.client_node.middleware
    .participant()
    .local_participant_guid()
    .prefix()
  let stray = @rmw_dds.DataSubmessage::new(
    server_reader_id.unwrap(),
    client_writer_id.unwrap(),
    1L,
    b"early-request",
  ).to_message(client_prefix, @rmw_dds.VendorId::new(1, 15))
  @rmw_dds.send_rtps_message(
    sender,
    stray,
    fixture.server_user_socket.local_addr(),
  ).unwrap()
  let mut taken : Result[(Bytes, @rmw.RequestToken)?, @errors.RosError]? = None
  let mut spin_done = false
  let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
  @async.with_timeout(5000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      while !executor.is_running() {
        @async.sleep(1)
      }
      while taken is None {
        match server.take_request() {
          Ok(Some(value)) => taken = Some(Ok(Some(value)))
          Ok(None) => @async.sleep(5)
          Err(message) => taken = Some(Err(message))
        }
      }
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
  })
  match taken {
    Some(Ok(Some((payload, _)))) => assert_eq(payload, b"early-request")
    Some(Ok(None)) => fail("lazy service did not retain the stray request")
    Some(Err(error)) => fail("lazy service take failed: " + error.to_string())
    None => fail("lazy service take did not run")
  }
  assert_eq(spin_result, Ok(()))
  client.close().unwrap()
  server.close().unwrap()
}
