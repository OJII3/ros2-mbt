///|
async test "executor discards malformed RTPS datagrams before valid data" {
  let prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let vendor_id = @rmw_dds.VendorId::new(1, 15)
  let local_participant = @rmw_dds.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id,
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
      participant=local_participant,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  let node = RosNode::new(participant, "/node_test", "executor_test").unwrap()
  node.middleware.participant().set_next_entity_key(0x677068U)
  let after_graph_key = node.next_entity_id(0x03).unwrap()
  assert_eq(after_graph_key.key(), b"\x67\x70\x69")
  let participant_id = participant.allocate_endpoint_id(0x04).unwrap()
  assert_eq(participant_id.key(), b"\x67\x70\x6A")
  assert_true(participant_id.key() != after_graph_key.key())
  assert_true(participant_id.key() != b"gph")
  node.middleware.participant().set_next_entity_key(1U)
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let executor = Executor::new()
  let mut received = 0
  ignore(
    node
    .create_subscription(
      topic,
      TEST_TYPE_HASH,
      fn(payload) {
        if payload == b"valid" {
          Ok("valid")
        } else {
          Err(@errors.RosError::invalid_data("invalid test payload"))
        }
      },
      async fn(value) {
        @async.Timer(1).wait()
        assert_eq(value, "valid")
        received += 1
        executor.shutdown()
        Ok(())
      },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap(),
  )
  let node_publisher = node
    .create_publisher(
      topic,
      TEST_TYPE_HASH,
      fn(_value : String) { Ok(b"local") },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  let remote_prefix = @rmw_dds.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let publication = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @rmw_dds.Guid::new(remote_prefix, writer_id),
    qos=@rmw_dds.SedpQos::new(
      @rmw_dds.RELIABILITY_RELIABLE,
      @rmw_dds.DURABILITY_TRANSIENT_LOCAL,
      @rmw_dds.HISTORY_KEEP_LAST,
      1,
    ),
  ).unwrap()
  publication.add_unicast_locator(sender.local_unicast_locator().unwrap())
  node.add_publication(publication).unwrap()
  executor.add_node(node).unwrap()
  let incompatible_reader = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @rmw_dds.Guid::new(
      @rmw_dds.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]).unwrap(),
      @rmw_dds.EntityId::new(b"sub", 0x04).unwrap(),
    ),
    qos=@rmw_dds.SedpQos::new(
      @rmw_dds.RELIABILITY_RELIABLE,
      @rmw_dds.DURABILITY_VOLATILE,
      @rmw_dds.HISTORY_KEEP_LAST,
      1,
    ),
  ).unwrap()
  incompatible_reader.add_unicast_locator(
    sender.local_unicast_locator().unwrap(),
  )
  node.handle_discovery_event(Subscription(incompatible_reader)).unwrap()
  assert_eq(node_publisher.subscriber_count(), 0)
  let unsupported_reader = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @rmw_dds.Guid::new(
      @rmw_dds.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]).unwrap(),
      @rmw_dds.EntityId::new(b"sub", 0x04).unwrap(),
    ),
    qos=@rmw_dds.SedpQos::new(
      @rmw_dds.RELIABILITY_BEST_EFFORT,
      @rmw_dds.DURABILITY_VOLATILE,
      @rmw_dds.HISTORY_KEEP_LAST,
      1,
    ),
  ).unwrap()
  unsupported_reader.add_unicast_locator(
    @rmw_dds.Locator::new(123, 0U, Bytes::make(16, 0)).unwrap(),
  )
  node.handle_discovery_event(Subscription(unsupported_reader)).unwrap()
  assert_eq(node_publisher.subscriber_count(), 0)
  sender.send_to(b"malformed RTPS", user_socket.local_addr()).unwrap()
  @rmw_dds.send_rtps_message(
    sender,
    @rmw_dds.DataSubmessage::new(
      @rmw_dds.EntityId::new([0, 0, 1], 0x04).unwrap(),
      writer_id,
      2L,
      b"valid",
    ).to_message(remote_prefix, vendor_id),
    user_socket.local_addr(),
  ).unwrap()
  @async.with_timeout(2000, () => executor.spin()).unwrap()
  assert_eq(received, 1)
}

