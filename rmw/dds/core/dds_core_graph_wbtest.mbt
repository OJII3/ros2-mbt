///|
fn graph_test_peer(
  prefix : @rtps_core.GuidPrefix,
  participant_id : UInt32,
  destination : @rtps_core.Locator,
) -> CoreTestPeer {
  core_test_peer(prefix, participant_id, destination, 60)
}

///|
fn graph_test_peers() -> (CoreTestPeer, CoreTestPeer) {
  let a = graph_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
  )
  let b = graph_test_peer(
    core_test_subscriber_prefix(),
    2U,
    core_test_discovery_locator(1U),
  )
  (a, b)
}

///|
fn graph_test_has_graph_changed(events : Array[Event]) -> Bool {
  for event in events {
    match event {
      GraphChanged => return true
      _ => ()
    }
  }
  false
}

///|
fn graph_test_node_present(
  graph : @rmw.Graph,
  node_namespace : String,
  name : String,
) -> Bool {
  for node in graph.node_names() {
    if node.node_namespace() == node_namespace && node.name() == name {
      return true
    }
  }
  false
}

///|
test "RosDiscoveryGraph ingests SEDP and ROS discovery samples" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23,
  ]).unwrap()
  let participant_guid = @rtps_core.Guid::new(
    prefix,
    @rtps_core.EntityId::new(b"prt", 0xC1).unwrap(),
  )
  let participant = @rtps_discovery.SpdpParticipantData::new(
    participant_guid,
    @rtps_core.VendorId::new(1, 15),
    0,
    60,
    0,
    @rtps_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  let publication_guid = @rtps_core.Guid::new(
    prefix,
    @rtps_core.EntityId::new(b"pub", 0xC2).unwrap(),
  )
  let publication = @rtps_discovery.SedpEndpointData::new(
    Publication,
    publication_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let subscription_guid = @rtps_core.Guid::new(
    prefix,
    @rtps_core.EntityId::new(b"sub", 0xC7).unwrap(),
  )
  let subscription = @rtps_discovery.SedpEndpointData::new(
    Subscription,
    subscription_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let graph = RosDiscoveryGraph::new()
  graph.ingest(Participant(participant))
  graph.ingest(Publication(publication))
  graph.ingest(Subscription(subscription))
  assert_eq(graph.participant_count(), 1)
  assert_eq(graph.publication_count(), 1)
  assert_eq(graph.subscription_count(), 1)
  assert_eq(
    graph
    .find_publications("rt/chatter", "std_msgs::msg::dds_::String_")
    .length(),
    1,
  )
  assert_eq(
    graph
    .find_subscriptions("rt/chatter", "std_msgs::msg::dds_::String_")
    .length(),
    1,
  )
  let info = @rmw_dds_common.ParticipantEntitiesInfo::new(
    @ros_discovery.gid_from_guid(participant_guid).unwrap(),
  )
  let node = @rmw_dds_common.NodeEntitiesInfo::new("/demo", "talker")
  node.add_writer_gid(@ros_discovery.gid_from_guid(publication_guid).unwrap())
  info.add_node(node)
  graph.ingest_ros_discovery_info(info)
  assert_eq(graph.ros_participant_count(), 1)
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0]
    .writer_gid_seq()
    .length(),
    1,
  )
  let snapshot = graph.snapshot()
  let other_info = @rmw_dds_common.ParticipantEntitiesInfo::new(
    @rmw_dds_common.Gid::new(b"0123456789abcdef"),
  )
  snapshot.ingest_ros_discovery_info(other_info)
  assert_eq(snapshot.ros_participant_count(), 2)
  assert_eq(graph.ros_participant_count(), 1)
  graph.ingest(EndpointRemoved(Publication, publication_guid))
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0]
    .writer_gid_seq()
    .length(),
    0,
  )
  assert_eq(graph.publication_count(), 0)
  graph.ingest(ParticipantRemoved(participant_guid))
  assert_eq(graph.participant_count(), 0)
  assert_eq(graph.subscription_count(), 0)
  assert_eq(graph.ros_participant_count(), 0)
}

