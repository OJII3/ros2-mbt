///|
fn writer_test_prefix() -> @core.GuidPrefix {
  @core.GuidPrefix::from_array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]).unwrap()
}

///|
fn writer_test_ids() -> (@core.EntityId, @core.EntityId) {
  (
    @core.EntityId::new(b"rdr", 0xC7).unwrap(),
    @core.EntityId::new(b"wrt", 0xC2).unwrap(),
  )
}

///|
fn writer_test_config(
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
) -> @core.ReliableDataWriterStateConfig {
  @core.ReliableDataWriterStateConfig::new(
    writer_test_prefix(),
    @core.VendorId::new(1, 15),
    reader_id,
    writer_id,
    1L,
  )
}

///|
test "reliable writer history limits reject or evict without sequence skew" {
  let (reader_id, writer_id) = writer_test_ids()
  let keep_all_config = {
    ..writer_test_config(reader_id, writer_id),
    history_policy: KeepAll,
    max_history_samples: 2,
    max_history_bytes: 1024,
  }
  let writer = @core.ReliableDataWriterState::new(keep_all_config).unwrap()
  for payload in [b"one", b"two"] {
    let prepared = writer.prepare_write(payload.exact_view()).unwrap()
    writer.commit_write(prepared).unwrap()
  }
  assert_eq(writer.next_sequence_number(), 3L)
  assert_eq(writer.history_length(), 2)
  match writer.prepare_write(b"three".exact_view()) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected the KEEP_ALL history limit to reject a write")
  }
  assert_eq(writer.next_sequence_number(), 3L)
  assert_eq(writer.history_length(), 2)

  let keep_last_config = {
    ..writer_test_config(reader_id, writer_id),
    history_policy: KeepLast,
    max_history_samples: 2,
    max_history_bytes: 1024,
  }
  let evicting = @core.ReliableDataWriterState::new(keep_last_config).unwrap()
  for payload in [b"one", b"two", b"three"] {
    let prepared = evicting.prepare_write(payload.exact_view()).unwrap()
    evicting.commit_write(prepared).unwrap()
  }
  assert_eq(evicting.next_sequence_number(), 4L)
  assert_eq(evicting.history_length(), 2)
  assert_eq(evicting.history_sequence_numbers(), [2L, 3L])
  let ack = @core.AckNackSubmessage::new(
    reader_id,
    writer_id,
    1L,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  let plan = evicting.plan_acknack(None, ack).unwrap()
  assert_true(plan.handled())
  assert_eq(plan.messages().length(), 1)
  let gap = @core.GapSubmessage::from_submessage(
    plan.messages()[0].submessages()[0],
  ).unwrap()
  assert_true(gap.contains_sequence(1L))
}

///|
test "reliable writer retains one authoritative fragmented payload representation" {
  let (reader_id, writer_id) = writer_test_ids()
  let config = {
    ..writer_test_config(reader_id, writer_id),
    fragment_size: 100,
    datagram_fit_overhead: 40,
    max_history_bytes: 4096,
  }
  let writer = @core.ReliableDataWriterState::new(config).unwrap()
  let payload = Bytes::make(350, 0x41)
  let prepared = writer.prepare_write(payload.exact_view()).unwrap()
  assert_true(prepared.fragmented())
  assert_eq(prepared.fragment_count(), 4)
  writer.commit_write(prepared).unwrap()
  assert_eq(writer.history_length(), 1)
  assert_eq(writer.history_bytes(), 20 + 350)
  let messages = writer.history_messages().unwrap()
  assert_eq(messages.length(), 4)
  assert_eq(messages[0].submessages()[0].id(), DataFrag)
}

