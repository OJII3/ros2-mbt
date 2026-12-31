///|
test "rmw QoS converts from and to SEDP QoS" {
  let sedp = @rtps_discovery.SedpQos::reliable(depth=7)
  let qos = rmw_qos_from_sedp(sedp).unwrap()
  assert_eq(qos.depth(), 7)
  assert_true(qos.deadline().is_infinite())
  assert_true(qos.lifespan().is_infinite())
  assert_true(qos.liveliness_lease_duration().is_infinite())
  let back = sedp_qos_from_rmw(qos).unwrap()
  assert_eq(back.reliability(), @rtps_discovery.RELIABILITY_RELIABLE)
  assert_eq(back.durability(), @rtps_discovery.DURABILITY_VOLATILE)
  assert_eq(back.history(), @rtps_discovery.HISTORY_KEEP_LAST)
  assert_eq(back.depth(), 7)
  assert_eq(back.deadline_seconds(), 0x7FFFFFFF)
  assert_eq(back.deadline_fraction(), 0xFFFFFFFFU)
  assert_eq(back.lifespan_seconds(), 0x7FFFFFFF)
  assert_eq(back.lifespan_fraction(), 0xFFFFFFFFU)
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
  assert_true(normalized.deadline_unspecified())
  let persistent = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_PERSISTENT,
    @rtps_discovery.HISTORY_KEEP_LAST,
    10,
  )
  assert_true(
    match rmw_qos_from_sedp(persistent) {
      Err(message) => message.kind() == Unsupported
      Ok(_) => false
    },
  )
  let transient = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_TRANSIENT,
    @rtps_discovery.HISTORY_KEEP_LAST,
    10,
  )
  assert_true(
    match rmw_qos_from_sedp(transient) {
      Err(message) => message.kind() == Unsupported
      Ok(_) => false
    },
  )
  let invalid_durability = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    99U,
    @rtps_discovery.HISTORY_KEEP_LAST,
    10,
  )
  assert_true(
    match rmw_qos_from_sedp(invalid_durability) {
      Err(message) => message.kind() == Protocol
      Ok(_) => false
    },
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
  match sedp_qos_from_rmw(xcdr2) {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) => fail("XCDR2 must be rejected before projection")
  }
  let mixed = @rmw.Qos::reliable().with_data_representation([
    @rmw.DATA_REPRESENTATION_XCDR1,
    @rmw.DATA_REPRESENTATION_XCDR2,
  ])
  match sedp_qos_from_rmw(mixed) {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) => fail("a set advertising XCDR2 must be rejected before projection")
  }
  let unspecified = @rmw.Qos::reliable()
  let converted = sedp_qos_from_rmw(unspecified).unwrap()
  assert_eq(converted.deadline_seconds(), 0x7FFFFFFF)
  assert_eq(converted.deadline_fraction(), 0xFFFFFFFFU)
  assert_true(converted.deadline_unspecified())
  assert_eq(converted.liveliness_lease_seconds(), 0x7FFFFFFF)
  assert_eq(converted.liveliness_lease_fraction(), 0xFFFFFFFFU)
  assert_true(converted.liveliness_lease_unspecified())
  let back = rmw_qos_from_sedp(converted).unwrap()
  assert_true(back.deadline().is_unspecified())
  assert_true(back.liveliness_lease_duration().is_unspecified())
}

///|
test "rmw QoS normalizes mixed SEDP data representations and rejects unsupported sets" {
  let base = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_VOLATILE,
    @rtps_discovery.HISTORY_KEEP_LAST,
    10,
  )
  let mixed = base.with_data_representation([
    @rtps_discovery.DATA_REPRESENTATION_XCDR1,
    @rtps_discovery.DATA_REPRESENTATION_XCDR2,
  ])
  let normalized = rmw_qos_from_sedp(mixed).unwrap()
  assert_eq(normalized.data_representation(), [@rmw.DATA_REPRESENTATION_XCDR1])
  let xcdr2 = base.with_data_representation([
    @rtps_discovery.DATA_REPRESENTATION_XCDR2,
  ])
  assert_true(
    match rmw_qos_from_sedp(xcdr2) {
      Err(message) => message.kind() == Unsupported
      Ok(_) => false
    },
  )
  let unknown = base.with_data_representation([99])
  assert_true(
    match rmw_qos_from_sedp(unknown) {
      Err(message) => message.kind() == Unsupported
      Ok(_) => false
    },
  )
  let empty = base.with_data_representation([])
  assert_true(
    match rmw_qos_from_sedp(empty) {
      Err(message) => message.kind() == InvalidArgument
      Ok(_) => false
    },
  )
  let local_mixed = @rmw.Qos::reliable().with_data_representation([
    @rmw.DATA_REPRESENTATION_XCDR1,
    @rmw.DATA_REPRESENTATION_XCDR2,
  ])
  assert_true(sedp_qos_from_rmw(local_mixed) is Err(_))
}

