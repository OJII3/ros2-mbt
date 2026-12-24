///|
test "rmw QoS converts from and to SEDP QoS" {
  let sedp = @rtps_discovery.SedpQos::reliable(depth=7)
  let qos = rmw_qos_from_sedp(sedp).unwrap()
  assert_eq(qos.depth(), 7)
  assert_true(qos.deadline().is_infinite())
  assert_true(qos.liveliness_lease_duration().is_infinite())
  let back = sedp_qos_from_rmw(qos).unwrap()
  assert_eq(back.reliability(), @rtps_discovery.RELIABILITY_RELIABLE)
  assert_eq(back.durability(), @rtps_discovery.DURABILITY_VOLATILE)
  assert_eq(back.history(), @rtps_discovery.HISTORY_KEEP_LAST)
  assert_eq(back.depth(), 7)
  assert_eq(back.deadline_seconds(), 0x7FFFFFFF)
  assert_eq(back.deadline_fraction(), 0xFFFFFFFFU)
  assert_eq(back.liveliness(), @rtps_discovery.LIVELINESS_AUTOMATIC)
  assert_eq(back.liveliness_lease_seconds(), 0x7FFFFFFF)
  assert_eq(back.liveliness_lease_fraction(), 0xFFFFFFFFU)

  let best_effort = @rmw.Qos::best_effort(depth=3)
  let converted = sedp_qos_from_rmw(best_effort).unwrap()
  assert_eq(converted.reliability(), @rtps_discovery.RELIABILITY_BEST_EFFORT)
  let back_qos = rmw_qos_from_sedp(converted).unwrap()
  assert_eq(back_qos.depth(), 3)
  assert_eq(back_qos.reliability(), best_effort.reliability())
  assert_eq(back_qos.durability(), best_effort.durability())
}

///|
test "rmw QoS converts finite DDS durations and fractions" {
  let deadline = @rmw.Duration::new(1UL, 500_000_000UL)
  let lease = @rmw.Duration::new(2UL, 250_000_000UL)
  let qos = @rmw.Qos::reliable()
    .with_deadline(deadline)
    .with_liveliness(ManualByNode)
    .with_liveliness_lease_duration(lease)
  let sedp = sedp_qos_from_rmw(qos).unwrap()
  assert_eq(sedp.deadline_seconds(), 1)
  assert_eq(sedp.deadline_fraction(), 0x80000000U)
  assert_eq(sedp.liveliness(), @rtps_discovery.LIVELINESS_MANUAL_BY_PARTICIPANT)
  assert_eq(sedp.liveliness_lease_seconds(), 2)
  assert_eq(sedp.liveliness_lease_fraction(), 0x40000000U)
  let back = rmw_qos_from_sedp(sedp).unwrap()
  assert_eq(back.deadline(), deadline)
  assert_eq(back.liveliness(), qos.liveliness())
  assert_eq(back.liveliness_lease_duration(), lease)
}

///|
test "rmw QoS maps infinite liveliness with a non-default kind" {
  let qos = @rmw.Qos::reliable()
    .with_liveliness(ManualByTopic)
    .with_liveliness_lease_duration(@rmw.Duration::infinite())
  let sedp = sedp_qos_from_rmw(qos).unwrap()
  assert_eq(sedp.liveliness(), @rtps_discovery.LIVELINESS_MANUAL_BY_TOPIC)
  assert_eq(sedp.liveliness_lease_seconds(), 0x7FFFFFFF)
  assert_eq(sedp.liveliness_lease_fraction(), 0xFFFFFFFFU)
  let back = rmw_qos_from_sedp(sedp).unwrap()
  assert_true(back.liveliness_lease_duration().is_infinite())
  assert_eq(back.liveliness(), qos.liveliness())
}

///|
test "rmw QoS conversion rejects unsupported DDS profiles" {
  let too_long = @rmw.Qos::reliable().with_deadline(
    @rmw.Duration::new(2147483648UL, 0UL),
  )
  assert_true(sedp_qos_from_rmw(too_long) is Err(_))
  let finite_lifespan = @rmw.Qos::reliable().with_lifespan(
    @rmw.Duration::from_seconds(1),
  )
  assert_true(sedp_qos_from_rmw(finite_lifespan) is Err(_))
  let namespaced = @rmw.Qos::reliable().with_avoid_ros_namespace_conventions(
    true,
  )
  assert_true(sedp_qos_from_rmw(namespaced) is Err(_))
  let invalid_depth = @rmw.Qos::best_effort(depth=0)
  assert_true(sedp_qos_from_rmw(invalid_depth) is Err(_))
}

