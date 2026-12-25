///|
fn best_effort_test_handle(
  reader : DataReader,
  submessage : @core.Submessage,
) -> @core.DataSubmessage? {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let message = @core.Message::new(
    @core.Header::new(prefix, @core.VendorId::new(1, 15)),
  )
  message.add(submessage)
  match
    reader.handle_message(message, udp_ipv4_addr(0x7F000001U, 12345)).unwrap() {
    Some((data, _)) => Some(data)
    None => None
  }
}

///|
fn best_effort_test_data(
  reader : DataReader,
  sequence : Int64,
) -> @core.Submessage {
  @core.DataSubmessage::new(
    reader.state.reader_id,
    reader.state.writer_id,
    sequence,
    b"payload",
  ).to_submessage()
}

///|
fn best_effort_test_fragment(
  reader : DataReader,
  sequence : Int64,
  starting : UInt32,
  sample_size : UInt32,
) -> @core.Submessage {
  @core.DataFragSubmessage::new(
    @core.EntityId::unknown(),
    reader.state.writer_id,
    sequence,
    starting,
    (1 : Int32).to_uint16(),
    (4 : Int32).to_uint16(),
    sample_size,
    b"abcd",
  )
  .unwrap()
  .to_submessage()
}

///|
async test "best-effort reader skips malformed DATA and keeps later submessages" {
  let socket = Udp::bind(udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let reader = DataReader::new({
    socket,
    reader_id: @core.EntityId::new(b"rdr", 0x04).unwrap(),
    writer_id: @core.EntityId::new(b"wrt", 0x03).unwrap(),
    writer_prefix: None,
    participant_prefix: None,
  })
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let message = @core.Message::new(
    @core.Header::new(prefix, @core.VendorId::new(1, 15)),
  )
  message.add(@core.Submessage::new(Data, 0x01, b"short"))
  message.add(best_effort_test_data(reader, 1L))
  let sample = match
    reader.handle_message(message, udp_ipv4_addr(0x7F000001U, 12345)).unwrap() {
    Some((data, _)) => data
    None => fail("the valid DATA after a malformed submessage was dropped")
  }
  assert_eq(sample.writer_sequence_number(), 1L)
}

///|
async test "best-effort history stays bounded and rejects duplicate and expired DATA" {
  let socket = Udp::bind(udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let reader = DataReader::new({
    socket,
    reader_id: @core.EntityId::new(b"rdr", 0x04).unwrap(),
    writer_id: @core.EntityId::new(b"wrt", 0x03).unwrap(),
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
    assert_true(reader.state.state.retained_sample_count() <= 256)
  }
  assert_eq(reader.state.state.retained_sample_count(), 256)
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
  assert_eq(reader.state.state.retained_sample_count(), 2)
}

///|
async test "best-effort caps incomplete samples and preserves out-of-order fragments" {
  let socket = Udp::bind(udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let reader = DataReader::new({
    socket,
    reader_id: @core.EntityId::new(b"rdr", 0x04).unwrap(),
    writer_id: @core.EntityId::new(b"wrt", 0x03).unwrap(),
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
    assert_true(
      reader.state.state.incomplete_fragment_sequences().length() <= 4,
    )
  }
  assert_eq(reader.state.state.incomplete_fragment_sequences().length(), 4)
  assert_eq(reader.state.state.incomplete_fragment_sequences()[0], 997L)
  assert_true(
    best_effort_test_handle(
      reader,
      best_effort_test_fragment(reader, 996L, 1U, 8U),
    )
    is None,
  )
  assert_eq(reader.state.state.incomplete_fragment_sequences()[0], 997L)
  let data = best_effort_test_handle(
    reader,
    best_effort_test_fragment(reader, 1000L, 1U, 8U),
  ).unwrap()
  assert_eq(data.serialized_payload(), b"abcdabcd")
  assert_eq(reader.state.state.incomplete_fragment_sequences().length(), 3)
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
  assert_eq(reader.state.state.incomplete_fragment_sequences().length(), 2)
  assert_true(
    best_effort_test_handle(reader, best_effort_test_data(reader, 1255L))
    is Some(_),
  )
  assert_eq(reader.state.state.incomplete_fragment_sequences().length(), 0)
}

///|
async test "best-effort enforces its reassembly payload budget before allocating" {
  let socket = Udp::bind(udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let reader = DataReader::new({
    socket,
    reader_id: @core.EntityId::new(b"rdr", 0x04).unwrap(),
    writer_id: @core.EntityId::new(b"wrt", 0x03).unwrap(),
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
  assert_eq(reader.state.state.incomplete_fragment_sequences().length(), 0)
  let payload = Bytes::from_array(Array::make(1024, 0))
  for sequence in 1..<4 {
    let fragment = @core.DataFragSubmessage::new(
      reader.state.reader_id,
      reader.state.writer_id,
      sequence.to_int64(),
      1U,
      (1 : Int32).to_uint16(),
      (1024 : Int32).to_uint16(),
      8U * 1024U * 1024U,
      payload,
    ).unwrap()
    assert_true(
      best_effort_test_handle(reader, fragment.to_submessage()) is None,
    )
  }
  assert_eq(reader.state.state.incomplete_fragment_sequences().length(), 2)
  assert_eq(reader.state.state.incomplete_fragment_sequences()[0], 2L)
  let mut payload_bytes = 0
  payload_bytes = reader.state.state.incomplete_fragment_payload_bytes()
  assert_eq(payload_bytes, 16 * 1024 * 1024)
}