///|
test "rmw and runtime QoS matchers agree for unspecified vs explicit infinite durations" {
  let offered = @rmw.Qos::reliable().with_deadline(@rmw.Duration::unspecified())
  let requested = @rmw.Qos::reliable().with_deadline(@rmw.Duration::infinite())
  assert_false(offered.compatible_with(requested))
  let offered_sedp = sedp_qos_from_rmw(offered).unwrap()
  let requested_sedp = sedp_qos_from_rmw(requested).unwrap()
  assert_eq(offered_sedp.deadline_seconds(), 0x7FFFFFFF)
  assert_eq(requested_sedp.deadline_seconds(), 0x7FFFFFFF)
  assert_true(offered_sedp.deadline_unspecified())
  assert_false(requested_sedp.deadline_unspecified())
  assert_false(offered_sedp.compatible_with(requested_sedp))

  let offered_lease = @rmw.Qos::reliable().with_liveliness_lease_duration(
    @rmw.Duration::unspecified(),
  )
  let requested_lease = @rmw.Qos::reliable().with_liveliness_lease_duration(
    @rmw.Duration::infinite(),
  )
  assert_false(offered_lease.compatible_with(requested_lease))
  let offered_lease_sedp = sedp_qos_from_rmw(offered_lease).unwrap()
  let requested_lease_sedp = sedp_qos_from_rmw(requested_lease).unwrap()
  assert_eq(offered_lease_sedp.liveliness_lease_seconds(), 0x7FFFFFFF)
  assert_eq(requested_lease_sedp.liveliness_lease_seconds(), 0x7FFFFFFF)
  assert_true(offered_lease_sedp.liveliness_lease_unspecified())
  assert_false(requested_lease_sedp.liveliness_lease_unspecified())
  assert_false(offered_lease_sedp.compatible_with(requested_lease_sedp))
}

