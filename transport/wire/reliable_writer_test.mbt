///|
async test "reliable writer skips malformed control submessages and handles later ACKNACK" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let writer = @wire.ReliableDataWriter::new({
    socket: sender,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    writer_id,
    destination: receiver.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let identity = writer.write(b"retained sample").unwrap()
  assert_eq(identity.sequence_number(), 1L)
  let message = @rtps.Message::new(
    @rtps.Header::new(prefix, @rtps.VendorId::new(1, 15)),
  )
  let reader_id_bytes = reader_id.to_bytes()
  let writer_id_bytes = writer_id.to_bytes()
  let target_ids = Bytes::from_array([
    reader_id_bytes[0],
    reader_id_bytes[1],
    reader_id_bytes[2],
    reader_id_bytes[3],
    writer_id_bytes[0],
    writer_id_bytes[1],
    writer_id_bytes[2],
    writer_id_bytes[3],
  ])
  message.add(@rtps.Submessage::new(AckNack, 0, target_ids))
  message.add(@rtps.Submessage::new(NackFrag, 0, target_ids))
  let acknack = @rtps.AckNackSubmessage::new(
    reader_id,
    writer_id,
    2L,
    0U,
    [],
    1U,
  ).unwrap()
  message.add(acknack.to_submessage())
  assert_true(writer.handle_control_message(message).unwrap())
  assert_eq(writer.history_length(), 0)
}

///|
async test "reliable writer retransmits ACKNACK-selected samples" {
  let prefix = match
    @rtps.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader_id = match @rtps.EntityId::new(b"rdr", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @rtps.EntityId::new(b"wrt", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let writer = match
    @wire.ReliableDataWriter::new({
      socket: sender,
      guid_prefix: prefix,
      vendor_id: @rtps.VendorId::new(1, 15),
      reader_id,
      writer_id,
      destination: receiver.local_addr(),
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match writer.write(b"first") {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match writer.write(b"second") {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_eq(writer.history_length(), 2)
  match writer.send_heartbeat() {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (first, _) = match test_receive(() => receive_data(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (second, _) = match test_receive(() => receive_data(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (heartbeat, _) = match test_receive(() => receive_heartbeat(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(first.writer_sequence_number(), 1L)
  assert_eq(second.writer_sequence_number(), 2L)
  assert_eq(heartbeat.first_sequence_number(), 1L)
  assert_eq(heartbeat.last_sequence_number(), 2L)
  assert_eq(heartbeat.count(), 1U)
  let acknack = match
    @rtps.AckNackSubmessage::new(
      reader_id,
      writer_id,
      2L,
      1U,
      [0x80000000U],
      1U,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match writer.handle_acknack(acknack) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (retransmitted, _) = match test_receive(() => receive_data(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(retransmitted.writer_sequence_number(), 2L)
  assert_eq(retransmitted.serialized_payload(), b"second")
  assert_eq(writer.history_length(), 1)
  let complete_acknack = @rtps.AckNackSubmessage::new(
    reader_id,
    writer_id,
    3L,
    0U,
    [],
    2U,
  ).unwrap()
  writer.handle_acknack(complete_acknack).unwrap()
  assert_eq(writer.history_length(), 0)
  writer.send_heartbeat().unwrap()
}

///|
async test "reliable writer directs discovered endpoint traffic" {
  let local_prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @rtps.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let locator = @rtps.Locator::udp_v4(
    b"\x7F\x00\x00\x01",
    receiver.local_addr().port.to_uint(),
  ).unwrap()
  let subscription = @rtps.SedpEndpointData::new(
    Subscription,
    @rtps.Guid::new(remote_prefix, reader_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  subscription.add_unicast_locator(locator)
  let writer = @wire.ReliableDataWriter::new_for_subscription({
    socket: sender,
    guid_prefix: local_prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    writer_id,
    subscription,
    first_sequence_number: 1L,
  }).unwrap()
  match writer.write(b"payload") {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (message, _) = test_receive(() => receive_message(receiver)).unwrap()
  assert_eq(message.destination_contexts().unwrap()[0], Some(remote_prefix))
  let data = @rtps.DataSubmessage::from_submessage(message.submessages()[1]).unwrap()
  assert_eq(data.serialized_payload(), b"payload")
}

///|
async test "reliable writer receives ACKNACK from its socket" {
  let prefix = match
    @rtps.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader_id = match @rtps.EntityId::new(b"rdr", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @rtps.EntityId::new(b"wrt", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer writer_socket.close()
  let writer_address = writer_socket.local_addr()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let ack_sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer ack_sender.close()
  let writer = match
    @wire.ReliableDataWriter::new({
      socket: writer_socket,
      guid_prefix: prefix,
      vendor_id: @rtps.VendorId::new(1, 15),
      reader_id,
      writer_id,
      destination: receiver.local_addr(),
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match writer.write(b"first") {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match
    send_heartbeat(
      ack_sender,
      match @rtps.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 1L, 1U) {
        Ok(value) => value
        Err(message) => fail(message.to_string())
      },
      prefix,
      @rtps.VendorId::new(1, 15),
      writer_address,
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let acknack = match
    @rtps.AckNackSubmessage::new(
      reader_id,
      writer_id,
      1L,
      1U,
      [0x80000000U],
      1U,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match
    send_acknack(
      ack_sender,
      acknack,
      prefix,
      @rtps.VendorId::new(1, 15),
      writer_address,
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (decoded_acknack, _) = match
    test_receive(() => writer.receive_acknack()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded_acknack.count(), 1U)
  let (retransmitted, _) = match test_receive(() => receive_data(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(retransmitted.writer_sequence_number(), 1L)
}

///|
async test "reliable writer fragments large samples and handles NACK_FRAG" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let writer = @wire.ReliableDataWriter::new({
    socket: sender,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    writer_id,
    destination: receiver.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let payload : Array[Byte] = []
  for index in 0..<3010 {
    payload.push((index % 251).to_byte())
  }
  match writer.write(Bytes::from_array(payload)) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_eq(writer.history_length(), 1)
  let (first_message, _) = test_receive(() => receive_message(receiver)).unwrap()
  let first_fragment = @rtps.DataFragSubmessage::from_submessage(
    first_message.submessages()[0],
  ).unwrap()
  let (second_message, _) = test_receive(() => receive_message(receiver)).unwrap()
  let second_fragment = @rtps.DataFragSubmessage::from_submessage(
    second_message.submessages()[0],
  ).unwrap()
  assert_eq(first_fragment.fragment_starting_number(), 1U)
  assert_eq(first_fragment.serialized_payload().length(), 1200)
  assert_eq(second_fragment.fragment_starting_number(), 2U)
  assert_eq(second_fragment.serialized_payload().length(), 1200)
  let (third_message, _) = test_receive(() => receive_message(receiver)).unwrap()
  let third_fragment = @rtps.DataFragSubmessage::from_submessage(
    third_message.submessages()[0],
  ).unwrap()
  assert_eq(third_fragment.fragment_starting_number(), 3U)
  assert_eq(third_fragment.serialized_payload().length(), 610)
  match writer.send_heartbeat() {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (heartbeat, _) = test_receive(() => receive_heartbeat(receiver)).unwrap()
  assert_eq(heartbeat.first_sequence_number(), 1L)
  let (heartbeat_frag_message, _) = test_receive(() => receive_message(receiver)).unwrap()
  let heartbeat_frag = @rtps.HeartbeatFragSubmessage::from_submessage(
    heartbeat_frag_message.submessages()[0],
  ).unwrap()
  assert_eq(heartbeat_frag.last_fragment_number(), 3U)
  let nackfrag = @rtps.NackFragSubmessage::new(
    reader_id,
    writer_id,
    1L,
    1U,
    3U,
    [0x40000000U],
    1U,
  ).unwrap()
  match
    send_nack_frag(
      receiver,
      nackfrag,
      prefix,
      @rtps.VendorId::new(1, 15),
      sender.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match test_receive(() => writer.receive_control()) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (retransmitted_message, _) = test_receive(() => receive_message(receiver)).unwrap()
  let retransmitted = @rtps.DataFragSubmessage::from_submessage(
    retransmitted_message.submessages()[0],
  ).unwrap()
  assert_eq(retransmitted.fragment_starting_number(), 2U)
  assert_eq(retransmitted.serialized_payload().length(), 1200)
  writer
  .handle_acknack(
    @rtps.AckNackSubmessage::new(reader_id, writer_id, 2L, 0U, [], 2U).unwrap(),
  )
  .unwrap()
  assert_eq(writer.history_length(), 0)
  writer.handle_nackfrag(nackfrag).unwrap()
  let after_acknowledgement = @async.with_timeout_opt(20, async fn() {
    test_receive(() => receive_message(receiver))
  })
  assert_true(after_acknowledgement is None)
}

///|
async test "reliable writer returns written identity and optional related identity" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let writer = @wire.ReliableDataWriter::new({
    socket: sender,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    writer_id,
    destination: receiver.local_addr(),
    first_sequence_number: 5L,
  }).unwrap()
  let first_identity = writer.write(b"first").unwrap()
  assert_eq(
    first_identity,
    @rtps.SampleIdentity::new(@rtps.Guid::new(prefix, writer_id), 5L).unwrap(),
  )
  let related_identity = @rtps.SampleIdentity::new(
    @rtps.Guid::new(prefix, reader_id),
    3L,
  ).unwrap()
  let second_identity = writer
    .write(b"second", related_sample_identity=related_identity)
    .unwrap()
  assert_eq(
    second_identity,
    @rtps.SampleIdentity::new(@rtps.Guid::new(prefix, writer_id), 6L).unwrap(),
  )
  let (first, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(first.writer_sequence_number(), 5L)
  assert_eq(first.serialized_payload(), b"first")
  assert_eq(first.related_sample_identity(), Ok(None))
  let (second, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(second.writer_sequence_number(), 6L)
  assert_eq(second.serialized_payload(), b"second")
  assert_eq(second.related_sample_identity(), Ok(Some(related_identity)))
}

///|
async test "reliable writer advances sequence and retains history after failed sends" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let writer = @wire.ReliableDataWriter::new({
    socket: sender,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    writer_id,
    destination: @wire.udp_ipv4_addr(0x7F000001U, 54321),
    first_sequence_number: 1L,
  }).unwrap()
  sender.close()
  assert_true(writer.write(b"first") is Err(_))
  assert_eq(writer.next_sequence_number(), 2L)
  assert_eq(writer.history_length(), 1)
  assert_true(writer.write(b"second") is Err(_))
  assert_eq(writer.next_sequence_number(), 3L)
  assert_eq(writer.history_length(), 2)
}

///|
async test "reliable writer retries failed samples to healthy destinations" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let subscription = @rtps.SedpEndpointData::new(
    Subscription,
    @rtps.Guid::new(prefix, reader_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  subscription.add_unicast_locator(
    @rtps.Locator::udp_v4(b"\xFF\xFF\xFF\xFF", 9000U).unwrap(),
  )
  subscription.add_unicast_locator(
    @rtps.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      receiver.local_addr().port.to_uint(),
    ).unwrap(),
  )
  let writer = @wire.ReliableDataWriter::new_for_subscription({
    socket: sender,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    writer_id,
    subscription,
    first_sequence_number: 1L,
  }).unwrap()
  assert_true(writer.write(b"first") is Err(_))
  assert_true(writer.write(b"second") is Err(_))
  assert_eq(writer.next_sequence_number(), 3L)
  assert_eq(writer.history_length(), 2)
  let (first, _) = test_receive(() => receive_data(receiver)).unwrap()
  let (second, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(first.writer_sequence_number(), 1L)
  assert_eq(first.serialized_payload(), b"first")
  assert_eq(second.writer_sequence_number(), 2L)
  assert_eq(second.serialized_payload(), b"second")

  assert_true(writer.send_heartbeat() is Err(_))
  let (heartbeat, _) = test_receive(() => receive_heartbeat(receiver)).unwrap()
  assert_eq(heartbeat.first_sequence_number(), 1L)
  assert_eq(heartbeat.last_sequence_number(), 2L)

  let retry = @rtps.AckNackSubmessage::new(
    reader_id,
    writer_id,
    1L,
    2U,
    [0xC0000000U],
    1U,
  ).unwrap()
  assert_true(writer.handle_acknack(retry) is Err(_))
  let (first_retry, _) = test_receive(() => receive_data(receiver)).unwrap()
  let (second_retry, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(first_retry.writer_sequence_number(), 1L)
  assert_eq(first_retry.serialized_payload(), b"first")
  assert_eq(second_retry.writer_sequence_number(), 2L)
  assert_eq(second_retry.serialized_payload(), b"second")
  assert_eq(writer.history_length(), 2)

  let ack = @rtps.AckNackSubmessage::new(reader_id, writer_id, 3L, 0U, [], 2U).unwrap()
  writer.handle_acknack(ack).unwrap()
  assert_eq(writer.history_length(), 0)
}

///|
async test "reliable writer keeps fragment history and fresh sequences after partial send" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let subscription = @rtps.SedpEndpointData::new(
    Subscription,
    @rtps.Guid::new(prefix, reader_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  subscription.add_unicast_locator(
    @rtps.Locator::udp_v4(b"\xFF\xFF\xFF\xFF", 9000U).unwrap(),
  )
  subscription.add_unicast_locator(
    @rtps.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      receiver.local_addr().port.to_uint(),
    ).unwrap(),
  )
  let writer = @wire.ReliableDataWriter::new_for_subscription({
    socket: sender,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    writer_id,
    subscription,
    first_sequence_number: 1L,
  }).unwrap()
  let payload : Array[Byte] = Array::makei(3010, fn(index) {
    (index % 251).to_byte()
  })
  assert_true(writer.write(Bytes::from_array(payload)) is Err(_))
  assert_eq(writer.next_sequence_number(), 2L)
  assert_eq(writer.history_length(), 1)
  for starting in [1U, 2U, 3U] {
    let (fragment, _) = test_receive(() => {
      receive_submessage(
        receiver,
        DataFrag,
        @rtps.DataFragSubmessage::from_submessage,
        "RTPS datagram does not contain a DATA_FRAG submessage",
      )
    }).unwrap()
    assert_eq(fragment.writer_sequence_number(), 1L)
    assert_eq(fragment.fragment_starting_number(), starting)
  }

  let nackfrag = @rtps.NackFragSubmessage::new(
    reader_id,
    writer_id,
    1L,
    2U,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  assert_true(writer.handle_nackfrag(nackfrag) is Err(_))
  let (retransmitted, _) = test_receive(() => {
    receive_submessage(
      receiver,
      DataFrag,
      @rtps.DataFragSubmessage::from_submessage,
      "RTPS datagram does not contain a DATA_FRAG submessage",
    )
  }).unwrap()
  assert_eq(retransmitted.writer_sequence_number(), 1L)
  assert_eq(retransmitted.fragment_starting_number(), 2U)
  assert_eq(retransmitted.serialized_payload().length(), 1200)

  assert_true(writer.write(b"fresh") is Err(_))
  assert_eq(writer.next_sequence_number(), 3L)
  assert_eq(writer.history_length(), 2)
  let (fresh, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(fresh.writer_sequence_number(), 2L)
  assert_eq(fresh.serialized_payload(), b"fresh")
}

///|
async test "reliable writer receive_acknack discards malformed datagrams" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let writer_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer writer_socket.close()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let writer = @wire.ReliableDataWriter::new({
    socket: writer_socket,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    writer_id,
    destination: receiver.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  ignore(writer.write(b"sample").unwrap())
  let (initial, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(initial.serialized_payload(), b"sample")
  sender.send_to(b"not RTPS", writer_socket.local_addr()).unwrap()
  let acknack = @rtps.AckNackSubmessage::new(
    reader_id,
    writer_id,
    1L,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  send_acknack(
    sender,
    acknack,
    prefix,
    @rtps.VendorId::new(1, 15),
    writer_socket.local_addr(),
  ).unwrap()
  let (decoded, _) = test_receive(() => writer.receive_acknack()).unwrap()
  assert_eq(decoded.count(), 1U)
  let (retransmitted, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(retransmitted.writer_sequence_number(), 1L)
}

///|
async test "reliable writer ignores spoofed prefixes and stale control counts" {
  let local_prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @rtps.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let spoofed_prefix = @rtps.GuidPrefix::from_array([
    5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let writer_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer writer_socket.close()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let subscription = @rtps.SedpEndpointData::new(
    Subscription,
    @rtps.Guid::new(remote_prefix, reader_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  subscription.add_unicast_locator(
    @rtps.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      receiver.local_addr().port.to_uint(),
    ).unwrap(),
  )
  let writer = @wire.ReliableDataWriter::new_for_subscription({
    socket: writer_socket,
    guid_prefix: local_prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    writer_id,
    subscription,
    first_sequence_number: 1L,
  }).unwrap()
  ignore(writer.write(b"sample").unwrap())
  let (initial, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(initial.writer_sequence_number(), 1L)
  let spoofed_ack = @rtps.AckNackSubmessage::new(
    reader_id,
    writer_id,
    2L,
    0U,
    [],
    3U,
  ).unwrap()
  let spoofed_message = @rtps.Message::new(
    @rtps.Header::new(spoofed_prefix, @rtps.VendorId::new(1, 15)),
  )
  spoofed_message.add(spoofed_ack.to_submessage())
  assert_false(writer.handle_control_message(spoofed_message).unwrap())
  assert_eq(writer.history_length(), 1)
  let request = @rtps.AckNackSubmessage::new(
    reader_id,
    writer_id,
    1L,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  writer.handle_acknack(request).unwrap()
  let (retransmitted, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(retransmitted.writer_sequence_number(), 1L)
  assert_eq(writer.history_length(), 1)
  let stale = @rtps.AckNackSubmessage::new(reader_id, writer_id, 2L, 0U, [], 1U).unwrap()
  writer.handle_acknack(stale).unwrap()
  assert_eq(writer.history_length(), 1)
  let fresh = @rtps.AckNackSubmessage::new(reader_id, writer_id, 2L, 0U, [], 2U).unwrap()
  writer.handle_acknack(fresh).unwrap()
  assert_eq(writer.history_length(), 0)
}

///|
async test "reliable writer preparation failure does not advance sequence or history" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let writer = @wire.ReliableDataWriter::new({
    socket: sender,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    writer_id,
    destination: receiver.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  writer.set_keep_all_history_limits(1, 1024 * 1024).unwrap()
  ignore(writer.write(b"first").unwrap())
  assert_eq(writer.next_sequence_number(), 2L)
  assert_eq(writer.history_length(), 1)
  match writer.write(b"second") {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected the KEEP_ALL history limit to fail preparation")
  }
  assert_eq(writer.next_sequence_number(), 2L)
  assert_eq(writer.history_length(), 1)
  writer.set_keep_last_history_limits(1, 1024 * 1024).unwrap()
  ignore(writer.write(b"second").unwrap())
  assert_eq(writer.next_sequence_number(), 3L)
  assert_eq(writer.history_length(), 1)
  assert_eq(writer.history_bytes() > 0, true)
  let (first, _) = test_receive(() => receive_data(receiver)).unwrap()
  let (second, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(first.writer_sequence_number(), 1L)
  assert_eq(second.writer_sequence_number(), 2L)
  assert_eq(second.serialized_payload(), b"second")
}
