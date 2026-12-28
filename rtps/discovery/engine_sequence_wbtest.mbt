///|
fn sequence_test_prefix(id : Int32) -> @core.GuidPrefix {
  @core.GuidPrefix::from_array([
    (id % 256).to_byte(),
    (id / 256).to_byte(),
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
  ]).unwrap()
}

///|
test "SPDP sequence classification distinguishes new, retransmitted, and restarted announcements" {
  let engine = engine_test_new()
  let prefix = engine_test_participant(1, 60).participant_guid().prefix()
  let none : Int64? = None
  assert_true(classify_spdp_writer_sequence(none, 5L) is New)
  assert_true(classify_spdp_writer_sequence(Some(5L), 5L) is Retransmitted)
  assert_true(classify_spdp_writer_sequence(Some(5L), 7L) is New)
  assert_true(classify_spdp_writer_sequence(Some(5L), 4L) is Restarted)
  let new_announcement : DiscoverySpdpAnnouncement = New
  let retransmitted : DiscoverySpdpAnnouncement = Retransmitted
  let restarted : DiscoverySpdpAnnouncement = Restarted
  assert_false(new_announcement.replays_sedp())
  assert_true(retransmitted.replays_sedp())
  assert_true(restarted.replays_sedp())

  let initial = engine.state
  let (after_first, first) = initial.record_spdp_writer_sequence(prefix, 5L)
  assert_true(first is New)
  assert_eq(after_first.spdp_writer_sequences[0].sequence_number, 5L)
  assert_eq(initial.spdp_writer_sequences.length(), 0)

  let first_snapshot = after_first.spdp_writer_sequences
  let (after_retransmission, retransmission) = after_first.record_spdp_writer_sequence(
    prefix, 5L,
  )
  assert_true(retransmission is Retransmitted)
  assert_eq(after_retransmission.spdp_writer_sequences[0].sequence_number, 5L)
  assert_eq(first_snapshot[0].sequence_number, 5L)

  let (after_advance, advanced) = after_retransmission.record_spdp_writer_sequence(
    prefix, 7L,
  )
  assert_true(advanced is New)
  assert_eq(after_advance.spdp_writer_sequences[0].sequence_number, 7L)
  assert_eq(after_retransmission.spdp_writer_sequences[0].sequence_number, 5L)
  assert_eq(first_snapshot[0].sequence_number, 5L)

  let (after_restart, restart) = after_advance.record_spdp_writer_sequence(
    prefix, 4L,
  )
  assert_true(restart is Restarted)
  assert_eq(after_restart.spdp_writer_sequences[0].sequence_number, 4L)
  assert_eq(after_advance.spdp_writer_sequences[0].sequence_number, 7L)

  let (after_restart_retransmission, restart_retransmission) = after_restart.record_spdp_writer_sequence(
    prefix, 4L,
  )
  assert_true(restart_retransmission is Retransmitted)
  assert_eq(
    after_restart_retransmission.spdp_writer_sequences[0].sequence_number,
    4L,
  )
  assert_eq(after_restart.spdp_writer_sequences[0].sequence_number, 4L)

  let (after_next, next) = after_restart_retransmission.record_spdp_writer_sequence(
    prefix, 5L,
  )
  assert_true(next is New)
  assert_eq(after_next.spdp_writer_sequences[0].sequence_number, 5L)
  assert_eq(
    after_restart_retransmission.spdp_writer_sequences[0].sequence_number,
    4L,
  )
}

///|
test "SPDP writer sequence transitions bound entries and preserve input state" {
  let engine = engine_test_new()
  let mut state = engine.state
  for index in 0..<DiscoveryPolicy::default().max_spdp_writer_sequences {
    let (next, announcement) = state.record_spdp_writer_sequence(
      sequence_test_prefix(index),
      1L,
    )
    assert_true(announcement is New)
    state = next
  }
  assert_eq(
    state.spdp_writer_sequences.length(),
    DiscoveryPolicy::default().max_spdp_writer_sequences,
  )
  let snapshot = state
  let new_prefix = sequence_test_prefix(4096)
  let (next, announcement) = snapshot.record_spdp_writer_sequence(
    new_prefix, 1L,
  )
  assert_true(announcement is New)
  assert_eq(
    next.spdp_writer_sequences.length(),
    DiscoveryPolicy::default().max_spdp_writer_sequences,
  )
  assert_eq(
    snapshot.spdp_writer_sequences.length(),
    DiscoveryPolicy::default().max_spdp_writer_sequences,
  )
  assert_eq(
    snapshot.spdp_writer_sequences[0].writer_prefix,
    sequence_test_prefix(0),
  )
  assert_eq(
    next.spdp_writer_sequences[0].writer_prefix,
    sequence_test_prefix(1),
  )
  assert_eq(
    next.spdp_writer_sequences[DiscoveryPolicy::default().max_spdp_writer_sequences -
    1].writer_prefix,
    new_prefix,
  )
}

