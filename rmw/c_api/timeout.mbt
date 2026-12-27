///|
/// Convert an `rmw_time_t` pair into the millisecond wait timeout.
///
/// Returns -1 for the infinite sentinel, 0 for a zero timeout, and otherwise
/// the duration rounded up to whole milliseconds and clamped to `Int32::max`.
pub fn wait_timeout_ms(sec : UInt64, nsec : UInt64) -> Int32 {
  if sec == @rmw.DURATION_INFINITE_SECONDS &&
    nsec == @rmw.DURATION_INFINITE_NANOSECONDS {
    return -1
  }
  if sec == 0UL && nsec == 0UL {
    return 0
  }
  let nsec_ms = if nsec == 0UL { 0UL } else { (nsec + 999_999UL) / 1_000_000UL }
  let ms = sec * 1000UL + nsec_ms
  if ms >= 2_147_483_647UL {
    2_147_483_647
  } else {
    ms.to_int()
  }
}

///|
test "wait timeout conversion" {
  assert_eq(
    wait_timeout_ms(
      @rmw.DURATION_INFINITE_SECONDS,
      @rmw.DURATION_INFINITE_NANOSECONDS,
    ),
    -1,
  )
  assert_eq(wait_timeout_ms(0UL, 0UL), 0)
  assert_eq(wait_timeout_ms(0UL, 1UL), 1)
  assert_eq(wait_timeout_ms(0UL, 1_000_000UL), 1)
  assert_eq(wait_timeout_ms(0UL, 1_000_001UL), 2)
  assert_eq(wait_timeout_ms(2UL, 0UL), 2000)
  assert_eq(wait_timeout_ms(1UL << 40, 0UL), 2_147_483_647)
}
