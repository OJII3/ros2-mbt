///|
async test "reliable reader handles an already received DATA datagram" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let locator = @rtps.Locator::udp_v4(
    b"\x7F\x00\x00\x01",
    sender.local_addr().port.to_uint(),
  ).unwrap()
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, writer_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_unicast_locator(locator)
  let reader = @wire.ReliableDataReaderSession::new_for_publication({
    socket: receiver,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    publication,
  }).unwrap()
  let data = @rtps.DataSubmessage::new(reader_id, writer_id, 1L, b"payload")
  let received = reader
    .handle_message(
      {
        let message = data.to_message(prefix, @rtps.VendorId::new(1, 15))
        message.add(@rtps.Submessage::new(Data, 0, b"malformed"))
        message.add(
          @rtps.DataSubmessage::new(reader_id, writer_id, 2L, b"second").to_submessage(),
        )
        message
      },
      sender.local_addr(),
    )
    .unwrap()
  assert_eq(received.length(), 2)
  assert_eq(received[0].0.serialized_payload(), b"payload")
  assert_eq(received[1].0.serialized_payload(), b"second")
  let duplicate = reader
    .handle_message(
      data.to_message(prefix, @rtps.VendorId::new(1, 15)),
      sender.local_addr(),
    )
    .unwrap()
  assert_eq(duplicate.length(), 0)
}