///|
test "SPDP announcement transitions bound SEDP replay and reliability reset" {
  let engine = engine_test_new()
  let remote = engine_test_participant(1, 60)
  remote.add_metatraffic_unicast(
    @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 7410).unwrap(),
  )
  let local_endpoint = engine_test_endpoint(engine.participant, 1)
  ignore(engine.announce_sedp(local_endpoint, [remote], false).unwrap())
  let spdp = remote
    .to_data_submessage(engine.reader_id, engine.writer_id, 5L)
    .to_submessage()

  let new_effects = engine_test_receive(engine, remote, spdp, 0L)
  assert_true(new_effects.events[0] is Participant(_))
  assert_eq(new_effects.outgoing.length(), 0)
  assert_eq(engine.state.spdp_writer_sequences[0].sequence_number, 5L)

  let kind = SedpEndpointKind::Publication
  let remote_endpoint = engine_test_endpoint(remote, 1)
  let data = engine_test_data(remote_endpoint, 10L)
  assert_true(
    engine_test_receive(engine, remote, data.to_submessage(), 0L).events[0]
    is Publication(_),
  )
  let heartbeat = @core.HeartbeatSubmessage::new(
    kind.builtin_reader_id(),
    kind.builtin_writer_id(),
    10L,
    10L,
    1U,
  ).unwrap()
  ignore(engine_test_receive(engine, remote, heartbeat.to_submessage(), 0L))
  assert_eq(engine.state.sedp_readers[0].reader.acknowledged_through(), 10L)

  let retransmitted = engine_test_receive(engine, remote, spdp, 1L)
  assert_true(retransmitted.events[0] is Participant(_))
  assert_true(retransmitted.outgoing.length() > 0)
  assert_eq(engine.state.sedp_readers.length(), 1)
  assert_eq(engine.state.sedp_readers[0].reader.acknowledged_through(), 10L)

  let restarted_spdp = remote
    .to_data_submessage(engine.reader_id, engine.writer_id, 4L)
    .to_submessage()
  let restarted = engine_test_receive(engine, remote, restarted_spdp, 2L)
  assert_true(restarted.events[0] is Participant(_))
  assert_true(restarted.outgoing.length() > 0)
  assert_eq(engine.state.sedp_readers.length(), 0)
  let restarted_data = engine_test_data(remote_endpoint, 1L)
  assert_true(
    engine_test_receive(engine, remote, restarted_data.to_submessage(), 2L).events[0]
    is Publication(_),
  )
}

///|
test "SEDP duplicate sequence rejection retains accepted sequences for ACK state" {
  let engine = engine_test_new()
  let remote = engine_test_participant(1, 60)
  let writer_prefix = remote.participant_guid().prefix()
  let endpoint = engine_test_endpoint(remote, 1)
  let data = engine_test_data(endpoint, 3L)
  assert_eq(
    engine.record_sedp_data_checked(writer_prefix, data, false),
    Ok(true),
  )
  assert_eq(
    engine.record_sedp_data_checked(writer_prefix, data, false),
    Ok(false),
  )
  let reader = engine.state.sedp_readers[0].reader
  assert_true(reader.has_received_sequence(3L))

  let stale = engine_test_data(endpoint, 1L)
  assert_eq(
    engine.record_sedp_data_checked(writer_prefix, stale, false),
    Ok(true),
  )
  assert_eq(
    engine.record_sedp_data_checked(writer_prefix, stale, false),
    Ok(false),
  )
  assert_true(reader.has_received_sequence(1L))
  assert_true(reader.has_received_sequence(3L))
}