///|
test "rmw QoS preserves lifespan across SEDP conversion" {
  let finite = @rmw.Qos::reliable().with_lifespan(
    @rmw.Duration::new(4UL, 250_000_000UL),
  )
  let sedp = sedp_qos_from_rmw(finite).unwrap()
  assert_eq(sedp.lifespan_seconds(), 4)
  assert_eq(sedp.lifespan_fraction(), 0x40000000U)
  let back = rmw_qos_from_sedp(sedp).unwrap()
  assert_eq(back.lifespan(), @rmw.Duration::new(4UL, 250_000_000UL))

  let unspecified = @rmw.Qos::reliable()
  let sedp_unspecified = sedp_qos_from_rmw(unspecified).unwrap()
  assert_eq(sedp_unspecified.lifespan_seconds(), 0x7FFFFFFF)
  assert_eq(sedp_unspecified.lifespan_fraction(), 0xFFFFFFFFU)
  let back_unspecified = rmw_qos_from_sedp(sedp_unspecified).unwrap()
  assert_true(back_unspecified.lifespan().is_infinite())

  let infinite = @rmw.Qos::reliable().with_lifespan(@rmw.Duration::infinite())
  let sedp_infinite = sedp_qos_from_rmw(infinite).unwrap()
  assert_eq(sedp_infinite.lifespan_seconds(), 0x7FFFFFFF)
  assert_eq(sedp_infinite.lifespan_fraction(), 0xFFFFFFFFU)
  let back_infinite = rmw_qos_from_sedp(sedp_infinite).unwrap()
  assert_true(back_infinite.lifespan().is_infinite())

  let too_long = @rmw.Qos::reliable().with_lifespan(
    @rmw.Duration::new(2147483648UL, 0UL),
  )
  assert_true(sedp_qos_from_rmw(too_long) is Err(_))

  let omitted_endpoint = @rtps_discovery.SedpEndpointData::new(
    Publication,
    bridge_test_guid(
      @rtps_core.GuidPrefix::from_array([
        117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 128,
      ]).unwrap(),
      0x03,
    ),
    "rt/lifespan",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let omitted_sedp = omitted_endpoint.qos().unwrap()
  assert_eq(omitted_sedp.lifespan_seconds(), 0x7FFFFFFF)
  assert_eq(omitted_sedp.lifespan_fraction(), 0xFFFFFFFFU)
  let omitted_qos = rmw_qos_from_sedp(omitted_sedp).unwrap()
  assert_true(omitted_qos.lifespan().is_infinite())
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
  let topic = @ros_endpoints.RosTopic::from_name(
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
  let participant_gid = @dds_discovery.gid_from_guid(
    bridge_test_guid(prefix, 0xC1),
  ).unwrap()
  let info = @rmw_dds_common.ParticipantEntitiesInfo::new(participant_gid)
  let node = @rmw_dds_common.NodeEntitiesInfo::new("/demo", "talker")
  node.add_writer_gid(@dds_discovery.gid_from_guid(pub_guid).unwrap())
  node.add_reader_gid(@dds_discovery.gid_from_guid(sub_guid).unwrap())
  info.add_node(node)

  let rmw_graph = rmw_graph_from_endpoints([info], [subscription, publication]).graph()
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
  let service = @ros_endpoints.RosService::from_name(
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
  let participant_gid = @dds_discovery.gid_from_guid(
    bridge_test_guid(prefix, 0xC1),
  ).unwrap()
  let info = @rmw_dds_common.ParticipantEntitiesInfo::new(participant_gid)
  let node = @rmw_dds_common.NodeEntitiesInfo::new("/demo", "fallback_client")
  node.add_writer_gid(@dds_discovery.gid_from_guid(request_guid).unwrap())
  node.add_reader_gid(@dds_discovery.gid_from_guid(reply_guid).unwrap())
  info.add_node(node)

  let rmw_graph = rmw_graph_from_endpoints([info], [
    request_publication, reply_subscription,
  ]).graph()
  assert_eq(rmw_graph.count_clients("/fallback_service"), 1)
  assert_eq(rmw_graph.count_services("/fallback_service"), 0)
  let clients = rmw_graph.clients_info_by_service("/fallback_service")
  assert_eq(clients.length(), 1)
  assert_eq(clients[0].node_name(), "fallback_client")
  assert_eq(clients[0].reader_gid(), Some(reply_guid.to_bytes()))
  assert_eq(clients[0].writer_gid(), Some(request_guid.to_bytes()))
  assert_eq(clients[0].type_name(), "example_interfaces/srv/Fallback")
}

///|
test "rmw service response pairing rejects malformed and mismatched related GUIDs" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    153, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 164,
  ]).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/pairing_service", "example_interfaces", "Pairing",
  ).unwrap()
  let request_guid = bridge_test_guid(prefix, 0x03)
  let other_request_guid = bridge_test_guid(prefix, 0x05)
  let malformed_guid = bridge_test_guid(prefix, 0x04)
  let mismatched_guid = bridge_test_guid(prefix, 0x06)
  let valid_guid = bridge_test_guid(prefix, 0x07)
  let request = ros_service_request_to_sedp(service, Publication, request_guid).unwrap()
  let malformed_response = ros_service_response_to_sedp(
    service,
    Subscription,
    malformed_guid,
  ).unwrap()
  malformed_response.add_parameter(
    @rtps_core.Parameter::new(
      @rtps_core.PID_RELATED_ENTITY_GUID,
      Bytes::from_array([1, 2, 3]),
    ),
  )
  let mismatched_response = ros_service_response_to_sedp(
    service,
    Subscription,
    mismatched_guid,
    related_endpoint=other_request_guid,
  ).unwrap()
  let valid_response = ros_service_response_to_sedp(
    service,
    Subscription,
    valid_guid,
  ).unwrap()
  assert_true(
    rmw_find_service_response(request, [malformed_response], []) is None,
  )
  assert_true(
    rmw_find_service_response(request, [mismatched_response], []) is None,
  )
  assert_true(
    rmw_find_service_response(
      request,
      [malformed_response, mismatched_response],
      [],
    )
    is None,
  )
  let paired = rmw_find_service_response(
    request,
    [malformed_response, mismatched_response, valid_response],
    [],
  ).unwrap()
  assert_eq(paired.endpoint_guid(), valid_guid)
  let malformed_request = ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
  ).unwrap()
  malformed_request.add_parameter(
    @rtps_core.Parameter::new(
      @rtps_core.PID_RELATED_ENTITY_GUID,
      Bytes::from_array([1, 2, 3]),
    ),
  )
  assert_true(
    rmw_find_service_response(malformed_request, [valid_response], []) is None,
  )
}

