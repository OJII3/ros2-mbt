///|
fn best_effort_test_prefix() -> GuidPrefix {
  GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]).unwrap()
}

///|
fn best_effort_test_handle(
  reader : DataReaderState,
  submessage : Submessage,
) -> DataSubmessage? {
  let message = Message::new(
    Header::new(best_effort_test_prefix(), VendorId::new(1, 15)),
  )
  message.add(submessage)
  match reader.handle_message(message).unwrap() {
    Some(data) => Some(data)
    None => None
  }
}

///|
fn best_effort_test_data(
  reader : DataReaderState,
  sequence : Int64,
) -> Submessage {
  DataSubmessage::new(
    reader.reader_id,
    reader.writer_id,
    sequence,
    b"payload".exact_view(),
  ).to_submessage()
}

///|
fn best_effort_test_fragment(
  reader : DataReaderState,
  sequence : Int64,
  starting : UInt32,
  sample_size : UInt32,
) -> Submessage {
  DataFragSubmessage::new(
    EntityId::unknown(),
    reader.writer_id,
    sequence,
    starting,
    (1 : Int32).to_uint16(),
    (4 : Int32).to_uint16(),
    sample_size,
    b"abcd".exact_view(),
  )
  .unwrap()
  .to_submessage()
}

///|
test "best-effort reader skips malformed DATA and keeps later submessages" {
  let reader = DataReaderState::new({
    reader_id: EntityId::new(b"rdr", 0x04).unwrap(),
    writer_id: EntityId::new(b"wrt", 0x03).unwrap(),
    writer_prefix: None,
    participant_prefix: None,
  })
  let message = Message::new(
    Header::new(best_effort_test_prefix(), VendorId::new(1, 15)),
  )
  message.add(Submessage::new(Data, 0x01, b"short".exact_view()))
  message.add(best_effort_test_data(reader, 1L))
  let sample = match reader.handle_message(message).unwrap() {
    Some(data) => data
    None => fail("the valid DATA after a malformed submessage was dropped")
  }
  assert_eq(sample.writer_sequence_number(), 1L)
}

///|
test "best-effort history stays bounded and rejects duplicate and expired DATA" {
  let reader = DataReaderState::new({
    reader_id: EntityId::new(b"rdr", 0x04).unwrap(),
    writer_id: EntityId::new(b"wrt", 0x03).unwrap(),
    writer_prefix: None,
    participant_prefix: None,
  })
  for sequence in 1..<10001 {
    assert_true(
      best_effort_test_handle(
        reader,
        best_effort_test_data(reader, sequence.to_int64()),
      )
      is Some(_),
    )
    assert_true(reader.state.retained_sample_count() <= 256)
  }
  assert_eq(reader.state.retained_sample_count(), 256)
  assert_true(
    best_effort_test_handle(reader, best_effort_test_data(reader, 10000L))
    is None,
  )
  assert_true(
    best_effort_test_handle(reader, best_effort_test_data(reader, 1L)) is None,
  )
  assert_true(
    best_effort_test_handle(reader, best_effort_test_data(reader, 10256L))
    is Some(_),
  )
  assert_true(
    best_effort_test_handle(reader, best_effort_test_data(reader, 10001L))
    is Some(_),
  )
  assert_true(
    best_effort_test_handle(reader, best_effort_test_data(reader, 10001L))
    is None,
  )
  assert_true(
    best_effort_test_handle(reader, best_effort_test_data(reader, 10000L))
    is None,
  )
  assert_eq(reader.state.retained_sample_count(), 2)
}

///|
test "best-effort caps incomplete samples and preserves out-of-order fragments" {
  let reader = DataReaderState::new({
    reader_id: EntityId::new(b"rdr", 0x04).unwrap(),
    writer_id: EntityId::new(b"wrt", 0x03).unwrap(),
    writer_prefix: None,
    participant_prefix: None,
  })
  for sequence in 1..<1001 {
    assert_true(
      best_effort_test_handle(
        reader,
        best_effort_test_fragment(reader, sequence.to_int64(), 2U, 8U),
      )
      is None,
    )
    assert_true(reader.state.incomplete_fragment_sequences().length() <= 4)
  }
  assert_eq(reader.state.incomplete_fragment_sequences().length(), 4)
  assert_eq(reader.state.incomplete_fragment_sequences()[0], 997L)
  assert_true(
    best_effort_test_handle(
      reader,
      best_effort_test_fragment(reader, 996L, 1U, 8U),
    )
    is None,
  )
  assert_eq(reader.state.incomplete_fragment_sequences()[0], 997L)
  let data = best_effort_test_handle(
    reader,
    best_effort_test_fragment(reader, 1000L, 1U, 8U),
  ).unwrap()
  assert_eq(data.serialized_payload().to_owned(), b"abcdabcd")
  assert_eq(reader.state.incomplete_fragment_sequences().length(), 3)
  assert_true(
    best_effort_test_handle(
      reader,
      best_effort_test_fragment(reader, 1000L, 1U, 8U),
    )
    is None,
  )
  assert_true(
    best_effort_test_handle(reader, best_effort_test_data(reader, 999L))
    is Some(_),
  )
  assert_eq(reader.state.incomplete_fragment_sequences().length(), 2)
  assert_true(
    best_effort_test_handle(reader, best_effort_test_data(reader, 1255L))
    is Some(_),
  )
  assert_eq(reader.state.incomplete_fragment_sequences().length(), 0)
}

