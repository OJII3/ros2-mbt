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
  let data = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    1L,
    b"payload".exact_view(),
  )
  let message = data.to_message(
    session_test_prefix(),
    @core.VendorId::new(1, 15),
  )
  let outcome = state.process_message(message, source)
  assert_eq(outcome.control_messages().length(), 0)
  assert_eq(outcome.accepted_heartbeats().length(), 0)
  assert_true(outcome.error() is None)
  assert_eq(state.pending_sample_count(), 1)
  let pending = state.drain_pending_samples()
  assert_eq(pending.length(), 1)
  let (sample, sample_source) = pending[0]
  assert_eq(sample.serialized_payload().to_owned(), b"payload")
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
  let data = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    1L,
    b"payload".exact_view(),
  )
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
test "reliable reader session state queues DATA in order and ignores HEARTBEAT data" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let message = @core.Message::new(
    @core.Header::new(session_test_prefix(), @core.VendorId::new(1, 15)),
  )
  message.add(
    @core.DataSubmessage::new(reader_id, writer_id, 1L, b"first".exact_view()).to_submessage(),
  )
  message.add(
    @core.DataSubmessage::new(reader_id, writer_id, 2L, b"second".exact_view()).to_submessage(),
  )
  message.add(
    @core.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 2L, 1U)
    .unwrap()
    .to_submessage(),
  )
  let outcome = state.process_message(message, source)
  assert_true(outcome.error() is None)
  assert_eq(outcome.control_messages().length(), 1)
  let samples = state.drain_pending_samples()
  assert_eq(samples.length(), 2)
  assert_eq(samples[0].0.serialized_payload().to_owned(), b"first")
  assert_eq(samples[1].0.serialized_payload().to_owned(), b"second")
  assert_eq(samples[0].1, source)
  assert_eq(state.pending_sample_count(), 0)
}

///|
test "reliable reader session state counts pending samples across messages" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let first = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    1L,
    b"first".exact_view(),
  )
  ignore(
    state.process_message(
      first.to_message(session_test_prefix(), @core.VendorId::new(1, 15)),
      source,
    ),
  )
  assert_eq(state.pending_sample_count(), 1)
  let second = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    2L,
    b"second".exact_view(),
  )
  let second_message = second.to_message(
    session_test_prefix(),
    @core.VendorId::new(1, 15),
  )
  ignore(state.process_message(second_message, source))
  assert_eq(state.pending_sample_count(), 2)
  let wrong_prefix = second.to_message(
    session_test_other_prefix(),
    @core.VendorId::new(1, 15),
  )
  ignore(state.process_message(wrong_prefix, source))
  assert_eq(state.pending_sample_count(), 2)
}

///|
test "reliable reader session state filters prefix and destination" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let data = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    1L,
    b"payload".exact_view(),
  )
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
      b"abcd".exact_view(),
    ).unwrap(),
    @core.DataFragSubmessage::new(
      reader_id,
      writer_id,
      4L,
      2U,
      1U.to_uint16(),
      4U.to_uint16(),
      10U,
      b"efgh".exact_view(),
    ).unwrap(),
    @core.DataFragSubmessage::new(
      reader_id,
      writer_id,
      4L,
      3U,
      1U.to_uint16(),
      4U.to_uint16(),
      10U,
      b"ij".exact_view(),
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
  let drained = state.drain_pending_samples()
  assert_eq(drained.length(), 1)
  let (data, _) = drained[0]
  assert_eq(data.writer_sequence_number(), 4L)
  assert_eq(data.serialized_payload().to_owned(), b"abcdefghij")
}

