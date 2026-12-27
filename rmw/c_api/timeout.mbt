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
  let max_ms = 2_147_483_647UL
  if sec > max_ms / 1000UL {
    return 2_147_483_647
  }
  let nsec_ms = if nsec == 0UL {
    0UL
  } else {
    let whole = nsec / 1_000_000UL
    if nsec % 1_000_000UL == 0UL {
      whole
    } else {
      whole + 1UL
    }
  }
  let ms = sec * 1000UL
  if nsec_ms > max_ms - ms {
    2_147_483_647
  } else {
    (ms + nsec_ms).to_int()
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
  assert_eq(wait_timeout_ms(1UL << 63, 0UL), 2_147_483_647)
  assert_eq(wait_timeout_ms(0UL, 1UL << 63), 2_147_483_647)
  assert_eq(wait_timeout_ms(2_147_483UL, 0UL), 2_147_483_000)
  assert_eq(wait_timeout_ms(2_147_484UL, 0UL), 2_147_483_647)
}
