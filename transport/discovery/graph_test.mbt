///|
test "discovery graph upserts and matches endpoints" {
  let graph = @discovery.DiscoveryGraph::new()
  let prefix = match
    @rtps.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant_id = match @rtps.EntityId::new(b"abc", 0xC1) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant_guid = @rtps.Guid::new(prefix, participant_id)
  let participant = @rtps.SpdpParticipantData::new(
    participant_guid,
    @rtps.VendorId::new(1, 15),
    0,
    60,
    0,
    @rtps.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  graph.ingest(Participant(participant))
  graph.ingest(Participant(participant))
  assert_eq(graph.participant_count(), 1)

  let publication_id = match @rtps.EntityId::new(b"pub", 0x02) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publication = match
    @rtps.SedpEndpointData::new(
      Publication,
      @rtps.Guid::new(prefix, publication_id),
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let locator = match @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 9000) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  publication.add_unicast_locator(locator)
  graph.ingest(Publication(publication))
  let matched = graph.find_publications(
    "rt/chatter", "std_msgs::msg::dds_::String_",
  )
  assert_eq(graph.publication_count(), 1)
  assert_eq(matched.length(), 1)
  assert_eq(matched[0].unicast_locators()[0].port(), 9000U)
  assert_eq(graph.find_subscriptions("rt/chatter", "missing").length(), 0)
  graph.ingest(EndpointRemoved(Publication, publication.endpoint_guid()))
  assert_eq(graph.publication_count(), 0)
}

///|
test "discovery graph removes a participant and its endpoints" {
  let prefix = @rtps.GuidPrefix::from_array([
    12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23,
  ]).unwrap()
  let participant_guid = @rtps.Guid::new(
    prefix,
    @rtps.EntityId::new(b"prt", 0xC1).unwrap(),
  )
  let participant = @rtps.SpdpParticipantData::new(
    participant_guid,
    @rtps.VendorId::new(1, 15),
    0,
    60,
    0,
    @rtps.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, @rtps.EntityId::new(b"pub", 0xC2).unwrap()),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let subscription = @rtps.SedpEndpointData::new(
    Subscription,
    @rtps.Guid::new(prefix, @rtps.EntityId::new(b"sub", 0xC7).unwrap()),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let graph = @discovery.DiscoveryGraph::new()
  graph.ingest(Participant(participant))
  graph.ingest(Publication(publication))
  graph.ingest(Subscription(subscription))
  let info = @rmw_dds_common.ParticipantEntitiesInfo::new(
    @rmw_dds_common.Gid::from_guid(participant_guid),
  )
  let info_node = @rmw_dds_common.NodeEntitiesInfo::new("/demo", "talker").unwrap()
  info_node.add_writer_gid(
    @rmw_dds_common.Gid::from_guid(publication.endpoint_guid()),
  )
  info.add_node(info_node)
  graph.ingest_ros_discovery_info(info)
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0]
    .writer_gid_seq()
    .length(),
    1,
  )
  graph.ingest(EndpointRemoved(Publication, publication.endpoint_guid()))
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0]
    .writer_gid_seq()
    .length(),
    0,
  )
  assert_eq(graph.ros_participant_count(), 1)
  graph.ingest(ParticipantRemoved(participant_guid))
  assert_eq(graph.participant_count(), 0)
  assert_eq(graph.publication_count(), 0)
  assert_eq(graph.subscription_count(), 0)
  assert_eq(graph.ros_participant_count(), 0)
}

///|
test "discovery graph upserts ROS participant entities" {
  let gid = match @rmw_dds_common.Gid::new(b"0123456789abcdef") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let first = @rmw_dds_common.ParticipantEntitiesInfo::new(gid)
  let first_node = match
    @rmw_dds_common.NodeEntitiesInfo::new("/demo", "talker") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  first.add_node(first_node)
  let second = @rmw_dds_common.ParticipantEntitiesInfo::new(gid)
  let second_node = match
    @rmw_dds_common.NodeEntitiesInfo::new("/demo", "listener") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  second.add_node(second_node)
  let graph = @discovery.DiscoveryGraph::new()
  graph.ingest_ros_discovery_info(first)
  graph.ingest_ros_discovery_info(second)
  assert_eq(graph.ros_participant_count(), 1)
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0].node_name(),
    "listener",
  )
}