///|
async test "shared user socket dispatches reliable ROS graph DATA and ACKNACK" {
  let local_prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @rmw_dds.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let vendor_id = @rmw_dds.VendorId::new(1, 15)
  let local_identity = @rmw_dds.new_ddsi_participant({
    guid_prefix: local_prefix,
    vendor_id,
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
      participant=local_identity,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let reader_id = @rmw_dds.EntityId::new(b"sub", 0x04).unwrap()
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  participant.set_graph_endpoint_ids(writer_id, reader_id)
  let incompatible_publication = @rmw_dds.SedpEndpointData::new(
    Publication,
    @rmw_dds.Guid::new(remote_prefix, writer_id),
    @ros_types.ROS_DISCOVERY_INFO_TOPIC_NAME,
    @ros_types.ROS_DISCOVERY_INFO_TYPE_NAME,
  ).unwrap()
  incompatible_publication.add_parameter(
    @rmw_dds.qos_reliability(@rmw_dds.RELIABILITY_RELIABLE, 0, 0),
  )
  incompatible_publication.add_parameter(
    @rmw_dds.qos_durability(@rmw_dds.DURABILITY_TRANSIENT_LOCAL),
  )
  incompatible_publication.add_unicast_locator(
    @rmw_dds.Locator::new(123, 0U, Bytes::make(16, 0)).unwrap(),
  )
  participant
  .ros_graph()
  .match_publication(
    incompatible_publication,
    user_socket,
    local_identity.participant_guid(),
    vendor_id,
  )
  .unwrap()
  let incompatible_subscription = @rmw_dds.SedpEndpointData::new(
    Subscription,
    @rmw_dds.Guid::new(remote_prefix, reader_id),
    @ros_types.ROS_DISCOVERY_INFO_TOPIC_NAME,
    @ros_types.ROS_DISCOVERY_INFO_TYPE_NAME,
  ).unwrap()
  incompatible_subscription.add_parameter(
    @rmw_dds.qos_reliability(@rmw_dds.RELIABILITY_RELIABLE, 0, 0),
  )
  incompatible_subscription.add_unicast_locator(
    @rmw_dds.Locator::new(123, 0U, Bytes::make(16, 0)).unwrap(),
  )
  participant
  .ros_graph()
  .match_subscription(
    incompatible_subscription,
    user_socket,
    local_identity.participant_guid(),
    vendor_id,
    false,
    None,
  )
  .unwrap()
  assert_eq(participant.ros_graph().graph_subscriptions.length(), 0)
  assert_eq(participant.ros_graph().graph_publishers.length(), 0)
  let publication = @ros_types.ros_discovery_info_to_sedp(
    Publication,
    @rmw_dds.Guid::new(remote_prefix, writer_id),
  ).unwrap()
  publication.add_unicast_locator(sender.local_unicast_locator().unwrap())
  let subscription = @ros_types.ros_discovery_info_to_sedp(
    Subscription,
    @rmw_dds.Guid::new(local_prefix, reader_id),
  ).unwrap()
  subscription.add_unicast_locator(user_socket.local_unicast_locator().unwrap())
  let graph_reader = @rmw_dds.ReliableRosDiscoverySubscription::new_for_publication(
    @rmw_dds.ReliableRosDiscoverySubscriptionConfig::new(
      socket=user_socket,
      guid_prefix=local_prefix,
      vendor_id~,
      reader_id~,
      publication~,
    ),
  ).unwrap()
  let graph_writer = @rmw_dds.ReliableRosDiscoveryPublisher::new_for_subscription(
    @rmw_dds.ReliableRosDiscoveryPublisherConfig::new(
      socket=sender,
      guid_prefix=remote_prefix,
      vendor_id~,
      writer_id~,
      subscription~,
      first_sequence_number=1L,
    ),
  ).unwrap()
  participant.ros_graph().graph_subscriptions.push({
    guid: publication.endpoint_guid(),
    subscription: graph_reader,
  })
  participant.ros_graph().graph_publishers.push({
    guid: subscription.endpoint_guid(),
    publisher: graph_writer,
  })
  let gid = @ros_types.gid_from_guid(
    @rmw_dds.Guid::new(remote_prefix, writer_id),
  ).unwrap()
  let info = @ros_types.ParticipantEntitiesInfo::new(gid)
  let graph_node = @ros_types.NodeEntitiesInfo::new("/demo", "talker")
  graph_node.add_writer_gid(gid)
  info.add_node(graph_node)
  participant.ros_graph().graph_publishers[0].publisher
  .announce_once(info)
  .unwrap()
  let (data_message, data_source) = @async.with_timeout(2000, () => {
    @rmw_dds.receive_rtps_message(user_socket)
  }).unwrap()
  ignore(participant.dispatch_user_message(data_message, data_source).unwrap())
  let (heartbeat_message, heartbeat_source) = @async.with_timeout(2000, () => {
    @rmw_dds.receive_rtps_message(user_socket)
  }).unwrap()
  ignore(
    participant
    .dispatch_user_message(heartbeat_message, heartbeat_source)
    .unwrap(),
  )
  let (acknack_message, acknack_source) = @async.with_timeout(2000, () => {
    @rmw_dds.receive_rtps_message(sender)
  }).unwrap()
  ignore(
    participant.dispatch_user_message(acknack_message, acknack_source).unwrap(),
  )
  assert_eq(participant.graph().ros_participant_count(), 1)
  assert_eq(
    participant.ros_graph().graph_subscriptions[0].subscription.sample_count(),
    1,
  )
  assert_eq(
    participant.ros_graph().graph_publishers[0].publisher.history_length(),
    0,
  )
}

///|
async test "periodic graph HEARTBEAT recovers a missed initial DATA sample" {
  let local_prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @rmw_dds.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let vendor_id = @rmw_dds.VendorId::new(1, 15)
  let local_identity = @rmw_dds.new_ddsi_participant({
    guid_prefix: local_prefix,
    vendor_id,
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
      participant=local_identity,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  let node = RosNode::new(participant, "/node_test", "heartbeat_test").unwrap()
  let remote_receiver = @rmw_dds.Udp::bind(
    @rmw_dds.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer remote_receiver.close()
  let publication_id = @rmw_dds.EntityId::new(b"gph", 0x03).unwrap()
  let subscription_id = @rmw_dds.EntityId::new(b"gph", 0x04).unwrap()
  let local_publication = @ros_types.ros_discovery_info_to_sedp(
    Publication,
    @rmw_dds.Guid::new(local_prefix, publication_id),
  ).unwrap()
  local_publication.add_unicast_locator(
    user_socket.local_unicast_locator().unwrap(),
  )
  let remote_subscription = @ros_types.ros_discovery_info_to_sedp(
    Subscription,
    @rmw_dds.Guid::new(remote_prefix, subscription_id),
  ).unwrap()
  remote_subscription.add_unicast_locator(
    remote_receiver.local_unicast_locator().unwrap(),
  )
  let remote_reader = @rmw_dds.ReliableRosDiscoverySubscription::new_for_publication(
    @rmw_dds.ReliableRosDiscoverySubscriptionConfig::new(
      socket=remote_receiver,
      guid_prefix=remote_prefix,
      vendor_id~,
      reader_id=subscription_id,
      publication=local_publication,
    ),
  ).unwrap()
  let local_writer = @rmw_dds.ReliableRosDiscoveryPublisher::new_for_subscription(
    @rmw_dds.ReliableRosDiscoveryPublisherConfig::new(
      socket=user_socket,
      guid_prefix=local_prefix,
      vendor_id~,
      writer_id=publication_id,
      subscription=remote_subscription,
      first_sequence_number=1L,
    ),
  ).unwrap()
  node.middleware.participant().ros_graph().graph_publishers.push({
    guid: remote_subscription.endpoint_guid(),
    publisher: local_writer,
  })
  let gid = @ros_types.gid_from_guid(
    @rmw_dds.Guid::new(local_prefix, publication_id),
  ).unwrap()
  let info = @ros_types.ParticipantEntitiesInfo::new(gid)
  let graph_node = @ros_types.NodeEntitiesInfo::new("/demo", "talker")
  graph_node.add_writer_gid(gid)
  info.add_node(graph_node)
  node.middleware.participant().ros_graph().graph_publishers[0].publisher
  .announce_once(info)
  .unwrap()
  ignore(@rmw_dds.receive_rtps_message(remote_receiver).unwrap())
  ignore(@rmw_dds.receive_rtps_message(remote_receiver).unwrap())
  let executor = Executor::new()
  executor.add_node(node).unwrap()
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      match executor.spin() {
        Ok(_) => ()
        Err(message) => fail(message.to_string())
      }
    }
    let (heartbeat, _) = @async.with_timeout(3000, () => {
      remote_reader.receive_heartbeat()
    }).unwrap()
    assert_true(heartbeat.last_sequence_number() >= 1L)
    let (recovered_info, _) = @async.with_timeout(3000, () => {
      remote_reader.receive()
    }).unwrap()
    assert_eq(
      recovered_info.to_cdr_bytes().unwrap(),
      info.to_cdr_bytes().unwrap(),
    )
    executor.shutdown()
  }
}

///|
async test "RosNode enforces QoS compatibility for publishers and subscriptions" {
  let prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let vendor_id = @rmw_dds.VendorId::new(1, 15)
  let local_participant = @rmw_dds.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id,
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
      participant=local_participant,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  let node = RosNode::new(participant, "/demo", "qos_test").unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/test_topic", "std_msgs", "msg", "String",
  ).unwrap()

  let be_publisher = node
    .create_publisher(
      topic,
      TEST_TYPE_HASH,
      fn(_v : String) { Ok(b"data") },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap()

  let rel_publisher = node
    .create_publisher(topic, TEST_TYPE_HASH, fn(_v : String) { Ok(b"data") })
    .unwrap()

  let dummy_locator = @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap()
  let remote_prefix = @rmw_dds.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()

  let remote_rel_sub = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @rmw_dds.Guid::new(
      remote_prefix,
      @rmw_dds.EntityId::new(b"sb1", 0x04).unwrap(),
    ),
    qos=@rmw_dds.SedpQos::reliable(),
  ).unwrap()
  remote_rel_sub.add_unicast_locator(dummy_locator)

  let remote_be_sub = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @rmw_dds.Guid::new(
      remote_prefix,
      @rmw_dds.EntityId::new(b"sb2", 0x04).unwrap(),
    ),
    qos=@rmw_dds.SedpQos::best_effort(),
  ).unwrap()
  remote_be_sub.add_unicast_locator(dummy_locator)

  node.handle_discovery_event(Subscription(remote_rel_sub)).unwrap()
  assert_eq(be_publisher.subscriber_count(), 0)

  assert_eq(rel_publisher.subscriber_count(), 1)

  node.handle_discovery_event(Subscription(remote_be_sub)).unwrap()
  assert_eq(be_publisher.subscriber_count(), 1)
  assert_eq(rel_publisher.subscriber_count(), 2)

  let mut sub_received = 0
  ignore(
    node
    .create_subscription(topic, TEST_TYPE_HASH, fn(b) { Ok(b) }, async fn(_b) {
      @async.Timer(1).wait()
      sub_received += 1
      Ok(())
    })
    .unwrap(),
  )
  ignore(
    node
    .create_subscription(
      topic,
      TEST_TYPE_HASH,
      fn(b) { Ok(b) },
      async fn(_b) {
        @async.Timer(1).wait()
        sub_received += 1
        Ok(())
      },
      qos=@rmw.Qos::best_effort(),
    )
    .unwrap(),
  )

  let remote_be_pub = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @rmw_dds.Guid::new(
      remote_prefix,
      @rmw_dds.EntityId::new(b"pb1", 0x03).unwrap(),
    ),
    qos=@rmw_dds.SedpQos::best_effort(),
  ).unwrap()
  remote_be_pub.add_unicast_locator(dummy_locator)

  let remote_rel_pub = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @rmw_dds.Guid::new(
      remote_prefix,
      @rmw_dds.EntityId::new(b"pb2", 0x03).unwrap(),
    ),
    qos=@rmw_dds.SedpQos::reliable(),
  ).unwrap()
  remote_rel_pub.add_unicast_locator(dummy_locator)

  node.handle_discovery_event(Publication(remote_be_pub)).unwrap()
  assert_eq(node.subscriptions[0].readers.length(), 0)
  assert_eq(node.subscriptions[1].readers.length(), 1)

  node.handle_discovery_event(Publication(remote_rel_pub)).unwrap()
  assert_eq(node.subscriptions[0].readers.length(), 1)
  assert_eq(node.subscriptions[1].readers.length(), 2)
  assert_eq(sub_received, 0)
}

