///|
async test "best-effort data writer increments sequence numbers" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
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
  let writer = match
    @wire.DataWriter::new({
      socket: sender,
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      reader_id,
      writer_id,
      destinations: [receiver.local_addr()],
      reader_prefix: None,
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
  assert_eq(writer.next_sequence_number(), 3L)
  let (first, _) = match test_receive(() => receive_data(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (second, _) = match test_receive(() => receive_data(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(first.writer_sequence_number(), 1L)
  assert_eq(first.serialized_payload(), b"first")
  assert_eq(second.writer_sequence_number(), 2L)
  assert_eq(second.serialized_payload(), b"second")
}

///|
async test "best-effort data writer delivers to every configured destination" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let second_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer second_receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let writer = @wire.DataWriter::new(
    raw_writer_config(
      sender,
      prefix,
      reader_id,
      writer_id,
      [receiver.local_addr(), second_receiver.local_addr()],
      1L,
      Some(prefix),
    ),
  ).unwrap()
  writer.write(b"payload").unwrap()
  let (message, _) = test_receive(() => receive_message(receiver)).unwrap()
  assert_eq(message.destination_contexts().unwrap()[0], Some(prefix))
  let data = @core.DataSubmessage::from_submessage(message.submessages()[1]).unwrap()
  assert_eq(data.serialized_payload(), b"payload")
  let (second_data, _) = test_receive(() => receive_data(second_receiver)).unwrap()
  assert_eq(second_data.serialized_payload(), b"payload")
}

///|
async fn writer_test_write_with_borrowed_socket(
  socket : @wire.Udp,
  prefix : @core.GuidPrefix,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  let writer = match
    @wire.DataWriter::new({
      socket,
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      reader_id,
      writer_id,
      destinations: [destination],
      reader_prefix: None,
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  writer.write(b"from borrowed writer")
}

///|
async test "borrowed socket survives writer lifetime and stays open for its owner" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let shared_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer shared_socket.close()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  writer_test_write_with_borrowed_socket(
    shared_socket,
    prefix,
    reader_id,
    writer_id,
    receiver.local_addr(),
  ).unwrap()
  let (data, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(data.serialized_payload(), b"from borrowed writer")
  receiver.send_to(b"owner probe", shared_socket.local_addr()).unwrap()
  let (probe, _) = test_receive(() => shared_socket.receive())
  assert_eq(probe, b"owner probe")
}

///|
async test "best-effort data writer fragments large samples" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let writer = @wire.DataWriter::new({
    socket: sender,
    guid_prefix: prefix,
    vendor_id: @core.VendorId::new(1, 15),
    reader_id,
    writer_id,
    destinations: [receiver.local_addr()],
    reader_prefix: None,
    first_sequence_number: 1L,
  }).unwrap()
  let reader = @wire.DataReader::new(
    raw_reader_config(receiver, reader_id, writer_id),
  )
  let payload : Array[Byte] = []
  for index in 0..<3010 {
    payload.push((index % 251).to_byte())
  }
  let expected = Bytes::from_array(payload)
  writer.write(expected).unwrap()
  assert_eq(writer.next_sequence_number(), 2L)
  let (decoded, source) = test_receive(() => reader.receive()).unwrap()
  assert_eq(decoded.writer_sequence_number(), 1L)
  assert_eq(decoded.serialized_payload(), expected)
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
}

///|
async test "best-effort writer consumes sequence after failed send attempt" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let writer = @wire.DataWriter::new({
    socket: sender,
    guid_prefix: prefix,
    vendor_id: @core.VendorId::new(1, 15),
    reader_id,
    writer_id,
    destinations: [@wire.udp_ipv4_addr(0x7F000001U, 54321)],
    reader_prefix: None,
    first_sequence_number: 1L,
  }).unwrap()
  sender.close()
  assert_true(writer.write(b"first") is Err(_))
  assert_eq(writer.next_sequence_number(), 2L)
  assert_true(writer.write(b"second") is Err(_))
  assert_eq(writer.next_sequence_number(), 3L)
}

///|
async test "best-effort writer keeps fresh sequence numbers after partial send" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let writer = @wire.DataWriter::new(
    raw_writer_config(
      sender,
      prefix,
      reader_id,
      writer_id,
      [@wire.udp_ipv4_addr(0xFFFFFFFFU, 9000), receiver.local_addr()],
      1L,
      Some(prefix),
    ),
  ).unwrap()
  assert_true(writer.write(b"first") is Err(_))
  assert_eq(writer.next_sequence_number(), 2L)
  let (first, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(first.writer_sequence_number(), 1L)
  assert_eq(first.serialized_payload(), b"first")
  assert_true(writer.write(b"second") is Err(_))
  assert_eq(writer.next_sequence_number(), 3L)
  let (second, _) = test_receive(() => receive_data(receiver)).unwrap()
  assert_eq(second.writer_sequence_number(), 2L)
  assert_eq(second.serialized_payload(), b"second")
}

///|
async test "best-effort writer delivers fragmented payload past failed first destination" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let writer = @wire.DataWriter::new(
    raw_writer_config(
      sender,
      prefix,
      reader_id,
      writer_id,
      [@wire.udp_ipv4_addr(0xFFFFFFFFU, 9000), receiver.local_addr()],
      1L,
      Some(prefix),
    ),
  ).unwrap()
  let payload : Array[Byte] = Array::makei(3010, fn(index) {
    (index % 251).to_byte()
  })
  let expected = Bytes::from_array(payload)
  assert_true(writer.write(expected) is Err(_))
  assert_eq(writer.next_sequence_number(), 2L)
  let reader = @wire.DataReader::new(
    raw_reader_config(receiver, reader_id, writer_id),
  )
  let (decoded, _) = test_receive(() => reader.receive()).unwrap()
  assert_eq(decoded.writer_sequence_number(), 1L)
  assert_eq(decoded.serialized_payload(), expected)
}
