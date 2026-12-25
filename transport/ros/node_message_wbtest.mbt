///|
async test "typed message endpoints advertise the descriptor identity" {
  let prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant = @rmw_dds.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @rmw_dds.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @rmw_dds.Udp::bind(
    @rmw_dds.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer discovery_socket.close()
  let user_socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let participant = @rmw_dds.RosParticipant::from_sockets(
    @rmw_dds.RosParticipantSocketConfig::new(
      discovery_socket~,
      user_socket~,
      participant~,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  let node = RosNode::new(participant, "/typed_test", "typed_test").unwrap()
  defer node.close()

  let string_support = @ros_types.StringMessage::type_support().unwrap()
  let pose_support = @ros_types.Pose::type_support().unwrap()
  let string_topic = @ros_types.RosTopicType::from_name(
    "/strings", string_support,
  ).unwrap()
  let pose_topic = @ros_types.RosTopicType::from_name("/poses", pose_support).unwrap()
  let string_publisher = node.create_publisher_for(string_topic).unwrap()
  let pose_publisher = node.create_publisher_for(pose_topic).unwrap()
  ignore(node.create_subscription_for(string_topic, fn(_) { Ok(()) }))
  ignore(node.create_subscription_for(pose_topic, fn(_) { Ok(()) }))

  let string_message = @ros_types.StringMessage::new("hello")
  let string_payload = string_support.encode(string_message).unwrap()
  assert_eq(
    string_support.decode(string_payload).unwrap().data(),
    string_message.data(),
  )
  let pose_message = @ros_types.Pose::default()
  let pose_payload = pose_support.encode(pose_message).unwrap()
  assert_eq(pose_support.decode(pose_payload).unwrap(), pose_message)

  let endpoints = participant.local_endpoints()
  assert_eq(endpoints.length(), 6)
  let mut string_count = 0
  let mut pose_count = 0
  for endpoint in endpoints {
    if endpoint.type_name() == "std_msgs::msg::dds_::String_" {
      assert_eq(endpoint.type_hash(), Ok(Some(string_support.type_hash())))
      assert_eq(endpoint.topic_name(), "rt/strings")
      string_count += 1
    }
    if endpoint.type_name() == "geometry_msgs::msg::dds_::Pose_" {
      assert_eq(endpoint.type_hash(), Ok(Some(pose_support.type_hash())))
      assert_eq(endpoint.topic_name(), "rt/poses")
      pose_count += 1
    }
  }
  assert_eq(string_count, 2)
  assert_eq(pose_count, 2)
  assert_eq(string_publisher.publish(string_message), Ok(()))
  assert_eq(pose_publisher.publish(pose_message), Ok(()))
}

///|
async test "typed message endpoints support explicit best-effort QoS" {
  let prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12,
  ]).unwrap()
  let participant = @rmw_dds.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @rmw_dds.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @rmw_dds.Udp::bind(
    @rmw_dds.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer discovery_socket.close()
  let user_socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let participant = @rmw_dds.RosParticipant::from_sockets(
    @rmw_dds.RosParticipantSocketConfig::new(
      discovery_socket~,
      user_socket~,
      participant~,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  let node = RosNode::new(participant, "/be_test", "be_test").unwrap()
  defer node.close()

  let string_support = @ros_types.StringMessage::type_support().unwrap()
  let string_topic = @ros_types.RosTopicType::from_name(
    "/strings", string_support,
  ).unwrap()
  let be_qos = @rmw.Qos::best_effort()
  let string_publisher = node
    .create_publisher_for(string_topic, qos=be_qos)
    .unwrap()
  ignore(
    node
    .create_subscription_for(
      string_topic,
      async fn(_) {
        @async.Timer(1).wait()
        Ok(())
      },
      qos=be_qos,
    )
    .unwrap(),
  )

  let endpoints = participant.local_endpoints()
  let mut string_count = 0
  for endpoint in endpoints {
    if endpoint.type_name() == "std_msgs::msg::dds_::String_" {
      assert_eq(
        endpoint.qos().unwrap().reliability(),
        @rmw_dds.RELIABILITY_BEST_EFFORT,
      )
      string_count += 1
    }
  }
  assert_eq(string_count, 2)
  let message = @ros_types.StringMessage::new("best effort")
  assert_eq(string_publisher.publish(message), Ok(()))
}

///|
