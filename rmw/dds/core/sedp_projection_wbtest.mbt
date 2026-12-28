///|
fn sedp_test_guid(kind : Byte) -> @rtps_core.Guid {
  let prefix = @rtps_core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let entity_id = @rtps_core.EntityId::new(b"abc", kind).unwrap()
  @rtps_core.Guid::new(prefix, entity_id)
}

///|
test "ROS topic projection maps names and QoS into SEDP metadata" {
  let topic = @ros_endpoints.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let endpoint = ros_topic_to_sedp(topic, Publication, sedp_test_guid(0xC2)).unwrap()
  assert_eq(endpoint.topic_name(), "rt/chatter")
  assert_eq(endpoint.type_name(), "std_msgs::msg::dds_::String_")
  let qos = endpoint.qos().unwrap()
  assert_eq(qos.reliability(), @rtps_discovery.RELIABILITY_RELIABLE)
  assert_eq(qos.durability(), @rtps_discovery.DURABILITY_VOLATILE)
  assert_eq(qos.history(), @rtps_discovery.HISTORY_KEEP_LAST)
  assert_eq(qos.depth(), 10)
  assert_eq(qos.deadline_seconds(), 0x7FFFFFFF)
  assert_eq(qos.deadline_fraction(), 0xFFFFFFFFU)
  assert_eq(qos.lifespan_seconds(), 0x7FFFFFFF)
  assert_eq(qos.lifespan_fraction(), 0xFFFFFFFFU)
  assert_eq(qos.liveliness(), @rtps_discovery.LIVELINESS_AUTOMATIC)
  assert_true(
    ros_topic_to_sedp(
      topic,
      Publication,
      sedp_test_guid(0xC2),
      qos=@rtps_discovery.SedpQos::new(99U, 0U, 0U, 1),
    )
    is Err(_),
  )
  assert_true(
    ros_topic_to_sedp(
      topic,
      Publication,
      sedp_test_guid(0xC2),
      qos=@rtps_discovery.SedpQos::new(
        @rtps_discovery.RELIABILITY_RELIABLE,
        @rtps_discovery.DURABILITY_VOLATILE,
        @rtps_discovery.HISTORY_KEEP_LAST,
        10,
      ).with_data_representation([]),
    )
    is Err(_),
  )
}

///|
test "ROS topic projection advertises explicit type hashes and data representation" {
  let topic = @ros_endpoints.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let type_hash = "RIHS01_df668c740482bbd48fb39d76a70dfd4bd59db1288021743503259e948f6b1a18"
  let qos = @rtps_discovery.SedpQos::default()
    .with_deadline(2, 500_000_000U)
    .unwrap()
    .with_liveliness(
      @rtps_discovery.LIVELINESS_MANUAL_BY_TOPIC,
      5,
      250_000_000U,
    )
    .unwrap()
  let endpoint = ros_topic_to_sedp(
    topic,
    Publication,
    sedp_test_guid(0xC2),
    qos~,
    type_hash~,
  ).unwrap()
  let decoded_qos = endpoint.qos().unwrap()
  assert_eq(decoded_qos.deadline_seconds(), 2)
  assert_eq(
    decoded_qos.liveliness(),
    @rtps_discovery.LIVELINESS_MANUAL_BY_TOPIC,
  )
  assert_eq(endpoint.type_hash(), Ok(Some(type_hash)))
}

///|
test "ROS topic and service projections omit an empty type hash" {
  let topic = @ros_endpoints.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let topic_endpoint = ros_topic_to_sedp(
    topic,
    Publication,
    sedp_test_guid(0xC2),
    type_hash="",
  ).unwrap()
  assert_eq(topic_endpoint.type_hash(), Ok(None))
  let request = ros_service_request_to_sedp(
    service,
    Subscription,
    sedp_test_guid(0xC7),
    type_hash="",
    service_type_hash="",
  ).unwrap()
  assert_eq(request.type_hash(), Ok(None))
  assert_eq(request.service_type_hash(), Ok(None))
  let response = ros_service_response_to_sedp(
    service,
    Publication,
    sedp_test_guid(0xC2),
    type_hash="",
    service_type_hash="",
  ).unwrap()
  assert_eq(response.type_hash(), Ok(None))
  assert_eq(response.service_type_hash(), Ok(None))
}

