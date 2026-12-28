///|
pub const CDR_BE : UInt16 = 0x0000

///|
/// A cursor over one CDR payload, including its 4-byte encapsulation header.
///
/// The reader keeps the `BytesView` it was built from instead of copying the
/// payload, so a large payload is never duplicated by the reader itself.
///
/// # Position contract
///
/// `offset` counts the bytes consumed from the start of the payload, so it is
/// `ENCAPSULATION_LENGTH` right after construction. Every read method is
/// transactional:
///
/// - On `Ok`, the position is just past the decoded value, including any
///   alignment padding before it.
/// - On `Err`, the position is exactly what it was before the call. A failed
///   read consumes no bytes, so a caller can retry, skip the field, or resume
///   from the reported `Reader::offset` with full knowledge of where the
///   payload stopped making sense.
pub struct Reader {
  priv bytes : BytesView
  priv mut offset : Int32
  priv little_endian : Bool
}

///|
/// Build a reader over a complete CDR payload. The payload must start with a
/// 4-byte `CDR_BE` or `CDR_LE` encapsulation header.
pub fn Reader::from_bytes(bytes : Bytes) -> Result[Reader, @errors.RosError] {
  Reader::from_view(bytes.exact_view())
}

///|
/// Like `Reader::from_bytes`, but over a view, so a payload that already lives
/// in a larger buffer is not copied. The reader borrows the bytes behind
/// `bytes` for as long as it is alive.
pub fn Reader::from_view(bytes : BytesView) -> Result[Reader, @errors.RosError] {
  if bytes.length() < ENCAPSULATION_LENGTH {
    return Err(
      @errors.RosError::invalid_data(
        "a CDR payload must contain a 4-byte encapsulation header",
      ),
    )
  }
  // The final two bytes are encapsulation options. Cyclone DDS sets one of
  // these option bits for otherwise ordinary little-endian CDR payloads.
  if bytes[0] != 0 || (bytes[1] != 0 && bytes[1] != 1) {
    return Err(
      @errors.RosError::unsupported(
        "only CDR_BE and CDR_LE encapsulations are supported",
      ),
    )
  }
  Ok({ bytes, offset: ENCAPSULATION_LENGTH, little_endian: bytes[1] == 1, })
}

///|
/// Bytes consumed from the start of the payload, including the encapsulation
/// header. See the `Reader` position contract for how it moves on success and
/// failure.
pub fn Reader::offset(self : Reader) -> Int32 {
  self.offset
}

///|
/// Restore the position of a failed read and return the error unchanged.
fn[T] Reader::fail(
  self : Reader,
  saved : Int32,
  error : @errors.RosError,
) -> Result[T, @errors.RosError] {
  self.offset = saved
  Err(error)
}

///|
#inline
fn cdr_reader_read_u16(
  input : BytesView,
  offset : Int32,
  little_endian : Bool,
) -> UInt32 {
  if little_endian {
    input.unsafe_read_uint16_le(offset).to_uint()
  } else {
    input.unsafe_read_uint16_be(offset).to_uint()
  }
}

///|
#inline
fn cdr_reader_read_u32(
  input : BytesView,
  offset : Int32,
  little_endian : Bool,
) -> UInt32 {
  if little_endian {
    input.unsafe_read_uint32_le(offset)
  } else {
    input.unsafe_read_uint32_be(offset)
  }
}

///|
#inline
fn cdr_reader_read_u64(
  input : BytesView,
  offset : Int32,
  little_endian : Bool,
) -> UInt64 {
  if little_endian {
    input.unsafe_read_uint64_le(offset)
  } else {
    input.unsafe_read_uint64_be(offset)
  }
}

///|
pub fn Reader::remaining(self : Reader) -> Int32 {
  self.bytes.length() - self.offset
}