///|
fn wbtest_message_has_submessage(
  message : @rmw_dds.Message,
  id : @rmw_dds.SubmessageId,
) -> Bool {
  for submessage in message.submessages() {
    if submessage.id() == id {
      return true
    }
  }
  false
}

///|
async test "reliable RosNode publisher recovers dropped DATA sample via HEARTBEAT and ACKNACK" {
  let local_prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @rmw_dds.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let vendor_id = @rmw_dds.VendorId::new(1, 15)
  let local_identity = @rmw_dds.new_ddsi_participant({
    guid_prefix: local_prefix,
    vendor_id,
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
      participant=local_identity,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  let node = RosNode::new(participant, "/node_test", "reliable_pub_test").unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/reliable_chatter", "std_msgs", "msg", "String",
  ).unwrap()

  let publisher = node
    .create_publisher(
      topic,
      TEST_TYPE_HASH,
      fn(value : Bytes) { Ok(value) },
      qos=@rmw.Qos::reliable(),
    )
    .unwrap()

  let remote_receiver = @rmw_dds.Udp::bind(
    @rmw_dds.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer remote_receiver.close()

  let writer_id = @rmw_dds.EntityId::new(b"\x00\x00\x01", 0x03).unwrap()
  let reader_id = @rmw_dds.EntityId::new(b"sub", 0x04).unwrap()

  let local_pub_sedp = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @rmw_dds.Guid::new(local_prefix, writer_id),
    qos=@rmw_dds.SedpQos::reliable(),
  ).unwrap()
  local_pub_sedp.add_unicast_locator(
    user_socket.local_unicast_locator().unwrap(),
  )

  let remote_sub_sedp = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @rmw_dds.Guid::new(remote_prefix, reader_id),
    qos=@rmw_dds.SedpQos::reliable(),
  ).unwrap()
  remote_sub_sedp.add_unicast_locator(
    remote_receiver.local_unicast_locator().unwrap(),
  )

  node.handle_discovery_event(Subscription(remote_sub_sedp)).unwrap()
  assert_eq(publisher.subscriber_count(), 1)

  let remote_subscription = @rmw_dds.ReliableRosSubscription::new_for_publication(
    @rmw_dds.ReliableRosSubscriptionConfig::new(
      topic~,
      socket=remote_receiver,
      guid_prefix=remote_prefix,
      vendor_id~,
      reader_id~,
      publication=local_pub_sedp,
    ),
  ).unwrap()

  publisher.publish(b"reliable_message").unwrap()

  let (datagram1, source1) = @async.with_timeout(2000, () => {
    @rmw_dds.receive_rtps_message(remote_receiver)
  }).unwrap()
  let (datagram2, source2) = @async.with_timeout(2000, () => {
    @rmw_dds.receive_rtps_message(remote_receiver)
  }).unwrap()

  let (_dropped_data, hb_msg, hb_source) = if wbtest_message_has_submessage(
      datagram1,
      Data,
    ) {
    (datagram1, datagram2, source2)
  } else {
    (datagram2, datagram1, source1)
  }

  let samples_from_hb = remote_subscription
    .handle_message(hb_msg, hb_source)
    .unwrap()
  assert_eq(samples_from_hb.length(), 0)

  let executor = Executor::new()
  executor.add_node(node).unwrap()

  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      match executor.spin() {
        Ok(_) => ()
        Err(message) => fail(message.to_string())
      }
    }

    let (retransmitted_msg, retransmitted_source) = @async.with_timeout(3000, () => {
      @rmw_dds.receive_rtps_message(remote_receiver)
    }).unwrap()

    let recovered_samples = remote_subscription
      .handle_message(retransmitted_msg, retransmitted_source)
      .unwrap()
    assert_eq(recovered_samples.length(), 1)
    assert_eq(recovered_samples[0], b"reliable_message")
    executor.shutdown()
  }
}