///|
test "SEDP endpoint sequence updates are strictly monotonic while stale ACK state is retained" {
  let engine = engine_test_new()
  let remote = engine_test_participant(1, 60)
  let writer_prefix = remote.participant_guid().prefix()
  let first_endpoint = engine_test_endpoint(remote, 1)
  let second_endpoint = engine_test_endpoint(remote, 2)
  let first_guid = first_endpoint.endpoint_guid()
  let second_guid = second_endpoint.endpoint_guid()
  let first_data = fn(sequence : Int64) {
    engine_test_data(first_endpoint, sequence)
  }
  let initial = engine.state
  let (after_first, first_advanced) = initial.advance_endpoint_sequence(
    writer_prefix,
    first_data(4L),
    first_guid,
  )
  assert_true(first_advanced)
  assert_eq(initial.sedp_readers.length(), 0)
  assert_eq(
    after_first.sedp_readers[0].endpoint_sequences[0].sequence_number,
    4L,
  )

  let (after_duplicate, duplicate_advanced) = after_first.advance_endpoint_sequence(
    writer_prefix,
    first_data(4L),
    first_guid,
  )
  assert_false(duplicate_advanced)
  assert_eq(
    after_duplicate.sedp_readers[0].endpoint_sequences[0].sequence_number,
    4L,
  )
  let (after_stale, stale_advanced) = after_first.advance_endpoint_sequence(
    writer_prefix,
    first_data(3L),
    first_guid,
  )
  assert_false(stale_advanced)
  let sequences = after_first.sedp_readers[0].endpoint_sequences
  assert_eq(sequences[0].sequence_number, 4L)
  assert_eq(
    after_stale.sedp_readers[0].endpoint_sequences[0].sequence_number,
    4L,
  )

  let (after_second, second_advanced) = after_first.advance_endpoint_sequence(
    writer_prefix,
    first_data(5L),
    first_guid,
  )
  assert_true(second_advanced)
  assert_eq(
    after_second.sedp_readers[0].endpoint_sequences[0].sequence_number,
    5L,
  )
  assert_eq(sequences[0].sequence_number, 4L)
  assert_eq(
    after_first.sedp_readers[0].endpoint_sequences[0].sequence_number,
    4L,
  )

  let (after_other, other_advanced) = after_second.advance_endpoint_sequence(
    writer_prefix,
    engine_test_data(second_endpoint, 2L),
    second_guid,
  )
  assert_true(other_advanced)
  assert_eq(after_other.sedp_readers[0].endpoint_sequences.length(), 2)
  assert_eq(
    after_other.sedp_readers[0].endpoint_sequences[0].sequence_number,
    5L,
  )
  assert_eq(
    after_other.sedp_readers[0].endpoint_sequences[1].sequence_number,
    2L,
  )
  assert_eq(after_second.sedp_readers[0].endpoint_sequences.length(), 1)

  engine.state = after_other
  let stale = first_data(3L)
  assert_eq(
    engine.record_sedp_data_checked(writer_prefix, stale, false),
    Ok(true),
  )
  let (after_stale_ack, advanced) = engine.state.advance_endpoint_sequence(
    writer_prefix, stale, first_guid,
  )
  assert_false(advanced)
  assert_true(engine.state.sedp_readers[0].reader.has_received_sequence(3L))
  assert_eq(
    engine.state.sedp_readers[0].endpoint_sequences[0].sequence_number,
    5L,
  )
  assert_eq(
    after_stale_ack.sedp_readers[0].endpoint_sequences[0].sequence_number,
    5L,
  )
}

///|
test "reader lookup clears expiry and allocation from the same state is repeatable" {
  let engine = engine_test_new()
  let remote = engine_test_participant(1, 60)
  let prefix = remote.participant_guid().prefix()
  let kind = SedpEndpointKind::Publication
  let writer_id = kind.builtin_writer_id()
  let initial = engine.state
  let (allocated, index) = initial.sedp_reader_index(prefix, writer_id).unwrap()
  assert_eq(index, 0)
  assert_eq(initial.sedp_readers.length(), 0)
  assert_eq(allocated.sedp_readers.length(), 1)
  assert_eq(allocated.sedp_readers[0].writer_prefix, prefix)
  match allocated.sedp_readers[0].expires_at {
    Some(deadline) =>
      assert_eq(deadline, DiscoveryPolicy::default().unknown_writer_lifetime_ms)
    None => fail("expected an expiry for an unknown writer")
  }

  let (allocated_again, index_again) = initial
    .sedp_reader_index(prefix, writer_id)
    .unwrap()
  assert_eq(index_again, 0)
  assert_eq(allocated_again.sedp_readers.length(), 1)
  assert_eq(initial.sedp_readers.length(), 0)

  let (spdp, participant_events) = initial.spdp.receive(
    remote.to_data_submessage(engine.reader_id, engine.writer_id, 1L),
    0L,
  )
  assert_eq(participant_events.length(), 1)
  let known = { ..allocated, spdp, }
  let (cleared, cleared_index) = known
    .sedp_reader_index(prefix, writer_id)
    .unwrap()
  assert_eq(cleared_index, 0)
  assert_true(cleared.sedp_readers[0].expires_at is None)
  assert_true(known.sedp_readers[0].expires_at is Some(_))
  assert_true(allocated.sedp_readers[0].expires_at is Some(_))

  let marked = known.mark_sedp_reader_known(prefix)
  assert_true(marked.sedp_readers[0].expires_at is None)
  assert_true(known.sedp_readers[0].expires_at is Some(_))
}