///|
test "DdsCore set_node_identity registers graph endpoints and rejects a second identity" {
  let peer = graph_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
  )
  peer.core.set_node_identity("/demo", "talker", 0L).unwrap()
  assert_eq(peer.core.ros_node_namespace(), Some("/demo"))
  assert_eq(peer.core.ros_node_name(), Some("talker"))
  let endpoints = peer.core.local_endpoints()
  assert_eq(endpoints.length(), 2)
  let mut publication_key : Bytes = b""
  let mut publication_kind : Byte = 0
  let mut subscription_key : Bytes = b""
  let mut subscription_kind : Byte = 0
  for endpoint in endpoints {
    assert_eq(
      endpoint.topic_name(),
      @ros_discovery.ROS_DISCOVERY_INFO_TOPIC_NAME,
    )
    assert_eq(endpoint.type_name(), @ros_discovery.ROS_DISCOVERY_INFO_TYPE_NAME)
    let qos = endpoint.qos().unwrap()
    assert_eq(qos.reliability(), @rtps_discovery.RELIABILITY_RELIABLE)
    assert_eq(qos.durability(), @rtps_discovery.DURABILITY_TRANSIENT_LOCAL)
    assert_eq(endpoint.unicast_locators().length(), 1)
    assert_eq(endpoint.unicast_locators()[0], peer.user_locator)
    match endpoint.kind() {
      Publication => {
        assert_eq(qos.history(), @rtps_discovery.HISTORY_KEEP_LAST)
        assert_eq(qos.depth(), 1)
        publication_key = endpoint.endpoint_guid().entity_id().key()
        publication_kind = endpoint.endpoint_guid().entity_id().kind()
      }
      Subscription => {
        assert_eq(qos.history(), @rtps_discovery.HISTORY_KEEP_ALL)
        subscription_key = endpoint.endpoint_guid().entity_id().key()
        subscription_kind = endpoint.endpoint_guid().entity_id().kind()
      }
    }
  }
  assert_eq(publication_key, b"gph")
  assert_eq(publication_kind, @ros_discovery.ROS_GRAPH_PUBLICATION_ENTITY_KIND)
  assert_eq(subscription_key, b"gph")
  assert_eq(
    subscription_kind,
    @ros_discovery.ROS_GRAPH_SUBSCRIPTION_ENTITY_KIND,
  )
  match peer.core.set_node_identity("/demo", "other", 0L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a second node identity must be rejected")
  }
  let initial = peer.core.latest_ros_discovery_info().unwrap()
  assert_eq(initial.node_entities_info_seq().length(), 1)
  assert_eq(initial.node_entities_info_seq()[0].node_namespace(), "/demo")
  assert_eq(initial.node_entities_info_seq()[0].node_name(), "talker")
  assert_eq(initial.node_entities_info_seq()[0].writer_gid_seq().length(), 0)
  assert_eq(initial.node_entities_info_seq()[0].reader_gid_seq().length(), 0)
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
  let after_publish = peer.core.latest_ros_discovery_info().unwrap()
  assert_eq(
    after_publish.node_entities_info_seq()[0].writer_gid_seq().length(),
    1,
  )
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
  let after_subscribe = peer.core.latest_ros_discovery_info().unwrap()
  assert_eq(
    after_subscribe.node_entities_info_seq()[0].reader_gid_seq().length(),
    1,
  )
  peer.core.close_publisher(pub_id, 0L).unwrap()
  let after_close_pub = peer.core.latest_ros_discovery_info().unwrap()
  assert_eq(
    after_close_pub.node_entities_info_seq()[0].writer_gid_seq().length(),
    0,
  )
  peer.core.close_subscription(sub_id, 0L).unwrap()
  let after_close_sub = peer.core.latest_ros_discovery_info().unwrap()
  assert_eq(
    after_close_sub.node_entities_info_seq()[0].reader_gid_seq().length(),
    0,
  )
  peer.core.close(0L).unwrap()
}

