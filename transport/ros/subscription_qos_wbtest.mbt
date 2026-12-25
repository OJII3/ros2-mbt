///|
priv struct SubscriptionQosContext {
  node : RosNode
  discovery_socket : @rmw_dds.Udp
  user_socket : @rmw_dds.Udp
  user_addr : @socket.Addr
}

///|
fn subscription_qos_remote_prefix() -> @rmw_dds.GuidPrefix {
  @rmw_dds.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]).unwrap()
}

///|
fn subscription_qos_vendor() -> @rmw_dds.VendorId {
  @rmw_dds.VendorId::new(1, 15)
}

///|
async fn subscription_qos_context(name : String) -> SubscriptionQosContext {
  let prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant_data = @rmw_dds.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: subscription_qos_vendor(),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @rmw_dds.Udp::bind(
    @rmw_dds.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  let user_socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let user_addr = user_socket.local_addr()
  let participant = @rmw_dds.RosParticipant::from_sockets(
    @rmw_dds.RosParticipantSocketConfig::new(
      discovery_socket~,
      user_socket~,
      participant=participant_data,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  let node = RosNode::new(participant, "/subscription_qos", name).unwrap()
  { node, discovery_socket, user_socket, user_addr, }
}

///|
fn SubscriptionQosContext::close(self : SubscriptionQosContext) -> Unit {
  self.node.close()
  self.user_socket.close()
  self.discovery_socket.close()
}

///|
fn subscription_qos_topic() -> @ros_types.RosTopic {
  @ros_types.RosTopic::from_name(
    "/subscription_qos", "std_msgs", "msg", "String",
  ).unwrap()
}

///|
fn subscription_qos_publication(
  topic : @ros_types.RosTopic,
  qos : @rmw_dds.SedpQos,
) -> @rmw_dds.SedpEndpointData {
  let publication = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @rmw_dds.Guid::new(
      subscription_qos_remote_prefix(),
      @rmw_dds.EntityId::new(b"pub", 0x03).unwrap(),
    ),
    qos~,
  ).unwrap()
  publication.add_unicast_locator(
    @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
  )
  publication
}

///|
fn subscription_qos_message(
  reader_id : @rmw_dds.EntityId,
  writer_id : @rmw_dds.EntityId,
  payloads : Array[Bytes],
) -> @rmw_dds.Message {
  let message = @rmw_dds.Message::new(
    @rmw_dds.Header::new(
      subscription_qos_remote_prefix(),
      subscription_qos_vendor(),
    ),
  )
  for index in 0..<payloads.length() {
    message.add(
      @rmw_dds.DataSubmessage::new(
        reader_id,
        writer_id,
        (index + 1).to_int64(),
        payloads[index],
      ).to_submessage(),
    )
  }
  message
}

///|
async test "node subscription KEEP_LAST depth drops oldest pending samples" {
  let context = subscription_qos_context("keep_last_depth")
  defer context.close()
  let topic = subscription_qos_topic()
  let received : Array[Bytes] = []
  let handle = context.node
    .create_subscription(
      topic,
      TEST_TYPE_HASH,
      fn(payload) { Ok(payload) },
      fn(payload) {
        received.push(payload)
        Ok(())
      },
      qos=@rmw.Qos::reliable(depth=2),
    )
    .unwrap()
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  context.node
  .add_publication(
    subscription_qos_publication(
      topic,
      @rmw_dds.SedpQos::new(
        @rmw_dds.RELIABILITY_RELIABLE,
        @rmw_dds.DURABILITY_VOLATILE,
        @rmw_dds.HISTORY_KEEP_LAST,
        2,
      ),
    ),
  )
  .unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let message = subscription_qos_message(handle.reader_id, writer_id, [
    b"1", b"2", b"3", b"4",
  ])
  context.node
  .handle_message(
    @rmw_dds.MiddlewareIncoming::new(message, sender.local_addr()),
  )
  .unwrap()
  assert_eq(received.length(), 2)
  assert_eq(received[0], b"3")
  assert_eq(received[1], b"4")
}

///|
async test "node subscription KEEP_ALL overflow does not fail executor spin" {
  let context = subscription_qos_context("keep_all_overflow")
  defer context.close()
  let topic = subscription_qos_topic()
  let executor = Executor::new()
  let received : Array[Bytes] = []
  let capacity = @rmw_dds.ROS_KEEP_ALL_SUBSCRIPTION_QUEUE_CAPACITY
  let handle = context.node
    .create_subscription(
      topic,
      TEST_TYPE_HASH,
      fn(payload) { Ok(payload) },
      fn(payload) {
        received.push(payload)
        if received.length() >= capacity {
          executor.shutdown()
        }
        Ok(())
      },
      qos=@rmw.Qos::new(Reliable, Volatile, KeepAll, 1),
    )
    .unwrap()
  let writer_id = @rmw_dds.EntityId::new(b"pub", 0x03).unwrap()
  context.node
  .add_publication(
    subscription_qos_publication(
      topic,
      @rmw_dds.SedpQos::new(
        @rmw_dds.RELIABILITY_RELIABLE,
        @rmw_dds.DURABILITY_VOLATILE,
        @rmw_dds.HISTORY_KEEP_ALL,
        1,
      ),
    ),
  )
  .unwrap()
  let payloads : Array[Bytes] = []
  for index in 0..<(capacity + 1) {
    payloads.push(Bytes::from_array([(65 + index).to_uint16().to_byte()]))
  }
  let message = subscription_qos_message(handle.reader_id, writer_id, payloads)
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  executor.add_node(context.node).unwrap()
  @rmw_dds.send_rtps_message(sender, message, context.user_addr).unwrap()
  let spin_result = @async.with_timeout(3000, () => executor.spin())
  assert_eq(spin_result, Ok(()))
  assert_eq(received.length(), capacity)
  assert_eq(received[0], Bytes::from_array([65]))
  assert_eq(
    received[capacity - 1],
    Bytes::from_array([(65 + capacity - 1).to_uint16().to_byte()]),
  )
}

///|
async test "node rejects unsupported and invalid RMW QoS before registering endpoints" {
  let context = subscription_qos_context("qos_rejection")
  defer context.close()
  let topic = subscription_qos_topic()
  let initial_endpoints = context.node.middleware
    .participant()
    .local_endpoints()
    .length()
  let initial_key = context.node.middleware.participant().next_entity_key()
  let invalid_profiles : Array[(@rmw.Qos, @errors.ErrorKind)] = [
    (
      @rmw.Qos::reliable().with_data_representation([
        @rmw.DATA_REPRESENTATION_XCDR2,
      ]),
      Unsupported,
    ),
    (@rmw.Qos::reliable().with_data_representation([9]), InvalidArgument),
    (@rmw.Qos::reliable(depth=0), InvalidArgument),
    (@rmw.Qos::transient_local(), Unsupported),
  ]
  for entry in invalid_profiles {
    let (profile, expected_kind) = entry
    match
      context.node.create_publisher(
        topic,
        TEST_TYPE_HASH,
        fn(_value : String) { Ok(b"data") },
        qos=profile,
      ) {
      Err(error) => assert_eq(error.kind(), expected_kind)
      Ok(_) => fail("expected unsupported publisher QoS to be rejected")
    }
    match
      context.node.create_subscription(
        topic,
        TEST_TYPE_HASH,
        fn(payload) { Ok(payload) },
        fn(_payload : Bytes) { Ok(()) },
        qos=profile,
      ) {
      Err(error) => assert_eq(error.kind(), expected_kind)
      Ok(_) => fail("expected unsupported subscription QoS to be rejected")
    }
    assert_eq(context.node.publishers.length(), 0)
    assert_eq(context.node.subscriptions.length(), 0)
    assert_eq(
      context.node.middleware.participant().local_endpoints().length(),
      initial_endpoints,
    )
    assert_eq(
      context.node.middleware.participant().next_entity_key(),
      initial_key,
    )
  }
}