///|
test "reliable writer and eager fragmentation agree on fragment counts and slices" {
  let (reader_id, writer_id) = writer_test_ids()
  let config = {
    ..writer_test_config(reader_id, writer_id),
    fragment_size: 16,
    datagram_fit_overhead: 0,
    max_history_bytes: 65536,
  }
  let writer = @core.ReliableDataWriterState::new(config).unwrap()
  for payload_length in [17, 32, 33, 100] {
    let payload = Bytes::make(payload_length, 0x5A)
    let data = @core.DataSubmessage::new(
      reader_id,
      writer_id,
      1L,
      payload.exact_view(),
    )
    let eager = data.fragment_data(16).unwrap()
    let prepared = writer.prepare_write_at(1L, payload.exact_view()).unwrap()
    assert_true(prepared.fragmented())
    assert_eq(prepared.fragment_count(), eager.length())
    let messages = writer.messages_for_prepared(prepared).unwrap()
    assert_eq(messages.length(), eager.length())
    for index, message in messages {
      let deferred = @core.DataFragSubmessage::from_submessage(
        message.submessages()[0],
      ).unwrap()
      assert_eq(
        deferred.fragment_starting_number(),
        eager[index].fragment_starting_number(),
      )
      assert_eq(deferred.fragment_size(), eager[index].fragment_size())
      assert_eq(deferred.sample_size(), eager[index].sample_size())
      assert_eq(deferred.flags(), eager[index].flags())
      assert_eq(
        deferred.serialized_payload(),
        eager[index].serialized_payload(),
      )
    }
  }
}

///|
test "keyed fragments carry the DATA_FRAG key flag on both fragmentation paths" {
  let (reader_id, writer_id) = writer_test_ids()
  let config = {
    ..writer_test_config(reader_id, writer_id),
    fragment_size: 16,
    datagram_fit_overhead: 0,
    max_history_bytes: 4096,
  }
  let writer = @core.ReliableDataWriterState::new(config).unwrap()
  let key = Bytes::make(40, 0x11)
  let data = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    1L,
    key.exact_view(),
  ).with_key(key.exact_view())
  let eager = data.fragment_data(16).unwrap()
  assert_eq(eager.length(), 3)
  for fragment in eager {
    assert_true((fragment.flags() & @core.DATA_FRAG_FLAG_KEY) != 0)
  }
  let prepared = writer.prepare_data(data).unwrap()
  let messages = writer.messages_for_prepared(prepared).unwrap()
  assert_eq(messages.length(), 3)
  for message in messages {
    let deferred = @core.DataFragSubmessage::from_submessage(
      message.submessages()[0],
    ).unwrap()
    assert_true((deferred.flags() & @core.DATA_FRAG_FLAG_KEY) != 0)
  }
}