///|
test "DdsCore exchanges node identity and graph samples between two cores" {
  let (a, b) = graph_test_peers()
  a.core.start(0L).unwrap()
  b.core.start(0L).unwrap()
  core_test_pump(a, b, 0L)
  a.core.set_node_identity("/demo", "talker", 0L).unwrap()
  b.core.set_node_identity("/demo", "listener", 0L).unwrap()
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
  assert_eq(a.core.ros_discovery_graph().ros_participant_count(), 1)
  assert_eq(b.core.ros_discovery_graph().ros_participant_count(), 1)
  assert_true(graph_test_node_present(a.core.graph(), "/demo", "talker"))
  assert_true(graph_test_node_present(a.core.graph(), "/demo", "listener"))
  assert_true(graph_test_node_present(b.core.graph(), "/demo", "talker"))
  assert_true(graph_test_node_present(b.core.graph(), "/demo", "listener"))
  let a_publications = a.core.graph().publishers_info_by_topic("/chatter")
  assert_eq(a_publications.length(), 1)
  assert_eq(a_publications[0].node_name(), "talker")
  assert_eq(a_publications[0].node_namespace(), "/demo")
  let a_subscriptions = a.core.graph().subscriptions_info_by_topic("/chatter")
  assert_eq(a_subscriptions.length(), 1)
  assert_eq(a_subscriptions[0].node_name(), "listener")
  assert_eq(a_subscriptions[0].node_namespace(), "/demo")
  let b_publications = b.core.graph().publishers_info_by_topic("/chatter")
  assert_eq(b_publications.length(), 1)
  assert_eq(b_publications[0].node_name(), "talker")
  assert_eq(b_publications[0].node_namespace(), "/demo")
  let b_subscriptions = b.core.graph().subscriptions_info_by_topic("/chatter")
  assert_eq(b_subscriptions.length(), 1)
  assert_eq(b_subscriptions[0].node_name(), "listener")
  assert_eq(b_subscriptions[0].node_namespace(), "/demo")
  let remote_info = a.core.ros_discovery_graph().ros_participants()[0]
  assert_eq(remote_info.node_entities_info_seq()[0].node_namespace(), "/demo")
  assert_eq(remote_info.node_entities_info_seq()[0].node_name(), "listener")
  assert_eq(
    remote_info.node_entities_info_seq()[0].reader_gid_seq().length(),
    1,
  )
  assert_eq(
    remote_info.node_entities_info_seq()[0].writer_gid_seq().length(),
    0,
  )
  assert_eq(a.core.publisher_matched_subscription_count(pub_id).unwrap(), 1)
  assert_eq(b.core.subscription_matched_publication_count(sub_id).unwrap(), 1)
  let events = b.core.take_events()
  assert_true(graph_test_has_graph_changed(events))
  a.core.close(0L).unwrap()
  b.core.close(0L).unwrap()
}

///|
test "DdsCore graph publication replays latest info to a late graph subscription" {
  let a = graph_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
  )
  a.core.start(0L).unwrap()
  a.core.set_node_identity("/demo", "talker", 0L).unwrap()
  let pub_id = a.core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/late",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  let b = graph_test_peer(
    core_test_subscriber_prefix(),
    2U,
    core_test_discovery_locator(1U),
  )
  b.core.start(0L).unwrap()
  b.core.set_node_identity("/demo", "listener", 0L).unwrap()
  core_test_pump(a, b, 0L)
  assert_eq(b.core.ros_discovery_graph().ros_participant_count(), 1)
  let remote_info = b.core.ros_discovery_graph().ros_participants()[0]
  assert_eq(remote_info.node_entities_info_seq()[0].node_namespace(), "/demo")
  assert_eq(remote_info.node_entities_info_seq()[0].node_name(), "talker")
  assert_eq(
    remote_info.node_entities_info_seq()[0].writer_gid_seq().length(),
    1,
  )
  let publications = b.core.graph().publishers_info_by_topic("/late")
  assert_eq(publications.length(), 1)
  assert_eq(publications[0].node_name(), "talker")
  assert_eq(publications[0].node_namespace(), "/demo")
  let late = a.core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/after_match",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  core_test_pump(a, b, 0L)
  let late_publications = b.core
    .graph()
    .publishers_info_by_topic("/after_match")
  assert_eq(late_publications.length(), 1)
  assert_eq(late_publications[0].node_name(), "talker")
  a.core.close_publisher(pub_id, 0L).unwrap()
  a.core.close_publisher(late, 0L).unwrap()
  a.core.close(0L).unwrap()
  b.core.close(0L).unwrap()
}

