///|
test "discovery control counts advance within one incarnation and wrap once" {
  assert_true(discovery_control_count_is_new(None, 0U))
  assert_true(discovery_control_count_is_new(None, 0xFFFFFFFFU))
  assert_true(discovery_control_count_is_new(Some(1U), 2U))
  assert_false(discovery_control_count_is_new(Some(1U), 1U))
  assert_false(discovery_control_count_is_new(Some(2U), 1U))
  assert_true(discovery_control_count_is_new(Some(0xFFFFFFFFU), 0U))
  assert_true(discovery_control_count_is_new(Some(0xFFFFFFFFU), 0x7FFFFFFEU))
  assert_false(discovery_control_count_is_new(Some(0xFFFFFFFFU), 0x7FFFFFFFU))
  assert_false(discovery_control_count_is_new(Some(0U), 0xFFFFFFFFU))
  assert_true(discovery_control_count_is_new(Some(0x7FFFFFFFU), 0x80000000U))
  assert_false(discovery_control_count_is_new(Some(0U), 0x80000000U))
}

///|
test "sender heartbeat bounds require ordered non-empty retained writes" {
  let sender = engine_test_new().sender
  let kind = SedpEndpointKind::Publication
  assert_true(sender.writer(kind).retained_sequence_bounds() is None)
  assert_eq(sender.heartbeats([]).length(), 0)
  let first = engine_test_endpoint(sender.participant, 1)
  let second = engine_test_endpoint(sender.participant, 2)
  ignore(sender.announce_sedp(first, [], false).unwrap())
  assert_eq(sender.writer(kind).retained_sequence_bounds(), Some((1L, 1L)))
  ignore(sender.announce_sedp(second, [], false).unwrap())
  assert_eq(sender.writer(kind).retained_sequence_bounds(), Some((1L, 2L)))
  ignore(sender.announce_sedp(first, [], false).unwrap())
  assert_eq(sender.writer(kind).retained_sequence_bounds(), Some((2L, 3L)))
}