///|
test "reliable reader session accepts only addressed DATA and DATA_FRAG" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let other_reader_id = @core.EntityId::new(b"oth", 0xC7).unwrap()
  let other_writer_id = @core.EntityId::new(b"oth", 0xC2).unwrap()
  let prefix = session_test_prefix()
  let vendor = @core.VendorId::new(1, 15)
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let mixed = @core.Message::new(@core.Header::new(prefix, vendor))
  mixed.add(
    @core.DataSubmessage::new(other_reader_id, writer_id, 1L, b"x".exact_view()).to_submessage(),
  )
  mixed.add(
    @core.DataSubmessage::new(reader_id, other_writer_id, 2L, b"x".exact_view()).to_submessage(),
  )
  mixed.add(
    @core.DataFragSubmessage::new(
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
    @core.DataFragSubmessage::new(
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
  mixed.add(
    @core.HeartbeatSubmessage::new(other_reader_id, writer_id, 1L, 5L, 1U)
    .unwrap()
    .to_submessage(),
  )
  mixed.add(
    @core.HeartbeatFragSubmessage::new(reader_id, other_writer_id, 6L, 10U, 1U)
    .unwrap()
    .to_submessage(),
  )
  mixed.add(@core.Submessage::new(Data, 0x01, b"short".exact_view()))
  let outcome = state.process_message(mixed, source)
  assert_true(outcome.error() is None)
  assert_eq(outcome.control_messages().length(), 0)
  assert_eq(outcome.accepted_heartbeats().length(), 0)
  assert_eq(state.pending_sample_count(), 0)
  assert_eq(state.sample_count(), 0)
  let wrong_prefix = @core.Message::new(
    @core.Header::new(session_test_other_prefix(), vendor),
  )
  wrong_prefix.add(
    @core.DataSubmessage::new(reader_id, writer_id, 7L, b"payload".exact_view()).to_submessage(),
  )
  wrong_prefix.add(
    @core.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 7L, 1U)
    .unwrap()
    .to_submessage(),
  )
  let wrong_outcome = state.process_message(wrong_prefix, source)
  assert_true(wrong_outcome.error() is None)
  assert_eq(wrong_outcome.control_messages().length(), 0)
  assert_eq(wrong_outcome.accepted_heartbeats().length(), 0)
  assert_eq(state.pending_sample_count(), 0)
  let foreign_destination = @core.Message::new(
    @core.Header::new(prefix, vendor),
  )
  foreign_destination.add(
    @core.InfoDestinationSubmessage::new(session_test_other_prefix()).to_submessage(),
  )
  foreign_destination.add(
    @core.DataSubmessage::new(reader_id, writer_id, 8L, b"payload".exact_view()).to_submessage(),
  )
  ignore(state.process_message(foreign_destination, source))
  assert_eq(state.pending_sample_count(), 0)
  let multicast = @core.Message::new(@core.Header::new(prefix, vendor))
  multicast.add(
    @core.DataSubmessage::new(
      @core.EntityId::unknown(),
      writer_id,
      9L,
      b"payload".exact_view(),
    ).to_submessage(),
  )
  ignore(state.process_message(multicast, source))
  assert_eq(state.pending_sample_count(), 1)
  let sync = @core.Message::new(@core.Header::new(prefix, vendor))
  sync.add(
    @core.DataSubmessage::new(
      reader_id,
      writer_id,
      10L,
      b"payload".exact_view(),
    ).to_submessage(),
  )
  ignore(state.process_message(sync, source))
  assert_eq(state.pending_sample_count(), 2)
  let samples = state.drain_pending_samples()
  assert_eq(samples.length(), 2)
  assert_eq(samples[1].0.writer_sequence_number(), 10L)
}

///|
fn session_test_acknack_counts(
  plan : @core.ReliableReaderSessionPlan,
) -> Array[UInt32] {
  plan
  .control_messages()
  .map(fn(control) {
    @core.AckNackSubmessage::from_submessage(control.submessages()[1])
    .unwrap()
    .count()
  })
}

///|
test "reliable reader session plan leaves the reader state uncommitted" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let heartbeat = @core.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, 1L, 1U,
  ).unwrap()
  let message = heartbeat.to_message(
    session_test_prefix(),
    @core.VendorId::new(1, 15),
  )
  let plan = state.plan_message(message, source)
  assert_true(plan.error() is None)
  assert_eq(plan.control_messages().length(), 1)
  assert_eq(plan.accepted_heartbeats().length(), 1)
  assert_eq(session_test_acknack_counts(plan), [1U])
  let retry = state.plan_message(message, source)
  assert_eq(session_test_acknack_counts(retry), [1U])
  assert_eq(
    @core.AckNackSubmessage::from_submessage(
      retry.control_messages()[0].submessages()[1],
    )
    .unwrap()
    .bitmap(),
    @core.AckNackSubmessage::from_submessage(
      plan.control_messages()[0].submessages()[1],
    )
    .unwrap()
    .bitmap(),
  )
  state.commit_plan(plan)
  let next = state.plan_message(message, source)
  assert_eq(session_test_acknack_counts(next), [2U])
  state.commit_plan(plan)
  let after = state.plan_message(message, source)
  assert_eq(session_test_acknack_counts(after), [2U])
  state.commit_plan(next)
  let following = state.plan_message(message, source)
  assert_eq(session_test_acknack_counts(following), [3U])
}

