///|
priv struct SubscriptionQosContext {
  node : RosNode
  discovery_socket : @wire.Udp
  user_socket : @wire.Udp
  user_addr : @socket.Addr
}

///|
fn subscription_qos_remote_prefix() -> @core.GuidPrefix {
  @core.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]).unwrap()
}

///|
fn subscription_qos_vendor() -> @core.VendorId {
  @core.VendorId::new(1, 15)
}

///|
async fn subscription_qos_context(name : String) -> SubscriptionQosContext {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant_data = @discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: subscription_qos_vendor(),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let user_addr = user_socket.local_addr()
  let participant = @rmw_dds.RosParticipant::from_sockets({
    discovery_socket,
    user_socket,
    participant: participant_data,
    domain_id: 0,
    first_sequence_number: 1L,
  }).unwrap()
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
  qos : @rtps_discovery.SedpQos,
) -> @rtps_discovery.SedpEndpointData {
  let publication = @rmw_dds.ros_topic_to_sedp(
    topic,
    Publication,
    @core.Guid::new(
      subscription_qos_remote_prefix(),
      @core.EntityId::new(b"pub", 0x03).unwrap(),
    ),
    qos~,
  ).unwrap()
  publication.add_unicast_locator(
    @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
  )
  publication
}

///|
fn subscription_qos_message(
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  payloads : Array[Bytes],
) -> @core.Message {
  let message = @core.Message::new(
    @core.Header::new(
      subscription_qos_remote_prefix(),
      subscription_qos_vendor(),
    ),
  )
  for index in 0..<payloads.length() {
    message.add(
      @core.DataSubmessage::new(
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
      "test_hash",
      fn(payload) { Ok(payload) },
      fn(payload) {
        received.push(payload)
        Ok(())
      },
      qos=@rmw.Qos::reliable(depth=2),
    )
    .unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0x03).unwrap()
  context.node
  .add_publication(
    subscription_qos_publication(
      topic,
      @rtps_discovery.SedpQos::new(
        @rtps_discovery.RELIABILITY_RELIABLE,
        @rtps_discovery.DURABILITY_VOLATILE,
        @rtps_discovery.HISTORY_KEEP_LAST,
        2,
      ),
    ),
  )
  .unwrap()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let message = subscription_qos_message(handle.reader_id, writer_id, [
    b"1", b"2", b"3", b"4",
  ])
  context.node
  .handle_message({ message, source: sender.local_addr(), })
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
      "test_hash",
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
  let writer_id = @core.EntityId::new(b"pub", 0x03).unwrap()
  context.node
  .add_publication(
    subscription_qos_publication(
      topic,
      @rtps_discovery.SedpQos::new(
        @rtps_discovery.RELIABILITY_RELIABLE,
        @rtps_discovery.DURABILITY_VOLATILE,
        @rtps_discovery.HISTORY_KEEP_ALL,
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
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  executor.add_node(context.node).unwrap()
  @wire.send_rtps_message(sender, message, context.user_addr).unwrap()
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
  let initial_endpoints = context.node.middleware.participant
    .local_endpoints()
    .length()
  let initial_key = context.node.middleware.participant.next_entity_key
  let invalid_profiles : Array[(@rmw.Qos, @errors.ErrorKind)] = [
    (
      @rmw.Qos::reliable().with_data_representation([
        @rmw.DATA_REPRESENTATION_XCDR2,
      ]),
      Unsupported,
    ),
    (@rmw.Qos::reliable().with_data_representation([9]), Unsupported),
    (@rmw.Qos::reliable(depth=0), InvalidArgument),
    (
      @rmw.Qos::reliable().with_lifespan(@rmw.Duration::from_seconds(1)),
      Unsupported,
    ),
    (@rmw.Qos::transient_local(), Unsupported),
  ]
  for entry in invalid_profiles {
    let (profile, expected_kind) = entry
    match
      context.node.create_publisher(
        topic,
        "test_hash",
        fn(_value : String) { Ok(b"data") },
        qos=profile,
      ) {
      Err(error) => assert_eq(error.kind(), expected_kind)
      Ok(_) => fail("expected unsupported publisher QoS to be rejected")
    }
    match
      context.node.create_subscription(
        topic,
        "test_hash",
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
      context.node.middleware.participant.local_endpoints().length(),
      initial_endpoints,
    )
    assert_eq(context.node.middleware.participant.next_entity_key, initial_key)
  }
}
