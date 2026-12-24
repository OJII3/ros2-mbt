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
fn bridge_test_guid(
  prefix : @rtps_core.GuidPrefix,
  kind : Byte,
) -> @rtps_core.Guid {
  @rtps_core.Guid::new(prefix, @rtps_core.EntityId::new(b"tst", kind).unwrap())
}

///|
test "rmw graph builds from endpoints and participant info" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let pub_guid = bridge_test_guid(prefix, 0x03)
  let sub_guid = bridge_test_guid(prefix, 0x04)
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
  let participant_gid = @ros_types.gid_from_guid(bridge_test_guid(prefix, 0xC1)).unwrap()
  let info = @ros_types.ParticipantEntitiesInfo::new(participant_gid)
  let node = @ros_types.NodeEntitiesInfo::new("/demo", "talker")
  node.add_writer_gid(@ros_types.gid_from_guid(pub_guid).unwrap())
  node.add_reader_gid(@ros_types.gid_from_guid(sub_guid).unwrap())
  info.add_node(node)

  let rmw_graph = rmw_graph_from_endpoints([info], [subscription, publication])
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
  assert_eq(subscriptions[0].qos().depth(), 3)
}

///|
test "rmw graph pairs service endpoints by related GUID and fallback identity" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32,
  ]).unwrap()
  let service = @ros_types.RosService::from_name(
    "/fallback_service", "example_interfaces", "Fallback",
  ).unwrap()
  let request_guid = bridge_test_guid(prefix, 0x03)
  let reply_guid = bridge_test_guid(prefix, 0x04)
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
  let participant_gid = @ros_types.gid_from_guid(bridge_test_guid(prefix, 0xC1)).unwrap()
  let info = @ros_types.ParticipantEntitiesInfo::new(participant_gid)
  let node = @ros_types.NodeEntitiesInfo::new("/demo", "fallback_client")
  node.add_writer_gid(@ros_types.gid_from_guid(request_guid).unwrap())
  node.add_reader_gid(@ros_types.gid_from_guid(reply_guid).unwrap())
  info.add_node(node)

  let rmw_graph = rmw_graph_from_endpoints([info], [
    request_publication, reply_subscription,
  ])
  assert_eq(rmw_graph.count_clients("/fallback_service"), 1)
  assert_eq(rmw_graph.count_services("/fallback_service"), 0)
  let clients = rmw_graph.clients_info_by_service("/fallback_service")
  assert_eq(clients.length(), 1)
  assert_eq(clients[0].node_name(), "fallback_client")
  assert_eq(clients[0].reader_gid(), reply_guid.to_bytes())
  assert_eq(clients[0].writer_gid(), request_guid.to_bytes())
  assert_eq(clients[0].type_name(), "example_interfaces/srv/Fallback")
}

///|
test "DDS service identity helpers decode request and response endpoints" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44,
  ]).unwrap()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let request_guid = bridge_test_guid(prefix, 0x03)
  let response_guid = bridge_test_guid(prefix, 0x04)
  let request = ros_service_request_to_sedp(service, Publication, request_guid).unwrap()
  let response = ros_service_response_to_sedp(
    service,
    Subscription,
    response_guid,
  ).unwrap()
  assert_eq(
    rmw_service_name_from_dds(request.topic_name()).unwrap(),
    ("/add_two_ints", true),
  )
  assert_eq(
    rmw_service_name_from_dds(response.topic_name()).unwrap(),
    ("/add_two_ints", false),
  )
  assert_eq(
    rmw_service_request_identity(request).unwrap(),
    ("/add_two_ints", "example_interfaces/srv/AddTwoInts"),
  )
  assert_eq(
    rmw_service_response_identity(response).unwrap(),
    ("/add_two_ints", "example_interfaces/srv/AddTwoInts"),
  )
  assert_true(rmw_service_name_from_dds("rt/chatter") is Err(_))
  assert_true(rmw_service_name_from_dds("rq/Request") is Err(_))
}

///|
test "rmw endpoint sorting is deterministic by GUID bytes" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56,
  ]).unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/sort", "std_msgs", "msg", "String",
  ).unwrap()
  let low = bridge_test_guid(prefix, 0x03)
  let high = bridge_test_guid(prefix, 0x04)
  let low_endpoint = ros_topic_to_sedp(topic, Publication, low).unwrap()
  let high_endpoint = ros_topic_to_sedp(topic, Publication, high).unwrap()
  let sorted = rmw_sort_endpoints_by_gid([high_endpoint, low_endpoint])
  assert_eq(sorted[0].endpoint_guid(), low)
  assert_eq(sorted[1].endpoint_guid(), high)
}

///|
test "ros endpoint locator helper recognizes UDP v4 locators" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68,
  ]).unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/locator", "std_msgs", "msg", "String",
  ).unwrap()
  let endpoint = ros_topic_to_sedp(
    topic,
    Publication,
    bridge_test_guid(prefix, 0x03),
  ).unwrap()
  assert_false(ros_endpoint_has_udp_v4_locator(endpoint))
  endpoint.add_unicast_locator(
    @rtps_core.Locator::udp_v4(b"\x7F\x00\x00\x01", 7400U).unwrap(),
  )
  assert_true(ros_endpoint_has_udp_v4_locator(endpoint))
}