///|
test "reliable writer ignores stale counts and spoofed reader prefixes" {
  let (reader_id, writer_id) = writer_test_ids()
  let prefix = writer_test_prefix()
  let spoofed_prefix = @core.GuidPrefix::from_array([
    12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1,
  ]).unwrap()
  let config = {
    ..writer_test_config(reader_id, writer_id),
    reader_prefix: Some(prefix),
  }
  let writer = @core.ReliableDataWriterState::new(config).unwrap()
  let prepared = writer.prepare_write(b"sample".exact_view()).unwrap()
  writer.commit_write(prepared).unwrap()
  let ack = @core.AckNackSubmessage::new(
    reader_id,
    writer_id,
    1L,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  let first = writer.plan_acknack(Some(prefix), ack).unwrap()
  assert_true(first.handled())
  assert_eq(first.messages().length(), 1)
  writer.commit_control_plan(first).unwrap()
  assert_eq(writer.history_length(), 1)
  let stale = writer.plan_acknack(Some(prefix), ack).unwrap()
  assert_false(stale.handled())
  assert_eq(stale.messages().length(), 0)
  let spoofed = writer.plan_acknack(Some(spoofed_prefix), ack).unwrap()
  assert_false(spoofed.handled())
  assert_eq(spoofed.messages().length(), 0)
  assert_eq(writer.reader_control_counts(Some(prefix)), Some((Some(1U), None)))

  let nack_seed = {
    ..writer_test_config(reader_id, writer_id),
    reader_prefix: Some(prefix),
    fragment_size: 100,
    datagram_fit_overhead: 40,
  }
  let fragmented = @core.ReliableDataWriterState::new(nack_seed).unwrap()
  let large = fragmented
    .prepare_write(Bytes::make(350, 0x42).exact_view())
    .unwrap()
  fragmented.commit_write(large).unwrap()
  let nack = @core.NackFragSubmessage::new(
    reader_id,
    writer_id,
    1L,
    2U,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  let first_nack = fragmented.plan_nackfrag(Some(prefix), nack).unwrap()
  assert_true(first_nack.handled())
  assert_eq(first_nack.messages().length(), 1)
  fragmented.commit_control_plan(first_nack).unwrap()
  let stale_nack = fragmented.plan_nackfrag(Some(prefix), nack).unwrap()
  assert_false(stale_nack.handled())
  assert_eq(stale_nack.messages().length(), 0)
  let spoofed_nack = fragmented
    .plan_nackfrag(Some(spoofed_prefix), nack)
    .unwrap()
  assert_false(spoofed_nack.handled())
  assert_eq(spoofed_nack.messages().length(), 0)
  assert_eq(
    fragmented.reader_control_counts(Some(prefix)),
    Some((None, Some(1U))),
  )
  assert_true(@core.reliable_control_count_is_new(Some(0xFFFFFFFFU), 0U))
  assert_false(@core.reliable_control_count_is_new(Some(1U), 1U))
  assert_false(@core.reliable_control_count_is_new(Some(2U), 1U))
}

///|
test "reliable writer history lookups handle boundaries and gaps" {
  let (reader_id, writer_id) = writer_test_ids()
  let config = {
    ..writer_test_config(reader_id, writer_id),
    history_policy: KeepAll,
    max_history_samples: 8,
    max_history_bytes: 4096,
  }
  let writer = @core.ReliableDataWriterState::new(config).unwrap()
  assert_false(writer.retains_sequence(1L))
  let keyed = @core.Guid::new(writer_test_prefix(), reader_id)
  for sequence in 1..<=4 {
    let data = @core.DataSubmessage::new(
      reader_id,
      writer_id,
      sequence.to_int64(),
      b"sample".exact_view(),
    )
    let prepared = if sequence == 2 || sequence == 4 {
      writer.prepare_data(data, key=keyed).unwrap()
    } else {
      writer.prepare_data(data).unwrap()
    }
    writer.commit_write(prepared).unwrap()
  }
  assert_eq(writer.history_sequence_numbers(), [1L, 3L, 4L])
  assert_true(writer.retains_sequence(1L))
  assert_false(writer.retains_sequence(2L))
  assert_true(writer.retains_sequence(3L))
  assert_true(writer.retains_sequence(4L))
  assert_false(writer.retains_sequence(0L))
  assert_false(writer.retains_sequence(5L))

  let ack = @core.AckNackSubmessage::new(
    reader_id,
    writer_id,
    1L,
    4U,
    [0xF0000000U],
    1U,
  ).unwrap()
  let plan = writer.plan_acknack(None, ack, track_control=false).unwrap()
  let messages = plan.messages()
  assert_eq(messages.length(), 4)
  let first_submessage = messages[0].submessages()[0]
  assert_eq(first_submessage.id(), Data)
  assert_eq(
    @core.DataSubmessage::from_submessage(first_submessage)
    .unwrap()
    .writer_sequence_number(),
    1L,
  )
  let third_submessage = messages[2].submessages()[0]
  assert_eq(third_submessage.id(), Data)
  assert_eq(
    @core.DataSubmessage::from_submessage(third_submessage)
    .unwrap()
    .writer_sequence_number(),
    3L,
  )
  let fourth_submessage = messages[3].submessages()[0]
  assert_eq(fourth_submessage.id(), Data)
  assert_eq(
    @core.DataSubmessage::from_submessage(fourth_submessage)
    .unwrap()
    .writer_sequence_number(),
    4L,
  )
  let gap_submessage = messages[1].submessages()[0]
  assert_eq(gap_submessage.id(), Gap)
  let gap = @core.GapSubmessage::from_submessage(gap_submessage).unwrap()
  assert_eq(gap.gap_start(), 2L)
  assert_eq(gap.gap_list_base(), 3L)
  assert_true(gap.contains_sequence(2L))

  let nack = @core.NackFragSubmessage::new(
    reader_id,
    writer_id,
    2L,
    1U,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  let missing_plan = writer
    .plan_nackfrag(None, nack, track_control=false)
    .unwrap()
  assert_eq(missing_plan.messages().length(), 1)
  let missing_gap = @core.GapSubmessage::from_submessage(
    missing_plan.messages()[0].submessages()[0],
  ).unwrap()
  assert_true(missing_gap.contains_sequence(2L))
  let retained_nack = @core.NackFragSubmessage::new(
    reader_id,
    writer_id,
    3L,
    1U,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  let retained_plan = writer
    .plan_nackfrag(None, retained_nack, track_control=false)
    .unwrap()
  assert_eq(retained_plan.messages().length(), 0)
}

///|
test "reliable writer timestamps retransmissions and expires history" {
  let (reader_id, writer_id) = writer_test_ids()
  let config = {
    ..writer_test_config(reader_id, writer_id),
    history_policy: KeepAll,
    max_history_samples: 8,
    max_history_bytes: 4096,
  }
  let writer = @core.ReliableDataWriterState::new(config).unwrap()
  let first_timestamp_ns = 1_000L * 1_000_000_000L
  let second_timestamp_ns = first_timestamp_ns + 500_000_000L
  let first = writer
    .prepare_write(b"one".exact_view(), timestamp_ns=first_timestamp_ns)
    .unwrap()
  writer.commit_write(first).unwrap()
  let second = writer
    .prepare_write(b"two".exact_view(), timestamp_ns=second_timestamp_ns)
    .unwrap()
  writer.commit_write(second).unwrap()
  let history_messages = writer.history_messages().unwrap()
  assert_eq(history_messages.length(), 2)
  let first_submessages = history_messages[0].submessages()
  assert_eq(first_submessages[0].id(), InfoTimestamp)
  assert_eq(
    @core.InfoTimestampSubmessage::from_submessage(first_submessages[0]).unwrap(),
    @core.InfoTimestampSubmessage::from_unix_ns(first_timestamp_ns).unwrap(),
  )
  let ack = @core.AckNackSubmessage::new(
    reader_id,
    writer_id,
    1L,
    2U,
    [0xC0000000U],
    1U,
  ).unwrap()
  let before_expiry = writer.plan_acknack(None, ack).unwrap()
  assert_eq(before_expiry.messages().length(), 2)
  let retransmitted = before_expiry.messages()[1].submessages()
  assert_eq(retransmitted[0].id(), InfoTimestamp)
  assert_eq(
    @core.InfoTimestampSubmessage::from_submessage(retransmitted[0]).unwrap(),
    @core.InfoTimestampSubmessage::from_unix_ns(second_timestamp_ns).unwrap(),
  )
  assert_eq(writer.expire_history_before(first_timestamp_ns + 100_000_000L), 1)
  assert_eq(writer.history_sequence_numbers(), [2L])
  assert_eq(writer.history_bytes(), 20 + 3)
  let after_partial_expiry = writer
    .plan_acknack(None, ack, track_control=false)
    .unwrap()
  assert_eq(after_partial_expiry.messages().length(), 2)
  assert_eq(
    @core.GapSubmessage::from_submessage(
      after_partial_expiry.messages()[0].submessages()[0],
    )
    .unwrap()
    .contains_sequence(1L),
    true,
  )
  assert_eq(writer.expire_history_before(second_timestamp_ns), 1)
  assert_eq(writer.history_length(), 0)
  assert_eq(writer.history_bytes(), 0)
  let after_expiry = writer
    .plan_acknack(None, ack, track_control=false)
    .unwrap()
  for message in after_expiry.messages() {
    let submessage = message.submessages()[0]
    assert_true(@core.GapSubmessage::from_submessage(submessage) is Ok(_))
  }
}
