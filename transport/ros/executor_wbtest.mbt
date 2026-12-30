///|
async test "executor delivers pub/sub across nodes and multiple subscriptions" {
  @async.with_timeout(10000, async fn() {
    let talker = test_node(10U, "/executor", "talker")
    let listener = test_node(10U, "/executor", "listener")
    let topic = @ros_endpoints.RosTopic::from_name(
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
          publisher.subscriber_count().unwrap() >= 2 &&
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
    ignore(talker.close())
    ignore(listener.close())
  })
}

///|
async test "executor processes a sample that arrives during a callback pass" {
  @async.with_timeout(20000, async fn() {
    let talker = test_node(55U, "/executor_late_sample", "talker")
    let listener = test_node(55U, "/executor_late_sample", "listener")
    let topic_a = @ros_endpoints.RosTopic::from_name(
      "/late_chatter_a", "std_msgs", "msg", "String",
    ).unwrap()
    let topic_b = @ros_endpoints.RosTopic::from_name(
      "/late_chatter_b", "std_msgs", "msg", "String",
    ).unwrap()
    let publisher_a = talker
      .create_publisher(
        topic_a,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let publisher_b = talker
      .create_publisher(
        topic_b,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let mut blocking_started = false
    let mut release_blocking = false
    let mut blocking_finished = false
    let received : Array[Bytes] = []
    let subscription_a = listener
      .create_subscription(
        topic_a,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(payload : Bytes) {
          received.push(payload)
          Ok(())
        },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let subscription_b = listener
      .create_subscription(
        topic_b,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        async fn(_payload : Bytes) {
          blocking_started = true
          while !release_blocking {
            @async.sleep(1)
          }
          blocking_finished = true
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
    let mut stop_drivers = false
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        @async.with_task_group() <| driver_group => {
          spawn_node_driver(talker, driver_group)
          spawn_node_driver(listener, driver_group)
          while !stop_drivers {
            @async.sleep(1)
          }
        }
      }
      let ready_deadline = @async.now() + 5000L
      while !(talker.participant.is_driver_running() &&
            listener.participant.is_driver_running()) &&
            @async.now() < ready_deadline {
        @async.sleep(1)
      }
      assert_true(talker.participant.is_driver_running())
      assert_true(listener.participant.is_driver_running())
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      assert_true(
        test_wait_until(fn() {
          publisher_a.subscriber_count().unwrap() > 0 &&
          publisher_b.subscriber_count().unwrap() > 0 &&
          test_subscription_matched(subscription_a) &&
          test_subscription_matched(subscription_b)
        }),
      )
      publisher_b.publish(b"blocks").unwrap()
      assert_true(test_wait_until(fn() { blocking_started }))
      publisher_a.publish(b"late").unwrap()
      assert_true(
        test_wait_until(fn() {
          subscription_a.state.handle.queue_length() is Ok(n) && n >= 1
        }),
      )
      stop_drivers = true
      assert_true(
        test_wait_until(fn() {
          talker.participant.driver_state() == Stopped &&
          listener.participant.driver_state() == Stopped
        }),
      )
      release_blocking = true
      assert_true(
        test_wait_until_with_timeout(
          fn() { received.length() > 0 && blocking_finished },
          8000,
        ),
      )
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_eq(received, [b"late"])
    ignore(talker.close())
    ignore(listener.close())
  })
}

///|
async test "executor timer callback can take directly from a subscription" {
  @async.with_timeout(10000, async fn() {
    let talker = test_node(11U, "/executor_take", "talker")
    let listener = test_node(11U, "/executor_take", "listener")
    let topic = @ros_endpoints.RosTopic::from_name(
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
          publisher.subscriber_count().unwrap() > 0 &&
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
    ignore(talker.close())
    ignore(listener.close())
  })
}

///|
async test "async take receives samples while the executor is spinning" {
  @async.with_timeout(10000, async fn() {
    let talker = test_node(15U, "/executor_direct_take", "talker")
    let listener = test_node(15U, "/executor_direct_take", "listener")
    let topic = @ros_endpoints.RosTopic::from_name(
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
          publisher.subscriber_count().unwrap() > 0 &&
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
    ignore(talker.close())
    ignore(listener.close())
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
    ignore(node.close())
  })
}

///|
async test "node close wakes a blocked subscription take and ends the executor" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(13U, "/executor_close", "node")
    let topic = @ros_endpoints.RosTopic::from_name(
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
      ignore(node.close())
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
async test "executor records subscription callback errors and keeps spinning" {
  @async.with_timeout(10000, async fn() {
    let talker = test_node(14U, "/executor_error", "talker")
    let listener = test_node(14U, "/executor_error", "listener")
    let topic = @ros_endpoints.RosTopic::from_name(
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
          publisher.subscriber_count().unwrap() > 0 &&
          test_subscription_matched(subscription)
        }),
      )
      publisher.publish(b"error").unwrap()
      let deadline = @async.now() + 5000L
      let mut errors : Array[CallbackError] = []
      while @async.now() < deadline && errors.length() == 0 {
        errors = executor.take_callback_errors()
        if errors.length() == 0 {
          @async.sleep(1)
        }
      }
      assert_eq(errors.length(), 1)
      assert_eq(errors[0].source(), Subscription("/error_chatter"))
      assert_eq(errors[0].node_namespace(), "/executor_error")
      assert_eq(errors[0].node_name(), "listener")
      assert_eq(errors[0].error().kind(), Io)
      assert_eq(errors[0].error().message(), "subscription callback failure")
      assert_true(executor.is_running())
      assert_true(!spin_done)
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    ignore(talker.close())
    ignore(listener.close())
  })
}

///|
async test "executor stops on callback errors when configured to stop" {
  @async.with_timeout(10000, async fn() {
    let talker = test_node(19U, "/executor_error_stop", "talker")
    let listener = test_node(19U, "/executor_error_stop", "listener")
    let topic = @ros_endpoints.RosTopic::from_name(
      "/error_stop_chatter", "std_msgs", "msg", "String",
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
    executor.set_callback_error_policy(Stop)
    assert_eq(executor.callback_error_policy(), Stop)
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
          publisher.subscriber_count().unwrap() > 0 &&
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
      Ok(_) => fail("the subscription callback error must stop the executor")
    }
    let errors = executor.take_callback_errors()
    assert_eq(errors.length(), 1)
    assert_eq(errors[0].source(), Subscription("/error_stop_chatter"))
    ignore(talker.close())
    ignore(listener.close())
  })
}

///|
async test "executor records timer callback errors and keeps the timer active" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(26U, "/executor_timer_error", "node")
    let executor = Executor::new()
    executor.add_node(node).unwrap()
    let mut runs = 0
    let timer = node
      .create_timer(10, fn() {
        runs += 1
        Err(@errors.RosError::io("timer callback failure"))
      })
      .unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let deadline = @async.now() + 5000L
      let mut errors : Array[CallbackError] = []
      while @async.now() < deadline && errors.length() == 0 {
        errors = executor.take_callback_errors()
        if errors.length() == 0 {
          @async.sleep(1)
        }
      }
      assert_true(errors.length() > 0)
      assert_eq(errors[0].source(), Timer(10))
      assert_eq(errors[0].error().kind(), Io)
      assert_true(timer.is_active())
      assert_true(executor.is_running())
      let runs_before = runs
      assert_true(test_wait_until(fn() { runs > runs_before }))
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    ignore(node.close())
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
    ignore(node.close())
  })
}

///|
async test "executor reports running only after every participant driver runs" {
  @async.with_timeout(10000, async fn() {
    let first = test_node(17U, "/executor_ready", "first")
    let second = test_node(17U, "/executor_ready", "second")
    let executor = Executor::new()
    executor.add_node(first).unwrap()
    executor.add_node(second).unwrap()
    assert_true(!executor.is_running())
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      while !executor.is_running() {
        @async.pause()
      }
      assert_true(first.participant.is_driver_running())
      assert_true(second.participant.is_driver_running())
      executor.shutdown()
      while !spin_done {
        @async.pause()
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_true(!executor.is_running())
    ignore(first.close())
    ignore(second.close())
  })
}

///|
async test "parameter wait right after executor becomes ready is not InvalidState" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(18U, "/executor_parameter_ready", "node")
    let client = node
      .create_parameter_client(
        "/executor_parameter_ready/target",
        timeout_ms=50,
      )
      .unwrap()
    let executor = Executor::new()
    executor.add_node(node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut operation_result : Result[
      Array[@rcl_interfaces.RosParameterValue],
      @errors.RosError,
    ] = Ok([])
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      while !executor.is_running() {
        @async.pause()
      }
      operation_result = client.get_parameters(["answer"])
      executor.shutdown()
      while !spin_done {
        @async.pause()
      }
    }
    assert_eq(spin_result, Ok(()))
    match operation_result {
      Err(error) => assert_eq(error.kind(), Timeout)
      Ok(_) => fail("the parameter wait must time out without a server")
    }
    ignore(client.close())
    ignore(node.close())
  })
}

///|
async test "executor pass bounds samples per subscription and reports remaining work" {
  @async.with_timeout(30000, async fn() {
    let talker = test_node(50U, "/executor_fair", "talker")
    let listener = test_node(50U, "/executor_fair", "listener")
    let topic = @ros_endpoints.RosTopic::from_name(
      "/fair_chatter", "std_msgs", "msg", "String",
    ).unwrap()
    let publisher = talker
      .create_publisher(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=64),
      )
      .unwrap()
    let mut count_a = 0
    let mut count_b = 0
    let subscription_a = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(_payload : Bytes) {
          count_a += 1
          Ok(())
        },
        qos=@rmw.Qos::reliable(depth=64),
      )
      .unwrap()
    let subscription_b = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(_payload : Bytes) {
          count_b += 1
          Ok(())
        },
        qos=@rmw.Qos::reliable(depth=64),
      )
      .unwrap()
    let executor = Executor::new()
    executor.add_node(talker).unwrap()
    executor.add_node(listener).unwrap()
    @async.with_task_group() <| group => {
      spawn_node_driver(talker, group)
      spawn_node_driver(listener, group)
      assert_true(
        test_wait_until_with_timeout(
          fn() {
            publisher.subscriber_count().unwrap() >= 2 &&
            test_subscription_matched(subscription_a) &&
            test_subscription_matched(subscription_b)
          },
          15000,
        ),
      )
      for _ in 0..<20 {
        publisher.publish(b"fair").unwrap()
      }
      assert_true(
        test_wait_until_with_timeout(
          fn() {
            let a = subscription_a.state.handle.queue_length() is Ok(n) &&
              n >= 20
            let b = subscription_b.state.handle.queue_length() is Ok(n) &&
              n >= 20
            a && b
          },
          15000,
        ),
      )
      let more = executor.process_ready().unwrap()
      assert_true(more)
      assert_eq(count_a, EXECUTOR_SAMPLES_PER_SUBSCRIPTION)
      assert_eq(count_b, EXECUTOR_SAMPLES_PER_SUBSCRIPTION)
      assert_eq(subscription_a.state.handle.queue_length().unwrap(), 12)
      assert_eq(subscription_b.state.handle.queue_length().unwrap(), 12)
      assert_true(executor.process_ready().unwrap())
      assert_eq(count_a, 16)
      assert_eq(count_b, 16)
      assert_eq(subscription_a.state.handle.queue_length().unwrap(), 4)
      assert_eq(subscription_b.state.handle.queue_length().unwrap(), 4)
      assert_true(!executor.process_ready().unwrap())
      assert_eq(count_a, 20)
      assert_eq(count_b, 20)
      assert_eq(subscription_a.state.handle.queue_length().unwrap(), 0)
      assert_eq(subscription_b.state.handle.queue_length().unwrap(), 0)
    }
    ignore(talker.close())
    ignore(listener.close())
  })
}