///|
pub fn Reader::remaining_is_zero_padding(
  self : Reader,
  alignment : Int32,
) -> Bool {
  let remaining = self.remaining()
  if alignment <= 0 || remaining >= alignment {
    return remaining == 0
  }
  @padding.is_zero_filled_view(self.bytes, self.offset, self.offset + remaining)
}

///|
pub fn Reader::remaining_is_zero_filled(self : Reader) -> Bool {
  let remaining = self.remaining()
  if remaining < 0 {
    return false
  }
  if remaining == 0 {
    return true
  }
  @padding.is_zero_filled_view(self.bytes, self.offset, self.offset + remaining)
}

///|
#inline
fn Reader::aligned_offset(self : Reader, alignment : Int32) -> Int32 {
  let remainder = (self.offset - ENCAPSULATION_LENGTH) % alignment
  self.offset + (if remainder == 0 { 0 } else { alignment - remainder })
}

///|
pub fn Reader::read_u8(self : Reader) -> Result[Byte, @errors.RosError] {
  let offset = self.offset
  if offset >= self.bytes.length() {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = offset + 1
  Ok(self.bytes[offset])
}

///|
pub fn Reader::read_i8(self : Reader) -> Result[Int32, @errors.RosError] {
  let offset = self.offset
  if offset >= self.bytes.length() {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = offset + 1
  let raw = self.bytes[offset].to_int()
  Ok(if raw >= 128 { raw - 256 } else { raw })
}

///|
pub fn Reader::read_bool(self : Reader) -> Result[Bool, @errors.RosError] {
  let saved = self.offset
  if saved >= self.bytes.length() {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = saved + 1
  match self.bytes[saved] {
    0 => Ok(false)
    1 => Ok(true)
    _ => self.fail(saved, @errors.RosError::invalid_data("invalid CDR boolean"))
  }
}

///|
pub fn Reader::read_i16(self : Reader) -> Result[Int32, @errors.RosError] {
  let start = self.aligned_offset(2)
  if start > self.bytes.length() - 2 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 2
  let raw = cdr_reader_read_u16(self.bytes, start, self.little_endian).reinterpret_as_int()
  Ok(if raw >= 32768 { raw - 65536 } else { raw })
}

///|
pub fn Reader::read_u16(self : Reader) -> Result[UInt32, @errors.RosError] {
  let start = self.aligned_offset(2)
  if start > self.bytes.length() - 2 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 2
  Ok(cdr_reader_read_u16(self.bytes, start, self.little_endian))
}

///|
pub fn Reader::read_i32(self : Reader) -> Result[Int32, @errors.RosError] {
  let start = self.aligned_offset(4)
  if start > self.bytes.length() - 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 4
  Ok(
    cdr_reader_read_u32(self.bytes, start, self.little_endian).reinterpret_as_int(),
  )
}

///|
pub fn Reader::read_u32(self : Reader) -> Result[UInt32, @errors.RosError] {
  let start = self.aligned_offset(4)
  if start > self.bytes.length() - 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 4
  Ok(cdr_reader_read_u32(self.bytes, start, self.little_endian))
}

///|
pub fn Reader::read_i64(self : Reader) -> Result[Int64, @errors.RosError] {
  let start = self.aligned_offset(8)
  if start > self.bytes.length() - 8 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 8
  Ok(
    cdr_reader_read_u64(self.bytes, start, self.little_endian).reinterpret_as_int64(),
  )
}

///|
pub fn Reader::read_u64(self : Reader) -> Result[UInt64, @errors.RosError] {
  let start = self.aligned_offset(8)
  if start > self.bytes.length() - 8 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 8
  Ok(cdr_reader_read_u64(self.bytes, start, self.little_endian))
}

///|
pub fn Reader::read_f32(self : Reader) -> Result[Float, @errors.RosError] {
  let start = self.aligned_offset(4)
  if start > self.bytes.length() - 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 4
  Ok(
    Float::reinterpret_from_uint(
      cdr_reader_read_u32(self.bytes, start, self.little_endian),
    ),
  )
}

///|
pub fn Reader::read_f64(self : Reader) -> Result[Double, @errors.RosError] {
  let start = self.aligned_offset(8)
  if start > self.bytes.length() - 8 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 8
  Ok(
    cdr_reader_read_u64(self.bytes, start, self.little_endian).reinterpret_as_double(),
  )
}

///|
pub fn Reader::read_byte_array(
  self : Reader,
  length : Int32,
) -> Result[Bytes, @errors.RosError] {
  if length < 0 || length > self.bytes.length() - self.offset {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  let start = self.offset
  self.offset = start + length
  Ok(self.bytes.unsafe_view(start~, end=start + length).to_owned())
}

///|
pub fn Reader::read_byte_array_to_array(
  self : Reader,
  length : Int32,
) -> Result[Array[Byte], @errors.RosError] {
  if length < 0 || length > self.bytes.length() - self.offset {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  let start = self.offset
  self.offset = start + length
  Ok(self.bytes.unsafe_view(start~, end=start + length).to_array())
}

///|
pub fn Reader::read_byte_sequence(
  self : Reader,
) -> Result[Bytes, @errors.RosError] {
  let saved = self.offset
  let start = self.aligned_offset(4)
  if start > self.bytes.length() - 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 4
  let length = cdr_reader_read_u32(self.bytes, start, self.little_endian).reinterpret_as_int()
  match self.read_byte_array(length) {
    Ok(value) => Ok(value)
    Err(message) => self.fail(saved, message)
  }
}

///|
/// Remove the terminating NUL byte.
pub fn Reader::read_string(self : Reader) -> Result[String, @errors.RosError] {
  let saved = self.offset
  let start = self.aligned_offset(4)
  if start > self.bytes.length() - 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 4
  let length = cdr_reader_read_u32(self.bytes, start, self.little_endian).reinterpret_as_int()
  if length <= 0 {
    return self.fail(
      saved,
      @errors.RosError::invalid_data(
        "a CDR string length must include a terminating NUL",
      ),
    )
  }
  if length > self.bytes.length() - self.offset {
    return self.fail(
      saved,
      @errors.RosError::invalid_data("truncated CDR payload"),
    )
  }
  let encoded_start = self.offset
  self.offset = encoded_start + length
  if self.bytes[encoded_start + length - 1] != 0 {
    return self.fail(
      saved,
      @errors.RosError::invalid_data("a CDR string must end with NUL"),
    )
  }
  let encoded = self.bytes.unsafe_view(
    start=encoded_start,
    end=encoded_start + length - 1,
  )
  let decoded = @utf8.decode(encoded) catch {
    _ =>
      return self.fail(
        saved,
        @errors.RosError::invalid_data("invalid UTF-8 in CDR string"),
      )
  }
  Ok(decoded)
}

///|
/// The bound counts UTF-8 characters. A string over the bound fails without
/// consuming it, so the reader position is unchanged.
pub fn Reader::read_bounded_string(
  self : Reader,
  maximum_length : Int32,
) -> Result[String, @errors.RosError] {
  if maximum_length < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "a CDR string bound must not be negative",
      ),
    )
  }
  let saved = self.offset
  let value = match self.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if value.char_length() > maximum_length {
    return self.fail(
      saved,
      @errors.RosError::capacity_exceeded(
        "CDR string exceeds its character bound",
      ),
    )
  }
  Ok(value)
}

///|
/// ROS wide strings are UTF-16 code units widened to 32-bit CDR wchar.
pub fn Reader::read_wstring(self : Reader) -> Result[String, @errors.RosError] {
  let saved = self.offset
  let start = self.aligned_offset(4)
  if start > self.bytes.length() - 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 4
  let length = cdr_reader_read_u32(self.bytes, start, self.little_endian).reinterpret_as_int()
  if length < 0 || length > self.remaining() / 4 {
    return self.fail(
      saved,
      @errors.RosError::invalid_data("a CDR wide string is truncated"),
    )
  }
  let encoded : Array[Byte] = []
  encoded.reserve_capacity(length)
  let mut index = 0
  while index < length {
    let first = match self.read_u32() {
      Ok(value) if value <= 0xFFFFU => value.reinterpret_as_int()
      Ok(_) =>
        return self.fail(
          saved,
          @errors.RosError::invalid_data(
            "CDR wide string contains a non-UTF-16 code unit",
          ),
        )
      Err(message) => return self.fail(saved, message)
    }
    if first == 0 {
      return self.fail(
        saved,
        @errors.RosError::invalid_argument(
          "CDR wide strings must not contain NUL",
        ),
      )
    }
    let codepoint = if first >= 0xD800 && first <= 0xDBFF {
      if index + 1 >= length {
        return self.fail(
          saved,
          @errors.RosError::invalid_data(
            "CDR wide string contains an incomplete surrogate pair",
          ),
        )
      }
      let second = match self.read_u32() {
        Ok(value) if value <= 0xFFFFU => value.reinterpret_as_int()
        Ok(_) =>
          return self.fail(
            saved,
            @errors.RosError::invalid_data(
              "CDR wide string contains a non-UTF-16 code unit",
            ),
          )
        Err(message) => return self.fail(saved, message)
      }
      if second < 0xDC00 || second > 0xDFFF {
        return self.fail(
          saved,
          @errors.RosError::invalid_data(
            "CDR wide string contains an invalid surrogate pair",
          ),
        )
      }
      index += 1
      0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
    } else if first >= 0xDC00 && first <= 0xDFFF {
      return self.fail(
        saved,
        @errors.RosError::invalid_data(
          "CDR wide string contains an unpaired low surrogate",
        ),
      )
    } else {
      first
    }
    cdr_append_utf8_codepoint(encoded, codepoint)
    index += 1
  }
  let decoded = @utf8.decode(Bytes::from_array(encoded)) catch {
    _ =>
      return self.fail(
        saved,
        @errors.RosError::invalid_data("invalid UTF-16 in CDR wide string"),
      )
  }
  Ok(decoded)
}

///|
/// The bound counts UTF-16 code units. A wide string over the bound fails
/// without consuming it, so the reader position is unchanged.
pub fn Reader::read_bounded_wstring(
  self : Reader,
  maximum_length : Int32,
) -> Result[String, @errors.RosError] {
  if maximum_length < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "a CDR wide-string bound must not be negative",
      ),
    )
  }
  let saved = self.offset
  let value = match self.read_wstring() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if value.length() > maximum_length {
    return self.fail(
      saved,
      @errors.RosError::capacity_exceeded(
        "CDR wide string exceeds its code-unit bound",
      ),
    )
  }
  Ok(value)
}

///|
fn cdr_append_utf8_codepoint(output : Array[Byte], codepoint : Int32) -> Unit {
  if codepoint <= 0x7F {
    output.push(codepoint.to_byte())
  } else if codepoint <= 0x7FF {
    output.push((0xC0 | (codepoint >> 6)).to_byte())
    output.push((0x80 | (codepoint & 0x3F)).to_byte())
  } else if codepoint <= 0xFFFF {
    output.push((0xE0 | (codepoint >> 12)).to_byte())
    output.push((0x80 | ((codepoint >> 6) & 0x3F)).to_byte())
    output.push((0x80 | (codepoint & 0x3F)).to_byte())
  } else {
    output.push((0xF0 | (codepoint >> 18)).to_byte())
    output.push((0x80 | ((codepoint >> 12) & 0x3F)).to_byte())
    output.push((0x80 | ((codepoint >> 6) & 0x3F)).to_byte())
    output.push((0x80 | (codepoint & 0x3F)).to_byte())
  }
}