///|
test "rmw service response pairing rejects unresolvable request relations" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    165, 166, 167, 168, 169, 170, 171, 172, 173, 174, 175, 176,
  ]).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/unresolvable_service", "example_interfaces", "Unresolvable",
  ).unwrap()
  let request_guid = bridge_test_guid(prefix, 0x03)
  let response_guid = bridge_test_guid(prefix, 0x04)
  let missing_response_guid = bridge_test_guid(prefix, 0x05)
  let other_request_guid = bridge_test_guid(prefix, 0x06)
  let fallback_response = ros_service_response_to_sedp(
    service,
    Subscription,
    response_guid,
  ).unwrap()
  let request_with_missing_relation = ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
    related_endpoint=missing_response_guid,
  ).unwrap()
  assert_true(
    rmw_find_service_response(
      request_with_missing_relation,
      [fallback_response],
      [],
    )
    is None,
  )
  let request = ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
    related_endpoint=response_guid,
  ).unwrap()
  let mismatched_response = ros_service_response_to_sedp(
    service,
    Subscription,
    response_guid,
    related_endpoint=other_request_guid,
  ).unwrap()
  assert_true(
    rmw_find_service_response(request, [mismatched_response], []) is None,
  )
  let malformed_response = ros_service_response_to_sedp(
    service,
    Subscription,
    response_guid,
  ).unwrap()
  malformed_response.add_parameter(
    @rtps_core.Parameter::new(
      @rtps_core.PID_RELATED_ENTITY_GUID,
      Bytes::from_array([1, 2, 3]),
    ),
  )
  assert_true(
    rmw_find_service_response(request, [malformed_response], []) is None,
  )
  let linked_response = ros_service_response_to_sedp(
    service,
    Subscription,
    response_guid,
    related_endpoint=request_guid,
  ).unwrap()
  let paired = rmw_find_service_response(request, [linked_response], []).unwrap()
  assert_eq(paired.endpoint_guid(), response_guid)
}

///|
test "rmw service response pairing picks the first unused response in GUID order" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    177, 178, 179, 180, 181, 182, 183, 184, 185, 186, 187, 188,
  ]).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/ordered_service", "example_interfaces", "Ordered",
  ).unwrap()
  let low_guid = bridge_test_guid(prefix, 0x03)
  let high_guid = bridge_test_guid(prefix, 0x04)
  let request_guid = bridge_test_guid(prefix, 0x05)
  let request = ros_service_request_to_sedp(service, Publication, request_guid).unwrap()
  let low_response = ros_service_response_to_sedp(
    service,
    Subscription,
    low_guid,
  ).unwrap()
  let high_response = ros_service_response_to_sedp(
    service,
    Subscription,
    high_guid,
  ).unwrap()
  let first = rmw_find_service_response(
    request,
    [low_response, high_response],
    [],
  ).unwrap()
  assert_eq(first.endpoint_guid(), low_guid)
  let second = rmw_find_service_response(
    request,
    [low_response, high_response],
    [low_guid.to_bytes()],
  ).unwrap()
  assert_eq(second.endpoint_guid(), high_guid)
  let low_first = rmw_graph_from_endpoints([], [
    request, low_response, high_response,
  ]).graph()
  let high_first = rmw_graph_from_endpoints([], [
    request, high_response, low_response,
  ]).graph()
  assert_eq(low_first.clients_info_by_service("/ordered_service").length(), 1)
  assert_eq(high_first.clients_info_by_service("/ordered_service").length(), 1)
  assert_eq(
    low_first.clients_info_by_service("/ordered_service")[0].reader_gid(),
    Some(low_guid.to_bytes()),
  )
  assert_eq(
    high_first.clients_info_by_service("/ordered_service")[0].reader_gid(),
    Some(low_guid.to_bytes()),
  )
}