///|
async test "executor runs due timers before draining subscriptions" {
  @async.with_timeout(15000, async fn() {
    let talker = test_node(51U, "/executor_timer_order", "talker")
    let listener = test_node(51U, "/executor_timer_order", "listener")
    let topic = @ros_endpoints.RosTopic::from_name(
      "/timer_order_chatter", "std_msgs", "msg", "String",
    ).unwrap()
    let publisher = talker
      .create_publisher(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=64),
      )
      .unwrap()
    let events : Array[String] = []
    let subscription = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(_payload : Bytes) {
          events.push("subscription")
          Ok(())
        },
        qos=@rmw.Qos::reliable(depth=64),
      )
      .unwrap()
    let timer = listener
      .create_timer(1, fn() {
        events.push("timer")
        Ok(())
      })
      .unwrap()
    let executor = Executor::new()
    executor.add_node(talker).unwrap()
    executor.add_node(listener).unwrap()
    @async.with_task_group() <| group => {
      spawn_node_driver(talker, group)
      spawn_node_driver(listener, group)
      assert_true(
        test_wait_until(fn() {
          publisher.subscriber_count().unwrap() > 0 &&
          test_subscription_matched(subscription)
        }),
      )
      publisher.publish(b"ordered").unwrap()
      assert_true(
        test_wait_until(fn() {
          subscription.state.handle.queue_length() is Ok(n) && n >= 1
        }),
      )
      @async.sleep(5)
      assert_true(!executor.process_ready().unwrap())
      assert_true(events.length() >= 2)
      assert_eq(events[0], "timer")
      assert_eq(events[1], "subscription")
      assert_eq(events.filter(fn(event) { event == "timer" }).length(), 1)
    }
    ignore(timer.cancel())
    ignore(talker.close())
    ignore(listener.close())
  })
}