///|
test "reliable reader session plans increasing counts for HEARTBEATs in one message" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let committed = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let message = @core.Message::new(
    @core.Header::new(session_test_prefix(), @core.VendorId::new(1, 15)),
  )
  message.add(
    @core.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 3L, 1U)
    .unwrap()
    .to_submessage(),
  )
  message.add(
    @core.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 3L, 2U)
    .unwrap()
    .to_submessage(),
  )
  let plan = state.plan_message(message, source)
  assert_true(plan.error() is None)
  assert_eq(plan.accepted_heartbeats().length(), 2)
  assert_eq(session_test_acknack_counts(plan), [1U, 2U])
  let retry = state.plan_message(message, source)
  assert_eq(session_test_acknack_counts(retry), [1U, 2U])
  let outcome = committed.process_message(message, source)
  assert_eq(
    outcome
    .control_messages()
    .map(fn(control) {
      @core.AckNackSubmessage::from_submessage(control.submessages()[1])
      .unwrap()
      .count()
    }),
    [1U, 2U],
  )
  state.commit_plan(plan)
  let next = state.plan_message(message, source)
  assert_eq(session_test_acknack_counts(next), [3U, 4U])
  let committed_next = committed.process_message(message, source)
  assert_eq(
    committed_next
    .control_messages()
    .map(fn(control) {
      @core.AckNackSubmessage::from_submessage(control.submessages()[1])
      .unwrap()
      .count()
    }),
    [3U, 4U],
  )
}

///|
test "reliable reader session plans NACK_FRAG windows without committing" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let state = session_test_state(reader_id, writer_id)
  let source = session_test_locator(0x7F000001U, 12345U)
  let message = @core.HeartbeatFragSubmessage::new(
      reader_id, writer_id, 10L, 300U, 1U,
    )
    .unwrap()
    .to_message(session_test_prefix(), @core.VendorId::new(1, 15))
  let plan = state.plan_message(message, source)
  assert_eq(plan.control_messages().length(), 2)
  let counts = plan
    .control_messages()
    .map(fn(control) {
      @core.NackFragSubmessage::from_submessage(control.submessages()[1])
      .unwrap()
      .count()
    })
  assert_eq(counts, [1U, 2U])
  let retry = state.plan_message(message, source)
  assert_eq(
    retry
    .control_messages()
    .map(fn(control) {
      @core.NackFragSubmessage::from_submessage(control.submessages()[1])
      .unwrap()
      .count()
    }),
    [1U, 2U],
  )
  state.commit_plan(plan)
  let next = state.plan_message(message, source)
  assert_eq(
    next
    .control_messages()
    .map(fn(control) {
      @core.NackFragSubmessage::from_submessage(control.submessages()[1])
      .unwrap()
      .count()
    }),
    [3U, 4U],
  )
}
