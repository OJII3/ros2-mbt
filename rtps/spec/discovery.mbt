///|
/// Return whether a parsed RTPS duration in seconds/nanoseconds is well-formed.
pub fn duration_is_valid(
  seconds : Int32,
  nanoseconds : UInt32,
) -> Bool where {
  proof_ensure: result => result == duration_valid_model(seconds, nanoseconds),
} {
  if seconds < 0 || nanoseconds < 0U {
    false
  } else if nanoseconds < 1_000_000_000U {
    true
  } else {
    seconds == 0x7FFFFFFF && nanoseconds == 0xFFFFFFFFU
  }
}

///|
/// Return whether a parsed RTPS duration is the infinite sentinel.
pub fn duration_is_infinite(
  seconds : Int32,
  nanoseconds : UInt32,
) -> Bool where {
  proof_ensure: result => {
    result == duration_is_infinite_model(seconds, nanoseconds)
  },
} {
  seconds == 0x7FFFFFFF && nanoseconds == 0xFFFFFFFFU
}

///|
/// Convert a finite, well-formed RTPS duration to milliseconds, rounding
/// fractional milliseconds up.
pub fn duration_milliseconds(
  seconds : Int32,
  nanoseconds : UInt32,
) -> Int64 where {
  proof_require: duration_valid_model(seconds, nanoseconds),
  proof_require: !duration_is_infinite_model(seconds, nanoseconds),
  proof_ensure: result => {
    result == duration_milliseconds_model(seconds, nanoseconds) && 0L <= result
  },
} {
  let seconds_ms = proof_i32_to_i64(seconds) * 1000L
  let fractional_ms = (proof_u32_to_i64(nanoseconds) + 999_999L) / 1_000_000L
  let result = seconds_ms + fractional_ms
  proof_assert result == duration_milliseconds_model(seconds, nanoseconds)
  proof_assert 0L <= result
  result
}