///|
test "executor timer deadline is anchored and skips missed ticks" {
  assert_eq(executor_next_timer_deadline(1000L, 10, 1005L), 1010L)
  assert_eq(executor_next_timer_deadline(1000L, 10, 1010L), 1020L)
  assert_eq(executor_next_timer_deadline(1000L, 10, 1011L), 1020L)
  assert_eq(executor_next_timer_deadline(1000L, 10, 1035L), 1040L)
  assert_eq(executor_next_timer_deadline(1000L, 10, 1039L), 1040L)
  assert_eq(executor_next_timer_deadline(1000L, 10, 1040L), 1050L)
  assert_eq(executor_next_timer_deadline(1000L, 10, 0L), 1010L)
}

///|
async test "executor shutdown cancels a slow callback" {
  @async.with_timeout(15000, async fn() {
    let talker = test_node(52U, "/executor_slow", "talker")
    let listener = test_node(52U, "/executor_slow", "listener")
    let topic = @ros_endpoints.RosTopic::from_name(
      "/slow_chatter", "std_msgs", "msg", "String",
    ).unwrap()
    let publisher = talker
      .create_publisher(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let mut started = false
    let mut finished = false
    let subscription = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        async fn(_payload : Bytes) {
          started = true
          @async.sleep(5000)
          finished = true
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
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      assert_true(
        test_wait_until(fn() {
          publisher.subscriber_count().unwrap() > 0 &&
          test_subscription_matched(subscription)
        }),
      )
      publisher.publish(b"slow").unwrap()
      assert_true(test_wait_until(fn() { started }))
      let shutdown_started = @async.now()
      executor.shutdown()
      let deadline = @async.now() + 3000L
      while !spin_done && @async.now() < deadline {
        @async.sleep(1)
      }
      assert_true(spin_done)
      assert_true(@async.now() - shutdown_started < 3000L)
    }
    assert_eq(spin_result, Ok(()))
    assert_true(!finished)
    ignore(talker.close())
    ignore(listener.close())
  })
}

///|
async test "executor callback can opt out of shutdown cancellation" {
  @async.with_timeout(15000, async fn() {
    let talker = test_node(56U, "/executor_protected", "talker")
    let listener = test_node(56U, "/executor_protected", "listener")
    let topic = @ros_endpoints.RosTopic::from_name(
      "/protected_chatter", "std_msgs", "msg", "String",
    ).unwrap()
    let publisher = talker
      .create_publisher(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let mut protected_started = false
    let mut release_cleanup = false
    let mut finished = false
    let subscription = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        async fn(_payload : Bytes) {
          @async.protect_from_cancel(async fn() {
            protected_started = true
            while !release_cleanup {
              @async.sleep(1)
            }
            finished = true
          })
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
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      assert_true(
        test_wait_until(fn() {
          publisher.subscriber_count().unwrap() > 0 &&
          test_subscription_matched(subscription)
        }),
      )
      publisher.publish(b"protect").unwrap()
      assert_true(test_wait_until(fn() { protected_started }))
      executor.shutdown()
      @async.sleep(50)
      assert_true(!finished)
      assert_true(!spin_done)
      release_cleanup = true
      let deadline = @async.now() + 3000L
      while !spin_done && @async.now() < deadline {
        @async.sleep(1)
      }
      assert_true(spin_done)
      assert_true(finished)
    }
    assert_eq(spin_result, Ok(()))
    ignore(talker.close())
    ignore(listener.close())
  })
}

///|
async test "executor readiness waits on driver state changes" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(53U, "/executor_event_ready", "node")
    let executor = Executor::new()
    executor.add_node(node).unwrap()
    match executor.ensure_drivers_running() {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("readiness without a driver must fail")
    }
    @async.with_task_group() <| group => {
      spawn_node_driver(node, group)
      assert_eq(node.participant.driver_state(), Spawned)
      match executor.ensure_drivers_running() {
        Ok(_) => ()
        Err(error) => fail("readiness failed: " + error.to_string())
      }
      assert_true(node.participant.is_driver_running())
    }
    assert_eq(node.participant.driver_state(), Stopped)
    match executor.ensure_drivers_running() {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("readiness after a driver stops must fail")
    }
    ignore(node.participant.close())
    match executor.ensure_drivers_running() {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("readiness with a closed participant must fail")
    }
    ignore(node.close())
    executor.shutdown()
    match executor.ensure_drivers_running() {
      Ok(_) => ()
      Err(error) =>
        fail("readiness after shutdown must succeed: " + error.to_string())
    }
  })
}

