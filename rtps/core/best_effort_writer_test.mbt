///|
fn best_effort_writer_test_prefix() -> @core.GuidPrefix {
  @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]).unwrap()
}

///|
fn best_effort_writer_test_state(
  first_sequence_number : Int64,
) -> @core.DataWriterState {
  @core.DataWriterState::new({
    guid_prefix: best_effort_writer_test_prefix(),
    vendor_id: @core.VendorId::new(1, 15),
    reader_id: @core.EntityId::new(b"rdr", 0xC7).unwrap(),
    writer_id: @core.EntityId::new(b"wrt", 0xC2).unwrap(),
    first_sequence_number,
  }).unwrap()
}

///|
test "best-effort writer state rejects non-positive first sequence numbers" {
  assert_true(
    @core.DataWriterState::new({
      guid_prefix: best_effort_writer_test_prefix(),
      vendor_id: @core.VendorId::new(1, 15),
      reader_id: @core.EntityId::new(b"rdr", 0xC7).unwrap(),
      writer_id: @core.EntityId::new(b"wrt", 0xC2).unwrap(),
      first_sequence_number: 0L,
    })
    is Err(_),
  )
}

///|
test "best-effort writer state encodes DATA and advances sequence numbers" {
  let writer = best_effort_writer_test_state(5L)
  assert_eq(writer.next_sequence_number(), 5L)
  let messages = writer.messages_for_write(b"payload".exact_view()).unwrap()
  assert_eq(messages.length(), 1)
  assert_eq(
    messages[0].header().guid_prefix(),
    best_effort_writer_test_prefix(),
  )
  let data = @core.DataSubmessage::from_submessage(messages[0].submessages()[0]).unwrap()
  assert_eq(data.writer_sequence_number(), 5L)
  assert_eq(data.serialized_payload().to_owned(), b"payload")
  assert_eq(writer.next_sequence_number(), 5L)
  writer.commit_write()
  assert_eq(writer.next_sequence_number(), 6L)
}

///|
test "best-effort writer state validates explicit sequence commits" {
  let writer = best_effort_writer_test_state(1L)
  let messages = writer
    .messages_for_write_at(1L, b"explicit".exact_view())
    .unwrap()
  assert_eq(messages.length(), 1)
  assert_eq(writer.next_sequence_number(), 1L)
  assert_true(writer.commit_write_at(2L) is Err(_))
  assert_eq(writer.next_sequence_number(), 1L)
  writer.commit_write_at(1L).unwrap()
  assert_eq(writer.next_sequence_number(), 2L)
  assert_true(
    writer.messages_for_write_at(0L, b"invalid".exact_view()) is Err(_),
  )
}

///|
test "best-effort writer state adds INFO_DST for a configured reader prefix" {
  let writer = best_effort_writer_test_state(1L)
  let reader_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let targeted = writer.with_reader_prefix(reader_prefix)
  let messages = targeted
    .messages_for_write_at(1L, b"payload".exact_view())
    .unwrap()
  assert_eq(messages[0].destination_contexts().unwrap()[0], Some(reader_prefix))
  assert_eq(writer.next_sequence_number(), 1L)
}

///|
test "best-effort writer state fragments payloads over the datagram budget" {
  let writer = best_effort_writer_test_state(1L)
  let payload = Bytes::make(3010, 0x2A)
  let messages = writer.messages_for_write_at(1L, payload.exact_view()).unwrap()
  assert_true(messages.length() > 1)
  let mut fragment_total = 0
  for message in messages {
    let fragment = @core.DataFragSubmessage::from_submessage(
      message.submessages()[0],
    ).unwrap()
    assert_eq(fragment.writer_sequence_number(), 1L)
    fragment_total += fragment.serialized_payload().length()
  }
  assert_eq(fragment_total, 3010)
}

///|
test "best-effort writer state reports an exhausted sequence space" {
  let writer = best_effort_writer_test_state(
    @rtps_contracts.RTPS_MAX_SEQUENCE_NUMBER,
  )
  assert_true(writer.messages_for_write(b"payload".exact_view()) is Err(_))
  assert_true(
    writer.commit_write_at(@rtps_contracts.RTPS_MAX_SEQUENCE_NUMBER) is Err(_),
  )
  let writer = best_effort_writer_test_state(1L)
  assert_true(
    writer.messages_for_write_at(
      @rtps_contracts.RTPS_MAX_SEQUENCE_NUMBER,
      b"payload".exact_view(),
    )
    is Err(_),
  )
}
