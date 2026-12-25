///|
async test "executor delivers pub/sub across nodes and multiple subscriptions" {
  @async.with_timeout(10000, async fn() {
    let talker = test_node(10U, "/executor", "talker")
    let listener = test_node(10U, "/executor", "listener")
    let topic = @ros_types.RosTopic::from_name(
      "/chatter", "std_msgs", "msg", "String",
    ).unwrap()
    let publisher = talker
      .create_publisher(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let received_a : Array[Bytes] = []
    let received_b : Array[Bytes] = []
    let executor = Executor::new()
    executor.add_node(talker).unwrap()
    executor.add_node(listener).unwrap()
    let subscription_a = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(payload : Bytes) {
          received_a.push(payload)
          Ok(())
        },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let subscription_b = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(payload : Bytes) {
          received_b.push(payload)
          Ok(())
        },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      assert_true(
        test_wait_until(fn() {
          publisher.subscriber_count() > 0 &&
          test_subscription_matched(subscription_a) &&
          test_subscription_matched(subscription_b)
        }),
      )
      publisher.publish(b"hello").unwrap()
      assert_true(
        test_wait_until(fn() {
          received_a.length() > 0 && received_b.length() > 0
        }),
      )
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_eq(received_a, [b"hello"])
    assert_eq(received_b, [b"hello"])
    ignore(talker.dispose_and_close())
    ignore(listener.dispose_and_close())
  })
}

///|
async test "executor timer callback can take directly from a subscription" {
  @async.with_timeout(10000, async fn() {
    let talker = test_node(11U, "/executor_take", "talker")
    let listener = test_node(11U, "/executor_take", "listener")
    let topic = @ros_types.RosTopic::from_name(
      "/take_chatter", "std_msgs", "msg", "String",
    ).unwrap()
    let publisher = talker
      .create_publisher(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let subscription = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(_payload : Bytes) { Ok(()) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let executor = Executor::new()
    executor.add_node(talker).unwrap()
    executor.add_node(listener).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut taken : Result[Bytes?, @errors.RosError] = Ok(None)
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      assert_true(
        test_wait_until(fn() {
          publisher.subscriber_count() > 0 &&
          test_subscription_matched(subscription)
        }),
      )
      ignore(
        listener
        .create_timer(1, async fn() {
          publisher.publish(b"taken").unwrap()
          taken = subscription.take()
          executor.shutdown()
          Ok(())
        })
        .unwrap(),
      )
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_eq(taken, Ok(Some(b"taken")))
    ignore(talker.dispose_and_close())
    ignore(listener.dispose_and_close())
  })
}

///|
async test "async take receives samples while the executor is spinning" {
  @async.with_timeout(10000, async fn() {
    let talker = test_node(15U, "/executor_direct_take", "talker")
    let listener = test_node(15U, "/executor_direct_take", "listener")
    let topic = @ros_types.RosTopic::from_name(
      "/direct_take_chatter", "std_msgs", "msg", "String",
    ).unwrap()
    let publisher = talker
      .create_publisher(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let mut callback_runs = 0
    let subscription = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(_payload : Bytes) {
          callback_runs += 1
          Ok(())
        },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let executor = Executor::new()
    executor.add_node(talker).unwrap()
    executor.add_node(listener).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut taken : Result[Bytes?, @errors.RosError] = Ok(None)
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      assert_true(
        test_wait_until(fn() {
          publisher.subscriber_count() > 0 &&
          test_subscription_matched(subscription)
        }),
      )
      group.spawn_bg() <| () => { taken = subscription.take() }
      @async.sleep(10)
      publisher.publish(b"direct").unwrap()
      while taken is Ok(None) {
        @async.sleep(1)
      }
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_eq(taken, Ok(Some(b"direct")))
    assert_eq(callback_runs, 0)
    ignore(talker.dispose_and_close())
    ignore(listener.dispose_and_close())
  })
}

///|
async test "executor runs user timers on deadline and shutdown from a timer" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(12U, "/executor_timer", "node")
    let executor = Executor::new()
    executor.add_node(node).unwrap()
    let mut count = 0
    let timer = node
      .create_timer(10, fn() {
        count += 1
        if count >= 3 {
          executor.shutdown()
        }
        Ok(())
      })
      .unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_eq(count, 3)
    assert_true(timer.cancel() is Ok(_))
    ignore(node.dispose_and_close())
  })
}

///|
async test "node close wakes a blocked subscription take and ends the executor" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(13U, "/executor_close", "node")
    let topic = @ros_types.RosTopic::from_name(
      "/close_chatter", "std_msgs", "msg", "String",
    ).unwrap()
    let subscription = node
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(_payload : Bytes) { Ok(()) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let executor = Executor::new()
    executor.add_node(node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut take_result : Result[Bytes?, @errors.RosError] = Ok(None)
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      group.spawn_bg() <| () => { take_result = subscription.take() }
      @async.sleep(20)
      ignore(node.dispose_and_close())
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    match take_result {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("the blocked subscription take must fail after close")
    }
  })
}

///|
async test "executor propagates subscription callback errors" {
  @async.with_timeout(10000, async fn() {
    let talker = test_node(14U, "/executor_error", "talker")
    let listener = test_node(14U, "/executor_error", "listener")
    let topic = @ros_types.RosTopic::from_name(
      "/error_chatter", "std_msgs", "msg", "String",
    ).unwrap()
    let publisher = talker
      .create_publisher(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let subscription = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(_payload : Bytes) {
          Err(@errors.RosError::io("subscription callback failure"))
        },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let executor = Executor::new()
    executor.add_node(talker).unwrap()
    executor.add_node(listener).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      assert_true(
        test_wait_until(fn() {
          publisher.subscriber_count() > 0 &&
          test_subscription_matched(subscription)
        }),
      )
      publisher.publish(b"error").unwrap()
      while !spin_done {
        @async.sleep(1)
      }
    }
    match spin_result {
      Err(error) => {
        assert_eq(error.kind(), Io)
        assert_eq(error.message(), "subscription callback failure")
      }
      Ok(_) => fail("the subscription callback error must propagate")
    }
    ignore(talker.dispose_and_close())
    ignore(listener.dispose_and_close())
  })
}

///|
async test "executor detaches nodes and restarts drivers on a later spin" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(16U, "/executor_respin", "node")
    let first = Executor::new()
    first.add_node(node).unwrap()
    let second = Executor::new()
    let mut first_done = false
    let mut first_result : Result[Unit, @errors.RosError] = Ok(())
    let mut second_done = false
    let mut second_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        first_result = first.spin()
        first_done = true
      }
      test_wait_executor_running(first)
      first.shutdown()
      while !first_done {
        @async.sleep(1)
      }
      second.add_node(node).unwrap()
      group.spawn_bg(no_wait=true) <| () => {
        second_result = second.spin()
        second_done = true
      }
      test_wait_executor_running(second)
      second.shutdown()
      while !second_done {
        @async.sleep(1)
      }
    }
    assert_eq(first_result, Ok(()))
    assert_eq(second_result, Ok(()))
    ignore(node.dispose_and_close())
  })
}