///|
async test "executor spin fails when an open node's participant is closed" {
  @async.with_timeout(5000, async fn() {
    let node = test_node(54U, "/executor_closed_participant", "node")
    let executor = Executor::new()
    executor.add_node(node).unwrap()
    ignore(node.participant.close())
    match executor.spin() {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("spin must fail when a node's participant is closed")
    }
    ignore(node.close())
  })
}

///|
async test "cancelled subscription leaves the executor scan and the rest keeps working" {
  @async.with_timeout(10000, async fn() {
    let talker = test_node(63U, "/executor_cancel_scan", "talker")
    let listener = test_node(63U, "/executor_cancel_scan", "listener")
    let topic = @ros_endpoints.RosTopic::from_name(
      "/cancel_scan_chatter", "std_msgs", "msg", "String",
    ).unwrap()
    let publisher = talker
      .create_publisher(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let mut cancelled_runs = 0
    let mut live_runs = 0
    let cancelled = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(_payload : Bytes) {
          cancelled_runs += 1
          Ok(())
        },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let live = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(_payload : Bytes) {
          live_runs += 1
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
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      assert_true(
        test_wait_until(fn() {
          publisher.subscriber_count().unwrap() >= 2 &&
          test_subscription_matched(cancelled) &&
          test_subscription_matched(live)
        }),
      )
      assert_eq(listener.subscriptions.length(), 2)
      publisher.publish(b"first").unwrap()
      assert_true(
        test_wait_until(fn() { cancelled_runs >= 1 && live_runs >= 1 }),
      )
      assert_eq(cancelled.cancel(), Ok(()))
      assert_eq(listener.subscriptions.length(), 1)
      publisher.publish(b"second").unwrap()
      assert_true(test_wait_until(fn() { live_runs >= 2 }))
      assert_eq(cancelled_runs, 1)
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_eq(listener.subscriptions.length(), 1)
    ignore(talker.close())
    ignore(listener.close())
  })
}

///|
async test "executor reset allows reuse after shutdown" {
  @async.with_timeout(15000, async fn() {
    let node = test_node(64U, "/executor_reset_reuse", "node")
    let executor = Executor::new()
    let mut ticks = 0
    let timer = node
      .create_timer(10, fn() {
        ticks += 1
        Ok(())
      })
      .unwrap()
    executor.add_node(node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      assert_true(test_wait_until(fn() { ticks >= 1 }))
      match executor.reset() {
        Err(error) => assert_eq(error.kind(), InvalidState)
        Ok(_) => fail("reset while spinning must fail")
      }
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
      assert_eq(spin_result, Ok(()))
      match executor.add_node(node) {
        Err(error) => assert_eq(error.kind(), InvalidState)
        Ok(_) => fail("add_node after shutdown must fail before reset")
      }
      assert_eq(executor.reset(), Ok(()))
      executor.add_node(node).unwrap()
      let ticks_before = ticks
      spin_done = false
      spin_result = Ok(())
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      assert_true(test_wait_until(fn() { ticks > ticks_before }))
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
      assert_eq(spin_result, Ok(()))
      assert_eq(executor.reset(), Ok(()))
    }
    assert_eq(spin_result, Ok(()))
    assert_true(ticks >= 2)
    ignore(timer.cancel())
    ignore(node.close())
  })
}

///|
async test "executor reset releases nodes attached without a shutdown" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(65U, "/executor_reset_detach", "node")
    let executor = Executor::new()
    executor.add_node(node).unwrap()
    match executor.add_node(node) {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("the node must already be attached")
    }
    assert_eq(executor.reset(), Ok(()))
    executor.add_node(node).unwrap()
    assert_eq(executor.reset(), Ok(()))
    ignore(node.close())
  })
}

