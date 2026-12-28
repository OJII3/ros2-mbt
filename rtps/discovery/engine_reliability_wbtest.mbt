///|
test "NACK_FRAG heartbeat limit admits the maximum fragment and rejects overflow" {
  let kind = SedpEndpointKind::Publication
  let max_fragments = DiscoveryPolicy::default().max_fragments.reinterpret_as_uint()
  let at_limit = @core.HeartbeatFragSubmessage::new(
    kind.builtin_reader_id(),
    kind.builtin_writer_id(),
    1L,
    max_fragments,
    1U,
  ).unwrap()
  assert_true(
    discovery_heartbeat_frag_within_limit(
      at_limit,
      DiscoveryPolicy::default().max_fragments,
    ),
  )
  let over_limit = @core.HeartbeatFragSubmessage::new(
    kind.builtin_reader_id(),
    kind.builtin_writer_id(),
    1L,
    max_fragments + 1U,
    1U,
  ).unwrap()
  assert_false(
    discovery_heartbeat_frag_within_limit(
      over_limit,
      DiscoveryPolicy::default().max_fragments,
    ),
  )

  let engine = engine_test_new()
  let remote = engine_test_participant(1, 60)
  let rejected = engine_test_receive(
    engine,
    remote,
    over_limit.to_submessage(),
    0L,
  )
  assert_eq(rejected.outgoing.length(), 0)
  assert_eq(engine.state.sedp_readers.length(), 0)

  let accepted = engine_test_receive(
    engine,
    remote,
    at_limit.to_submessage(),
    0L,
  )
  assert_eq(engine.state.sedp_readers.length(), 1)
  assert_eq(accepted.outgoing.length(), 16)
  for index in [0, accepted.outgoing.length() - 1] {
    let submessages = accepted.outgoing[index].message.submessages()
    let nackfrag = @core.NackFragSubmessage::from_submessage(
      submessages[submessages.length() - 1],
    ).unwrap()
    assert_eq(nackfrag.num_bits(), 256U)
    assert_eq(nackfrag.bitmap_base(), if index == 0 { 1U } else { 3841U })
  }
}
