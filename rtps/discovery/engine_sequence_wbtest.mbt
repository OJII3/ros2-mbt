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

  assert_true(engine.record_spdp_writer_sequence(prefix, 5L) is New)
  assert_eq(engine.spdp_writer_sequences[0].sequence_number, 5L)
  assert_true(engine.record_spdp_writer_sequence(prefix, 5L) is Retransmitted)
  assert_eq(engine.spdp_writer_sequences[0].sequence_number, 5L)
  assert_true(engine.record_spdp_writer_sequence(prefix, 7L) is New)
  assert_eq(engine.spdp_writer_sequences[0].sequence_number, 7L)
  assert_true(engine.record_spdp_writer_sequence(prefix, 4L) is Restarted)
  assert_eq(engine.spdp_writer_sequences[0].sequence_number, 4L)
  assert_true(engine.record_spdp_writer_sequence(prefix, 4L) is Retransmitted)
  assert_eq(engine.spdp_writer_sequences[0].sequence_number, 4L)
  assert_true(engine.record_spdp_writer_sequence(prefix, 5L) is New)
  assert_eq(engine.spdp_writer_sequences[0].sequence_number, 5L)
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
  assert_eq(engine.spdp_writer_sequences[0].sequence_number, 5L)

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
  assert_eq(engine.sedp_readers[0].reader.acknowledged_through(), 10L)

  let retransmitted = engine_test_receive(engine, remote, spdp, 1L)
  assert_true(retransmitted.events[0] is Participant(_))
  assert_true(retransmitted.outgoing.length() > 0)
  assert_eq(engine.sedp_readers.length(), 1)
  assert_eq(engine.sedp_readers[0].reader.acknowledged_through(), 10L)

  let restarted_spdp = remote
    .to_data_submessage(engine.reader_id, engine.writer_id, 4L)
    .to_submessage()
  let restarted = engine_test_receive(engine, remote, restarted_spdp, 2L)
  assert_true(restarted.events[0] is Participant(_))
  assert_true(restarted.outgoing.length() > 0)
  assert_eq(engine.sedp_readers.length(), 0)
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
  let reader = engine.sedp_readers[0].reader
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
  assert_true(
    engine.advance_endpoint_sequence(writer_prefix, first_data(4L), first_guid),
  )
  assert_false(
    engine.advance_endpoint_sequence(writer_prefix, first_data(4L), first_guid),
  )
  assert_false(
    engine.advance_endpoint_sequence(writer_prefix, first_data(3L), first_guid),
  )
  let sequences = engine.sedp_readers[0].endpoint_sequences
  assert_eq(sequences[0].sequence_number, 4L)
  assert_true(
    engine.advance_endpoint_sequence(writer_prefix, first_data(5L), first_guid),
  )
  assert_eq(sequences[0].sequence_number, 5L)

  assert_true(
    engine.advance_endpoint_sequence(
      writer_prefix,
      engine_test_data(second_endpoint, 2L),
      second_guid,
    ),
  )
  assert_eq(sequences.length(), 2)
  assert_eq(sequences[0].sequence_number, 5L)
  assert_eq(sequences[1].sequence_number, 2L)

  let stale = first_data(3L)
  assert_eq(
    engine.record_sedp_data_checked(writer_prefix, stale, false),
    Ok(true),
  )
  assert_false(
    engine.advance_endpoint_sequence(writer_prefix, stale, first_guid),
  )
  assert_true(engine.sedp_readers[0].reader.has_received_sequence(3L))
  assert_eq(sequences[0].sequence_number, 5L)
}
