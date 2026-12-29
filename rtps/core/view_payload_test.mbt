///|
test "RTPS DATA and DATA_FRAG views encode the same bytes as owned payloads" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let backing = b"\x00\x01payload"
  let view = backing.exact_view(start=2, end=backing.length())
  let data = @core.DataSubmessage::new_view(reader_id, writer_id, 3L, view)
  let owned = @core.DataSubmessage::new(reader_id, writer_id, 3L, b"payload")
  assert_eq(data.to_payload(), owned.to_payload())
  assert_eq(data.to_payload_length(), owned.to_payload_length())
  assert_eq(data.serialized_payload(), b"payload")
  assert_eq(data.serialized_payload_view().to_owned(), b"payload")
  assert_eq(data, owned)
  let fragments = data.fragment_data(3).unwrap()
  assert_eq(fragments.length(), 3)
  assert_eq(fragments.map(fn(fragment) { fragment.serialized_payload() }), [
    b"pay", b"loa", b"d",
  ])
  let fragment = @core.DataFragSubmessage::new_view(
    reader_id,
    writer_id,
    3L,
    1U,
    1U.to_uint16(),
    3U.to_uint16(),
    7U,
    view.exact_view(start=0, end=3),
  ).unwrap()
  assert_eq(fragment.to_payload(), fragments[0].to_payload())
  assert_eq(fragment.serialized_payload(), b"pay")
  assert_eq(fragment.serialized_payload_view().to_owned(), b"pay")
  assert_eq(fragment, fragments[0])
}

///|
test "RTPS submessage views serialize like owned payloads" {
  let backing = b"\x00\x01body"
  let view = backing.exact_view(start=2, end=backing.length())
  let from_view = @core.Submessage::new_view(Data, 0x05, view)
  let owned = @core.Submessage::new(Data, 0x05, b"body")
  assert_eq(from_view.to_bytes(), owned.to_bytes())
  assert_eq(from_view.payload(), b"body")
  assert_eq(from_view.payload_view().to_owned(), b"body")
  assert_eq(from_view, owned)
}

///|
test "RTPS reliable writer retains view payloads and fragments them like owned bytes" {
  let prefix = @core.GuidPrefix::from_array([
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,
  ]).unwrap()
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let config = {
    ..@core.ReliableDataWriterStateConfig::new(
      prefix,
      @core.VendorId::new(1, 15),
      reader_id,
      writer_id,
      1L,
    ),
    fragment_size: 100,
    datagram_fit_overhead: 40,
    max_history_bytes: 4096,
  }
  let writer = @core.ReliableDataWriterState::new(config).unwrap()
  let backing = Bytes::make(400, 0x41)
  let expected = backing[25:325].to_owned()
  let prepared = writer
    .prepare_write_view(backing.exact_view(start=25, end=325))
    .unwrap()
  assert_true(prepared.fragmented())
  assert_eq(prepared.fragment_count(), 3)
  assert_eq(prepared.data().serialized_payload(), expected)
  assert_eq(prepared.data().serialized_payload_view().to_owned(), expected)
  writer.commit_write(prepared).unwrap()
  let messages = writer.history_messages().unwrap()
  assert_eq(messages.length(), 3)
  let reassembled : Array[Byte] = []
  for message in messages {
    let fragment = @core.DataFragSubmessage::from_submessage(
      message.submessages()[0],
    ).unwrap()
    for byte in fragment.serialized_payload() {
      reassembled.push(byte)
    }
  }
  assert_eq(Bytes::from_array(reassembled), expected)
}

///|
test "RTPS best-effort writer view messages match owned payload messages" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let writer = @core.DataWriterState::new({
    guid_prefix: prefix,
    vendor_id: @core.VendorId::new(1, 15),
    reader_id,
    writer_id,
    first_sequence_number: 1L,
  }).unwrap()
  let backing = Bytes::make(400, 0x42)
  let expected = backing[50:350].to_owned()
  let owned_messages = writer.messages_for_write_at(1L, expected).unwrap()
  let view_messages = writer
    .messages_for_write_at_view(1L, backing.exact_view(start=50, end=350))
    .unwrap()
  assert_eq(view_messages.length(), owned_messages.length())
  for index in 0..<view_messages.length() {
    assert_eq(view_messages[index].to_bytes(), owned_messages[index].to_bytes())
  }
  let single_view = writer
    .messages_for_write_view(backing.exact_view(start=50, end=150))
    .unwrap()
  let single_owned = writer
    .messages_for_write(backing[50:150].to_owned())
    .unwrap()
  assert_eq(single_view.length(), 1)
  assert_eq(single_view[0].to_bytes(), single_owned[0].to_bytes())
}

///|
fn view_backed_payload() -> @core.DataSubmessage {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let backing = Bytes::make(1024, 0x5A)
  @core.DataSubmessage::new_view(
    reader_id,
    writer_id,
    1L,
    backing.exact_view(start=100, end=356),
  )
}