///|
test "executor handler registration rejects spinning, shutdown, and empty names" {
  let executor = Executor::new()
  let handler = RosExecutorHandler::new("test-handler", fn() { Ok(false) })
  assert_eq(handler.name(), "test-handler")
  match executor.add_handler(RosExecutorHandler::new("", fn() { Ok(false) })) {
    Ok(_) => fail("an empty handler name must be rejected")
    Err(error) => assert_eq(error.kind(), InvalidArgument)
  }
  assert_eq(executor.add_handler(handler), Ok(()))
  executor.shutdown()
  match
    executor.add_handler(RosExecutorHandler::new("late", fn() { Ok(false) })) {
    Ok(_) => fail("a handler must not be added after shutdown")
    Err(error) => assert_eq(error.kind(), InvalidState)
  }
  assert_eq(executor.reset(), Ok(()))
  assert_eq(
    executor.add_handler(RosExecutorHandler::new("late", fn() { Ok(false) })),
    Ok(()),
  )
}

///|
async test "executor polls a registered handler and records its error" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(70U, "/executor_handler", "node")
    let executor = Executor::new()
    executor.add_node(node).unwrap()
    let mut runs = 0
    executor
    .add_handler(
      RosExecutorHandler::new("test-handler", fn() {
        runs += 1
        if runs == 1 {
          Ok(true)
        } else if runs == 2 {
          Err(@errors.RosError::io("handler failure"))
        } else {
          Ok(false)
        }
      }),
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
      let deadline = @async.now() + 5000L
      let mut errors : Array[CallbackError] = []
      while @async.now() < deadline && errors.length() == 0 {
        errors = executor.take_callback_errors()
        if errors.length() == 0 {
          @async.sleep(1)
        }
      }
      assert_eq(errors.length(), 1)
      assert_eq(errors[0].source(), Handler("test-handler"))
      assert_eq(errors[0].node_namespace(), "")
      assert_eq(errors[0].node_name(), "")
      assert_eq(errors[0].error().kind(), Io)
      assert_eq(errors[0].error().message(), "handler failure")
      assert_eq(runs, 2)
      assert_true(executor.is_running())
      assert_true(!spin_done)
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    ignore(node.close())
  })
}

