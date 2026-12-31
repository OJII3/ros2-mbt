///|
test "RTPS proof helper boundaries" {
  assert_true(@contracts.fragment_size_is_valid(1))
  assert_true(@contracts.fragment_size_is_valid(65535))
  assert_false(@contracts.fragment_size_is_valid(0))
  assert_false(@contracts.fragment_size_is_valid(65536))
  assert_eq(@contracts.fragment_count_validated(10, 4), 3)
  assert_eq(@contracts.fragment_offset_validated(2, 10, 4), 8)
  assert_eq(@contracts.fragment_length_validated(2, 10, 4), 2)
  assert_eq(@contracts.nackfrag_window_bits(1U), 1)
  assert_eq(@contracts.nackfrag_window_bits(256U), 256)
  assert_eq(@contracts.nackfrag_window_bits(257U), 256)
  assert_eq(@contracts.nackfrag_window_bits(0x80000000U), 256)
  assert_true(@contracts.duration_is_valid(0, 0U))
  assert_true(@contracts.duration_is_valid(60, 500_000_000U))
  assert_true(@contracts.duration_is_valid(0x7FFFFFFF, 0xFFFFFFFFU))
  assert_false(@contracts.duration_is_valid(-1, 0U))
  assert_false(@contracts.duration_is_valid(1, 0xFFFFFFFFU))
  assert_false(@contracts.duration_is_valid(0, 1_000_000_000U))
  assert_true(@contracts.duration_is_infinite(0x7FFFFFFF, 0xFFFFFFFFU))
  assert_false(@contracts.duration_is_infinite(1, 0U))
  assert_eq(@contracts.duration_milliseconds(0, 1U), 1L)
  assert_eq(@contracts.duration_milliseconds(2, 500_000_000U), 2500L)
  assert_eq(@contracts.duration_milliseconds(60, 999_999_999U), 61_000L)
}

///|
test "RTPS spec limits" {
  assert_eq(
    @contracts.RTPS_MAX_BITMAP_BITS_U32.reinterpret_as_int(),
    @contracts.RTPS_MAX_BITMAP_BITS,
  )
  assert_eq(@contracts.RTPS_MAX_BITMAP_BITS, 256)
  assert_eq(@contracts.RTPS_MAX_BITMAP_BITS / 32, 8)
  assert_eq(@contracts.RTPS_MAX_SEQUENCE_NUMBER, 0x7FFFFFFFFFFFFFFFL)
  assert_true(@contracts.RTPS_MAX_SEQUENCE_NUMBER > 0L)
}
