///|
fn session_test_prefix() -> @core.GuidPrefix {
  @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]).unwrap()
}

///|
fn session_test_other_prefix() -> @core.GuidPrefix {
  @core.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]).unwrap()
}

///|
fn session_test_locator(ip : UInt32, port : UInt32) -> @core.Locator {
  @core.ddsi_udp_locator_v4(ip, port).unwrap()
}

///|
fn session_test_state(
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
) -> @core.ReliableReaderSessionState {
  @core.ReliableReaderSessionState::new({
    guid_prefix: session_test_prefix(),
    vendor_id: @core.VendorId::new(1, 15),
    reader_id,
    writer_id,
    writer_prefix: session_test_prefix(),
    destinations: [session_test_locator(0x7F000001U, 9000U)],
  }).unwrap()
}

///|
test "reliable reader session state requires a destination" {
  assert_true(
    @core.ReliableReaderSessionState::new({
      guid_prefix: session_test_prefix(),
      vendor_id: @core.VendorId::new(1, 15),
      reader_id: @core.EntityId::new(b"rdr", 0xC7).unwrap(),
      writer_id: @core.EntityId::new(b"wrt", 0xC2).unwrap(),
      writer_prefix: session_test_prefix(),
      destinations: [],
    })
    is Err(_),
  )
}

///|
test "reliable reader session state queues accepted DATA with its source" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let data = @core.DataSubmessage::new(reader_id, writer_id, 1L, b"payload")
  let message = data.to_message(
    session_test_prefix(),
    @core.VendorId::new(1, 15),
  )
  let outcome = state.process_message(message, source)
  assert_eq(outcome.control_messages().length(), 0)
  assert_eq(outcome.accepted_heartbeats().length(), 0)
  assert_true(outcome.error() is None)
  assert_eq(state.pending_sample_count(), 1)
  let (sample, sample_source) = state.take_pending_sample().unwrap()
  assert_eq(sample.serialized_payload(), b"payload")
  assert_eq(sample_source, source)
  assert_eq(state.pending_sample_count(), 0)
  let duplicate = state.process_message(message, source)
  assert_true(duplicate.error() is None)
  assert_eq(state.pending_sample_count(), 0)
  assert_eq(state.sample_count(), 1)
}

///|
test "reliable reader session state generates ACKNACK for HEARTBEAT" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let data = @core.DataSubmessage::new(reader_id, writer_id, 1L, b"payload")
  ignore(
    state.process_message(
      data.to_message(session_test_prefix(), @core.VendorId::new(1, 15)),
      source,
    ),
  )
  let heartbeat = @core.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, 1L, 1U,
  ).unwrap()
  let outcome = state.process_message(
    heartbeat.to_message(session_test_prefix(), @core.VendorId::new(1, 15)),
    source,
  )
  assert_true(outcome.error() is None)
  assert_eq(outcome.control_messages().length(), 1)
  let control = outcome.control_messages()[0]
  assert_eq(
    control.destination_contexts().unwrap()[0],
    Some(session_test_prefix()),
  )
  let acknack = @core.AckNackSubmessage::from_submessage(
    control.submessages()[1],
  ).unwrap()
  assert_eq(acknack.bitmap_base(), 2L)
  assert_eq(acknack.num_bits(), 0U)
  assert_eq(acknack.bitmap(), [])
  let accepted = outcome.accepted_heartbeats()
  assert_eq(accepted.length(), 1)
  assert_eq(accepted[0].0.last_sequence_number(), 1L)
  assert_eq(accepted[0].1, source)
  state.push_pending_heartbeat(accepted[0].0, accepted[0].1)
  let (pending, pending_source) = state.take_pending_heartbeat().unwrap()
  assert_eq(pending.last_sequence_number(), 1L)
  assert_eq(pending_source, source)
}

///|
test "reliable reader session state applies GAP before acknowledging HEARTBEAT" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let gap = @core.GapSubmessage::new(reader_id, writer_id, 2L, 4L, 5U, [
    0x90000000U,
  ]).unwrap()
  ignore(
    state.process_message(
      gap.to_message(session_test_prefix(), @core.VendorId::new(1, 15)),
      source,
    ),
  )
  let heartbeat = @core.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, 5L, 1U,
  ).unwrap()
  let outcome = state.process_message(
    heartbeat.to_message(session_test_prefix(), @core.VendorId::new(1, 15)),
    source,
  )
  let acknack = @core.AckNackSubmessage::from_submessage(
    outcome.control_messages()[0].submessages()[1],
  ).unwrap()
  assert_eq(acknack.bitmap_base(), 1L)
  assert_eq(acknack.num_bits(), 5U)
  assert_eq(acknack.bitmap(), [0x88000000U])
}