///|
async test "executor service handler serves a request" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(71U, "/executor_service_handler", "server")
    let client_node = test_node(71U, "/executor_service_handler", "client")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let server = server_node.create_service_server_for(service_type).unwrap()
    executor
    .add_service_handler(server, service_type, fn(request) {
      Ok({ sum: request.a + request.b, })
    })
    .unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut response_result : Result[TestAddTwoIntsResponse, @errors.RosError] = Err(
      @errors.RosError::invalid_state("the service call did not run"),
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let client = client_node.create_service_client_for(service_type).unwrap()
      response_result = client.call(service_type, { a: 2L, b: 3L, })
      assert_eq(client.close(), Ok(()))
      assert_eq(server.close(), Ok(()))
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_eq(response_result, Ok({ sum: 5L, }))
    assert_eq(executor.take_callback_errors().length(), 0)
    ignore(server_node.close())
    ignore(client_node.close())
  })
}

///|
async test "RosNodePublisher::publish_view delivers the same payload as publish" {
  @async.with_timeout(10000, async fn() {
    let talker = test_node(70U, "/publish_view", "talker")
    let listener = test_node(70U, "/publish_view", "listener")
    let topic = @ros_endpoints.RosTopic::from_name(
      "/publish_view_chatter", "std_msgs", "msg", "String",
    ).unwrap()
    let publisher = talker
      .create_publisher(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        qos=@rmw.Qos::reliable(depth=4),
      )
      .unwrap()
    let received : Array[Bytes] = []
    let executor = Executor::new()
    executor.add_node(talker).unwrap()
    executor.add_node(listener).unwrap()
    let subscription = listener
      .create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload : Bytes) { Ok(payload) },
        fn(payload : Bytes) {
          received.push(payload)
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
          publisher.subscriber_count().unwrap() >= 1 &&
          test_subscription_matched(subscription)
        }),
      )
      publisher.publish(b"hello").unwrap()
      let backing = b"\x00\x00view payload"
      publisher
      .publish_view(backing.exact_view(start=2, end=backing.length()))
      .unwrap()
      assert_true(test_wait_until(fn() { received.length() >= 2 }))
      assert_eq(publisher.cancel(), Ok(()))
      match publisher.publish_view(b"inactive") {
        Ok(_) => fail("publish_view on a cancelled publisher must fail")
        Err(error) => assert_eq(error.kind(), InvalidState)
      }
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_eq(received, [b"hello", b"view payload"])
    ignore(talker.close())
    ignore(listener.close())
  })
}

