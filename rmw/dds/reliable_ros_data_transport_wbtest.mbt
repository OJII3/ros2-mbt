///|
async test "reliable ROS publisher and subscription exchange a CDR payload" {
  let topic = match
    @ros_types.RosTopic::from_name("/chatter", "std_msgs", "msg", "String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @core.EntityId::new(b"pub", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader_id = match @core.EntityId::new(b"sub", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let second_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer second_receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let receiver_locator = match receiver.local_unicast_locator() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let second_receiver_locator = match second_receiver.local_unicast_locator() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let sender_locator = match sender.local_unicast_locator() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publication = match
    @dds_core.ros_topic_to_sedp(
      topic,
      Publication,
      @core.Guid::new(prefix, writer_id),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  publication.add_unicast_locator(sender_locator)
  let subscription = match
    @dds_core.ros_topic_to_sedp(
      topic,
      Subscription,
      @core.Guid::new(prefix, reader_id),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  subscription.add_unicast_locator(receiver_locator)
  let second_reader_id = match @core.EntityId::new(b"sub", 0xC8) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let second_subscription = match
    @dds_core.ros_topic_to_sedp(
      topic,
      Subscription,
      @core.Guid::new(prefix, second_reader_id),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  second_subscription.add_unicast_locator(second_receiver_locator)
  let publisher = match
    ReliableRosPublisher::new(
      {
        topic,
        socket: sender,
        guid_prefix: prefix,
        vendor_id: @core.VendorId::new(1, 15),
        writer_id,
        first_sequence_number: 1L,
      },
      subscription~,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match publisher.add_subscription(second_subscription) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let subscriber = match
    ReliableRosSubscription::new_for_publication({
      topic,
      socket: receiver,
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      reader_id,
      publication,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let second_subscriber = match
    ReliableRosSubscription::new_for_publication({
      topic,
      socket: second_receiver,
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      reader_id: second_reader_id,
      publication,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let message = @ros_types.StringMessage::new("reliable hello from ROS")
  match publisher.publish(message.to_cdr_bytes().unwrap()) {
    Ok(_) => ()
    Err(error) => fail(error.to_string())
  }
  match publisher.send_heartbeat() {
    Ok(_) => ()
    Err(error) => fail(error.to_string())
  }
  let (payload, source) = match test_receive(() => subscriber.receive()) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  let (second_payload, second_source) = match
    test_receive(() => second_subscriber.receive()) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  let (heartbeat, _) = match
    test_receive(() => subscriber.receive_heartbeat()) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  let (second_heartbeat, _) = match
    test_receive(() => second_subscriber.receive_heartbeat()) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  let (acknack, _) = match test_receive(() => publisher.receive_acknack()) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  let (second_acknack, _) = match
    test_receive(() => publisher.receive_acknack()) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  let decoded = match @ros_types.StringMessage::from_cdr_bytes(payload) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  assert_eq(decoded.data(), message.data())
  let second_decoded = match
    @ros_types.StringMessage::from_cdr_bytes(second_payload) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  assert_eq(second_decoded.data(), message.data())
  assert_eq(heartbeat.last_sequence_number(), 1L)
  assert_eq(second_heartbeat.last_sequence_number(), 1L)
  assert_eq(acknack.bitmap_base(), 2L)
  assert_eq(acknack.num_bits(), 0U)
  assert_eq(acknack.bitmap(), [])
  assert_eq(second_acknack.bitmap_base(), 2L)
  assert_eq(second_acknack.num_bits(), 0U)
  assert_eq(second_acknack.bitmap(), [])
  assert_eq(publisher.next_sequence_number(), 2L)
  assert_eq(publisher.history_length(), 0)
  assert_eq(subscriber.sample_count(), 1)
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  assert_eq(second_source.ip, @socket.IpAddr::v4(0x7F000001U))
}

///|
async fn reliable_ros_test_receive_data(
  socket : @wire.Udp,
) -> Result[(@core.DataSubmessage, @socket.Addr), @errors.RosError] {
  while true {
    let (message, source) = match @wire.receive_rtps_message(socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for submessage in message.submessages() {
      if submessage.id() == Data {
        return @core.DataSubmessage::from_submessage(submessage).map(fn(data) {
          (data, source)
        })
      }
    }
  } nobreak {
    Err(
      @errors.RosError::not_found(
        "RTPS datagram does not contain a DATA submessage",
      ),
    )
  }
}

///|
fn reliable_ros_test_subscription(
  topic : @ros_types.RosTopic,
  prefix : @core.GuidPrefix,
  reader_id : @core.EntityId,
  locator : @core.Locator,
) -> @rtps_discovery.SedpEndpointData {
  let subscription = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @core.Guid::new(prefix, reader_id),
  ).unwrap()
  subscription.add_unicast_locator(locator)
  subscription
}

///|
async test "reliable ROS publisher keeps sequences and later subscriptions coherent after partial failure" {
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let first_reader_id = @core.EntityId::new(b"su1", 0xC7).unwrap()
  let second_reader_id = @core.EntityId::new(b"su2", 0xC7).unwrap()
  let failed_reader_id = @core.EntityId::new(b"bad", 0xC7).unwrap()
  let first_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer first_receiver.close()
  let second_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer second_receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let first_locator = @core.Locator::udp_v4(
    b"\x7F\x00\x00\x01",
    first_receiver.local_addr().port.to_uint(),
  ).unwrap()
  let second_locator = @core.Locator::udp_v4(
    b"\x7F\x00\x00\x01",
    second_receiver.local_addr().port.to_uint(),
  ).unwrap()
  let failed_locator = @core.Locator::udp_v4(b"\xFF\xFF\xFF\xFF", 9000U).unwrap()
  let failed_subscription = reliable_ros_test_subscription(
    topic, prefix, failed_reader_id, failed_locator,
  )
  let first_subscription = reliable_ros_test_subscription(
    topic, prefix, first_reader_id, first_locator,
  )
  let second_subscription = reliable_ros_test_subscription(
    topic, prefix, second_reader_id, second_locator,
  )
  let publisher = ReliableRosPublisher::new(
    {
      topic,
      socket: sender,
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      writer_id,
      first_sequence_number: 1L,
    },
    subscription=failed_subscription,
  ).unwrap()
  publisher.add_subscription(first_subscription).unwrap()
  assert_true(publisher.publish(b"first") is Err(_))
  assert_eq(publisher.next_sequence_number(), 2L)
  assert_eq(publisher.history_length(), 1)
  let (first, _) = test_receive(() => {
    reliable_ros_test_receive_data(first_receiver)
  }).unwrap()
  assert_eq(first.writer_sequence_number(), 1L)
  assert_eq(first.serialized_payload(), b"first")

  publisher.add_subscription(second_subscription).unwrap()
  assert_true(publisher.publish(b"second") is Err(_))
  assert_eq(publisher.next_sequence_number(), 3L)
  assert_eq(publisher.history_length(), 2)
  let (first_second, _) = test_receive(() => {
    reliable_ros_test_receive_data(first_receiver)
  }).unwrap()
  assert_eq(first_second.writer_sequence_number(), 2L)
  assert_eq(first_second.serialized_payload(), b"second")
  let (second_second, _) = test_receive(() => {
    reliable_ros_test_receive_data(second_receiver)
  }).unwrap()
  assert_eq(second_second.writer_sequence_number(), 2L)
  assert_eq(second_second.serialized_payload(), b"second")

  publisher.remove_subscription(failed_subscription.endpoint_guid())
  assert_eq(publisher.subscriber_count(), 2)
  publisher.publish(b"third").unwrap()
  assert_eq(publisher.next_sequence_number(), 4L)
  let (first_third, _) = test_receive(() => {
    reliable_ros_test_receive_data(first_receiver)
  }).unwrap()
  assert_eq(first_third.writer_sequence_number(), 3L)
  assert_eq(first_third.serialized_payload(), b"third")
  let (second_third, _) = test_receive(() => {
    reliable_ros_test_receive_data(second_receiver)
  }).unwrap()
  assert_eq(second_third.writer_sequence_number(), 3L)
  assert_eq(second_third.serialized_payload(), b"third")
}