///|
async test "reliable reader session receives discovered publication data" {
  let prefix = match
    @rtps.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let other_prefix = match
    @rtps.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]) {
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
  let other_reader_id = match @rtps.EntityId::new(b"oth", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let locator = match
    @rtps.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      sender.local_addr().port.to_uint(),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publication = match
    @rtps.SedpEndpointData::new(
      Publication,
      @rtps.Guid::new(prefix, writer_id),
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  publication.add_unicast_locator(locator)
  let reader = match
    @wire.ReliableDataReaderSession::new_for_publication({
      socket: receiver,
      guid_prefix: prefix,
      vendor_id: @rtps.VendorId::new(1, 15),
      reader_id,
      publication,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let data = @rtps.DataSubmessage::new(reader_id, writer_id, 1L, b"payload")
  match
    send_data(
      sender,
      @rtps.DataSubmessage::new(reader_id, writer_id, 1L, b"other participant"),
      other_prefix,
      @rtps.VendorId::new(1, 15),
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match
    send_data(
      sender,
      @rtps.DataSubmessage::new(other_reader_id, writer_id, 1L, b"other reader"),
      prefix,
      @rtps.VendorId::new(1, 15),
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match
    send_data(
      sender,
      data,
      prefix,
      @rtps.VendorId::new(1, 15),
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match
    send_heartbeat(
      sender,
      match @rtps.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 1L, 99U) {
        Ok(value) => value
        Err(message) => fail(message.to_string())
      },
      other_prefix,
      @rtps.VendorId::new(1, 15),
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match
    send_heartbeat(
      sender,
      match
        @rtps.HeartbeatSubmessage::new(
          @rtps.EntityId::unknown(),
          writer_id,
          1L,
          1L,
          1U,
        ) {
        Ok(value) => value
        Err(message) => fail(message.to_string())
      },
      prefix,
      @rtps.VendorId::new(1, 15),
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (heartbeat, _) = match test_receive(() => reader.receive_heartbeat()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (decoded, _, source) = match test_receive(() => reader.receive_data()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (ack_message, _) = match test_receive(() => receive_message(sender)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(ack_message.destination_contexts().unwrap()[0], Some(prefix))
  let acknack = match
    @rtps.AckNackSubmessage::from_submessage(ack_message.submessages()[1]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.serialized_payload(), b"payload")
  assert_eq(heartbeat.last_sequence_number(), 1L)
  assert_eq(heartbeat.count(), 1U)
  assert_eq(acknack.bitmap_base(), 2L)
  assert_eq(acknack.num_bits(), 0U)
  assert_eq(acknack.bitmap(), [])
  assert_eq(reader.retained_sample_count(), 0)
  assert_eq(reader.sample_count(), 1)
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
}

///|
async test "reliable reader session applies GAP before acknowledging HEARTBEAT" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let locator = @rtps.Locator::udp_v4(
    b"\x7F\x00\x00\x01",
    sender.local_addr().port.to_uint(),
  ).unwrap()
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, writer_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_unicast_locator(locator)
  let reader = @wire.ReliableDataReaderSession::new_for_publication({
    socket: receiver,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    publication,
  }).unwrap()
  let gap = @rtps.GapSubmessage::new(reader_id, writer_id, 2L, 4L, 5U, [
    0x90000000U,
  ]).unwrap()
  match
    send_message(
      sender,
      gap.to_message(prefix, @rtps.VendorId::new(1, 15)),
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let heartbeat = @rtps.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, 5L, 1U,
  ).unwrap()
  match
    send_heartbeat(
      sender,
      heartbeat,
      prefix,
      @rtps.VendorId::new(1, 15),
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (received, _) = test_receive(() => reader.receive_heartbeat()).unwrap()
  let (acknack, _) = test_receive(() => receive_acknack(sender)).unwrap()
  assert_eq(received.last_sequence_number(), 5L)
  assert_eq(acknack.bitmap_base(), 1L)
  assert_eq(acknack.num_bits(), 5U)
  assert_eq(acknack.bitmap(), [0x88000000U])
}

///|
async test "reliable reader session limits ACKNACK to the first missing window" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let locator = @rtps.Locator::udp_v4(
    b"\x7F\x00\x00\x01",
    sender.local_addr().port.to_uint(),
  ).unwrap()
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, writer_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_unicast_locator(locator)
  let reader = @wire.ReliableDataReaderSession::new_for_publication({
    socket: receiver,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    publication,
  }).unwrap()
  let heartbeat = @rtps.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, 300L, 1U,
  ).unwrap()
  send_heartbeat(
    sender,
    heartbeat,
    prefix,
    @rtps.VendorId::new(1, 15),
    receiver.local_addr(),
  ).unwrap()
  let (received, _) = test_receive(() => reader.receive_heartbeat()).unwrap()
  let (first, _) = test_receive(() => receive_acknack(sender)).unwrap()
  assert_eq(received.last_sequence_number(), 300L)
  assert_eq(first.bitmap_base(), 1L)
  assert_eq(first.num_bits(), 256U)
  assert_eq(first.bitmap(), [
    0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU,
    0xFFFFFFFFU, 0xFFFFFFFFU,
  ])
}

///|
async test "reliable reader session sends NACK_FRAG windows for a large sample" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let locator = @rtps.Locator::udp_v4(
    b"\x7F\x00\x00\x01",
    sender.local_addr().port.to_uint(),
  ).unwrap()
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, writer_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_unicast_locator(locator)
  let reader = @wire.ReliableDataReaderSession::new_for_publication({
    socket: receiver,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    publication,
  }).unwrap()
  send_heartbeat_frag(
    sender,
    @rtps.HeartbeatFragSubmessage::new(reader_id, writer_id, 10L, 300U, 1U).unwrap(),
    prefix,
    @rtps.VendorId::new(1, 15),
    receiver.local_addr(),
  ).unwrap()
  send_heartbeat(
    sender,
    @rtps.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 1L, 1U).unwrap(),
    prefix,
    @rtps.VendorId::new(1, 15),
    receiver.local_addr(),
  ).unwrap()
  let (_, _) = test_receive(() => reader.receive_heartbeat()).unwrap()
  let (first, _) = test_receive(() => receive_nack_frag(sender)).unwrap()
  let (second, _) = test_receive(() => receive_nack_frag(sender)).unwrap()
  let (_, _) = test_receive(() => receive_acknack(sender)).unwrap()
  assert_eq(first.bitmap_base(), 1U)
  assert_eq(first.num_bits(), 256U)
  assert_eq(second.bitmap_base(), 257U)
  assert_eq(second.num_bits(), 44U)
}

///|
async test "reliable reader session reassembles DATA_FRAG over UDP" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let locator = @rtps.Locator::udp_v4(
    b"\x7F\x00\x00\x01",
    sender.local_addr().port.to_uint(),
  ).unwrap()
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, writer_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_unicast_locator(locator)
  let reader = @wire.ReliableDataReaderSession::new_for_publication({
    socket: receiver,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    publication,
  }).unwrap()
  let first_fragment = @rtps.DataFragSubmessage::new(
    reader_id,
    writer_id,
    4L,
    1U,
    (1 : Int32).to_uint16(),
    (4 : Int32).to_uint16(),
    10U,
    b"abcd",
  ).unwrap()
  match
    send_message(
      sender,
      first_fragment.to_message(prefix, @rtps.VendorId::new(1, 15)),
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let heartbeat = @rtps.HeartbeatFragSubmessage::new(
    reader_id, writer_id, 4L, 3U, 1U,
  ).unwrap()
  match
    send_heartbeat_frag(
      sender,
      heartbeat,
      prefix,
      @rtps.VendorId::new(1, 15),
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let remaining_fragments = [
    @rtps.DataFragSubmessage::new(
      reader_id,
      writer_id,
      4L,
      3U,
      (1 : Int32).to_uint16(),
      (4 : Int32).to_uint16(),
      10U,
      b"ij",
    ).unwrap(),
    @rtps.DataFragSubmessage::new(
      reader_id,
      writer_id,
      4L,
      2U,
      (1 : Int32).to_uint16(),
      (4 : Int32).to_uint16(),
      10U,
      b"efgh",
    ).unwrap(),
  ]
  for fragment in remaining_fragments {
    match
      send_message(
        sender,
        fragment.to_message(prefix, @rtps.VendorId::new(1, 15)),
        receiver.local_addr(),
      ) {
      Ok(_) => ()
      Err(message) => fail(message.to_string())
    }
  }
  let (data, identity, _) = test_receive(() => reader.receive_data()).unwrap()
  assert_eq(data.writer_sequence_number(), 4L)
  assert_eq(data.serialized_payload(), b"abcdefghij")
  assert_eq(identity.sequence_number(), 4L)
  let (nackfrag, _) = test_receive(() => receive_nack_frag(sender)).unwrap()
  assert_eq(nackfrag.writer_sequence_number(), 4L)
  assert_eq(nackfrag.bitmap_base(), 1U)
  assert_eq(nackfrag.num_bits(), 3U)
  assert_eq(nackfrag.bitmap(), [0x60000000U])
}

///|
async test "reliable reader session does not redeliver duplicate DATA through receive_data" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, writer_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_unicast_locator(
    @rtps.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      sender.local_addr().port.to_uint(),
    ).unwrap(),
  )
  let reader = @wire.ReliableDataReaderSession::new_for_publication({
    socket: receiver,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    publication,
  }).unwrap()
  let first = @rtps.DataSubmessage::new(reader_id, writer_id, 1L, b"first")
  send_data(
    sender,
    first,
    prefix,
    @rtps.VendorId::new(1, 15),
    receiver.local_addr(),
  ).unwrap()
  send_data(
    sender,
    @rtps.DataSubmessage::new(reader_id, writer_id, 1L, b"duplicate"),
    prefix,
    @rtps.VendorId::new(1, 15),
    receiver.local_addr(),
  ).unwrap()
  send_data(
    sender,
    @rtps.DataSubmessage::new(reader_id, writer_id, 2L, b"second"),
    prefix,
    @rtps.VendorId::new(1, 15),
    receiver.local_addr(),
  ).unwrap()
  let (received, identity, _) = test_receive(() => reader.receive_data()).unwrap()
  assert_eq(received.serialized_payload(), b"first")
  assert_eq(identity.sequence_number(), 1L)
  let (received, identity, _) = test_receive(() => reader.receive_data()).unwrap()
  assert_eq(received.writer_sequence_number(), 2L)
  assert_eq(received.serialized_payload(), b"second")
  assert_eq(identity.sequence_number(), 2L)
  assert_eq(reader.sample_count(), 2)
}

///|
async test "reliable reader session discards malformed datagrams before valid DATA" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, writer_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_unicast_locator(
    @rtps.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      sender.local_addr().port.to_uint(),
    ).unwrap(),
  )
  let reader = @wire.ReliableDataReaderSession::new_for_publication({
    socket: receiver,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    publication,
  }).unwrap()
  sender.send_to(b"not RTPS", receiver.local_addr()).unwrap()
  send_data(
    sender,
    @rtps.DataSubmessage::new(reader_id, writer_id, 1L, b"payload"),
    prefix,
    @rtps.VendorId::new(1, 15),
    receiver.local_addr(),
  ).unwrap()
  let (received, _, _) = test_receive(() => reader.receive_data()).unwrap()
  assert_eq(received.serialized_payload(), b"payload")
}

///|
async test "reliable reader session preserves accepted DATA when ACK send fails" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, writer_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_unicast_locator(
    @rtps.Locator::udp_v4(b"\xFF\xFF\xFF\xFF", 9000U).unwrap(),
  )
  let reader = @wire.ReliableDataReaderSession::new_for_publication({
    socket: receiver,
    guid_prefix: prefix,
    vendor_id: @rtps.VendorId::new(1, 15),
    reader_id,
    publication,
  }).unwrap()
  let message = @rtps.Message::new(
    @rtps.Header::new(prefix, @rtps.VendorId::new(1, 15)),
  )
  message.add(
    @rtps.DataSubmessage::new(reader_id, writer_id, 1L, b"accepted").to_submessage(),
  )
  message.add(
    @rtps.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 1L, 1U)
    .unwrap()
    .to_submessage(),
  )
  match reader.handle_message(message, @wire.udp_ipv4_addr(0x7F000001U, 9000)) {
    Err(error) => assert_eq(error.kind(), Io)
    Ok(_) => fail("expected the ACK send failure to be reported")
  }
  let (sample, identity, _) = test_receive(() => reader.receive_data()).unwrap()
  assert_eq(sample.serialized_payload(), b"accepted")
  assert_eq(identity.sequence_number(), 1L)
  assert_eq(reader.sample_count(), 1)
}