///|
test "DDS service identity helpers decode request and response endpoints" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44,
  ]).unwrap()
  let service = @ros_endpoints.RosService::from_name(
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
  let topic = @ros_endpoints.RosTopic::from_name(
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
  let topic = @ros_endpoints.RosTopic::from_name(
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

  let v6 = @rtps_core.Locator::new(
    @rtps_core.LOCATOR_KIND_UDP_V6,
    7400U,
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01",
  ).unwrap()
  let v6_only = ros_topic_to_sedp(
    topic,
    Publication,
    bridge_test_guid(prefix, 0x04),
  ).unwrap()
  v6_only.add_unicast_locator(v6)
  assert_false(ros_endpoint_has_udp_v4_locator(v6_only))

  let multicast_v4 = ros_topic_to_sedp(
    topic,
    Publication,
    bridge_test_guid(prefix, 0x05),
  ).unwrap()
  multicast_v4.add_unicast_locator(v6)
  multicast_v4.add_multicast_locator(
    @rtps_core.Locator::udp_v4(b"\xE0\x00\x00\xFB", 7400U).unwrap(),
  )
  assert_true(ros_endpoint_has_udp_v4_locator(multicast_v4))
}

///|
test "rmw graph skips service pairs with invalid response QoS" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80,
  ]).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/qos_service", "example_interfaces", "Qos",
  ).unwrap()
  let request_guid = bridge_test_guid(prefix, 0x03)
  let reply_guid = bridge_test_guid(prefix, 0x04)
  let request = ros_service_request_to_sedp(service, Publication, request_guid).unwrap()

  let xcdr2_response = ros_service_response_to_sedp(
    service,
    Subscription,
    reply_guid,
  ).unwrap()
  xcdr2_response.add_parameter(
    @rtps_discovery.qos_data_representation([
      @rtps_discovery.DATA_REPRESENTATION_XCDR2,
    ]),
  )
  let xcdr2_graph = rmw_graph_from_endpoints([], [request, xcdr2_response]).graph()
  assert_eq(xcdr2_graph.count_clients("/qos_service"), 0)
  assert_eq(xcdr2_graph.count_services("/qos_service"), 0)

  let persistent_response = ros_service_response_to_sedp(
    service,
    Subscription,
    reply_guid,
  ).unwrap()
  persistent_response.add_parameter(
    @rtps_discovery.qos_durability(@rtps_discovery.DURABILITY_PERSISTENT),
  )
  let persistent_graph = rmw_graph_from_endpoints([], [
    request, persistent_response,
  ]).graph()
  assert_eq(persistent_graph.count_clients("/qos_service"), 0)
  assert_eq(persistent_graph.count_services("/qos_service"), 0)
}

///|
test "rmw graph skips service pairs with invalid request QoS" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140,
  ]).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/request_qos_service", "example_interfaces", "RequestQos",
  ).unwrap()
  let request_guid = bridge_test_guid(prefix, 0x03)
  let reply_guid = bridge_test_guid(prefix, 0x04)
  let response = ros_service_response_to_sedp(service, Subscription, reply_guid).unwrap()

  let xcdr2_request = ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
  ).unwrap()
  xcdr2_request.add_parameter(
    @rtps_discovery.qos_data_representation([
      @rtps_discovery.DATA_REPRESENTATION_XCDR2,
    ]),
  )
  let xcdr2_graph = rmw_graph_from_endpoints([], [xcdr2_request, response]).graph()
  assert_eq(xcdr2_graph.count_clients("/request_qos_service"), 0)
  assert_eq(xcdr2_graph.count_services("/request_qos_service"), 0)

  let persistent_request = ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
  ).unwrap()
  persistent_request.add_parameter(
    @rtps_discovery.qos_durability(@rtps_discovery.DURABILITY_PERSISTENT),
  )
  let persistent_graph = rmw_graph_from_endpoints([], [
    persistent_request, response,
  ]).graph()
  assert_eq(persistent_graph.count_clients("/request_qos_service"), 0)
  assert_eq(persistent_graph.count_services("/request_qos_service"), 0)
}