///|
test "DdsCore reflects endpoint additions, removals, and close in the remote graph" {
  let (a, b) = graph_test_peers()
  a.core.start(0L).unwrap()
  b.core.start(0L).unwrap()
  a.core.set_node_identity("/demo", "talker", 0L).unwrap()
  b.core.set_node_identity("/demo", "listener", 0L).unwrap()
  core_test_pump(a, b, 0L)
  let pub_id = a.core
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/added",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  let sub_id = a.core
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/added",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
      0L,
    )
    .unwrap()
  core_test_pump(a, b, 0L)
  assert_eq(b.core.graph().count_publishers("/added"), 1)
  assert_eq(b.core.graph().count_subscribers("/added"), 1)
  let added_publishers = b.core.graph().publishers_info_by_topic("/added")
  assert_eq(added_publishers[0].node_name(), "talker")
  assert_eq(added_publishers[0].node_namespace(), "/demo")
  let added_subscriptions = b.core.graph().subscriptions_info_by_topic("/added")
  assert_eq(added_subscriptions[0].node_name(), "talker")
  let info = b.core.ros_discovery_graph().ros_participants()[0]
  assert_eq(info.node_entities_info_seq()[0].writer_gid_seq().length(), 1)
  assert_eq(info.node_entities_info_seq()[0].reader_gid_seq().length(), 1)
  a.core.close_publisher(pub_id, 0L).unwrap()
  core_test_pump(a, b, 0L)
  assert_eq(b.core.graph().count_publishers("/added"), 0)
  assert_eq(b.core.graph().count_subscribers("/added"), 1)
  let info_after_pub = b.core.ros_discovery_graph().ros_participants()[0]
  assert_eq(
    info_after_pub.node_entities_info_seq()[0].writer_gid_seq().length(),
    0,
  )
  assert_eq(
    info_after_pub.node_entities_info_seq()[0].reader_gid_seq().length(),
    1,
  )
  a.core.close_subscription(sub_id, 0L).unwrap()
  core_test_pump(a, b, 0L)
  assert_eq(b.core.graph().count_subscribers("/added"), 0)
  let info_after_sub = b.core.ros_discovery_graph().ros_participants()[0]
  assert_eq(
    info_after_sub.node_entities_info_seq()[0].reader_gid_seq().length(),
    0,
  )
  a.core.close(1000L).unwrap()
  core_test_pump(a, b, 1000L)
  assert_true(a.core.is_closed())
  assert_eq(b.core.discovered_participant_count(), 0)
  assert_eq(b.core.ros_discovery_graph().ros_participant_count(), 0)
  assert_eq(b.core.graph().node_names().length(), 1)
  assert_eq(b.core.graph().node_names()[0].name(), "listener")
  let events = b.core.take_events()
  assert_true(graph_test_has_graph_changed(events))
  b.core.close(1000L).unwrap()
}

///|
test "DdsCore internal endpoints accept transient-local with explicit DDS identity" {
  let peer = graph_test_peer(
    core_test_publisher_prefix(),
    1U,
    core_test_discovery_locator(2U),
  )
  let publication_qos = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_TRANSIENT_LOCAL,
    @rtps_discovery.HISTORY_KEEP_LAST,
    1,
  )
  let publication_id = @rtps_core.EntityId::new(b"int", 0x03).unwrap()
  let pub_id = peer.core
    .create_internal_publisher(
      "internal/topic", "internal::msg::dds_::Thing_", publication_qos, publication_id,
      0L,
    )
    .unwrap()
  let subscription_qos = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_TRANSIENT_LOCAL,
    @rtps_discovery.HISTORY_KEEP_ALL,
    0,
  )
  let subscription_id = @rtps_core.EntityId::new(b"int", 0x04).unwrap()
  let sub_id = peer.core
    .create_internal_subscription(
      "internal/topic", "internal::msg::dds_::Thing_", subscription_qos, subscription_id,
      0L,
    )
    .unwrap()
  let endpoints = peer.core.local_endpoints()
  assert_eq(endpoints.length(), 2)
  for endpoint in endpoints {
    assert_eq(endpoint.topic_name(), "internal/topic")
    assert_eq(endpoint.type_name(), "internal::msg::dds_::Thing_")
    let qos = endpoint.qos().unwrap()
    assert_eq(qos.reliability(), @rtps_discovery.RELIABILITY_RELIABLE)
    assert_eq(qos.durability(), @rtps_discovery.DURABILITY_TRANSIENT_LOCAL)
    assert_eq(endpoint.unicast_locators().length(), 1)
    assert_eq(endpoint.unicast_locators()[0], peer.user_locator)
  }
  assert_eq(endpoints[0].endpoint_guid().entity_id().key(), b"int")
  assert_eq(endpoints[0].endpoint_guid().entity_id().kind(), 0x03)
  assert_eq(endpoints[1].endpoint_guid().entity_id().key(), b"int")
  assert_eq(endpoints[1].endpoint_guid().entity_id().kind(), 0x04)
  let unsupported_qos = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_TRANSIENT,
    @rtps_discovery.HISTORY_KEEP_LAST,
    1,
  )
  let invalid_id = @rtps_core.EntityId::new(b"bad", 0x03).unwrap()
  match
    peer.core.create_internal_publisher(
      "internal/topic", "internal::msg::dds_::Thing_", unsupported_qos, invalid_id,
      0L,
    ) {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) =>
      fail("transient durability must be rejected for internal endpoints")
  }
  match
    peer.core.create_internal_publisher(
      "internal/topic",
      "internal::msg::dds_::Thing_",
      publication_qos,
      invalid_id,
      0L,
      type_hash="not-a-rihs01-hash",
    ) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("an invalid internal type hash must be rejected")
  }
  peer.core.close_publisher(pub_id, 0L).unwrap()
  peer.core.close_subscription(sub_id, 0L).unwrap()
  peer.core.close(0L).unwrap()
  match
    peer.core.create_internal_publisher(
      "internal/topic", "internal::msg::dds_::Thing_", publication_qos, invalid_id,
      0L,
    ) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("creating an internal endpoint on a closed core must fail")
  }
}

