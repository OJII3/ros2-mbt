///|
/// Serialize an RTPS SequenceNumber_t as high int32 followed by low uint32.
fn append_sequence_number_le(bytes : Array[Byte], value : Int64) -> Unit {
  let encoded = value.reinterpret_as_uint64()
  append_u32_le(bytes, (encoded >> 32).to_uint())
  append_u32_le(bytes, encoded.to_uint())
}

///|
/// Parse an RTPS SequenceNumber_t using the submessage byte order.
fn read_sequence_number(
  input : Bytes,
  offset : Int32,
  little_endian : Bool,
) -> Int64 {
  let high = if little_endian {
    input[offset].to_int().to_uint64() |
    (input[offset + 1].to_int().to_uint64() << 8) |
    (input[offset + 2].to_int().to_uint64() << 16) |
    (input[offset + 3].to_int().to_uint64() << 24)
  } else {
    (input[offset].to_int().to_uint64() << 24) |
    (input[offset + 1].to_int().to_uint64() << 16) |
    (input[offset + 2].to_int().to_uint64() << 8) |
    input[offset + 3].to_int().to_uint64()
  }
  let low = if little_endian {
    input[offset + 4].to_int().to_uint64() |
    (input[offset + 5].to_int().to_uint64() << 8) |
    (input[offset + 6].to_int().to_uint64() << 16) |
    (input[offset + 7].to_int().to_uint64() << 24)
  } else {
    (input[offset + 4].to_int().to_uint64() << 24) |
    (input[offset + 5].to_int().to_uint64() << 16) |
    (input[offset + 6].to_int().to_uint64() << 8) |
    input[offset + 7].to_int().to_uint64()
  }
  ((high << 32) | low).reinterpret_as_int64()
}
