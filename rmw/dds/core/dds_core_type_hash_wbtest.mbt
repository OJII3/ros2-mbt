///|
const TYPE_HASH_A : String = "RIHS01_1111111111111111111111111111111111111111111111111111111111111111"

///|
const TYPE_HASH_B : String = "RIHS01_2222222222222222222222222222222222222222222222222222222222222222"

///|
fn type_hash_test_remote_endpoint(
  kind : @rtps_discovery.SedpEndpointKind,
  topic_name : String,
  type_name : String,
  hash : String?,
) -> @rtps_discovery.SedpEndpointData {
  let kind_byte : Byte = match kind {
    Publication => 0xC2
    Subscription => 0xC7
  }
  let endpoint = @rtps_discovery.SedpEndpointData::new(
    kind,
    @rtps_core.Guid::new(
      core_test_publisher_prefix(),
      @rtps_core.EntityId::new(b"rem", kind_byte).unwrap(),
    ),
    topic_name,
    type_name,
  ).unwrap()
  endpoint.add_unicast_locator(
    @rtps_core.Locator::udp_v4(b"\x7F\x00\x00\x01", 9000).unwrap(),
  )
  match hash {
    Some(value) =>
      endpoint.add_parameter(@rtps_discovery.qos_user_data_type_hash(value))
    None => ()
  }
  endpoint
}

///|
fn type_hash_test_remote_endpoint_malformed(
  kind : @rtps_discovery.SedpEndpointKind,
  topic_name : String,
  type_name : String,
) -> @rtps_discovery.SedpEndpointData {
  let endpoint = type_hash_test_remote_endpoint(
    kind,
    topic_name,
    type_name,
    None,
  )
  endpoint.add_parameter(@rtps_discovery.qos_user_data(b"typehash="))
  endpoint
}

///|
fn type_hash_test_remote_endpoint_non_utf8(
  kind : @rtps_discovery.SedpEndpointKind,
  topic_name : String,
  type_name : String,
) -> @rtps_discovery.SedpEndpointData {
  let endpoint = type_hash_test_remote_endpoint(
    kind,
    topic_name,
    type_name,
    None,
  )
  endpoint.add_parameter(
    @rtps_discovery.qos_user_data(Bytes::from_array([0xFF])),
  )
  endpoint
}

///|
fn type_hash_test_pair(
  pub_hash : String,
  sub_hash : String,
) -> (CoreTestPeer, CoreTestPeer, UInt64, UInt64) raise {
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
        pub_hash,
        @rmw.Qos::reliable(),
      ),
      0L,
    )
    .unwrap()
  let sub_id = b.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/chatter",
        "std_msgs/msg/String",
        sub_hash,
        @rmw.Qos::reliable(),
      ),
      0L,
    )
    .unwrap()
  core_test_pump(a, b, 0L)
  (a, b, pub_id, sub_id)
}

///|
test "core type hash matching handles publisher and subscription directions" {
  let (a, b, _, _) = type_hash_test_pair(TYPE_HASH_A, TYPE_HASH_A)
  let publisher = a.core.publishers[0]
  let subscription = b.core.subscriptions[0]
  let pub_topic = a.core.local_endpoints()[0].topic_name()
  let pub_type = a.core.local_endpoints()[0].type_name()
  let sub_endpoint = fn(hash : String?) {
    type_hash_test_remote_endpoint(Subscription, pub_topic, pub_type, hash)
  }
  let pub_endpoint = fn(hash : String?) {
    type_hash_test_remote_endpoint(Publication, pub_topic, pub_type, hash)
  }

  // Publisher-side matching against a remote subscription.
  assert_true(publisher.matches_subscription(sub_endpoint(Some(TYPE_HASH_A))))
  assert_false(publisher.matches_subscription(sub_endpoint(Some(TYPE_HASH_B))))
  assert_true(publisher.matches_subscription(sub_endpoint(None)))
  assert_false(
    publisher.matches_subscription(
      type_hash_test_remote_endpoint_malformed(
        Subscription,
        pub_topic,
        pub_type,
      ),
    ),
  )
  assert_true(
    publisher.matches_subscription(
      type_hash_test_remote_endpoint_non_utf8(Subscription, pub_topic, pub_type),
    ),
  )

  // Subscription-side matching against a remote publication.
  assert_true(subscription.matches_publication(pub_endpoint(Some(TYPE_HASH_A))))
  assert_false(
    subscription.matches_publication(pub_endpoint(Some(TYPE_HASH_B))),
  )
  assert_true(subscription.matches_publication(pub_endpoint(None)))
  assert_false(
    subscription.matches_publication(
      type_hash_test_remote_endpoint_malformed(Publication, pub_topic, pub_type),
    ),
  )
  assert_true(
    subscription.matches_publication(
      type_hash_test_remote_endpoint_non_utf8(Publication, pub_topic, pub_type),
    ),
  )
}

///|
test "core type hash matching ignores remote hashes when the local hash is empty" {
  let (a, b, _, _) = type_hash_test_pair("", "")
  let publisher = a.core.publishers[0]
  let subscription = b.core.subscriptions[0]
  let topic = a.core.local_endpoints()[0].topic_name()
  let type_name = a.core.local_endpoints()[0].type_name()

  let sub_endpoint = type_hash_test_remote_endpoint(
    Subscription,
    topic,
    type_name,
    Some(TYPE_HASH_A),
  )
  let pub_endpoint = type_hash_test_remote_endpoint(
    Publication,
    topic,
    type_name,
    Some(TYPE_HASH_B),
  )
  assert_true(publisher.matches_subscription(sub_endpoint))
  assert_true(subscription.matches_publication(pub_endpoint))
  assert_true(
    publisher.matches_subscription(
      type_hash_test_remote_endpoint_malformed(Subscription, topic, type_name),
    ),
  )
  assert_true(
    subscription.matches_publication(
      type_hash_test_remote_endpoint_malformed(Publication, topic, type_name),
    ),
  )
}

///|
test "DdsCore matches endpoints only when type hashes are compatible" {
  let (a, b, pub_id, sub_id) = type_hash_test_pair(TYPE_HASH_A, TYPE_HASH_A)
  assert_eq(a.core.publisher_matched_subscription_count(pub_id).unwrap(), 1)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 1)

  let (c, d, mismatch_pub, mismatch_sub) = type_hash_test_pair(
    TYPE_HASH_A,
    TYPE_HASH_B,
  )
  assert_eq(
    c.core.publisher_matched_subscription_count(mismatch_pub).unwrap(),
    0,
  )
  assert_eq(
    d.core.subscription_matched_publication_count(mismatch_sub).unwrap(),
    0,
  )

  let (e, f, pub_hash_only, sub_hash_only) = type_hash_test_pair(
    TYPE_HASH_A,
    "",
  )
  assert_eq(
    e.core.publisher_matched_subscription_count(pub_hash_only).unwrap(),
    1,
  )
  assert_eq(
    f.core.subscription_matched_publication_count(sub_hash_only).unwrap(),
    1,
  )

  let (g, h, empty_pub, sub_hash_known) = type_hash_test_pair("", TYPE_HASH_B)
  assert_eq(g.core.publisher_matched_subscription_count(empty_pub).unwrap(), 1)
  assert_eq(
    h.core.subscription_matched_publication_count(sub_hash_known).unwrap(),
    1,
  )
}