///|
fn graph_test_first_info_timestamp(
  effects : Array[Effect],
) -> @rtps_core.InfoTimestampSubmessage? {
  for effect in effects {
    match effect.kind() {
      SendDatagram(User, _, bytes) => {
        let message = @rtps_core.Message::from_bytes(bytes).unwrap()
        for submessage in message.submessages() {
          match
            @rtps_core.InfoTimestampSubmessage::from_submessage(submessage) {
            Ok(timestamp) => return Some(timestamp)
            Err(_) => ()
          }
        }
      }
      _ => ()
    }
  }
  None
}

///|
/// The graph notification for a removal carries the time of the closing call,
/// not the time of the last call that happened to advance the core.
test "DdsCore close publisher stamps the graph removal with the close time" {
  let (a, b) = graph_test_peers()
  a.core.start(0L).unwrap()
  b.core.start(0L).unwrap()
  a.core.set_node_identity("/demo", "talker", 0L).unwrap()
  b.core.set_node_identity("/demo", "listener", 0L).unwrap()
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
  assert_eq(b.core.graph().count_publishers("/chatter"), 1)
  ignore(a.core.take_effects())
  a.core.close_publisher(pub_id, 9000L).unwrap()
  let effects = a.core.take_effects()
  match graph_test_first_info_timestamp(effects) {
    Some(timestamp) =>
      assert_eq(
        timestamp,
        @rtps_core.InfoTimestampSubmessage::from_unix_ns(9000L * 1_000_000L).unwrap(),
      )
    None => fail("closing a publisher must publish a graph removal")
  }
  core_test_deliver_effects(a, b, effects, 9000L)
  assert_eq(b.core.graph().count_publishers("/chatter"), 0)
  a.core.close(9000L).unwrap()
  b.core.close(9000L).unwrap()
}

///|
/// Closing a subscription reports its removal at the time of the closing call
/// for the same reason as a publisher.
test "DdsCore close subscription stamps the graph removal with the close time" {
  let (a, b) = graph_test_peers()
  a.core.start(0L).unwrap()
  b.core.start(0L).unwrap()
  a.core.set_node_identity("/demo", "talker", 0L).unwrap()
  b.core.set_node_identity("/demo", "listener", 0L).unwrap()
  core_test_pump(a, b, 0L)
  let sub_id = a.core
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
  assert_eq(b.core.graph().count_subscribers("/chatter"), 1)
  ignore(a.core.take_effects())
  a.core.close_subscription(sub_id, 9000L).unwrap()
  let effects = a.core.take_effects()
  match graph_test_first_info_timestamp(effects) {
    Some(timestamp) =>
      assert_eq(
        timestamp,
        @rtps_core.InfoTimestampSubmessage::from_unix_ns(9000L * 1_000_000L).unwrap(),
      )
    None => fail("closing a subscription must publish a graph removal")
  }
  core_test_deliver_effects(a, b, effects, 9000L)
  assert_eq(b.core.graph().count_subscribers("/chatter"), 0)
  a.core.close(9000L).unwrap()
  b.core.close(9000L).unwrap()
}