///|
test "rmw graph accepts a mixed XCDR1/XCDR2 service response and normalizes it" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92,
  ]).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/mixed_service", "example_interfaces", "Mixed",
  ).unwrap()
  let request_guid = bridge_test_guid(prefix, 0x03)
  let reply_guid = bridge_test_guid(prefix, 0x04)
  let request = ros_service_request_to_sedp(service, Publication, request_guid).unwrap()
  let response = ros_service_response_to_sedp(service, Subscription, reply_guid).unwrap()
  response.add_parameter(
    @rtps_discovery.qos_data_representation([
      @rtps_discovery.DATA_REPRESENTATION_XCDR1,
      @rtps_discovery.DATA_REPRESENTATION_XCDR2,
    ]),
  )
  let graph = rmw_graph_from_endpoints([], [request, response]).graph()
  let clients = graph.clients_info_by_service("/mixed_service")
  assert_eq(clients.length(), 1)
  let profiles = clients[0].qos_profiles()
  assert_eq(profiles.length(), 2)
  assert_eq(profiles[0].data_representation(), [@rmw.DATA_REPRESENTATION_XCDR1])
}

///|
test "rmw graph aligns service QoS profiles with reader and writer GIDs" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    93, 94, 95, 96, 97, 98, 99, 100, 101, 102, 103, 104,
  ]).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/ordering_service", "example_interfaces", "Ordering",
  ).unwrap()

  let client_request_guid = bridge_test_guid(prefix, 0x03)
  let client_reply_guid = bridge_test_guid(prefix, 0x04)
  let client_request = ros_service_request_to_sedp(
    service,
    Publication,
    client_request_guid,
    qos=@rtps_discovery.SedpQos::reliable(depth=5),
  ).unwrap()
  let client_response = ros_service_response_to_sedp(
    service,
    Subscription,
    client_reply_guid,
    qos=@rtps_discovery.SedpQos::reliable(depth=7),
  ).unwrap()
  let client_graph = rmw_graph_from_endpoints([], [
    client_request, client_response,
  ]).graph()
  let clients = client_graph.clients_info_by_service("/ordering_service")
  assert_eq(clients.length(), 1)
  assert_eq(clients[0].reader_gid(), Some(client_reply_guid.to_bytes()))
  assert_eq(clients[0].writer_gid(), Some(client_request_guid.to_bytes()))
  let client_profiles = clients[0].qos_profiles()
  assert_eq(client_profiles.length(), 2)
  assert_eq(client_profiles[0].depth(), 7)
  assert_eq(client_profiles[1].depth(), 5)

  let server_request_guid = bridge_test_guid(prefix, 0x05)
  let server_response_guid = bridge_test_guid(prefix, 0x06)
  let server_request = ros_service_request_to_sedp(
    service,
    Subscription,
    server_request_guid,
    qos=@rtps_discovery.SedpQos::reliable(depth=5),
  ).unwrap()
  let server_response = ros_service_response_to_sedp(
    service,
    Publication,
    server_response_guid,
    qos=@rtps_discovery.SedpQos::reliable(depth=7),
  ).unwrap()
  let server_graph = rmw_graph_from_endpoints([], [
    server_request, server_response,
  ]).graph()
  let services = server_graph.services_info_by_service("/ordering_service")
  assert_eq(services.length(), 1)
  assert_eq(services[0].reader_gid(), Some(server_request_guid.to_bytes()))
  assert_eq(services[0].writer_gid(), Some(server_response_guid.to_bytes()))
  let server_profiles = services[0].qos_profiles()
  assert_eq(server_profiles.length(), 2)
  assert_eq(server_profiles[0].depth(), 5)
  assert_eq(server_profiles[1].depth(), 7)
}