///|
test "rmw graph builds from ROS discovery graph and participant info" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let graph = RosDiscoveryGraph::new()
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let pub_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"pub", 0x03).unwrap(),
  )
  let sub_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"sub", 0x04).unwrap(),
  )
  let pub_hash = "RIHS01_1111111111111111111111111111111111111111111111111111111111111111"
  let publication = ros_topic_to_sedp(
    topic,
    Publication,
    pub_guid,
    qos=@rtps_discovery.SedpQos::best_effort(depth=5),
    type_hash=pub_hash,
  ).unwrap()
  let subscription = ros_topic_to_sedp(
    topic,
    Subscription,
    sub_guid,
    qos=@rtps_discovery.SedpQos::reliable(depth=3),
  ).unwrap()
  graph.ingest(Publication(publication))
  graph.ingest(Subscription(subscription))

  let participant_gid = @ros_types.gid_from_guid(
    @core.Guid::new(prefix, @core.EntityId::new(b"prt", 0xC1).unwrap()),
  ).unwrap()
  let info = @ros_types.ParticipantEntitiesInfo::new(participant_gid)
  let node = @ros_types.NodeEntitiesInfo::new("/demo", "talker")
  node.add_writer_gid(@ros_types.gid_from_guid(pub_guid).unwrap())
  node.add_reader_gid(@ros_types.gid_from_guid(sub_guid).unwrap())
  info.add_node(node)
  graph.ingest_ros_discovery_info(info)

  let rmw_graph = graph.to_rmw_graph()
  assert_eq(rmw_graph.node_names().length(), 1)
  assert_eq(rmw_graph.node_names()[0].full_name(), "/demo/talker")
  assert_eq(rmw_graph.count_publishers("/chatter"), 1)
  assert_eq(rmw_graph.count_subscribers("/chatter"), 1)
  let topics = rmw_graph.topic_names_and_types()
  assert_eq(topics.length(), 1)
  assert_eq(topics[0].name(), "/chatter")
  assert_eq(topics[0].types(), ["std_msgs/msg/String"])
  let publishers = rmw_graph.publishers_info_by_topic("/chatter")
  assert_eq(publishers.length(), 1)
  assert_eq(publishers[0].node_name(), "talker")
  assert_eq(publishers[0].node_namespace(), "/demo")
  assert_eq(publishers[0].type_hash(), pub_hash)
  assert_eq(publishers[0].gid(), pub_guid.to_bytes())
  assert_eq(publishers[0].qos().depth(), 5)
  let subscriptions = rmw_graph.subscriptions_info_by_topic("/chatter")
  assert_eq(subscriptions.length(), 1)
  assert_eq(subscriptions[0].node_name(), "talker")
  assert_eq(subscriptions[0].qos().depth(), 3)
}

