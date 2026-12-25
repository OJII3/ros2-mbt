///|
async fn[T] reliable_ros_wbtest_receive(receive : async () -> T) -> T {
  @async.with_timeout(5_000, receive)
}

///|
async fn reliable_ros_wbtest_receive_data(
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
async fn reliable_ros_wbtest_receive_heartbeat(
  socket : @wire.Udp,
) -> Result[(@core.HeartbeatSubmessage, @socket.Addr), @errors.RosError] {
  while true {
    let (message, source) = match @wire.receive_rtps_message(socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for submessage in message.submessages() {
      if submessage.id() == Heartbeat {
        return @core.HeartbeatSubmessage::from_submessage(submessage).map(fn(
          heartbeat,
        ) {
          (heartbeat, source)
        })
      }
    }
  } nobreak {
    Err(
      @errors.RosError::not_found(
        "RTPS datagram does not contain a HEARTBEAT submessage",
      ),
    )
  }
}

///|
fn reliable_ros_wbtest_subscription(
  topic : @ros_types.RosTopic,
  prefix : @core.GuidPrefix,
  reader_id : @core.EntityId,
  locator : @core.Locator,
  qos~ : @rtps_discovery.SedpQos = @rtps_discovery.SedpQos::reliable(),
) -> @rtps_discovery.SedpEndpointData {
  let subscription = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @core.Guid::new(prefix, reader_id),
    qos~,
  ).unwrap()
  subscription.add_unicast_locator(locator)
  subscription
}

///|
fn reliable_ros_wbtest_history(target : ReliableRosTarget) -> Int32 {
  match target.reliable_writer {
    Some(writer) => writer.history_length()
    None => -1
  }
}

///|
async test "reliable ROS publisher retains each target history after partial failure" {
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let failed_reader_id = @core.EntityId::new(b"bad", 0xC7).unwrap()
  let first_reader_id = @core.EntityId::new(b"su1", 0xC7).unwrap()
  let second_reader_id = @core.EntityId::new(b"su2", 0xC7).unwrap()
  let first_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer first_receiver.close()
  let second_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer second_receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let failed_subscription = reliable_ros_wbtest_subscription(
    topic,
    prefix,
    failed_reader_id,
    @core.Locator::udp_v4(b"\xFF\xFF\xFF\xFF", 9000U).unwrap(),
  )
  let first_subscription = reliable_ros_wbtest_subscription(
    topic,
    prefix,
    first_reader_id,
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      first_receiver.local_addr().port.to_uint(),
    ).unwrap(),
  )
  let second_subscription = reliable_ros_wbtest_subscription(
    topic,
    prefix,
    second_reader_id,
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      second_receiver.local_addr().port.to_uint(),
    ).unwrap(),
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
  assert_eq(publisher.history_length(), 1)
  assert_eq(reliable_ros_wbtest_history(publisher.writers[0]), 1)
  assert_eq(reliable_ros_wbtest_history(publisher.writers[1]), 1)
  let (first, _) = reliable_ros_wbtest_receive(() => {
    reliable_ros_wbtest_receive_data(first_receiver)
  }).unwrap()
  assert_eq(first.writer_sequence_number(), 1L)
  assert_eq(first.serialized_payload(), b"first")

  publisher.add_subscription(second_subscription).unwrap()
  assert_true(publisher.publish(b"second") is Err(_))
  assert_eq(publisher.history_length(), 2)
  assert_eq(reliable_ros_wbtest_history(publisher.writers[0]), 2)
  assert_eq(reliable_ros_wbtest_history(publisher.writers[1]), 2)
  assert_eq(reliable_ros_wbtest_history(publisher.writers[2]), 1)
  let (first_second, _) = reliable_ros_wbtest_receive(() => {
    reliable_ros_wbtest_receive_data(first_receiver)
  }).unwrap()
  assert_eq(first_second.writer_sequence_number(), 2L)
  assert_eq(first_second.serialized_payload(), b"second")
  let (second_second, _) = reliable_ros_wbtest_receive(() => {
    reliable_ros_wbtest_receive_data(second_receiver)
  }).unwrap()
  assert_eq(second_second.writer_sequence_number(), 2L)
  assert_eq(second_second.serialized_payload(), b"second")
}