///|
async test "executor service handler errors reach callback errors" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(
      72U, "/executor_service_handler_error", "server",
    )
    let client_node = test_node(
      72U, "/executor_service_handler_error", "client",
    )
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let server = server_node.create_service_server_for(service_type).unwrap()
    executor
    .add_service_handler(server, service_type, fn(_request) {
      Err(@errors.RosError::io("service handler failure"))
    })
    .unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut response_result : Result[TestAddTwoIntsResponse, @errors.RosError] = Err(
      @errors.RosError::invalid_state("the service call did not run"),
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let client = client_node
        .create_service_client_for(service_type, timeout_ms=300)
        .unwrap()
      response_result = client.call(service_type, { a: 2L, b: 3L, })
      let deadline = @async.now() + 5000L
      let mut errors : Array[CallbackError] = []
      while @async.now() < deadline && errors.length() == 0 {
        errors = executor.take_callback_errors()
        if errors.length() == 0 {
          @async.sleep(1)
        }
      }
      assert_eq(errors.length(), 1)
      assert_eq(errors[0].source(), Service("/add_two_ints"))
      assert_eq(errors[0].node_namespace(), "/executor_service_handler_error")
      assert_eq(errors[0].node_name(), "server")
      assert_eq(errors[0].error().kind(), Io)
      assert_eq(errors[0].error().message(), "service handler failure")
      assert_true(executor.is_running())
      assert_eq(client.close(), Ok(()))
      assert_eq(server.close(), Ok(()))
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    match response_result {
      Ok(_) => fail("the discarded request must not be answered")
      Err(error) => assert_eq(error.kind(), Timeout)
    }
    ignore(server_node.close())
    ignore(client_node.close())
  })
}
