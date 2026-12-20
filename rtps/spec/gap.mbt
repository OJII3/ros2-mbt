///|
/// Validate the fixed GAP fields accepted by an RTPS GAP constructor.
pub fn gap_layout_valid(
  gap_start : Int64,
  gap_list_base : Int64,
  num_bits : UInt32,
  word_count : Int32,
) -> Bool where {
  proof_ensure: result => {
    result == gap_fields_ok(gap_start, gap_list_base, num_bits, word_count)
  },
} {
  if gap_start < 1L || gap_list_base < 1L {
    false
  } else if gap_list_base < gap_start {
    false
  } else if num_bits < 0U || num_bits > 256U {
    false
  } else {
    word_count == (proof_u32_to_i32(num_bits) + 31) / 32
  }
}

///|
/// Return whether a sequence is irrelevant according to RTPS GAP semantics.
pub fn gap_contains_sequence(
  gap_start : Int64,
  gap_list_base : Int64,
  num_bits : UInt32,
  bitmap : ReadOnlyArray[UInt32],
  sequence : Int64,
) -> Bool where {
  proof_require: gap_fields_ok(
    gap_start,
    gap_list_base,
    num_bits,
    bitmap.length(),
  ),
  proof_ensure: result => {
    result ==
    gap_contains_model(gap_start, gap_list_base, num_bits, bitmap, sequence)
  },
} {
  if sequence < gap_start {
    false
  } else if sequence < gap_list_base {
    true
  } else {
    let offset = sequence - gap_list_base
    if offset < 0L || offset >= proof_u32_to_i64(num_bits) {
      false
    } else {
      let offset_i32 = proof_i64_to_i32(offset)
      let word_index = offset_i32 / 32
      let bit_index = offset_i32 % 32
      bitmap_word_msb_bit(bitmap[word_index], bit_index)
    }
  }
}