///|
test "ROS service projection advertises endpoint and service type hashes together" {
  let service = @ros_endpoints.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let request_hash = "RIHS01_1111111111111111111111111111111111111111111111111111111111111111"
  let response_hash = "RIHS01_2222222222222222222222222222222222222222222222222222222222222222"
  let service_hash = "RIHS01_e118de6bf5eeb66a2491b5bda11202e7b68f198d6f67922cf30364858239c81a"
  let request = ros_service_request_to_sedp(
    service,
    Subscription,
    sedp_test_guid(0xC7),
    type_hash=request_hash,
    service_type_hash=service_hash,
  ).unwrap()
  assert_eq(request.type_hash(), Ok(Some(request_hash)))
  assert_eq(request.service_type_hash(), Ok(Some(service_hash)))
  let response = ros_service_response_to_sedp(
    service,
    Publication,
    sedp_test_guid(0xC2),
    type_hash=response_hash,
    service_type_hash=service_hash,
  ).unwrap()
  assert_eq(response.type_hash(), Ok(Some(response_hash)))
  assert_eq(response.service_type_hash(), Ok(Some(service_hash)))
  let service_hash_only = ros_service_request_to_sedp(
    service,
    Subscription,
    sedp_test_guid(0xC8),
    service_type_hash=service_hash,
  ).unwrap()
  assert_eq(service_hash_only.type_hash(), Ok(None))
  assert_eq(service_hash_only.service_type_hash(), Ok(Some(service_hash)))
  let endpoint_hash_only = ros_service_response_to_sedp(
    service,
    Publication,
    sedp_test_guid(0xC3),
    type_hash=response_hash,
  ).unwrap()
  assert_eq(endpoint_hash_only.type_hash(), Ok(Some(response_hash)))
  assert_eq(endpoint_hash_only.service_type_hash(), Ok(None))
}

///|
test "ROS topic projection accepts KEEP_ALL depth zero and rejects KEEP_LAST zero" {
  let topic = @ros_endpoints.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let keep_all = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_VOLATILE,
    @rtps_discovery.HISTORY_KEEP_ALL,
    0,
  )
  let endpoint = ros_topic_to_sedp(
    topic,
    Publication,
    sedp_test_guid(0xC2),
    qos=keep_all,
  ).unwrap()
  let decoded = endpoint.qos().unwrap()
  assert_eq(decoded.history(), @rtps_discovery.HISTORY_KEEP_ALL)
  assert_eq(decoded.depth(), 0)
  assert_true(
    ros_topic_to_sedp(
      topic,
      Publication,
      sedp_test_guid(0xC2),
      qos=@rtps_discovery.SedpQos::new(
        @rtps_discovery.RELIABILITY_RELIABLE,
        @rtps_discovery.DURABILITY_VOLATILE,
        @rtps_discovery.HISTORY_KEEP_LAST,
        0,
      ),
    )
    is Err(_),
  )
}

///|
test "ROS service projection links request and response endpoints" {
  let service = @ros_endpoints.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let request_guid = sedp_test_guid(0xC7)
  let response_guid = sedp_test_guid(0xC2)
  let request = ros_service_request_to_sedp(
    service,
    Subscription,
    request_guid,
    related_endpoint=response_guid,
  ).unwrap()
  let response = ros_service_response_to_sedp(
    service,
    Publication,
    response_guid,
    related_endpoint=request_guid,
  ).unwrap()
  assert_eq(request.topic_name(), "rq/add_two_intsRequest")
  assert_eq(
    request.type_name(),
    "example_interfaces::srv::dds_::AddTwoInts_Request_",
  )
  assert_eq(response.topic_name(), "rr/add_two_intsReply")
  assert_eq(
    response.type_name(),
    "example_interfaces::srv::dds_::AddTwoInts_Response_",
  )
  assert_eq(
    request.qos().unwrap().reliability(),
    @rtps_discovery.RELIABILITY_RELIABLE,
  )
  assert_eq(request.qos().unwrap().history(), @rtps_discovery.HISTORY_KEEP_LAST)
  assert_eq(request.qos().unwrap().depth(), 10)
  let decoded_request = @rtps_discovery.SedpEndpointData::from_cdr_bytes(
    Subscription,
    request.to_cdr_bytes().unwrap(),
  ).unwrap()
  assert_eq(decoded_request.type_hash(), Ok(None))
  assert_true(
    ros_service_request_to_sedp(
      service,
      Subscription,
      request_guid,
      qos=@rtps_discovery.SedpQos::new(
        @rtps_discovery.RELIABILITY_BEST_EFFORT,
        @rtps_discovery.DURABILITY_VOLATILE,
        @rtps_discovery.HISTORY_KEEP_LAST,
        10,
      ),
    )
    is Err(_),
  )
}