///|
test "rmw graph maps service request endpoints to clients and services" {
  let prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let graph = RosDiscoveryGraph::new()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let client_request_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"cli", 0x03).unwrap(),
  )
  let client_reply_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"clr", 0x04).unwrap(),
  )
  let server_request_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"svr", 0x04).unwrap(),
  )
  let server_reply_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"svp", 0x03).unwrap(),
  )
  let request_publication = ros_service_request_to_sedp(
    service,
    Publication,
    client_request_guid,
    related_endpoint=client_reply_guid,
  ).unwrap()
  let request_subscription = ros_service_request_to_sedp(
    service,
    Subscription,
    server_request_guid,
    related_endpoint=server_reply_guid,
  ).unwrap()
  let reply_publication = ros_service_response_to_sedp(
    service,
    Publication,
    server_reply_guid,
    related_endpoint=server_request_guid,
  ).unwrap()
  let reply_subscription = ros_service_response_to_sedp(
    service,
    Subscription,
    client_reply_guid,
    related_endpoint=client_request_guid,
  ).unwrap()
  graph.ingest(Publication(request_publication))
  graph.ingest(Subscription(request_subscription))
  graph.ingest(Publication(reply_publication))
  graph.ingest(Subscription(reply_subscription))

  let participant_gid = @ros_types.gid_from_guid(
    @core.Guid::new(prefix, @core.EntityId::new(b"prt", 0xC1).unwrap()),
  ).unwrap()
  let info = @ros_types.ParticipantEntitiesInfo::new(participant_gid)
  let client = @ros_types.NodeEntitiesInfo::new("/demo", "client")
  client.add_writer_gid(@ros_types.gid_from_guid(client_request_guid).unwrap())
  client.add_reader_gid(@ros_types.gid_from_guid(client_reply_guid).unwrap())
  let server = @ros_types.NodeEntitiesInfo::new("/demo", "server")
  server.add_reader_gid(@ros_types.gid_from_guid(server_request_guid).unwrap())
  server.add_writer_gid(@ros_types.gid_from_guid(server_reply_guid).unwrap())
  info.add_node(client)
  info.add_node(server)
  graph.ingest_ros_discovery_info(info)

  let rmw_graph = graph.to_rmw_graph()
  assert_eq(rmw_graph.node_names().length(), 2)
  let services = rmw_graph.service_names_and_types()
  assert_eq(services.length(), 1)
  assert_eq(services[0].name(), "/add_two_ints")
  assert_eq(services[0].types(), ["example_interfaces/srv/AddTwoInts"])
  assert_eq(rmw_graph.count_clients("/add_two_ints"), 1)
  assert_eq(rmw_graph.count_services("/add_two_ints"), 1)
  assert_eq(rmw_graph.service_endpoints().length(), 2)
  let clients = rmw_graph.clients_info_by_service("/add_two_ints")
  assert_eq(clients.length(), 1)
  assert_eq(clients[0].node_name(), "client")
  assert_eq(clients[0].node_namespace(), "/demo")
  assert_eq(clients[0].reader_gid(), client_reply_guid.to_bytes())
  assert_eq(clients[0].writer_gid(), client_request_guid.to_bytes())
  assert_eq(clients[0].endpoint_gids(), [
    client_reply_guid.to_bytes(),
    client_request_guid.to_bytes(),
  ])
  assert_eq(clients[0].type_name(), "example_interfaces/srv/AddTwoInts")
  assert_eq(clients[0].type_hash(), "")
  let servers = rmw_graph.services_info_by_service("/add_two_ints")
  assert_eq(servers.length(), 1)
  assert_eq(servers[0].node_name(), "server")
  assert_eq(servers[0].reader_gid(), server_request_guid.to_bytes())
  assert_eq(servers[0].writer_gid(), server_reply_guid.to_bytes())
  assert_eq(servers[0].endpoint_gids(), [
    server_request_guid.to_bytes(),
    server_reply_guid.to_bytes(),
  ])
  assert_eq(servers[0].type_hash(), "")
}

///|
test "rmw graph pairs service endpoints by related GUID and fallback identity" {
  let prefix = @core.GuidPrefix::from_array([
    21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32,
  ]).unwrap()
  let graph = RosDiscoveryGraph::new()
  let service = @ros_types.RosService::from_name(
    "/fallback_service", "example_interfaces", "Fallback",
  ).unwrap()
  let request_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"frq", 0x03).unwrap(),
  )
  let reply_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"frp", 0x04).unwrap(),
  )
  // Neither endpoint carries PID_RELATED_ENTITY_GUID; pairing must fall back
  // to matching service name, type, and endpoint kind.
  let request_publication = ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
    type_hash="RIHS01_2222222222222222222222222222222222222222222222222222222222222222",
  ).unwrap()
  let reply_subscription = ros_service_response_to_sedp(
    service,
    Subscription,
    reply_guid,
  ).unwrap()
  graph.ingest(Publication(request_publication))
  graph.ingest(Subscription(reply_subscription))
  let participant_gid = @ros_types.gid_from_guid(
    @core.Guid::new(prefix, @core.EntityId::new(b"prt", 0xC1).unwrap()),
  ).unwrap()
  let info = @ros_types.ParticipantEntitiesInfo::new(participant_gid)
  let node = @ros_types.NodeEntitiesInfo::new("/demo", "fallback_client")
  node.add_writer_gid(@ros_types.gid_from_guid(request_guid).unwrap())
  node.add_reader_gid(@ros_types.gid_from_guid(reply_guid).unwrap())
  info.add_node(node)
  graph.ingest_ros_discovery_info(info)

  let rmw_graph = graph.to_rmw_graph()
  assert_eq(rmw_graph.count_clients("/fallback_service"), 1)
  assert_eq(rmw_graph.count_services("/fallback_service"), 0)
  let clients = rmw_graph.clients_info_by_service("/fallback_service")
  assert_eq(clients.length(), 1)
  assert_eq(clients[0].node_name(), "fallback_client")
  assert_eq(clients[0].reader_gid(), reply_guid.to_bytes())
  assert_eq(clients[0].writer_gid(), request_guid.to_bytes())
  // The request message type hash is not a service type hash.
  assert_eq(clients[0].type_hash(), "")
}