///|
test "best-effort enforces its reassembly payload budget before allocating" {
  let reader = DataReaderState::new({
    reader_id: EntityId::new(b"rdr", 0x04).unwrap(),
    writer_id: EntityId::new(b"wrt", 0x03).unwrap(),
    writer_prefix: None,
    participant_prefix: None,
  })
  assert_true(
    best_effort_test_handle(
      reader,
      best_effort_test_fragment(reader, 1L, 1U, 16U * 1024U * 1024U + 1U),
    )
    is None,
  )
  assert_eq(reader.state.incomplete_fragment_sequences().length(), 0)
  let payload = Bytes::from_array(Array::make(1024, 0))
  for sequence in 1..<4 {
    let fragment = DataFragSubmessage::new(
      reader.reader_id,
      reader.writer_id,
      sequence.to_int64(),
      1U,
      (1 : Int32).to_uint16(),
      (1024 : Int32).to_uint16(),
      8U * 1024U * 1024U,
      payload.exact_view(),
    ).unwrap()
    assert_true(
      best_effort_test_handle(reader, fragment.to_submessage()) is None,
    )
  }
  assert_eq(reader.state.incomplete_fragment_sequences().length(), 2)
  assert_eq(reader.state.incomplete_fragment_sequences()[0], 2L)
  let payload_bytes = reader.state.incomplete_fragment_payload_bytes()
  assert_eq(payload_bytes, 16 * 1024 * 1024)
}

///|
test "best-effort filters writer prefix and participant destination" {
  let prefix = best_effort_test_prefix()
  let other_prefix = GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let reader_id = EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = DataReaderState::new({
    reader_id,
    writer_id,
    writer_prefix: Some(prefix),
    participant_prefix: Some(prefix),
  })
  let data = DataSubmessage::new(
    reader_id,
    writer_id,
    1L,
    b"payload".exact_view(),
  )
  let wrong_prefix = data.to_message(other_prefix, VendorId::new(1, 15))
  assert_eq(reader.incoming_sample_upper_bound(wrong_prefix), 0)
  assert_true(reader.handle_message(wrong_prefix).unwrap() is None)
  let wrong_destination = Message::new(
    Header::new(prefix, VendorId::new(1, 15)),
  )
  wrong_destination.add(
    InfoDestinationSubmessage::new(other_prefix).to_submessage(),
  )
  wrong_destination.add(data.to_submessage())
  assert_eq(reader.incoming_sample_upper_bound(wrong_destination), 0)
  assert_true(reader.handle_message(wrong_destination).unwrap() is None)
  let accepted = data.to_message(prefix, VendorId::new(1, 15))
  assert_eq(reader.incoming_sample_upper_bound(accepted), 1)
  assert_true(reader.handle_message(accepted).unwrap() is Some(_))
  let fragment = DataFragSubmessage::new(
    reader_id,
    writer_id,
    2L,
    1U,
    1U.to_uint16(),
    4U.to_uint16(),
    4U,
    b"abcd".exact_view(),
  ).unwrap()
  let fragment_message = fragment.to_message(prefix, VendorId::new(1, 15))
  assert_eq(reader.incoming_sample_upper_bound(fragment_message), 1)
  assert_true(reader.handle_message(fragment_message).unwrap() is Some(_))
}

///|
test "best-effort bound and delivery agree on one acceptance rule" {
  let prefix = best_effort_test_prefix()
  let other_prefix = GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let reader_id = EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = EntityId::new(b"wrt", 0xC2).unwrap()
  let other_reader_id = EntityId::new(b"oth", 0xC7).unwrap()
  let other_writer_id = EntityId::new(b"oth", 0xC2).unwrap()
  let reader = DataReaderState::new({
    reader_id,
    writer_id,
    writer_prefix: Some(prefix),
    participant_prefix: Some(prefix),
  })
  let mixed = Message::new(Header::new(prefix, VendorId::new(1, 15)))
  mixed.add(InfoDestinationSubmessage::new(prefix).to_submessage())
  mixed.add(
    DataSubmessage::new(other_reader_id, writer_id, 1L, b"x".exact_view()).to_submessage(),
  )
  mixed.add(
    DataSubmessage::new(reader_id, other_writer_id, 2L, b"x".exact_view()).to_submessage(),
  )
  mixed.add(
    DataFragSubmessage::new(
      other_reader_id,
      writer_id,
      3L,
      1U,
      1U.to_uint16(),
      4U.to_uint16(),
      4U,
      b"abcd".exact_view(),
    )
    .unwrap()
    .to_submessage(),
  )
  mixed.add(
    DataFragSubmessage::new(
      reader_id,
      other_writer_id,
      4L,
      1U,
      1U.to_uint16(),
      4U.to_uint16(),
      4U,
      b"abcd".exact_view(),
    )
    .unwrap()
    .to_submessage(),
  )
  mixed.add(Submessage::new(Data, 0x01, b"short".exact_view()))
  assert_eq(reader.incoming_sample_upper_bound(mixed), 0)
  assert_true(reader.handle_message(mixed).unwrap() is None)
  let foreign_destination = Message::new(
    Header::new(prefix, VendorId::new(1, 15)),
  )
  foreign_destination.add(
    InfoDestinationSubmessage::new(other_prefix).to_submessage(),
  )
  foreign_destination.add(
    DataSubmessage::new(reader_id, writer_id, 5L, b"payload".exact_view()).to_submessage(),
  )
  assert_eq(reader.incoming_sample_upper_bound(foreign_destination), 0)
  assert_true(reader.handle_message(foreign_destination).unwrap() is None)
  let multicast = Message::new(Header::new(prefix, VendorId::new(1, 15)))
  multicast.add(
    DataSubmessage::new(
      EntityId::unknown(),
      writer_id,
      6L,
      b"payload".exact_view(),
    ).to_submessage(),
  )
  assert_eq(reader.incoming_sample_upper_bound(multicast), 1)
  assert_true(reader.handle_message(multicast).unwrap() is Some(_))
  assert_eq(reader.state.sample_count(), 1)
}