///|
fn bridge_service_type_hash(
  request_endpoint_hash : String,
  response_endpoint_hash : String,
  request_service_hash : String,
  response_service_hash : String,
) -> String raise {
  let prefix = @rtps_core.GuidPrefix::from_array([
    105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116,
  ]).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/hash_service", "example_interfaces", "Hash",
  ).unwrap()
  let request = ros_service_request_to_sedp(
    service,
    Publication,
    bridge_test_guid(prefix, 0x03),
    type_hash=request_endpoint_hash,
    service_type_hash=request_service_hash,
  ).unwrap()
  let response = ros_service_response_to_sedp(
    service,
    Subscription,
    bridge_test_guid(prefix, 0x04),
    type_hash=response_endpoint_hash,
    service_type_hash=response_service_hash,
  ).unwrap()
  let graph = rmw_graph_from_endpoints([], [request, response]).graph()
  let clients = graph.clients_info_by_service("/hash_service")
  if clients.length() != 1 {
    fail("expected one service client in the graph")
  }
  clients[0].type_hash()
}

///|
test "rmw graph reports a service type hash from paired endpoints" {
  let request_endpoint_hash = "RIHS01_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let response_endpoint_hash = "RIHS01_bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  let service_hash = "RIHS01_cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
  let conflicting_service_hash = "RIHS01_dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
  assert_eq(
    bridge_service_type_hash(
      request_endpoint_hash, response_endpoint_hash, service_hash, service_hash,
    ),
    service_hash,
  )
  assert_eq(
    bridge_service_type_hash(
      request_endpoint_hash, response_endpoint_hash, service_hash, "",
    ),
    service_hash,
  )
  assert_eq(
    bridge_service_type_hash(
      request_endpoint_hash, response_endpoint_hash, "", service_hash,
    ),
    service_hash,
  )
  assert_eq(
    bridge_service_type_hash(
      request_endpoint_hash, response_endpoint_hash, service_hash, conflicting_service_hash,
    ),
    "",
  )
  assert_eq(
    bridge_service_type_hash(
      request_endpoint_hash, response_endpoint_hash, "", "",
    ),
    "",
  )
}

///|
test "rmw graph reports a server service type hash from paired endpoints" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    116, 115, 114, 113, 112, 111, 110, 109, 108, 107, 106, 105,
  ]).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/server_hash_service", "example_interfaces", "Hash",
  ).unwrap()
  let service_hash = "RIHS01_cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
  let request = ros_service_request_to_sedp(
    service,
    Subscription,
    bridge_test_guid(prefix, 0x03),
    type_hash="RIHS01_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    service_type_hash=service_hash,
  ).unwrap()
  let response = ros_service_response_to_sedp(
    service,
    Publication,
    bridge_test_guid(prefix, 0x04),
    type_hash="RIHS01_bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
    service_type_hash=service_hash,
  ).unwrap()
  let graph = rmw_graph_from_endpoints([], [request, response]).graph()
  let services = graph.services_info_by_service("/server_hash_service")
  assert_eq(services.length(), 1)
  assert_eq(services[0].type_hash(), service_hash)
}

///|
test "rmw graph ignores malformed service type hash entries" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116,
  ]).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/malformed_hash_service", "example_interfaces", "Hash",
  ).unwrap()
  let endpoint_hash = "RIHS01_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let request = ros_service_request_to_sedp(
    service,
    Publication,
    bridge_test_guid(prefix, 0x03),
    type_hash=endpoint_hash,
  ).unwrap()
  request.add_parameter(@rtps_discovery.qos_user_data(b"sertypehash="))
  let response = ros_service_response_to_sedp(
    service,
    Subscription,
    bridge_test_guid(prefix, 0x04),
    type_hash=endpoint_hash,
  ).unwrap()
  let graph = rmw_graph_from_endpoints([], [request, response]).graph()
  let clients = graph.clients_info_by_service("/malformed_hash_service")
  assert_eq(clients.length(), 1)
  assert_eq(clients[0].type_hash(), "")

  let non_utf8_request = ros_service_request_to_sedp(
    service,
    Publication,
    bridge_test_guid(prefix, 0x05),
    type_hash=endpoint_hash,
  ).unwrap()
  non_utf8_request.add_parameter(
    @rtps_discovery.qos_user_data(b"sertypehash=\xFF;"),
  )
  let non_utf8_response = ros_service_response_to_sedp(
    service,
    Subscription,
    bridge_test_guid(prefix, 0x06),
    type_hash=endpoint_hash,
  ).unwrap()
  let non_utf8_graph = rmw_graph_from_endpoints([], [
    non_utf8_request, non_utf8_response,
  ]).graph()
  let non_utf8_clients = non_utf8_graph.clients_info_by_service(
    "/malformed_hash_service",
  )
  assert_eq(non_utf8_clients.length(), 1)
  assert_eq(non_utf8_clients[0].type_hash(), "")
}