///|
test "rmw graph omits service pair when related GUID is unresolved" {
  let prefix = @core.GuidPrefix::from_array([
    41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52,
  ]).unwrap()
  let graph = RosDiscoveryGraph::new()
  let service = @ros_types.RosService::from_name(
    "/unresolved_service", "example_interfaces", "Unresolved",
  ).unwrap()
  let request_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"urq", 0x03).unwrap(),
  )
  let reply_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"urp", 0x04).unwrap(),
  )
  let missing_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"mis", 0x03).unwrap(),
  )
  // The request names a response GUID that is not present. Even though a
  // matching response exists, the pair must not fall back to identity matching.
  let request_publication = ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
    related_endpoint=missing_guid,
  ).unwrap()
  let reply_subscription = ros_service_response_to_sedp(
    service,
    Subscription,
    reply_guid,
  ).unwrap()
  graph.ingest(Publication(request_publication))
  graph.ingest(Subscription(reply_subscription))
  let rmw_graph = graph.to_rmw_graph()
  assert_eq(rmw_graph.count_clients("/unresolved_service"), 0)
  assert_eq(rmw_graph.count_services("/unresolved_service"), 0)
  assert_eq(rmw_graph.service_endpoints().length(), 0)
}

///|
test "rmw graph omits service pair when related GUID is malformed" {
  let prefix = @core.GuidPrefix::from_array([
    61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72,
  ]).unwrap()
  let graph = RosDiscoveryGraph::new()
  let service = @ros_types.RosService::from_name(
    "/malformed_service", "example_interfaces", "Malformed",
  ).unwrap()
  let request_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"mrq", 0x03).unwrap(),
  )
  let reply_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"mrp", 0x04).unwrap(),
  )
  let request_publication = ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
  ).unwrap()
  request_publication.add_parameter(
    @core.Parameter::new(
      @core.PID_RELATED_ENTITY_GUID,
      Bytes::from_array([1, 2, 3]),
    ),
  )
  let reply_subscription = ros_service_response_to_sedp(
    service,
    Subscription,
    reply_guid,
  ).unwrap()
  graph.ingest(Publication(request_publication))
  graph.ingest(Subscription(reply_subscription))
  let rmw_graph = graph.to_rmw_graph()
  assert_eq(rmw_graph.count_clients("/malformed_service"), 0)
  assert_eq(rmw_graph.count_services("/malformed_service"), 0)
  assert_eq(rmw_graph.service_endpoints().length(), 0)
}

///|
test "rmw graph omits service pair when response relation mismatches absent request relation" {
  let prefix = @core.GuidPrefix::from_array([
    81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92,
  ]).unwrap()
  let graph = RosDiscoveryGraph::new()
  let service = @ros_types.RosService::from_name(
    "/response_mismatch_service", "example_interfaces", "ResponseMismatch",
  ).unwrap()
  let request_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"rmq", 0x03).unwrap(),
  )
  let reply_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"rmp", 0x04).unwrap(),
  )
  let other_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"oth", 0x03).unwrap(),
  )
  let request_publication = ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
  ).unwrap()
  let reply_subscription = ros_service_response_to_sedp(
    service,
    Subscription,
    reply_guid,
    related_endpoint=other_guid,
  ).unwrap()
  graph.ingest(Publication(request_publication))
  graph.ingest(Subscription(reply_subscription))
  let rmw_graph = graph.to_rmw_graph()
  assert_eq(rmw_graph.count_clients("/response_mismatch_service"), 0)
  assert_eq(rmw_graph.count_services("/response_mismatch_service"), 0)
  assert_eq(rmw_graph.service_endpoints().length(), 0)
}

