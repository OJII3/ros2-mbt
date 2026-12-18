///|
async test "best-effort reader accepts its discovered publication" {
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
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let reader = match
    @wire.DataReader::new_for_publication(
      receiver,
      reader_id,
      publication,
      participant_prefix=prefix,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let data = @rtps.DataSubmessage::new(reader_id, writer_id, 1L, b"payload")
  match
    send_heartbeat(
      sender,
      match @rtps.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 1L, 1U) {
        Ok(value) => value
        Err(message) => fail(message.to_string())
      },
      prefix,
      @rtps.VendorId::new(1, 15),
      @wire.udp_ipv4_addr(0x7F000001U, reader.local_addr().port.to_int()),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match
    send_data(
      sender,
      @rtps.DataSubmessage::new(
        reader_id,
        match @rtps.EntityId::new(b"oth", 0xC2) {
          Ok(value) => value
          Err(message) => fail(message.to_string())
        },
        1L,
        b"unrelated",
      ),
      prefix,
      @rtps.VendorId::new(1, 15),
      @wire.udp_ipv4_addr(0x7F000001U, reader.local_addr().port.to_int()),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match
    send_data(
      sender,
      @rtps.DataSubmessage::new(reader_id, writer_id, 1L, b"other participant"),
      other_prefix,
      @rtps.VendorId::new(1, 15),
      @wire.udp_ipv4_addr(0x7F000001U, reader.local_addr().port.to_int()),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let wrong_destination = @rtps.Message::new(
    @rtps.Header::new(prefix, @rtps.VendorId::new(1, 15)),
  )
  wrong_destination.add(
    @rtps.InfoDestinationSubmessage::new(other_prefix).to_submessage(),
  )
  wrong_destination.add(
    @rtps.DataSubmessage::new(reader_id, writer_id, 1L, b"wrong destination").to_submessage(),
  )
  match
    send_message(
      sender,
      wrong_destination,
      @wire.udp_ipv4_addr(0x7F000001U, reader.local_addr().port.to_int()),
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
      @wire.udp_ipv4_addr(0x7F000001U, reader.local_addr().port.to_int()),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (decoded, source) = match test_receive(() => reader.receive()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.serialized_payload(), b"payload")
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
}

///|
async test "best-effort reader accepts DATA with an unknown reader ID" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, writer_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let reader = @wire.DataReader::new_for_publication(
    receiver, reader_id, publication,
  ).unwrap()
  send_data(
    sender,
    @rtps.DataSubmessage::new(
      @rtps.EntityId::unknown(),
      writer_id,
      1L,
      b"multicast payload",
    ),
    prefix,
    @rtps.VendorId::new(1, 15),
    reader.local_addr(),
  ).unwrap()
  let (decoded, _) = test_receive(() => reader.receive()).unwrap()
  assert_eq(decoded.serialized_payload(), b"multicast payload")
}

///|
async test "best-effort reader reassembles DATA_FRAG over UDP" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let publication = @rtps.SedpEndpointData::new(
    Publication,
    @rtps.Guid::new(prefix, writer_id),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let reader = @wire.DataReader::new_for_publication(
    receiver, reader_id, publication,
  ).unwrap()
  let fragments = [
    @rtps.DataFragSubmessage::new(
      reader_id,
      writer_id,
      2L,
      3U,
      (1 : Int32).to_uint16(),
      (4 : Int32).to_uint16(),
      10U,
      b"ij",
    ).unwrap(),
    @rtps.DataFragSubmessage::new(
      reader_id,
      writer_id,
      2L,
      1U,
      (1 : Int32).to_uint16(),
      (4 : Int32).to_uint16(),
      10U,
      b"abcd",
    ).unwrap(),
    @rtps.DataFragSubmessage::new(
      reader_id,
      writer_id,
      2L,
      2U,
      (1 : Int32).to_uint16(),
      (4 : Int32).to_uint16(),
      10U,
      b"efgh",
    ).unwrap(),
  ]
  for fragment in fragments {
    match
      send_message(
        sender,
        fragment.to_message(prefix, @rtps.VendorId::new(1, 15)),
        reader.local_addr(),
      ) {
      Ok(_) => ()
      Err(message) => fail(message.to_string())
    }
  }
  let (data, _) = test_receive(() => reader.receive()).unwrap()
  assert_eq(data.writer_sequence_number(), 2L)
  assert_eq(data.serialized_payload(), b"abcdefghij")
}