///|
test "reliable reader session state emits NACK_FRAG windows for HEARTBEAT_FRAG" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let heartbeat = @core.HeartbeatFragSubmessage::new(
    reader_id, writer_id, 10L, 300U, 1U,
  ).unwrap()
  let outcome = state.process_message(
    heartbeat.to_message(session_test_prefix(), @core.VendorId::new(1, 15)),
    source,
  )
  let messages = outcome.control_messages()
  assert_eq(messages.length(), 2)
  let first = @core.NackFragSubmessage::from_submessage(
    messages[0].submessages()[1],
  ).unwrap()
  let second = @core.NackFragSubmessage::from_submessage(
    messages[1].submessages()[1],
  ).unwrap()
  assert_eq(first.writer_sequence_number(), 10L)
  assert_eq(first.bitmap_base(), 1U)
  assert_eq(first.num_bits(), 256U)
  assert_eq(second.bitmap_base(), 257U)
  assert_eq(second.num_bits(), 44U)
}

///|
test "reliable reader session state drains DATA synchronously without controls" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let message = @core.Message::new(
    @core.Header::new(session_test_prefix(), @core.VendorId::new(1, 15)),
  )
  message.add(
    @core.DataSubmessage::new(reader_id, writer_id, 1L, b"first").to_submessage(),
  )
  message.add(
    @core.DataSubmessage::new(reader_id, writer_id, 2L, b"second").to_submessage(),
  )
  message.add(
    @core.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 2L, 1U)
    .unwrap()
    .to_submessage(),
  )
  let samples = state.handle_data_message_sync(message, source)
  assert_eq(samples.length(), 2)
  assert_eq(samples[0].0.serialized_payload(), b"first")
  assert_eq(samples[1].0.serialized_payload(), b"second")
  assert_eq(samples[0].1, source)
  assert_eq(state.pending_sample_count(), 0)
  assert_true(state.take_pending_heartbeat() is None)
}

///|
test "reliable reader session state counts pending and incoming samples" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let first = @core.DataSubmessage::new(reader_id, writer_id, 1L, b"first")
  ignore(
    state.process_message(
      first.to_message(session_test_prefix(), @core.VendorId::new(1, 15)),
      source,
    ),
  )
  let second = @core.DataSubmessage::new(reader_id, writer_id, 2L, b"second")
  let second_message = second.to_message(
    session_test_prefix(),
    @core.VendorId::new(1, 15),
  )
  assert_eq(state.incoming_sample_upper_bound(second_message), 2)
  let wrong_prefix = second.to_message(
    session_test_other_prefix(),
    @core.VendorId::new(1, 15),
  )
  assert_eq(state.incoming_sample_upper_bound(wrong_prefix), 1)
}

///|
test "reliable reader session state filters prefix and destination" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let data = @core.DataSubmessage::new(reader_id, writer_id, 1L, b"payload")
  let other_prefix = session_test_other_prefix()
  ignore(
    state.process_message(
      data.to_message(other_prefix, @core.VendorId::new(1, 15)),
      source,
    ),
  )
  let wrong_destination = @core.Message::new(
    @core.Header::new(session_test_prefix(), @core.VendorId::new(1, 15)),
  )
  wrong_destination.add(
    @core.InfoDestinationSubmessage::new(other_prefix).to_submessage(),
  )
  wrong_destination.add(data.to_submessage())
  ignore(state.process_message(wrong_destination, source))
  assert_eq(state.pending_sample_count(), 0)
  assert_eq(state.sample_count(), 0)
  ignore(
    state.process_message(
      data.to_message(session_test_prefix(), @core.VendorId::new(1, 15)),
      source,
    ),
  )
  assert_eq(state.pending_sample_count(), 1)
  assert_eq(state.sample_count(), 1)
}

///|
test "reliable reader session state reassembles DATA_FRAG" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let fragments = [
    @core.DataFragSubmessage::new(
      reader_id,
      writer_id,
      4L,
      1U,
      1U.to_uint16(),
      4U.to_uint16(),
      10U,
      b"abcd",
    ).unwrap(),
    @core.DataFragSubmessage::new(
      reader_id,
      writer_id,
      4L,
      2U,
      1U.to_uint16(),
      4U.to_uint16(),
      10U,
      b"efgh",
    ).unwrap(),
    @core.DataFragSubmessage::new(
      reader_id,
      writer_id,
      4L,
      3U,
      1U.to_uint16(),
      4U.to_uint16(),
      10U,
      b"ij",
    ).unwrap(),
  ]
  let mut pending = 0
  for fragment in fragments {
    let outcome = state.process_message(
      fragment.to_message(session_test_prefix(), @core.VendorId::new(1, 15)),
      source,
    )
    assert_eq(outcome.control_messages().length(), 0)
    pending = state.pending_sample_count()
  }
  assert_eq(pending, 1)
  let (data, _) = state.take_pending_sample().unwrap()
  assert_eq(data.writer_sequence_number(), 4L)
  assert_eq(data.serialized_payload(), b"abcdefghij")
}