///|
test "rmw graph omits service pair when response relation is malformed" {
  let prefix = @core.GuidPrefix::from_array([
    93, 94, 95, 96, 97, 98, 99, 100, 101, 102, 103, 104,
  ]).unwrap()
  let graph = RosDiscoveryGraph::new()
  let service = @ros_types.RosService::from_name(
    "/malformed_response_service", "example_interfaces", "MalformedResponse",
  ).unwrap()
  let request_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"bmq", 0x03).unwrap(),
  )
  let reply_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"bmp", 0x04).unwrap(),
  )
  let request_publication = ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
  ).unwrap()
  let reply_subscription = ros_service_response_to_sedp(
    service,
    Subscription,
    reply_guid,
  ).unwrap()
  reply_subscription.add_parameter(
    @core.Parameter::new(
      @core.PID_RELATED_ENTITY_GUID,
      Bytes::from_array([1, 2, 3]),
    ),
  )
  graph.ingest(Publication(request_publication))
  graph.ingest(Subscription(reply_subscription))
  let rmw_graph = graph.to_rmw_graph()
  assert_eq(rmw_graph.count_clients("/malformed_response_service"), 0)
  assert_eq(rmw_graph.count_services("/malformed_response_service"), 0)
  assert_eq(rmw_graph.service_endpoints().length(), 0)
}

///|
test "rmw graph omits service pair when response relation points to another request" {
  let prefix = @core.GuidPrefix::from_array([
    105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116,
  ]).unwrap()
  let graph = RosDiscoveryGraph::new()
  let service = @ros_types.RosService::from_name(
    "/mismatched_relation_service", "example_interfaces", "MismatchedRelation",
  ).unwrap()
  let request_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"cmq", 0x03).unwrap(),
  )
  let reply_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"cmp", 0x04).unwrap(),
  )
  let other_request_guid = @core.Guid::new(
    prefix,
    @core.EntityId::new(b"coq", 0x03).unwrap(),
  )
  let request_publication = ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
    related_endpoint=reply_guid,
  ).unwrap()
  let reply_subscription = ros_service_response_to_sedp(
    service,
    Subscription,
    reply_guid,
    related_endpoint=other_request_guid,
  ).unwrap()
  graph.ingest(Publication(request_publication))
  graph.ingest(Subscription(reply_subscription))
  let rmw_graph = graph.to_rmw_graph()
  assert_eq(rmw_graph.count_clients("/mismatched_relation_service"), 0)
  assert_eq(rmw_graph.count_services("/mismatched_relation_service"), 0)
  assert_eq(rmw_graph.service_endpoints().length(), 0)
}

///|
test "rmw QoS conversion handles boundaries and malformed SEDP values" {
  let base = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_VOLATILE,
    @rtps_discovery.HISTORY_KEEP_LAST,
    10,
  )
  let boundary = base.with_deadline(0x7FFFFFFF, 0U).unwrap()
  let boundary_qos = rmw_qos_from_sedp(boundary).unwrap()
  assert_eq(boundary_qos.deadline(), @rmw.Duration::new(0x7FFFFFFFUL, 0UL))
  let zero_duration = base.with_deadline(0, 0U).unwrap()
  let zero_qos = rmw_qos_from_sedp(zero_duration).unwrap()
  assert_true(zero_qos.deadline().is_unspecified())
  let normalized = sedp_qos_from_rmw(zero_qos).unwrap()
  assert_eq(normalized.deadline_seconds(), 0x7FFFFFFF)
  assert_eq(normalized.deadline_fraction(), 0xFFFFFFFFU)
  let persistent = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_PERSISTENT,
    @rtps_discovery.HISTORY_KEEP_LAST,
    10,
  )
  let persistent_qos = rmw_qos_from_sedp(persistent).unwrap()
  assert_eq(
    persistent_qos.durability(),
    @rmw.Qos::transient_local().durability(),
  )
  assert_true(
    rmw_qos_from_sedp(@rtps_discovery.SedpQos::new(99U, 0U, 0U, 1)) is Err(_),
  )
  assert_true(
    rmw_qos_from_sedp(
      @rtps_discovery.SedpQos::new(
        @rtps_discovery.RELIABILITY_RELIABLE,
        @rtps_discovery.DURABILITY_VOLATILE,
        @rtps_discovery.HISTORY_KEEP_LAST,
        10,
      ).with_data_representation([@rtps_discovery.DATA_REPRESENTATION_XCDR2]),
    )
    is Err(_),
  )
  assert_true(dds_liveliness_to_rmw(3U) is Err(_))
}

