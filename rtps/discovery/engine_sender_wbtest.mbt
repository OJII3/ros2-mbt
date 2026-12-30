///|
test "discovery control counts advance within one incarnation and wrap once" {
  assert_true(@core.reliable_control_count_is_new(None, 0U))
  assert_true(@core.reliable_control_count_is_new(None, 0xFFFFFFFFU))
  assert_true(@core.reliable_control_count_is_new(Some(1U), 2U))
  assert_false(@core.reliable_control_count_is_new(Some(1U), 1U))
  assert_false(@core.reliable_control_count_is_new(Some(2U), 1U))
  assert_true(@core.reliable_control_count_is_new(Some(0xFFFFFFFFU), 0U))
  assert_true(
    @core.reliable_control_count_is_new(Some(0xFFFFFFFFU), 0x7FFFFFFEU),
  )
  assert_false(
    @core.reliable_control_count_is_new(Some(0xFFFFFFFFU), 0x7FFFFFFFU),
  )
  assert_false(@core.reliable_control_count_is_new(Some(0U), 0xFFFFFFFFU))
  assert_true(
    @core.reliable_control_count_is_new(Some(0x7FFFFFFFU), 0x80000000U),
  )
  assert_false(@core.reliable_control_count_is_new(Some(0U), 0x80000000U))
}

///|
test "sender heartbeat bounds require ordered non-empty retained writes" {
  let sender = engine_test_new().sender
  let kind = SedpEndpointKind::Publication
  assert_true(sender.writer(kind).retained_sequence_bounds() is None)
  assert_eq(sender.heartbeats([]).unwrap().length(), 0)
  let first = engine_test_endpoint(sender.participant, 1)
  let second = engine_test_endpoint(sender.participant, 2)
  ignore(sender.announce_sedp(first, [], false).unwrap())
  assert_eq(sender.writer(kind).retained_sequence_bounds(), Some((1L, 1L)))
  ignore(sender.announce_sedp(second, [], false).unwrap())
  assert_eq(sender.writer(kind).retained_sequence_bounds(), Some((1L, 2L)))
  ignore(sender.announce_sedp(first, [], false).unwrap())
  assert_eq(sender.writer(kind).retained_sequence_bounds(), Some((2L, 3L)))
}

///|
test "discovery sender retains fragmented history once and ignores reordered counts" {
  let sender = engine_test_new().sender
  let endpoint = engine_test_endpoint(sender.participant, 1)
  endpoint.add_parameter(
    qos_user_data(Bytes::from_array(Array::make(4000, 0x41))),
  )
  let remote = engine_test_participant(1, 60)
  let locator = @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 7410).unwrap()
  remote.add_metatraffic_unicast(locator)
  ignore(sender.announce_sedp(endpoint, [remote], false).unwrap())
  let kind = SedpEndpointKind::Publication
  let state = sender.writer(kind)
  assert_eq(state.history_length(), 1)
  let data = endpoint
    .to_data_submessage(
      kind.builtin_reader_id(),
      kind.builtin_writer_id(),
      1L,
      vendor_id=sender.participant.vendor_id(),
    )
    .unwrap()
  assert_eq(state.history_bytes(), data.to_payload().length())
  let newer = @core.AckNackSubmessage::new(
    kind.builtin_reader_id(),
    kind.builtin_writer_id(),
    1L,
    1U,
    [0x80000000U],
    2U,
  ).unwrap()
  let first = sender
    .retransmit_acknack(remote.participant_guid().prefix(), newer, locator)
    .unwrap()
  assert_true(first.length() > 1)
  assert_eq(
    sender_control_counts(sender, remote.participant_guid().prefix(), kind),
    Some((Some(2U), None)),
  )
  let stale = @core.AckNackSubmessage::new(
    kind.builtin_reader_id(),
    kind.builtin_writer_id(),
    1L,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  assert_eq(
    sender
    .retransmit_acknack(remote.participant_guid().prefix(), stale, locator)
    .unwrap()
    .length(),
    0,
  )
}
