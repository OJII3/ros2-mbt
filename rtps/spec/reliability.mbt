///|
pub fn sequence_number_is_valid(
  sequence : Int64,
) -> Bool where {
  proof_ensure: result => result == valid_sequence_number(sequence),
} {
  sequence >= 1L
}

///|
pub fn sample_identity_sequence_is_valid(
  sequence : Int64,
) -> Bool where {
  proof_ensure: result => result == valid_sample_identity_sequence(sequence),
} {
  sequence >= 1L || sequence == -4294967296L
}

///|
pub fn heartbeat_range_is_valid(
  first : Int64,
  last : Int64,
) -> Bool where {
  proof_ensure: result => result == valid_heartbeat_range(first, last),
} {
  first >= 1L && last >= first
}

///|
pub fn nackfrag_window_bits(
  remaining : UInt32,
) -> Int32 where {
  proof_require: 1U <= remaining,
  proof_ensure: result => {
    result == nackfrag_window_bits_model(remaining) &&
    1 <= result &&
    result <= RTPS_MAX_BITMAP_BITS
  },
} {
  if remaining > RTPS_MAX_BITMAP_BITS_U32 {
    RTPS_MAX_BITMAP_BITS
  } else {
    proof_u32_to_i32(remaining)
  }
}
