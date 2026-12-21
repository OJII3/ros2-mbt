///|
/// CDR little-endian encapsulation identifier used by ROS 2.
pub const CDR_LE : UInt16 = 0x0001

///|
/// The four-byte CDR encapsulation header.
pub const ENCAPSULATION_LENGTH : Int32 = 4

///|
const CDR_ZERO_PADDING : Bytes = b"\x00\x00\x00\x00\x00\x00\x00\x00"

///|
const WRITER_INITIAL_CAPACITY : Int32 = 128

///|
/// The writer starts with a CDR encapsulation header, so `to_bytes()` returns
/// a complete ROS 2 serialized payload rather than only the serialized body.
pub struct Writer {
  priv current : @buffer.Buffer
  priv mut chunks : Array[WriterChunk]?
  priv mut prefix_length : Int32
  priv mut deferred_capacity : Int32
}

///|
/// An owned segment kept until `to_bytes()`.
priv enum WriterChunk {
  ArrayChunk(Array[Byte])
  BufferChunk(@buffer.Buffer)
}

///|
fn Writer::with_header(
  buffer : @buffer.Buffer,
  deferred_capacity : Int32,
) -> Writer {
  // The encapsulation header itself is written in network byte order. The
  // CDR body that follows is little-endian.
  buffer.write_byte(0)
  buffer.write_byte(1)
  buffer.write_byte(0)
  buffer.write_byte(0)
  { current: buffer, chunks: None, prefix_length: 0, deferred_capacity, }
}

///|
/// Create an empty CDR little-endian payload.
pub fn Writer::new() -> Writer {
  Writer::with_header(Buffer(capacity=WRITER_INITIAL_CAPACITY), 0)
}

///|
/// Create a writer with a buffer capacity hint.
pub fn Writer::with_capacity(size_hint : Int32) -> Writer {
  // Borrowed byte views bypass the scalar buffer, so a large hint is kept for
  // an eventual owned byte sequence instead of eagerly allocating it here.
  let scalar_capacity = if size_hint > 16384 {
    4096
  } else {
    size_hint.max(WRITER_INITIAL_CAPACITY)
  }
  let deferred_capacity = if size_hint > 16384 { size_hint } else { 0 }
  Writer::with_header(Buffer(capacity=scalar_capacity), deferred_capacity)
}

///|
/// Pad with zero bytes until the next field is aligned to `alignment`
/// bytes from the start of the CDR stream (after the encapsulation).
///
/// Needed when transplanting a separately serialized CDR body into the
/// middle of another message; generated field writers align implicitly.
pub fn Writer::align_to(self : Writer, alignment : Int32) -> Unit {
  self.align(alignment)
}

///|
#inline
fn Writer::align(self : Writer, alignment : Int32) -> Unit {
  let remainder = (
      self.prefix_length + self.current.length() - ENCAPSULATION_LENGTH
    ) %
    alignment
  if remainder != 0 {
    let padding = alignment - remainder
    if padding <= 8 {
      for _ in 0..<padding {
        self.current.write_byte(0)
      }
    } else {
      let mut remaining = padding
      while remaining >= 8 {
        self.current.write_bytesview(CDR_ZERO_PADDING)
        remaining -= 8
      }
      for _ in 0..<remaining {
        self.current.write_byte(0)
      }
    }
  }
}

///|
fn Writer::push_chunk(self : Writer, chunk : WriterChunk) -> Unit {
  match self.chunks {
    Some(chunks) => chunks.push(chunk)
    None => self.chunks = Some([chunk])
  }
}

///|
fn Writer::flush_current(self : Writer) -> Unit {
  let length = self.current.length()
  if length > 0 {
    self.prefix_length += length
    self.push_chunk(ArrayChunk(self.current.view().to_owned()))
    self.current.reset()
  }
}

///|
/// Return the complete serialized CDR payload.
pub fn Writer::to_bytes(self : Writer) -> Bytes {
  let total = self.length()
  if total == 0 {
    return b""
  }
  let output : Array[Byte] = Array(capacity=total)
  if self.chunks is Some(chunks) {
    for chunk in chunks {
      match chunk {
        ArrayChunk(array) =>
          array[:].blit_to(output, dst_offset=output.length())
        BufferChunk(buffer) =>
          buffer.view().blit_to(output, dst_offset=output.length())
      }
    }
  }
  if self.current.length() > 0 {
    self.current.view().blit_to(output, dst_offset=output.length())
  }
  Bytes::from_array(output)
}

///|
/// Return the current serialized length in bytes.
pub fn Writer::length(self : Writer) -> Int32 {
  self.prefix_length + self.current.length()
}

