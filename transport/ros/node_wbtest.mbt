///|
async test "cancelling a subscription and timer removes them from the node" {
  let node = test_node(60U, "/node_cancel_tracking", "node")
  let topic = @ros_endpoints.RosTopic::from_name(
    "/cancel_chatter", "std_msgs", "msg", "String",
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
  let timer = node.create_timer(10, fn() { Ok(()) }).unwrap()
  assert_eq(node.subscriptions.length(), 1)
  assert_eq(node.timers.length(), 1)
  assert_eq(subscription.cancel(), Ok(()))
  assert_eq(node.subscriptions.length(), 0)
  assert_eq(subscription.cancel(), Ok(()))
  assert_eq(node.subscriptions.length(), 0)
  assert_true(!subscription.is_active())
  assert_eq(timer.cancel(), Ok(()))
  assert_eq(node.timers.length(), 0)
  assert_eq(timer.cancel(), Ok(()))
  assert_eq(node.timers.length(), 0)
  assert_true(!timer.is_active())
  ignore(node.close())
}

///|
async test "cancelling a publisher removes it from the node" {
  let node = test_node(61U, "/node_publisher_tracking", "node")
  let topic = @ros_endpoints.RosTopic::from_name(
    "/publisher_chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let publisher = node
    .create_publisher(
      topic,
      TEST_TYPE_HASH,
      fn(payload : Bytes) { Ok(payload) },
      qos=@rmw.Qos::reliable(depth=4),
    )
    .unwrap()
  assert_eq(node.publishers.length(), 1)
  assert_true(publisher.is_active())
  assert_eq(publisher.cancel(), Ok(()))
  assert_eq(node.publishers.length(), 0)
  assert_eq(publisher.cancel(), Ok(()))
  assert_eq(node.publishers.length(), 0)
  assert_true(!publisher.is_active())
  ignore(node.close())
}

///|
async test "node close closes its tracked publishers" {
  let node = test_node(62U, "/node_close_publishers", "node")
  let topic = @ros_endpoints.RosTopic::from_name(
    "/close_publisher_chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let first = node
    .create_publisher(
      topic,
      TEST_TYPE_HASH,
      fn(payload : Bytes) { Ok(payload) },
      qos=@rmw.Qos::reliable(depth=4),
    )
    .unwrap()
  let second = node
    .create_publisher(
      topic,
      TEST_TYPE_HASH,
      fn(payload : Bytes) { Ok(payload) },
      qos=@rmw.Qos::reliable(depth=4),
    )
    .unwrap()
  assert_eq(node.publishers.length(), 2)
  assert_true(first.is_active())
  assert_true(second.is_active())
  assert_eq(node.close(), Ok(()))
  assert_true(!first.is_active())
  assert_true(!second.is_active())
  assert_true(!first.state.handle.is_active())
  assert_true(!second.state.handle.is_active())
  assert_eq(node.publishers.length(), 0)
  match first.publish(b"closed") {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("publish after node close must fail")
  }
  assert_eq(node.close(), Ok(()))
}