///|
test "rmw QoS conversion handles KEEP_ALL and XCDR2 consistently" {
  let qos : @rmw.Qos = @rmw.Qos::new(Reliable, Volatile, KeepAll, 0)
  let sedp = sedp_qos_from_rmw(qos).unwrap()
  assert_eq(sedp.history(), @rtps_discovery.HISTORY_KEEP_ALL)
  assert_eq(sedp.depth(), 0)
  let xcdr2 = @rmw.Qos::reliable().with_data_representation([
    @rmw.DATA_REPRESENTATION_XCDR2,
  ])
  assert_true(sedp_qos_from_rmw(xcdr2) is Err(_))
  let mixed = @rmw.Qos::reliable().with_data_representation([
    @rmw.DATA_REPRESENTATION_XCDR1,
    @rmw.DATA_REPRESENTATION_XCDR2,
  ])
  assert_true(sedp_qos_from_rmw(mixed) is Err(_))
  let unspecified = @rmw.Qos::reliable()
  let converted = sedp_qos_from_rmw(unspecified).unwrap()
  assert_eq(converted.deadline_seconds(), 0x7FFFFFFF)
  assert_eq(converted.deadline_fraction(), 0xFFFFFFFFU)
  assert_eq(converted.liveliness_lease_seconds(), 0x7FFFFFFF)
  assert_eq(converted.liveliness_lease_fraction(), 0xFFFFFFFFU)
  let back = rmw_qos_from_sedp(converted).unwrap()
  assert_true(back.deadline().is_infinite())
  assert_true(back.liveliness_lease_duration().is_infinite())
}

///|
async test "RosParticipant::to_rmw_graph includes local endpoints and node" {
  let context = dispatch_test_participant()
  defer context.close()
  let participant = context.participant
  participant.set_ros_node_identity("/demo", "local_talker").unwrap()
  participant.register_default_ros_discovery_info().unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let publisher_id = @core.EntityId::new(b"loc", 0x03).unwrap()
  let subscription_id = @core.EntityId::new(b"lcs", 0x04).unwrap()
  let type_hash = "RIHS01_3333333333333333333333333333333333333333333333333333333333333333"
  participant
  .register_topic_endpoint(
    topic,
    Publication,
    publisher_id,
    @rtps_discovery.SedpQos::reliable(depth=4),
    type_hash~,
  )
  .unwrap()
  participant
  .register_topic_endpoint(
    topic,
    Subscription,
    subscription_id,
    @rtps_discovery.SedpQos::best_effort(depth=2),
  )
  .unwrap()

  let rmw_graph = participant.to_rmw_graph()
  assert_eq(rmw_graph.node_names().length(), 1)
  assert_eq(rmw_graph.node_names()[0].full_name(), "/demo/local_talker")
  assert_eq(rmw_graph.count_publishers("/chatter"), 1)
  assert_eq(rmw_graph.count_subscribers("/chatter"), 1)
  let topics = rmw_graph.topic_names_and_types()
  assert_eq(topics.length(), 1)
  assert_eq(topics[0].name(), "/chatter")
  assert_eq(topics[0].types(), ["std_msgs/msg/String"])
  assert_false(
    topics.any(fn(topic_info) {
      topic_info.name() == @ros_types.ROS_DISCOVERY_INFO_TOPIC_NAME
    }),
  )
  let prefix = participant.participant().participant_guid().prefix()
  let publishers = rmw_graph.publishers_info_by_topic("/chatter")
  assert_eq(publishers.length(), 1)
  assert_eq(publishers[0].node_name(), "local_talker")
  assert_eq(publishers[0].node_namespace(), "/demo")
  assert_eq(publishers[0].type_hash(), type_hash)
  assert_eq(
    publishers[0].gid(),
    @core.Guid::new(prefix, publisher_id).to_bytes(),
  )
  assert_eq(publishers[0].qos().depth(), 4)
  let subscriptions = rmw_graph.subscriptions_info_by_topic("/chatter")
  assert_eq(subscriptions.length(), 1)
  assert_eq(subscriptions[0].node_name(), "local_talker")
  assert_eq(
    subscriptions[0].gid(),
    @core.Guid::new(prefix, subscription_id).to_bytes(),
  )
  assert_eq(subscriptions[0].qos().depth(), 2)
  // The remote-only snapshot does not include local endpoints.
  assert_eq(participant.graph().to_rmw_graph().count_publishers("/chatter"), 0)
}
