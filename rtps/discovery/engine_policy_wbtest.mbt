///|
/// An injected policy must replace the built-in timings: the SEDP heartbeat
/// reschedule is the observable one.
test "discovery policy overrides the heartbeat interval" {
  let policy : DiscoveryPolicy = {
    ..DiscoveryPolicy::default(),
    heartbeat_interval_ms: 250L,
  }
  let engine = DiscoveryEngine::new(
    {
      participant: engine_test_participant(0, 60),
      reader_id: @core.EntityId::new(
        b"\x00\x01\x00",
        ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
      ).unwrap(),
      writer_id: @core.EntityId::new(
        b"\x00\x01\x00",
        ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
      ).unwrap(),
      destination: @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 7400).unwrap(),
      first_sequence_number: 1L,
    },
    policy~,
  ).unwrap()
  ignore(
    engine
    .announce_sedp(engine_test_endpoint(engine.participant, 9), [], false)
    .unwrap(),
  )
  ignore(engine.advance(0L))
  assert_eq(engine.next_deadline(), Some(250L))
}

///|
/// The defaults are the values the engine applied before they were
/// configurable.
test "discovery policy defaults" {
  let policy = DiscoveryPolicy::default()
  assert_eq(policy.heartbeat_interval_ms, 1000L)
  assert_eq(policy.unknown_writer_lifetime_ms, 5000L)
  assert_eq(policy.spdp_fragment_lifetime_ms, 5000L)
  assert_eq(policy.max_receive_writers, 128)
  assert_eq(policy.max_sample_bytes, 1024U * 1024U)
  assert_eq(policy.max_fragments, 4096)
  assert_eq(policy.max_incomplete_samples, 16)
  assert_eq(policy.max_fragment_bytes, 4 * 1024 * 1024)
  assert_eq(policy.max_endpoint_sequences, 4096)
  assert_eq(policy.max_spdp_writer_sequences, 1024)
  assert_eq(policy.fragment_size, 1200)
  assert_eq(policy.history_max_endpoints, 1024)
  assert_eq(policy.history_max_bytes, 16 * 1024 * 1024)
  assert_eq(policy.max_reader_controls, 256)
  assert_eq(policy.data_datagram_fit_overhead, 40)
}
