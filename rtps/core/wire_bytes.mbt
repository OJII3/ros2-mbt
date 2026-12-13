///|
/// Append a UInt32 in little-endian byte order.
fn append_u32_le(bytes : Array[Byte], value : UInt32) -> Unit {
  bytes.push(value.to_byte())
  bytes.push((value >> 8).to_byte())
  bytes.push((value >> 16).to_byte())
  bytes.push((value >> 24).to_byte())
}

///|
/// Append a UInt32 in the requested byte order.
fn append_u32(
  bytes : Array[Byte],
  value : UInt32,
  little_endian : Bool,
) -> Unit {
  if little_endian {
    append_u32_le(bytes, value)
  } else {
    bytes.push((value >> 24).to_byte())
    bytes.push((value >> 16).to_byte())
    bytes.push((value >> 8).to_byte())
    bytes.push(value.to_byte())
  }
}

///|
/// Serialize a UInt32 as four little-endian bytes.
fn u32_le_bytes(value : UInt32) -> Bytes {
  Bytes::from_array([
    value.to_byte(),
    (value >> 8).to_byte(),
    (value >> 16).to_byte(),
    (value >> 24).to_byte(),
  ])
}

///|
/// Append a UInt16 in little-endian byte order.
fn append_u16_le(bytes : Array[Byte], value : UInt16) -> Unit {
  let int_value = value.to_int()
  bytes.push((int_value & 0xFF).to_byte())
  bytes.push(((int_value >> 8) & 0xFF).to_byte())
}

///|
/// Read a UInt16 in the requested byte order.
fn read_u16_with_endianness(
  input : Bytes,
  offset : Int32,
  little_endian : Bool,
) -> UInt16 {
  let value = if little_endian {
    input[offset].to_int() | (input[offset + 1].to_int() << 8)
  } else {
    (input[offset].to_int() << 8) | input[offset + 1].to_int()
  }
  value.to_uint16()
}

///|
/// Read a little-endian UInt32.
fn read_u32_le(input : Bytes, offset : Int32) -> UInt32 {
  read_u32_with_endianness(input, offset, true)
}

///|
/// Read a UInt32 in the requested byte order.
fn read_u32_with_endianness(
  input : Bytes,
  offset : Int32,
  little_endian : Bool,
) -> UInt32 {
  if little_endian {
    input[offset].to_int().reinterpret_as_uint() |
    (input[offset + 1].to_int().reinterpret_as_uint() << 8) |
    (input[offset + 2].to_int().reinterpret_as_uint() << 16) |
    (input[offset + 3].to_int().reinterpret_as_uint() << 24)
  } else {
    (input[offset].to_int().reinterpret_as_uint() << 24) |
    (input[offset + 1].to_int().reinterpret_as_uint() << 16) |
    (input[offset + 2].to_int().reinterpret_as_uint() << 8) |
    input[offset + 3].to_int().reinterpret_as_uint()
  }
}