///|
test "RTPS views keep their backing bytes alive" {
  let data = view_backed_payload()
  let churn : Array[Bytes] = []
  for _ in 0..<64 {
    churn.push(Bytes::make(65536, 0x11))
  }
  assert_eq(data.serialized_payload(), Bytes::make(256, 0x5A))
  assert_eq(data.to_payload_length(), @core.DATA_FIXED_BODY_LENGTH + 256)
  assert_eq(churn.length(), 64)
}

///|
fn view_test_prefix() -> @core.GuidPrefix {
  @core.GuidPrefix::from_array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]).unwrap()
}

///|
fn view_test_inline_qos() -> Bytes {
  let parameters = @core.ParameterList::new()
  parameters.add(@core.Parameter::new(@core.PID_VENDOR_ID, b"\x01\x0F\x00\x00"))
  parameters.to_bytes()
}

///|
fn view_test_data() -> @core.DataSubmessage {
  @core.DataSubmessage::new(
    @core.EntityId::new(b"rdr", 0xC7).unwrap(),
    @core.EntityId::new(b"wrt", 0xC2).unwrap(),
    5L,
    b"payload",
  ).with_inline_qos(view_test_inline_qos())
}

///|
fn view_parsed_data_message() -> @core.Message {
  let message = @core.Message::new(
    @core.Header::new(view_test_prefix(), @core.VendorId::new(1, 15)),
  )
  message.add(@core.Submessage::new(InfoTimestamp, 0x01, b"abcd"))
  message.add(view_test_data().to_submessage())
  let encoded = message.to_bytes().unwrap()
  @core.Message::from_bytes(encoded).unwrap()
}

///|
fn view_parsed_data_submessage() -> @core.Submessage {
  let encoded = view_test_data().to_submessage().to_bytes().unwrap()
  @core.Submessage::from_bytes(encoded).unwrap().0
}

///|
fn view_test_fragment() -> @core.DataFragSubmessage {
  let data = @core.DataSubmessage::new(
    @core.EntityId::new(b"rdr", 0xC7).unwrap(),
    @core.EntityId::new(b"wrt", 0xC2).unwrap(),
    7L,
    b"abcdefghij",
  ).with_inline_qos(view_test_inline_qos())
  data.fragment_data(4).unwrap()[0]
}

///|
fn view_parsed_fragment_message() -> @core.Message {
  let message = @core.Message::new(
    @core.Header::new(view_test_prefix(), @core.VendorId::new(1, 15)),
  )
  message.add(@core.Submessage::new(InfoTimestamp, 0x01, b"abcd"))
  message.add(view_test_fragment().to_submessage())
  let encoded = message.to_bytes().unwrap()
  @core.Message::from_bytes(encoded).unwrap()
}

///|
fn view_parsed_fragment_submessage() -> @core.Submessage {
  let encoded = view_test_fragment().to_submessage().to_bytes().unwrap()
  @core.Submessage::from_bytes(encoded).unwrap().0
}

///|
test "RTPS view-backed parsing decodes DATA with inline QoS at non-zero offsets" {
  let parsed = view_parsed_data_message()
  let submessages = parsed.submessages()
  assert_eq(submessages.length(), 2)
  assert_eq(submessages[0].id(), InfoTimestamp)
  let data = @core.DataSubmessage::from_submessage(submessages[1]).unwrap()
  assert_eq(data.serialized_payload(), b"payload")
  assert_eq(data.inline_qos(), view_test_inline_qos())
  assert_eq(data.writer_sequence_number(), 5L)
  let direct = @core.DataSubmessage::from_submessage(
    view_parsed_data_submessage(),
  ).unwrap()
  assert_eq(direct.serialized_payload(), b"payload")
  assert_eq(direct.inline_qos(), view_test_inline_qos())
}

///|
test "RTPS view-backed parsing decodes DATA_FRAG with inline QoS at non-zero offsets" {
  let parsed = view_parsed_fragment_message()
  let submessages = parsed.submessages()
  assert_eq(submessages.length(), 2)
  assert_eq(submessages[0].id(), InfoTimestamp)
  let fragment = @core.DataFragSubmessage::from_submessage(submessages[1]).unwrap()
  assert_eq(fragment.serialized_payload(), b"abcd")
  assert_eq(fragment.inline_qos(), view_test_inline_qos())
  assert_eq(fragment.writer_sequence_number(), 7L)
  assert_eq(fragment.fragment_starting_number(), 1U)
  let direct = @core.DataFragSubmessage::from_submessage(
    view_parsed_fragment_submessage(),
  ).unwrap()
  assert_eq(direct.serialized_payload(), b"abcd")
  assert_eq(direct.inline_qos(), view_test_inline_qos())
}