///|
async test "two RosNodes exchange typed reliable messages through Executor" {
  let prefix1 = @rmw_dds.GuidPrefix::from_array([
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,
  ]).unwrap()
  let prefix2 = @rmw_dds.GuidPrefix::from_array([
    12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1,
  ]).unwrap()
  let vendor_id = @rmw_dds.VendorId::new(1, 15)

  let participant_id1 = @rmw_dds.new_ddsi_participant({
    guid_prefix: prefix1,
    vendor_id,
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let disc_sock1 = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer disc_sock1.close()
  let user_sock1 = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_sock1.close()
  let participant1 = @rmw_dds.RosParticipant::from_sockets(
    @rmw_dds.RosParticipantSocketConfig::new(
      discovery_socket=disc_sock1,
      user_socket=user_sock1,
      participant=participant_id1,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  let node1 = RosNode::new(participant1, "/demo", "talker").unwrap()
  defer node1.close()

  let participant_id2 = @rmw_dds.new_ddsi_participant({
    guid_prefix: prefix2,
    vendor_id,
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let disc_sock2 = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer disc_sock2.close()
  let user_sock2 = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_sock2.close()
  let participant2 = @rmw_dds.RosParticipant::from_sockets(
    @rmw_dds.RosParticipantSocketConfig::new(
      discovery_socket=disc_sock2,
      user_socket=user_sock2,
      participant=participant_id2,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  let node2 = RosNode::new(participant2, "/demo", "listener").unwrap()
  defer node2.close()

  let executor = Executor::new()
  let string_support = @ros_types.StringMessage::type_support().unwrap()
  let string_topic = @ros_types.RosTopicType::from_name(
    "/chatter", string_support,
  ).unwrap()

  let publisher = node1.create_publisher_for(string_topic).unwrap()

  let mut received_msg = ""
  ignore(
    node2
    .create_subscription_for(string_topic, async fn(msg) {
      @async.Timer(1).wait()
      received_msg = msg.data()
      executor.shutdown()
      Ok(())
    })
    .unwrap(),
  )

  for endpoint in participant1.local_endpoints() {
    if endpoint.topic_name() == "rt/chatter" {
      node2.handle_discovery_event(Publication(endpoint)).unwrap()
    }
  }
  for endpoint in participant2.local_endpoints() {
    if endpoint.topic_name() == "rt/chatter" {
      node1.handle_discovery_event(Subscription(endpoint)).unwrap()
    }
  }

  executor.add_node(node1).unwrap()
  executor.add_node(node2).unwrap()

  publisher.publish(@ros_types.StringMessage::new("hello from talker")).unwrap()

  @async.with_timeout(3000, () => executor.spin()).unwrap()
  assert_eq(received_msg, "hello from talker")
}

///|
async test "RosNodePublisher reports the matched subscriber count" {
  let prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @rmw_dds.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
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
  let node = RosNode::new(participant, "/demo", "subscriber_count_test").unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/counted_chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let publisher = node
    .create_publisher(topic, TEST_TYPE_HASH, fn(_value : String) { Ok(b"data") })
    .unwrap()
  assert_eq(publisher.subscriber_count(), 0)

  let locator = @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap()
  let subscriber_id = @rmw_dds.EntityId::new(b"sb1", 0x04).unwrap()
  let subscription = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @rmw_dds.Guid::new(remote_prefix, subscriber_id),
    qos=@rmw_dds.SedpQos::reliable(),
  ).unwrap()
  subscription.add_unicast_locator(locator)
  node.handle_discovery_event(Subscription(subscription)).unwrap()
  assert_eq(publisher.subscriber_count(), 1)

  node.handle_discovery_event(Subscription(subscription)).unwrap()
  assert_eq(publisher.subscriber_count(), 1)

  let other_topic = @ros_types.RosTopic::from_name(
    "/other_chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let other_subscription = @dds_core.ros_topic_to_sedp(
    other_topic,
    Subscription,
    @rmw_dds.Guid::new(
      remote_prefix,
      @rmw_dds.EntityId::new(b"sb2", 0x04).unwrap(),
    ),
    qos=@rmw_dds.SedpQos::reliable(),
  ).unwrap()
  other_subscription.add_unicast_locator(locator)
  node.handle_discovery_event(Subscription(other_subscription)).unwrap()
  assert_eq(publisher.subscriber_count(), 1)

  publisher.publish("data").unwrap()
  assert_eq(publisher.pending_sample_count(), 1)
  let writer_id = @rmw_dds.EntityId::from_bytes(publisher.writer_id()).unwrap()
  let acknack = @rmw_dds.AckNackSubmessage::new(
    subscriber_id,
    writer_id,
    2L,
    0U,
    [],
    1U,
  ).unwrap()
  publisher.publisher.handle_acknack(acknack).unwrap()
  assert_eq(publisher.pending_sample_count(), 0)

  node
  .handle_discovery_event(
    EndpointRemoved(Subscription, subscription.endpoint_guid()),
  )
  .unwrap()
  assert_eq(publisher.subscriber_count(), 0)
}