///|
test "rmw and SEDP QoS matchers agree on liveliness ordering" {
  let automatic = @rmw.Qos::reliable().with_liveliness(Automatic)
  let by_node = @rmw.Qos::reliable().with_liveliness(ManualByNode)
  let by_topic = @rmw.Qos::reliable().with_liveliness(ManualByTopic)
  let sedp_compatible = fn(offered : @rmw.Qos, requested : @rmw.Qos) -> Bool {
    sedp_qos_from_rmw(offered)
    .unwrap()
    .compatible_with_peer(sedp_qos_from_rmw(requested).unwrap(), Local, Local)
  }
  let pairs = [
    (by_topic, by_node),
    (by_node, by_topic),
    (by_node, automatic),
    (automatic, by_node),
    (automatic, by_topic),
    (by_topic, automatic),
  ]
  for pair in pairs {
    let (offered, requested) = pair
    assert_eq(
      offered.compatible_with(requested),
      sedp_compatible(offered, requested),
    )
  }
  assert_true(by_topic.compatible_with(by_node))
  assert_false(by_node.compatible_with(by_topic))
  assert_true(by_node.compatible_with(automatic))
  assert_false(automatic.compatible_with(by_node))
  assert_false(automatic.compatible_with(by_topic))
  assert_true(by_topic.compatible_with(automatic))
}

///|
test "rmw graph reports skipped endpoints by reason" {
  let prefix = @rtps_core.GuidPrefix::from_array([
    141, 142, 143, 144, 145, 146, 147, 148, 149, 150, 151, 152,
  ]).unwrap()
  let topic = @ros_endpoints.RosTopic::from_name(
    "/diagnosed", "std_msgs", "msg", "String",
  ).unwrap()
  let good = ros_topic_to_sedp(
    topic,
    Publication,
    bridge_test_guid(prefix, 0x03),
  ).unwrap()
  let bad_name = @rtps_discovery.SedpEndpointData::new(
    Publication,
    bridge_test_guid(prefix, 0x04),
    "rt/bad name",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let bad_type = @rtps_discovery.SedpEndpointData::new(
    Subscription,
    bridge_test_guid(prefix, 0x05),
    "rt/other_topic",
    "not_a_ros_type",
  ).unwrap()
  let xcdr2 = ros_topic_to_sedp(
    topic,
    Subscription,
    bridge_test_guid(prefix, 0x06),
  ).unwrap()
  xcdr2.add_parameter(
    @rtps_discovery.qos_data_representation([
      @rtps_discovery.DATA_REPRESENTATION_XCDR2,
    ]),
  )
  let service = @ros_endpoints.RosService::from_name(
    "/diagnosed_service", "example_interfaces", "Diagnosed",
  ).unwrap()
  let unpaired_request = ros_service_request_to_sedp(
    service,
    Publication,
    bridge_test_guid(prefix, 0x07),
  ).unwrap()
  let snapshot = rmw_graph_from_endpoints([], [
    good, bad_name, bad_type, xcdr2, unpaired_request,
  ])
  let graph = snapshot.graph()
  assert_eq(graph.count_publishers("/diagnosed"), 1)
  assert_eq(graph.count_subscribers("/diagnosed"), 0)
  assert_eq(graph.count_publishers("/other_topic"), 0)
  let diagnostics = snapshot.diagnostics()
  assert_eq(diagnostics.skipped(), 4)
  assert_eq(diagnostics.count(Name), 1)
  assert_eq(diagnostics.count(Type), 1)
  assert_eq(diagnostics.count(Qos), 1)
  assert_eq(diagnostics.count(ServicePairing), 1)
  assert_eq(diagnostics.count(Rejected), 0)
  assert_eq(diagnostics.count(LocalEntities), 0)
  assert_eq(diagnostics.reasons().length(), 4)
}
