///|
async test "best-effort reader matches its configured writer prefix and destination" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let other_prefix = match
    @core.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader_id = match @core.EntityId::new(b"rdr", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @core.EntityId::new(b"wrt", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let reader = @wire.DataReader::new(
    raw_reader_config(
      receiver,
      reader_id,
      writer_id,
      writer_prefix=prefix,
      participant_prefix=prefix,
    ),
  )
  let data = @core.DataSubmessage::new(reader_id, writer_id, 1L, b"payload")
  match
    send_heartbeat(
      sender,
      match @core.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 1L, 1U) {
        Ok(value) => value
        Err(message) => fail(message.to_string())
      },
      prefix,
      @core.VendorId::new(1, 15),
      @wire.udp_ipv4_addr(0x7F000001U, reader.local_addr().port.to_int()),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match
    send_data(
      sender,
      @core.DataSubmessage::new(
        reader_id,
        match @core.EntityId::new(b"oth", 0xC2) {
          Ok(value) => value
          Err(message) => fail(message.to_string())
        },
        1L,
        b"unrelated",
      ),
      prefix,
      @core.VendorId::new(1, 15),
      @wire.udp_ipv4_addr(0x7F000001U, reader.local_addr().port.to_int()),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match
    send_data(
      sender,
      @core.DataSubmessage::new(reader_id, writer_id, 1L, b"other participant"),
      other_prefix,
      @core.VendorId::new(1, 15),
      @wire.udp_ipv4_addr(0x7F000001U, reader.local_addr().port.to_int()),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let wrong_destination = @core.Message::new(
    @core.Header::new(prefix, @core.VendorId::new(1, 15)),
  )
  wrong_destination.add(
    @core.InfoDestinationSubmessage::new(other_prefix).to_submessage(),
  )
  wrong_destination.add(
    @core.DataSubmessage::new(reader_id, writer_id, 1L, b"wrong destination").to_submessage(),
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
      @core.VendorId::new(1, 15),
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
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let reader = @wire.DataReader::new(
    raw_reader_config(receiver, reader_id, writer_id, writer_prefix=prefix),
  )
  send_data(
    sender,
    @core.DataSubmessage::new(
      @core.EntityId::unknown(),
      writer_id,
      1L,
      b"multicast payload",
    ),
    prefix,
    @core.VendorId::new(1, 15),
    reader.local_addr(),
  ).unwrap()
  let (decoded, _) = test_receive(() => reader.receive()).unwrap()
  assert_eq(decoded.serialized_payload(), b"multicast payload")
}

///|
async test "best-effort reader reassembles DATA_FRAG over UDP" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let reader = @wire.DataReader::new(
    raw_reader_config(receiver, reader_id, writer_id, writer_prefix=prefix),
  )
  let fragments = [
    @core.DataFragSubmessage::new(
      reader_id,
      writer_id,
      2L,
      3U,
      (1 : Int32).to_uint16(),
      (4 : Int32).to_uint16(),
      10U,
      b"ij",
    ).unwrap(),
    @core.DataFragSubmessage::new(
      reader_id,
      writer_id,
      2L,
      1U,
      (1 : Int32).to_uint16(),
      (4 : Int32).to_uint16(),
      10U,
      b"abcd",
    ).unwrap(),
    @core.DataFragSubmessage::new(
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
        fragment.to_message(prefix, @core.VendorId::new(1, 15)),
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