///|
/// Write a CDR boolean encoded as 0 or 1.
pub fn Writer::write_bool(self : Writer, value : Bool) -> Unit {
  self.write_u8(if value { 1 } else { 0 })
}

///|
/// Write a CDR octet without alignment.
pub fn Writer::write_u8(self : Writer, value : Byte) -> Unit {
  self.current.write_byte(value)
}

///|
/// Write a signed CDR int8 without alignment.
pub fn Writer::write_i8(self : Writer, value : Int32) -> Unit {
  self.current.write_byte(value.reinterpret_as_uint().to_byte())
}

///|
/// Write a signed 16-bit integer with CDR alignment.
pub fn Writer::write_i16(self : Writer, value : Int16) -> Unit {
  self.align(2)
  self.current.write_int16_le(value)
}

///|
/// Write a signed CDR int16 from a MoonBit Int.
pub fn Writer::write_i16_int(self : Writer, value : Int32) -> Unit {
  self.align(2)
  let encoded = value.reinterpret_as_uint()
  self.current.write_byte(encoded.to_byte())
  self.current.write_byte((encoded >> 8).to_byte())
}

///|
/// Write an unsigned 16-bit integer with CDR alignment.
pub fn Writer::write_u16(self : Writer, value : UInt16) -> Unit {
  self.align(2)
  self.current.write_uint16_le(value)
}

///|
/// Write a CDR uint16 from a MoonBit UInt.
pub fn Writer::write_u16_uint(self : Writer, value : UInt32) -> Unit {
  self.align(2)
  self.current.write_uint16_le(value.to_uint16())
}

///|
/// Write a signed 32-bit integer with CDR alignment.
pub fn Writer::write_i32(self : Writer, value : Int32) -> Unit {
  self.align(4)
  self.current.write_int_le(value)
}

///|
/// Write an unsigned 32-bit integer with CDR alignment.
pub fn Writer::write_u32(self : Writer, value : UInt32) -> Unit {
  self.align(4)
  self.current.write_uint_le(value)
}

///|
/// Write a signed 64-bit integer with CDR alignment.
pub fn Writer::write_i64(self : Writer, value : Int64) -> Unit {
  self.align(8)
  self.current.write_int64_le(value)
}

///|
/// Write an unsigned 64-bit integer with CDR alignment.
pub fn Writer::write_u64(self : Writer, value : UInt64) -> Unit {
  self.align(8)
  self.current.write_uint64_le(value)
}

///|
/// Write an IEEE-754 single-precision value with CDR alignment.
pub fn Writer::write_f32(self : Writer, value : Float) -> Unit {
  self.align(4)
  self.current.write_float_le(value)
}

///|
/// Write an IEEE-754 double-precision value with CDR alignment.
pub fn Writer::write_f64(self : Writer, value : Double) -> Unit {
  self.align(8)
  self.current.write_double_le(value)
}

///|
/// Write a raw, fixed-size byte array without a sequence length.
pub fn Writer::write_byte_array(self : Writer, value : Bytes) -> Unit {
  if self.deferred_capacity > 0 && value.length() > 1024 {
    let capacity = self.deferred_capacity
    self.deferred_capacity = 0
    self.flush_current()
    let buffer = Buffer(capacity~)
    buffer.write_bytesview(value)
    self.push_chunk(BufferChunk(buffer))
    self.prefix_length += value.length()
  } else {
    self.current.write_bytesview(value)
  }
}

///|
/// Write a raw, fixed-size byte array without a sequence length.
pub fn Writer::write_byte_array_view(
  self : Writer,
  value : ArrayView[Byte],
) -> Unit {
  let length = value.length()
  if length == 0 {
    return
  }
  if length <= 256 {
    self.write_array_view_bytes(value)
    return
  }
  let owned = value.to_owned()
  self.flush_current()
  self.push_chunk(ArrayChunk(owned))
  self.prefix_length += length
}

///|
fn Writer::write_array_view_bytes(
  self : Writer,
  value : ArrayView[Byte],
) -> Unit {
  let length = value.length()
  let mut index = 0
  while index + 8 <= length {
    let encoded = value[index].to_uint64() |
      (value[index + 1].to_uint64() << 8) |
      (value[index + 2].to_uint64() << 16) |
      (value[index + 3].to_uint64() << 24) |
      (value[index + 4].to_uint64() << 32) |
      (value[index + 5].to_uint64() << 40) |
      (value[index + 6].to_uint64() << 48) |
      (value[index + 7].to_uint64() << 56)
    self.current.write_uint64_le(encoded)
    index += 8
  }
  while index < length {
    self.current.write_byte(value[index])
    index += 1
  }
}