///|
test "reader capacity failure and eviction leave input state unchanged" {
  let engine = engine_test_new()
  let known = engine_test_participant(200, 60)
  let known_prefix = known.participant_guid().prefix()
  let kind = SedpEndpointKind::Publication
  let writer_id = kind.builtin_writer_id()
  let (spdp, participant_events) = engine.state.spdp.receive(
    known.to_data_submessage(engine.reader_id, engine.writer_id, 1L),
    0L,
  )
  assert_eq(participant_events.length(), 1)
  let mut state = { ..engine.state, spdp, }
  for index in 0..<DiscoveryPolicy::default().max_receive_writers {
    let (next, reader_index) = state
      .sedp_reader_index(sequence_test_prefix(index), writer_id)
      .unwrap()
    assert_eq(reader_index, state.sedp_readers.length())
    state = next
  }
  assert_eq(
    state.sedp_readers.length(),
    DiscoveryPolicy::default().max_receive_writers,
  )
  let snapshot = state
  let snapshot_readers = snapshot.sedp_readers
  let snapshot_fragments = snapshot.spdp_fragment_readers

  let unknown_prefix = sequence_test_prefix(2048)
  match snapshot.sedp_reader_index(unknown_prefix, writer_id) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected capacity failure for a new unknown writer")
  }
  match
    snapshot.spdp_fragment_reader_index(
      unknown_prefix,
      0L,
      engine.reader_id,
      engine.writer_id,
    ) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected capacity failure for a new fragment writer")
  }
  assert_eq(
    snapshot_readers.length(),
    DiscoveryPolicy::default().max_receive_writers,
  )
  assert_eq(snapshot_readers[0].writer_prefix, sequence_test_prefix(0))
  assert_eq(snapshot_fragments.length(), 0)
  assert_eq(
    snapshot.sedp_readers.length(),
    DiscoveryPolicy::default().max_receive_writers,
  )
  assert_eq(snapshot.spdp_fragment_readers.length(), 0)

  let (evicted, evicted_index) = snapshot
    .sedp_reader_index(known_prefix, writer_id)
    .unwrap()
  assert_eq(evicted_index, DiscoveryPolicy::default().max_receive_writers - 1)
  assert_eq(
    evicted.sedp_readers.length(),
    DiscoveryPolicy::default().max_receive_writers,
  )
  assert_eq(evicted.sedp_readers[0].writer_prefix, sequence_test_prefix(1))
  assert_eq(
    evicted.sedp_readers[DiscoveryPolicy::default().max_receive_writers - 1].writer_prefix,
    known_prefix,
  )
  assert_true(
    evicted.sedp_readers[DiscoveryPolicy::default().max_receive_writers - 1].expires_at
    is None,
  )
  assert_eq(
    snapshot_readers.length(),
    DiscoveryPolicy::default().max_receive_writers,
  )
  assert_eq(snapshot_readers[0].writer_prefix, sequence_test_prefix(0))
  assert_eq(
    snapshot.sedp_readers.length(),
    DiscoveryPolicy::default().max_receive_writers,
  )
  assert_eq(snapshot.spdp_fragment_readers.length(), 0)
}

