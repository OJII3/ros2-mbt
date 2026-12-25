///|
test "DdsCore publisher-side origin order accepts local unspecified against remote infinite" {
  let (a, b, pub_id, sub_id) = core_test_matched(
    @rmw.Qos::reliable(),
    @rmw.Qos::reliable().with_deadline(@rmw.Duration::infinite()),
    60,
  )
  assert_eq(a.core.publisher_matched_subscription_count(pub_id).unwrap(), 1)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 1)
}

///|
test "DdsCore subscription-side origin order rejects remote unspecified against local infinite" {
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
  // A raw DDS (0, 0) deadline is an exact unspecified offer, not an ambiguous
  // remote infinite wire value.
  let publisher_qos = @rtps_discovery.SedpQos::reliable()
    .with_deadline(0, 0U)
    .unwrap()
  let pub_id = a.core
    .create_internal_publisher(
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
      publisher_qos,
      @rtps_core.EntityId::new(b"int", 0x03).unwrap(),
      0L,
    )
    .unwrap()
  let sub_id = b.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable().with_deadline(@rmw.Duration::infinite()),
      ),
      0L,
    )
    .unwrap()
  core_test_pump(a, b, 0L)
  assert_eq(a.core.publisher_matched_subscription_count(pub_id).unwrap(), 1)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 0)
}
