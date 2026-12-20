///|
test "RTPS proof helper boundaries" {
  assert_true(@spec.fragment_size_is_valid(1))
  assert_true(@spec.fragment_size_is_valid(65535))
  assert_false(@spec.fragment_size_is_valid(0))
  assert_false(@spec.fragment_size_is_valid(65536))
  assert_eq(@spec.fragment_count_validated(10, 4), 3)
  assert_eq(@spec.fragment_offset_validated(2, 10, 4), 8)
  assert_eq(@spec.fragment_length_validated(2, 10, 4), 2)
  assert_eq(@spec.nackfrag_window_bits(1U), 1)
  assert_eq(@spec.nackfrag_window_bits(256U), 256)
  assert_eq(@spec.nackfrag_window_bits(257U), 256)
  assert_eq(@spec.nackfrag_window_bits(0x80000000U), 256)
}