///|
/// Write a byte sequence as a CDR sequence (length followed by bytes).
pub fn Writer::write_byte_sequence(self : Writer, value : Bytes) -> Unit {
  self.write_u32(value.length().reinterpret_as_uint())
  self.write_byte_array(value)
}

///|
/// Write a byte sequence as a CDR sequence (length followed by bytes).
pub fn Writer::write_byte_sequence_view(
  self : Writer,
  value : ArrayView[Byte],
) -> Unit {
  self.write_u32(value.length().reinterpret_as_uint())
  self.write_byte_array_view(value)
}

///|
/// Write a UTF-8 CDR string, including its terminating NUL byte.
pub fn Writer::write_string(self : Writer, value : String) -> Unit {
  let encoded = @utf8.encode(value)
  self.write_encoded_string(encoded)
}

///|
fn Writer::write_encoded_string(self : Writer, encoded : Bytes) -> Unit {
  self.write_u32((encoded.length() + 1).reinterpret_as_uint())
  if encoded.length() > 1024 {
    self.flush_current()
    let buffer = Buffer(capacity=encoded.length() + 1)
    buffer.write_bytesview(encoded)
    buffer.write_byte(0)
    self.push_chunk(BufferChunk(buffer))
    self.prefix_length += buffer.length()
  } else {
    self.current.write_bytesview(encoded)
    self.write_u8(0)
  }
}

///|
/// Write a UTF-8 CDR string if it fits within a character-count bound.
pub fn Writer::write_bounded_string(
  self : Writer,
  value : String,
  maximum_length : Int32,
) -> Result[Unit, @errors.RosError] {
  if maximum_length < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "a CDR string bound must not be negative",
      ),
    )
  }
  let encoded = @utf8.encode(value)
  if cdr_utf8_character_count(encoded) > maximum_length {
    return Err(
      @errors.RosError::capacity_exceeded(
        "CDR string exceeds its character bound",
      ),
    )
  }
  self.write_encoded_string(encoded)
  Ok(())
}

///|
/// Write a ROS wide string as UTF-16 code units widened to CDR wchar.
pub fn Writer::write_wstring(
  self : Writer,
  value : String,
) -> Result[Unit, @errors.RosError] {
  let units = value.code_units()
  if cdr_validate_wstring_units(units) is Err(message) {
    return Err(message)
  }
  self.write_utf16_units(units)
  Ok(())
}

///|
fn Writer::write_utf16_units(self : Writer, units : ArrayView[UInt16]) -> Unit {
  self.write_u32(units.length().reinterpret_as_uint())
  for unit in units {
    self.current.write_uint_le(unit.to_uint())
  }
}

///|
/// Write a ROS wide string if it fits within its UTF-16 code-unit bound.
pub fn Writer::write_bounded_wstring(
  self : Writer,
  value : String,
  maximum_length : Int32,
) -> Result[Unit, @errors.RosError] {
  if maximum_length < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "a CDR wide-string bound must not be negative",
      ),
    )
  }
  let units = value.code_units()
  if cdr_validate_wstring_units(units) is Err(message) {
    return Err(message)
  }
  if units.length() > maximum_length {
    return Err(
      @errors.RosError::capacity_exceeded(
        "CDR wide string exceeds its code-unit bound",
      ),
    )
  }
  self.write_utf16_units(units)
  Ok(())
}

///|
fn cdr_validate_wstring_units(
  units : ArrayView[UInt16],
) -> Result[Unit, @errors.RosError] {
  let length = units.length()
  let mut index = 0
  while index < length {
    let code = units[index].to_int()
    if code == 0 {
      return Err(
        @errors.RosError::invalid_argument(
          "CDR wide strings must not contain NUL",
        ),
      )
    }
    if code >= 0xD800 && code <= 0xDBFF {
      if index + 1 >= length {
        return Err(
          @errors.RosError::invalid_data("invalid UTF-16 in CDR wide string"),
        )
      }
      let next = units[index + 1].to_int()
      if next < 0xDC00 || next > 0xDFFF {
        return Err(
          @errors.RosError::invalid_data("invalid UTF-16 in CDR wide string"),
        )
      }
      index += 2
    } else if code >= 0xDC00 && code <= 0xDFFF {
      return Err(
        @errors.RosError::invalid_data("invalid UTF-16 in CDR wide string"),
      )
    } else {
      index += 1
    }
  }
  Ok(())
}

///|
fn cdr_utf8_character_count(encoded : Bytes) -> Int32 {
  let mut count = 0
  for byte in encoded {
    if byte < 0x80 || byte > 0xBF {
      count += 1
    }
  }
  count
}
