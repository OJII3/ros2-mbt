///|
async test "ROS subscription validates the topic identity" {
  let topic = match
    @ros_types.RosTopic::from_name("/chatter", "std_msgs", "msg", "String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let best_effort_qos = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_BEST_EFFORT,
    @rtps_discovery.DURABILITY_VOLATILE,
    @rtps_discovery.HISTORY_KEEP_LAST,
    1,
  )
  let other_topic = match
    @ros_types.RosTopic::from_name("/other", "std_msgs", "msg", "String") {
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
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let sender_locator = match sender.local_unicast_locator() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publication = match
    @dds_core.ros_topic_to_sedp(
      topic,
      Publication,
      @core.Guid::new(prefix, writer_id),
      qos=best_effort_qos,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  publication.add_unicast_locator(sender_locator)
  assert_true(
    RosSubscription::new_for_publication(
      other_topic, receiver, reader_id, publication,
    )
    is Err(_),
  )
}

///|
async test "ROS subscription receives a payload from the reliable publisher" {
  let topic = match
    @ros_types.RosTopic::from_name("/chatter", "std_msgs", "msg", "String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let best_effort_qos = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_BEST_EFFORT,
    @rtps_discovery.DURABILITY_VOLATILE,
    @rtps_discovery.HISTORY_KEEP_LAST,
    1,
  )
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
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let receiver_locator = match receiver.local_unicast_locator() {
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
      qos=best_effort_qos,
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
      qos=best_effort_qos,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  subscription.add_unicast_locator(receiver_locator)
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
  let subscriber = match
    RosSubscription::new_for_publication(
      topic, receiver, reader_id, publication,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let message = @ros_types.StringMessage::new("hello from the ROS facade")
  match publisher.publish(message.to_cdr_bytes().unwrap()) {
    Ok(_) => ()
    Err(error) => fail(error.to_string())
  }
  let (payload, source) = match test_receive(() => subscriber.receive()) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  let decoded = match @ros_types.StringMessage::from_cdr_bytes(payload) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  assert_eq(decoded.data(), message.data())
  assert_eq(publisher.next_sequence_number(), 2L)
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
}

///|
async test "best-effort subscription delivers a payload after a wait slice" {
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let best_effort_qos = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_BEST_EFFORT,
    @rtps_discovery.DURABILITY_VOLATILE,
    @rtps_discovery.HISTORY_KEEP_LAST,
    1,
  )
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let receiver_locator = receiver.local_unicast_locator().unwrap()
  let sender_locator = sender.local_unicast_locator().unwrap()
  let publication = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @core.Guid::new(prefix, writer_id),
    qos=best_effort_qos,
  ).unwrap()
  publication.add_unicast_locator(sender_locator)
  let subscription = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @core.Guid::new(prefix, reader_id),
    qos=best_effort_qos,
  ).unwrap()
  subscription.add_unicast_locator(receiver_locator)
  let publisher = ReliableRosPublisher::new(
    {
      topic,
      socket: sender,
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      writer_id,
      first_sequence_number: 1L,
    },
    subscription~,
  ).unwrap()
  let subscriber = RosSubscription::new_for_publication(
    topic, receiver, reader_id, publication,
  ).unwrap()
  let message = @ros_types.StringMessage::new("delayed best-effort")
  let payload = message.to_cdr_bytes().unwrap()
  let mut result : Result[(Bytes, @socket.Addr), @errors.RosError] = Err(
    @errors.RosError::invalid_state("subscription receive did not run"),
  )
  @async.with_timeout(2000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => { result = subscriber.receive() }
      @async.pause()
      // Wait past the old 10 ms polling slice before the datagram arrives.
      @async.sleep(25)
      publisher.publish(payload).unwrap()
    }
  })
  let (received, _) = result.unwrap()
  assert_eq(received, payload)
}
