///|
/// Opaque 32-bit bit-vector carrier imported from the proof model.
#proof_external("bv.BV32", "t")
pub type ProofBV32

///|
/// Widen an Int32 to Int64.
///
/// Trusted because `moon prove` does not currently lower Int32-to-Int64 casts
/// in contracted bodies.
fn proof_i32_to_i64(
  value : Int32,
) -> Int64 where {
  proof_axiomatized: true,
  proof_ensure: result => result == int32_to_int64_model(value),
} {
  value.to_int64()
}

///|
/// Widen a UInt32 whose value fits in Int32.
///
/// Trusted because `moon prove` does not currently lower UInt32-to-Int64
/// casts in contracted bodies. The precondition keeps the runtime conversion
/// equal to the mathematical prelude model.
fn proof_u32_to_i64(
  value : UInt32,
) -> Int64 where {
  proof_axiomatized: true,
  proof_require: 0U <= value,
  proof_require: value <= 0x7FFFFFFFU,
  proof_ensure: result => result == uint32_to_int64_model(value),
} {
  value.to_int64()
}

///|
/// Narrow a UInt32 whose value fits in Int32.
fn proof_u32_to_i32(
  value : UInt32,
) -> Int32 where {
  proof_axiomatized: true,
  proof_require: 0U <= value,
  proof_require: value <= 0x7FFFFFFFU,
  proof_ensure: result => result == uint32_to_int32_model(value),
} {
  value.reinterpret_as_int()
}

///|
/// Narrow an Int64 whose value fits in Int32.
fn proof_i64_to_i32(
  value : Int64,
) -> Int32 where {
  proof_axiomatized: true,
  proof_require: -2147483648L <= value,
  proof_require: value <= 2147483647L,
  proof_ensure: result => result == int64_to_int32_model(value),
} {
  value.to_int()
}

///|
/// Test the MSB-first bit at `bit_index` of a 32-bit bitmap word.
///
/// Trusted because `moon prove` does not currently lower UInt shifts and
/// bitwise `&` in contracted bodies. The postcondition bridges to BV32.
fn bitmap_word_msb_bit(
  word : UInt32,
  bit_index : Int32,
) -> Bool where {
  proof_axiomatized: true,
  proof_require: 0 <= bit_index,
  proof_require: bit_index < 32,
  proof_ensure: result => result == bitmap_word_bit_model(word, bit_index),
} {
  (word & (0x80000000U >> bit_index)) != 0U
}