///|
test "pure advance expires readers and participants and leaves source state unchanged" {
  let engine = engine_test_new()
  let remote = engine_test_participant(1, 1)
  let unknown = engine_test_participant(2, 60)
  let remote_prefix = remote.participant_guid().prefix()
  let unknown_prefix = unknown.participant_guid().prefix()
  let kind = SedpEndpointKind::Publication
  let writer_id = kind.builtin_writer_id()
  let (spdp, participant_events) = engine.state.spdp.receive(
    remote.to_data_submessage(engine.reader_id, engine.writer_id, 1L),
    0L,
  )
  assert_eq(participant_events.length(), 1)
  let mut state = { ..engine.state, spdp, }
  let (next, remote_index) = state
    .sedp_reader_index(remote_prefix, writer_id)
    .unwrap()
  assert_eq(remote_index, 0)
  state = next
  let (next, unknown_index) = state
    .sedp_reader_index(unknown_prefix, writer_id)
    .unwrap()
  assert_eq(unknown_index, 1)
  state = next
  let (next, fragment_index) = state
    .spdp_fragment_reader_index(
      unknown_prefix,
      0L,
      engine.reader_id,
      engine.writer_id,
    )
    .unwrap()
  assert_eq(fragment_index, 0)
  state = next
  let (next, announcement) = state.record_spdp_writer_sequence(
    remote_prefix, 1L,
  )
  assert_true(announcement is New)
  state = next
  let snapshot = { ..state, heartbeat_deadline: Some(1000L), }
  assert_eq(snapshot.sedp_readers.length(), 2)
  assert_eq(snapshot.spdp_fragment_readers.length(), 1)
  assert_eq(snapshot.spdp_writer_sequences.length(), 1)
  assert_true(snapshot.sedp_readers[0].expires_at is None)
  match snapshot.sedp_readers[1].expires_at {
    Some(deadline) =>
      assert_eq(deadline, DiscoveryPolicy::default().unknown_writer_lifetime_ms)
    None => fail("expected an expiry for an unknown writer")
  }

  let before = snapshot.advance(999L)
  assert_eq(before.events.length(), 0)
  assert_false(before.heartbeat_due)
  assert_eq(before.state.current_time_ms, 999L)
  assert_eq(before.state.spdp.participants().length(), 1)
  assert_eq(before.state.sedp_readers.length(), 2)
  assert_eq(before.state.heartbeat_deadline, Some(1000L))

  let expired = snapshot.advance(1000L)
  assert_eq(expired.events.length(), 1)
  assert_true(
    expired.events[0] is ParticipantRemoved(guid) &&
    guid == remote.participant_guid(),
  )
  assert_eq(expired.state.spdp.participants().length(), 0)
  assert_eq(expired.state.sedp_readers.length(), 1)
  assert_eq(expired.state.sedp_readers[0].writer_prefix, unknown_prefix)
  assert_eq(expired.state.spdp_fragment_readers.length(), 1)
  assert_eq(expired.state.spdp_writer_sequences.length(), 0)
  assert_eq(expired.state.current_time_ms, 1000L)
  assert_true(expired.heartbeat_due)
  assert_eq(expired.state.heartbeat_deadline, Some(2000L))

  assert_eq(snapshot.sedp_readers.length(), 2)
  assert_eq(snapshot.spdp_fragment_readers.length(), 1)
  assert_eq(snapshot.spdp_writer_sequences.length(), 1)
  assert_eq(snapshot.spdp.participants().length(), 1)
  assert_eq(snapshot.current_time_ms, 0L)
  assert_eq(snapshot.heartbeat_deadline, Some(1000L))

  let late = snapshot.advance(5000L)
  assert_eq(late.state.sedp_readers.length(), 0)
  assert_eq(late.state.spdp_fragment_readers.length(), 0)
  assert_eq(late.state.spdp_writer_sequences.length(), 0)
}

///|
test "pure advance from the same snapshot produces the same state and effects" {
  let engine = engine_test_new()
  let remote = engine_test_participant(1, 1)
  let kind = SedpEndpointKind::Publication
  let writer_id = kind.builtin_writer_id()
  let (spdp, participant_events) = engine.state.spdp.receive(
    remote.to_data_submessage(engine.reader_id, engine.writer_id, 1L),
    0L,
  )
  assert_eq(participant_events.length(), 1)
  let known = { ..engine.state, spdp, }
  let (state, reader_index) = known
    .sedp_reader_index(remote.participant_guid().prefix(), writer_id)
    .unwrap()
  assert_eq(reader_index, 0)
  let snapshot = { ..state, heartbeat_deadline: Some(0L), }

  let first = snapshot.advance(1000L)
  let second = snapshot.advance(1000L)
  assert_true(first.heartbeat_due)
  assert_true(second.heartbeat_due)
  assert_eq(first.state.current_time_ms, 1000L)
  assert_eq(second.state.current_time_ms, 1000L)
  assert_eq(first.state.heartbeat_deadline, Some(2000L))
  assert_eq(second.state.heartbeat_deadline, Some(2000L))
  assert_eq(first.state.spdp.participants().length(), 0)
  assert_eq(second.state.spdp.participants().length(), 0)
  assert_eq(first.state.sedp_readers.length(), 0)
  assert_eq(second.state.sedp_readers.length(), 0)
  assert_eq(first.events.length(), 1)
  assert_eq(second.events.length(), 1)
  assert_true(
    first.events[0] is ParticipantRemoved(first_guid) &&
    first_guid == remote.participant_guid(),
  )
  assert_true(
    second.events[0] is ParticipantRemoved(second_guid) &&
    second_guid == remote.participant_guid(),
  )
  assert_eq(snapshot.spdp.participants().length(), 1)
  assert_eq(snapshot.sedp_readers.length(), 1)
  assert_eq(snapshot.current_time_ms, 0L)
  assert_eq(snapshot.heartbeat_deadline, Some(0L))
}
