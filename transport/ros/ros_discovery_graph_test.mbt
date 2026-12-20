///|
test "ROS discovery graph removes endpoints and participants from ROS graph" {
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
  let graph = @ros.RosDiscoveryGraph::new()
  graph.ingest(Participant(participant))
  graph.ingest(Publication(publication))
  graph.ingest(Subscription(subscription))
  let info = @ros_types.ParticipantEntitiesInfo::new(
    @ros_types.gid_from_guid(participant_guid).unwrap(),
  )
  let info_node = @ros_types.NodeEntitiesInfo::new("/demo", "talker").unwrap()
  info_node.add_writer_gid(
    @ros_types.gid_from_guid(publication.endpoint_guid()).unwrap(),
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
test "ROS discovery graph upserts ROS participant entities" {
  let gid = match @ros_types.Gid::new(b"0123456789abcdef") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let first = @ros_types.ParticipantEntitiesInfo::new(gid)
  let first_node = match @ros_types.NodeEntitiesInfo::new("/demo", "talker") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  first.add_node(first_node)
  let second = @ros_types.ParticipantEntitiesInfo::new(gid)
  let second_node = match
    @ros_types.NodeEntitiesInfo::new("/demo", "listener") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  second.add_node(second_node)
  let graph = @ros.RosDiscoveryGraph::new()
  graph.ingest_ros_discovery_info(first)
  graph.ingest_ros_discovery_info(second)
  assert_eq(graph.ros_participant_count(), 1)
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0].node_name(),
    "listener",
  )
}

///|
test "ROS discovery graph snapshots isolate ROS participant state" {
  let graph = @ros.RosDiscoveryGraph::new()
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant_guid = @rtps.Guid::new(
    prefix,
    @rtps.EntityId::new(b"prt", 0xC1).unwrap(),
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
  let info = @ros_types.ParticipantEntitiesInfo::new(
    @ros_types.gid_from_guid(participant_guid).unwrap(),
  )
  let node = @ros_types.NodeEntitiesInfo::new("/demo", "talker").unwrap()
  let reader_gid = @ros_types.gid_from_guid(publication.endpoint_guid()).unwrap()
  node.add_reader_gid(reader_gid)
  info.add_node(node)
  assert_eq(info.node_entities_info_seq()[0].reader_gid_seq().length(), 1)
  node.add_reader_gid(
    @ros_types.gid_from_guid(subscription.endpoint_guid()).unwrap(),
  )
  assert_eq(info.node_entities_info_seq()[0].reader_gid_seq().length(), 1)

  graph.ingest_ros_discovery_info(info)
  info.node_entities_info_seq()[0].add_writer_gid(
    @ros_types.gid_from_guid(subscription.endpoint_guid()).unwrap(),
  )
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0]
    .writer_gid_seq()
    .length(),
    0,
  )

  let ros_participants = graph.ros_participants()
  ros_participants.clear()
  assert_eq(graph.ros_participant_count(), 1)
  graph.ros_participants()[0].node_entities_info_seq()[0].add_reader_gid(
    @ros_types.gid_from_guid(subscription.endpoint_guid()).unwrap(),
  )
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0]
    .reader_gid_seq()
    .length(),
    1,
  )
  let snapshot = graph.snapshot()
  snapshot.ros_participants()[0].node_entities_info_seq()[0].add_reader_gid(
    @ros_types.gid_from_guid(subscription.endpoint_guid()).unwrap(),
  )
  assert_eq(
    graph.ros_participants()[0].node_entities_info_seq()[0]
    .reader_gid_seq()
    .length(),
    1,
  )
}