///|
test "discovery graph filters publications by basic QoS" {
  let graph = @discovery.DiscoveryGraph::new()
  let prefix = match
    @rtps.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publication_id = match @rtps.EntityId::new(b"pub", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscription_id = match @rtps.EntityId::new(b"sub", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publication = match
    @rtps.SedpEndpointData::new(
      Publication,
      @rtps.Guid::new(prefix, publication_id),
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  publication.add_parameter(
    @rtps.qos_reliability(@rtps.RELIABILITY_RELIABLE, 0, 0),
  )
  let subscription = match
    @rtps.SedpEndpointData::new(
      Subscription,
      @rtps.Guid::new(prefix, subscription_id),
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  subscription.add_parameter(
    @rtps.qos_reliability(@rtps.RELIABILITY_RELIABLE, 0, 0),
  )
  graph.ingest(Publication(publication))
  let matched = match graph.find_compatible_publications(subscription) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(matched.length(), 1)
}

///|
test "discovery graph getters and snapshots are isolated from internal state" {
  let graph = @discovery.DiscoveryGraph::new()
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant_guid = @rtps.Guid::new(
    prefix,
    @rtps.EntityId::new(b"prt", 0xC1).unwrap(),
  )
  let participant = @rtps.SpdpParticipantData::new(
    participant_guid,
    @rtps.VendorId::new(1, 15),
    0,
    60,
    0,
    @rtps.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, @rtps.EntityId::new(b"pub", 0xC2).unwrap()),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_unicast_locator(
    @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 9000).unwrap(),
  )
  let subscription = @rtps.SedpEndpointData::new(
    Subscription,
    @rtps.Guid::new(prefix, @rtps.EntityId::new(b"sub", 0xC7).unwrap()),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let info = @rmw_dds_common.ParticipantEntitiesInfo::new(
    @rmw_dds_common.Gid::from_guid(participant_guid),
  )
  graph.ingest(Participant(participant))
  graph.ingest(Publication(publication))
  graph.ingest(Subscription(subscription))
  graph.ingest_ros_discovery_info(info)

  let participants = graph.participants()
  participants.clear()
  assert_eq(graph.participant_count(), 1)
  let publications = graph.publications()
  publications.clear()
  assert_eq(graph.publication_count(), 1)
  let subscriptions = graph.subscriptions()
  subscriptions.clear()
  assert_eq(graph.subscription_count(), 1)
  let ros_participants = graph.ros_participants()
  ros_participants.clear()
  assert_eq(graph.ros_participant_count(), 1)
  let locators = graph.publications()[0].unicast_locators()
  locators.clear()
  assert_eq(graph.publications()[0].unicast_locators().length(), 1)

  let snapshot = graph.snapshot()
  snapshot.ingest(ParticipantRemoved(participant_guid))
  assert_eq(graph.participant_count(), 1)
  assert_eq(graph.publication_count(), 1)
  assert_eq(graph.subscription_count(), 1)
  assert_eq(graph.ros_participant_count(), 1)
}

///|
test "discovery graph deep-copies nested arrays and ingest inputs" {
  let graph = @discovery.DiscoveryGraph::new()
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant_guid = @rtps.Guid::new(
    prefix,
    @rtps.EntityId::new(b"prt", 0xC1).unwrap(),
  )
  let locator = @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 9000).unwrap()
  let extra_locator = @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 9001).unwrap()
  let participant = @rtps.SpdpParticipantData::new(
    participant_guid,
    @rtps.VendorId::new(1, 15),
    0,
    60,
    0,
    @rtps.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  participant.add_default_unicast(locator)
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, @rtps.EntityId::new(b"pub", 0xC2).unwrap()),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_unicast_locator(locator)
  let subscription = @rtps.SedpEndpointData::new(
    Subscription,
    @rtps.Guid::new(prefix, @rtps.EntityId::new(b"sub", 0xC7).unwrap()),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let info = @rmw_dds_common.ParticipantEntitiesInfo::new(
    @rmw_dds_common.Gid::from_guid(participant_guid),
  )
  let node = @rmw_dds_common.NodeEntitiesInfo::new("/demo", "talker").unwrap()
  let reader_gid = @rmw_dds_common.Gid::from_guid(publication.endpoint_guid())
  node.add_reader_gid(reader_gid)
  info.add_node(node)
  assert_eq(info.node_entities_info_seq()[0].reader_gid_seq().length(), 1)
  // Mutating the source objects after adding the node must not affect `info`.
  node.add_reader_gid(
    @rmw_dds_common.Gid::from_guid(subscription.endpoint_guid()),
  )
  assert_eq(info.node_entities_info_seq()[0].reader_gid_seq().length(), 1)

  graph.ingest(Participant(participant))
  graph.ingest(Publication(publication))
  graph.ingest(Subscription(subscription))
  graph.ingest_ros_discovery_info(info)
  participant.add_default_unicast(extra_locator)
  publication.add_unicast_locator(extra_locator)
  publication.add_parameter(
    @rtps.Parameter::new(@rtps.PID_DOMAIN_ID, b"\x00\x00\x00\x00"),
  )
  info.node_entities_info_seq()[0].add_writer_gid(
    @rmw_dds_common.Gid::from_guid(subscription.endpoint_guid()),
  )
  assert_eq(graph.participants()[0].default_unicast_locators().length(), 1)
  assert_eq(graph.publications()[0].unicast_locators().length(), 1)
  assert_eq(graph.publications()[0].extra_parameters().length(), 0)
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0]
    .writer_gid_seq()
    .length(),
    0,
  )

  graph.participants()[0].add_default_unicast(extra_locator)
  assert_eq(graph.participants()[0].default_unicast_locators().length(), 1)
  graph.publications()[0].add_unicast_locator(extra_locator)
  assert_eq(graph.publications()[0].unicast_locators().length(), 1)
  graph.ros_participants()[0].node_entities_info_seq()[0].add_reader_gid(
    @rmw_dds_common.Gid::from_guid(subscription.endpoint_guid()),
  )
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0]
    .reader_gid_seq()
    .length(),
    1,
  )
  let found = graph.find_publications(
    "rt/chatter", "std_msgs::msg::dds_::String_",
  )
  found[0].add_unicast_locator(extra_locator)
  assert_eq(graph.publications()[0].unicast_locators().length(), 1)
  let snapshot = graph.snapshot()
  snapshot.participants()[0].add_default_unicast(extra_locator)
  snapshot.ros_participants()[0].node_entities_info_seq()[0].add_reader_gid(
    @rmw_dds_common.Gid::from_guid(subscription.endpoint_guid()),
  )
  assert_eq(graph.participants()[0].default_unicast_locators().length(), 1)
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0]
    .reader_gid_seq()
    .length(),
    1,
  )
}