///|
async test "reliable ROS publisher retransmits a failed target and releases it on ACK" {
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let subscription = reliable_ros_wbtest_subscription(
    topic,
    prefix,
    reader_id,
    @core.Locator::udp_v4(b"\xFF\xFF\xFF\xFF", 9000U).unwrap(),
  )
  subscription.add_unicast_locator(
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      receiver.local_addr().port.to_uint(),
    ).unwrap(),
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
    subscription~,
  ).unwrap()
  assert_true(publisher.publish(b"retained") is Err(_))
  assert_eq(reliable_ros_wbtest_history(publisher.writers[0]), 1)
  let (first, _) = reliable_ros_wbtest_receive(() => {
    reliable_ros_wbtest_receive_data(receiver)
  }).unwrap()
  assert_eq(first.writer_sequence_number(), 1L)
  assert_eq(first.serialized_payload(), b"retained")

  assert_true(publisher.send_heartbeat() is Err(_))
  let (heartbeat, _) = reliable_ros_wbtest_receive(() => {
    reliable_ros_wbtest_receive_heartbeat(receiver)
  }).unwrap()
  assert_eq(heartbeat.first_sequence_number(), 1L)
  assert_eq(heartbeat.last_sequence_number(), 1L)

  let retry = @core.AckNackSubmessage::new(
    reader_id,
    writer_id,
    1L,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  assert_true(publisher.handle_acknack(retry) is Err(_))
  let (retransmitted, _) = reliable_ros_wbtest_receive(() => {
    reliable_ros_wbtest_receive_data(receiver)
  }).unwrap()
  assert_eq(retransmitted.writer_sequence_number(), 1L)
  assert_eq(retransmitted.serialized_payload(), b"retained")
  assert_eq(reliable_ros_wbtest_history(publisher.writers[0]), 1)

  let ack = @core.AckNackSubmessage::new(reader_id, writer_id, 2L, 0U, [], 2U).unwrap()
  publisher.handle_acknack(ack).unwrap()
  assert_eq(reliable_ros_wbtest_history(publisher.writers[0]), 0)
  assert_eq(publisher.history_length(), 0)
}

///|
async test "reliable ROS publisher continues mixed best-effort and reliable targets after a failure" {
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let failed_reader_id = @core.EntityId::new(b"bad", 0xC7).unwrap()
  let best_effort_reader_id = @core.EntityId::new(b"bep", 0xC7).unwrap()
  let reliable_reader_id = @core.EntityId::new(b"rel", 0xC7).unwrap()
  let best_effort_receiver = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer best_effort_receiver.close()
  let reliable_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer reliable_receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let failed_subscription = reliable_ros_wbtest_subscription(
    topic,
    prefix,
    failed_reader_id,
    @core.Locator::udp_v4(b"\xFF\xFF\xFF\xFF", 9000U).unwrap(),
    qos=@rtps_discovery.SedpQos::best_effort(),
  )
  let best_effort_subscription = reliable_ros_wbtest_subscription(
    topic,
    prefix,
    best_effort_reader_id,
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      best_effort_receiver.local_addr().port.to_uint(),
    ).unwrap(),
    qos=@rtps_discovery.SedpQos::best_effort(),
  )
  let reliable_subscription = reliable_ros_wbtest_subscription(
    topic,
    prefix,
    reliable_reader_id,
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      reliable_receiver.local_addr().port.to_uint(),
    ).unwrap(),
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
  publisher.add_subscription(best_effort_subscription).unwrap()
  publisher.add_subscription(reliable_subscription).unwrap()
  assert_true(publisher.publish(b"mixed") is Err(_))
  assert_eq(publisher.next_sequence_number(), 2L)
  assert_eq(publisher.history_length(), 1)
  assert_true(publisher.writers[0].best_effort_writer is Some(_))
  assert_true(publisher.writers[0].reliable_writer is None)
  assert_true(publisher.writers[1].best_effort_writer is Some(_))
  assert_eq(reliable_ros_wbtest_history(publisher.writers[2]), 1)
  let (best_effort_data, _) = reliable_ros_wbtest_receive(() => {
    reliable_ros_wbtest_receive_data(best_effort_receiver)
  }).unwrap()
  assert_eq(best_effort_data.writer_sequence_number(), 1L)
  assert_eq(best_effort_data.serialized_payload(), b"mixed")
  let (reliable_data, _) = reliable_ros_wbtest_receive(() => {
    reliable_ros_wbtest_receive_data(reliable_receiver)
  }).unwrap()
  assert_eq(reliable_data.writer_sequence_number(), 1L)
  assert_eq(reliable_data.serialized_payload(), b"mixed")
}

