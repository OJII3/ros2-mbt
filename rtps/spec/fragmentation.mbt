///|
/// Return whether an RTPS DATA_FRAG fragment size fits its UInt16 field.
pub fn fragment_size_is_valid(
  fragment_size : Int32,
) -> Bool where {
  proof_ensure: result => result == valid_fragment_size(fragment_size),
} {
  0 < fragment_size && fragment_size <= 65535
}

///|
/// Return the number of fragments needed for a non-empty payload.
pub fn fragment_count_validated(
  payload_length : Int32,
  fragment_size : Int32,
) -> Int32 where {
  proof_require: 0 < payload_length,
  proof_require: valid_fragment_size(fragment_size),
  proof_ensure: result => {
    result == fragment_count_model(payload_length, fragment_size) &&
    result >= 1 &&
    result * fragment_size >= payload_length &&
    (result - 1) * fragment_size < payload_length
  },
} {
  (payload_length + fragment_size - 1) / fragment_size
}

///|
/// Return the in-bounds byte offset of one fragment in a payload.
pub fn fragment_offset_validated(
  index : Int32,
  payload_length : Int32,
  fragment_size : Int32,
) -> Int32 where {
  proof_require: 0 <= index,
  proof_require: 0 < payload_length,
  proof_require: valid_fragment_size(fragment_size),
  proof_require: index < fragment_count_model(payload_length, fragment_size),
  proof_ensure: result => {
    result == index * fragment_size && 0 <= result && result < payload_length
  },
} {
  index * fragment_size
}

///|
/// Return the byte length of one fragment in a payload.
pub fn fragment_length_validated(
  index : Int32,
  payload_length : Int32,
  fragment_size : Int32,
) -> Int32 where {
  proof_require: 0 <= index,
  proof_require: 0 < payload_length,
  proof_require: valid_fragment_size(fragment_size),
  proof_require: index < fragment_count_model(payload_length, fragment_size),
  proof_ensure: result => {
    result == fragment_length_model(index, payload_length, fragment_size) &&
    0 < result &&
    result <= fragment_size &&
    index * fragment_size + result <= payload_length &&
    (
      index + 1 == fragment_count_model(payload_length, fragment_size) →
      index * fragment_size + result == payload_length
    ) &&
    (
      index + 1 < fragment_count_model(payload_length, fragment_size) →
      result == fragment_size
    )
  },
} {
  let remaining = payload_length - index * fragment_size
  if remaining < fragment_size {
    remaining
  } else {
    fragment_size
  }
}

///|
/// Validate a DATA_FRAG range against the RTPS fragment range and size rules.
pub fn data_frag_range_valid(
  fragment_starting_number : Int64,
  fragments_in_submessage : Int64,
  fragment_size : Int64,
  sample_size : Int64,
  payload_length : Int64,
) -> Bool where {
  proof_ensure: result => {
    result ==
    data_frag_range_ok(
      fragment_starting_number, fragments_in_submessage, fragment_size, sample_size,
      payload_length,
    )
  },
} {
  if fragment_starting_number < 1L ||
    fragments_in_submessage < 1L ||
    fragment_size < 1L ||
    sample_size < 1L ||
    payload_length < 1L {
    false
  } else {
    let total_fragments = (sample_size + fragment_size - 1L) / fragment_size
    let last_fragment = fragment_starting_number + fragments_in_submessage - 1L
    let max_payload_length = fragment_size * fragments_in_submessage
    let payload_offset = (fragment_starting_number - 1L) * fragment_size
    if last_fragment > total_fragments ||
      payload_length > max_payload_length ||
      payload_offset + payload_length > sample_size {
      false
    } else if payload_length < max_payload_length {
      last_fragment == total_fragments &&
      payload_length == sample_size - payload_offset
    } else {
      true
    }
  }
}