///|
test "ROS service projection rejects empty and non-XCDR1 data representations" {
  let service = @ros_endpoints.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let guid = sedp_test_guid(0xC7)
  let base = @rtps_discovery.SedpQos::reliable()
  let empty = base.with_data_representation([])
  assert_true(
    match ros_service_request_to_sedp(service, Subscription, guid, qos=empty) {
      Err(message) => message.kind() == InvalidArgument
      Ok(_) => false
    },
  )
  let xcdr2 = base.with_data_representation([
    @rtps_discovery.DATA_REPRESENTATION_XCDR2,
  ])
  assert_true(
    match ros_service_response_to_sedp(service, Publication, guid, qos=xcdr2) {
      Err(message) => message.kind() == Unsupported
      Ok(_) => false
    },
  )
  let unknown = base.with_data_representation([99])
  assert_true(
    ros_service_request_to_sedp(service, Subscription, guid, qos=unknown)
    is Err(_),
  )
  let mixed = base.with_data_representation([
    @rtps_discovery.DATA_REPRESENTATION_XCDR1,
    @rtps_discovery.DATA_REPRESENTATION_XCDR2,
  ])
  assert_true(
    ros_service_request_to_sedp(service, Subscription, guid, qos=mixed)
    is Err(_),
  )
}

///|
test "ROS topic and service projections emit the lifespan parameter" {
  let topic = @ros_endpoints.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let service = @ros_endpoints.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let qos = @rtps_discovery.SedpQos::reliable()
    .with_lifespan(7, 500_000_000U)
    .unwrap()
  let topic_endpoint = ros_topic_to_sedp(
    topic,
    Publication,
    sedp_test_guid(0xC2),
    qos~,
  ).unwrap()
  let topic_qos = topic_endpoint.qos().unwrap()
  assert_eq(topic_qos.lifespan_seconds(), 7)
  assert_eq(topic_qos.lifespan_fraction(), 0x80000000U)
  let request = ros_service_request_to_sedp(
    service,
    Subscription,
    sedp_test_guid(0xC7),
    qos~,
  ).unwrap()
  let request_qos = request.qos().unwrap()
  assert_eq(request_qos.lifespan_seconds(), 7)
  assert_eq(request_qos.lifespan_fraction(), 0x80000000U)
  let response = ros_service_response_to_sedp(
    service,
    Publication,
    sedp_test_guid(0xC2),
    qos~,
  ).unwrap()
  let response_qos = response.qos().unwrap()
  assert_eq(response_qos.lifespan_seconds(), 7)
  assert_eq(response_qos.lifespan_fraction(), 0x80000000U)
}

///|
test "ROS topic projection shares the backend durability capability" {
  let topic = @ros_endpoints.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let guid = sedp_test_guid(0xC2)
  let transient_local = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_RELIABLE,
    @rtps_discovery.DURABILITY_TRANSIENT_LOCAL,
    @rtps_discovery.HISTORY_KEEP_LAST,
    10,
  )
  assert_true(
    ros_topic_to_sedp(topic, Publication, guid, qos=transient_local) is Ok(_),
  )
  for
    durability in [
      @rtps_discovery.DURABILITY_TRANSIENT,
      @rtps_discovery.DURABILITY_PERSISTENT,
    ] {
    let qos = @rtps_discovery.SedpQos::new(
      @rtps_discovery.RELIABILITY_RELIABLE,
      durability,
      @rtps_discovery.HISTORY_KEEP_LAST,
      10,
    )
    match ros_topic_to_sedp(topic, Publication, guid, qos~) {
      Err(error) => assert_eq(error.kind(), Unsupported)
      Ok(_) =>
        fail("durability " + durability.to_string() + " must be unsupported")
    }
  }
}

///|
test "ROS topic projection rejects XCDR2 like rmw QoS validation" {
  let topic = @ros_endpoints.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let guid = sedp_test_guid(0xC2)
  let base = @rtps_discovery.SedpQos::reliable()
  let xcdr2 = base.with_data_representation([
    @rtps_discovery.DATA_REPRESENTATION_XCDR2,
  ])
  match ros_topic_to_sedp(topic, Publication, guid, qos=xcdr2) {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) => fail("XCDR2 must be rejected by the shared QoS rule")
  }
  let mixed = base.with_data_representation([
    @rtps_discovery.DATA_REPRESENTATION_XCDR1,
    @rtps_discovery.DATA_REPRESENTATION_XCDR2,
  ])
  match ros_topic_to_sedp(topic, Publication, guid, qos=mixed) {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) => fail("a set advertising XCDR2 must be rejected")
  }
  let xcdr1 = base.with_data_representation([
    @rtps_discovery.DATA_REPRESENTATION_XCDR1,
  ])
  assert_true(ros_topic_to_sedp(topic, Publication, guid, qos=xcdr1) is Ok(_))
}