///|
async test "reliable ROS publisher preparation failure leaves shared sequences coherent" {
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let best_effort_reader_id = @core.EntityId::new(b"bep", 0xC7).unwrap()
  let reliable_reader_id = @core.EntityId::new(b"rel", 0xC7).unwrap()
  let best_effort_receiver = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer best_effort_receiver.close()
  let reliable_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer reliable_receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let best_effort_subscription = reliable_ros_wbtest_subscription(
    topic,
    prefix,
    best_effort_reader_id,
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      best_effort_receiver.local_addr().port.to_uint(),
    ).unwrap(),
    qos=@rtps_discovery.SedpQos::best_effort(),
  )
  let reliable_subscription = reliable_ros_wbtest_subscription(
    topic,
    prefix,
    reliable_reader_id,
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      reliable_receiver.local_addr().port.to_uint(),
    ).unwrap(),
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
    subscription=best_effort_subscription,
  ).unwrap()
  publisher.add_subscription(reliable_subscription).unwrap()
  let reliable_writer = match publisher.writers[1].reliable_writer {
    Some(writer) => writer
    None => fail("expected the second target to be reliable")
  }
  reliable_writer.set_keep_all_history_limits(1, 1024 * 1024).unwrap()
  publisher.publish(b"first").unwrap()
  assert_eq(publisher.next_sequence_number(), 2L)
  assert_eq(reliable_ros_wbtest_history(publisher.writers[1]), 1)
  match publisher.publish(b"second") {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected reliable preparation to fail")
  }
  assert_eq(publisher.next_sequence_number(), 2L)
  assert_eq(reliable_ros_wbtest_history(publisher.writers[1]), 1)
  match publisher.writers[0].best_effort_writer {
    Some(writer) => assert_eq(writer.next_sequence_number(), 2L)
    None => fail("expected the first target to be best-effort")
  }
  match publisher.writers[1].reliable_writer {
    Some(writer) => assert_eq(writer.next_sequence_number(), 2L)
    None => fail("expected the second target to be reliable")
  }
}

///|
async test "reliable ROS publisher KEEP_ALL history rejects overflow writes" {
  let topic = @ros_types.RosTopic::from_name(
    "/keep_all_overflow", "std_msgs", "msg", "String",
  ).unwrap()
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let subscription = reliable_ros_wbtest_subscription(
    topic,
    prefix,
    reader_id,
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      receiver.local_addr().port.to_uint(),
    ).unwrap(),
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
    subscription~,
  ).unwrap()
  publisher.set_keep_all_history_limits(2, 1024 * 1024).unwrap()
  publisher.publish(b"one").unwrap()
  publisher.publish(b"two").unwrap()
  match publisher.publish(b"three") {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("KEEP_ALL publisher silently dropped an overflowing sample")
  }
  assert_eq(publisher.history_length(), 2)
}
