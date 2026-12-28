///|
test "CDR reader round trips primitive values" {
  let writer = @cdr.Writer::new()
  writer.write_bool(true)
  writer.write_u8(0x7F)
  writer.write_i16(-1234)
  writer.write_u32(0x01020304U)
  writer.write_i64(-123456789L)
  writer.write_f32(1.5F)
  writer.write_f64(-2.5)
  let reader = match @cdr.Reader::from_bytes(writer.to_bytes()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(reader.read_bool(), Ok(true))
  assert_eq(reader.read_u8(), Ok(0x7F))
  assert_eq(reader.read_i16(), Ok(-1234))
  assert_eq(reader.read_u32(), Ok(0x01020304U))
  assert_eq(reader.read_i64(), Ok(-123456789L))
  assert_eq(reader.read_f32(), Ok(1.5F))
  assert_eq(reader.read_f64(), Ok(-2.5))
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR reader decodes big-endian primitive values" {
  let reader = @cdr.Reader::from_bytes(
    b"\x00\x00\x00\x00\x01\xFE\xFB\x2E\xD4\x31\x00\x00\xF8\xA4\x32\xEB\x01\x02\x03\x04\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\x01\x02\x03\x04\x05\x06\x07\x08\x3F\xC0\x00\x00\x00\x00\x00\x00\xC0\x04\x00\x00\x00\x00\x00\x00",
  ).unwrap()
  assert_eq(reader.read_bool(), Ok(true))
  assert_eq(reader.read_i8(), Ok(-2))
  assert_eq(reader.read_i16(), Ok(-1234))
  assert_eq(reader.read_u16(), Ok(54321U))
  assert_eq(reader.read_i32(), Ok(-123456789))
  assert_eq(reader.read_u32(), Ok(0x01020304U))
  assert_eq(reader.read_i64(), Ok(-1L))
  assert_eq(reader.read_u64(), Ok(0x0102030405060708UL))
  assert_eq(reader.read_f32(), Ok(1.5F))
  assert_eq(reader.read_f64(), Ok(-2.5))
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR reader decodes big-endian strings and byte sequences" {
  let reader = @cdr.Reader::from_bytes(
    b"\x00\x00\x00\x00\x00\x00\x00\x02x\x00\x00\x00\x00\x00\x00\x03\x01\x02\x03",
  ).unwrap()
  assert_eq(reader.read_string(), Ok("x"))
  assert_eq(reader.read_byte_sequence(), Ok(b"\x01\x02\x03"))
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR signed 8-bit and MoonBit-sized 16-bit helpers" {
  let writer = @cdr.Writer::new()
  writer.write_i8(-2)
  writer.write_i16_int(-1234)
  writer.write_u16_uint(54321U)
  let reader = match @cdr.Reader::from_bytes(writer.to_bytes()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(reader.read_i8(), Ok(-2))
  assert_eq(reader.read_i16(), Ok(-1234))
  assert_eq(reader.read_u16(), Ok(54321U))
}

///|
test "CDR reader copies byte arrays into mutable arrays" {
  let writer = @cdr.Writer::new()
  writer.write_byte_array(b"\x01\x02\x03")
  let reader = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_eq(reader.read_byte_array_to_array(3), Ok([1, 2, 3]))
  assert_eq(reader.remaining(), 0)

  let truncated = @cdr.Reader::from_bytes(b"\x00\x01\x00\x00\x01\x02").unwrap()
  assert_true(truncated.read_byte_array_to_array(3) is Err(_))
  assert_true(truncated.read_byte_array_to_array(-1) is Err(_))
}

///|
test "CDR reader round trips strings and sequences" {
  let writer = @cdr.Writer::new()
  writer.write_string("こんにちは")
  writer.write_byte_sequence(b"\x01\x02\x03")
  let reader = match @cdr.Reader::from_bytes(writer.to_bytes()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(reader.read_string(), Ok("こんにちは"))
  assert_eq(reader.read_byte_sequence(), Ok(b"\x01\x02\x03"))
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR reader decodes widened UTF-16 wide strings" {
  let reader = @cdr.Reader::from_bytes(
    b"\x00\x01\x00\x00\x04\x00\x00\x00\x41\x00\x00\x00\x2B\x73\x00\x00\x3D\xD8\x00\x00\x42\xDE\x00\x00",
  ).unwrap()
  assert_eq(reader.read_wstring(), Ok("A猫🙂"))
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR reader enforces bounded wide-string code-unit counts" {
  let writer = @cdr.Writer::new()
  writer.write_wstring("🙂").unwrap()
  let reader = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_true(reader.read_bounded_wstring(1) is Err(_))

  let reader = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_eq(reader.read_bounded_wstring(2), Ok("🙂"))
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR reader rejects malformed widened UTF-16 wide strings" {
  let high_surrogate = @cdr.Reader::from_bytes(
    b"\x00\x01\x00\x00\x01\x00\x00\x00\x00\xD8\x00\x00",
  ).unwrap()
  assert_true(high_surrogate.read_wstring() is Err(_))

  let nul_character = @cdr.Reader::from_bytes(
    b"\x00\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00",
  ).unwrap()
  assert_true(nul_character.read_wstring() is Err(_))
}

///|
test "CDR reader enforces bounded string character counts" {
  let writer = @cdr.Writer::new()
  writer.write_string("猫犬")
  let reader = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_true(reader.read_bounded_string(1) is Err(_))

  let reader = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_eq(reader.read_bounded_string(2), Ok("猫犬"))
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR reader accepts little-endian encapsulation options" {
  let reader = match
    @cdr.Reader::from_bytes(b"\x00\x01\x00\x01\x02\x00\x00\x00x\x00") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(reader.read_string(), Ok("x"))
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR reader rejects malformed payloads" {
  assert_true(@cdr.Reader::from_bytes(b"bad") is Err(_))
  assert_true(@cdr.Reader::from_bytes(b"\x00\x02\x00\x00") is Err(_))
  let reader = match @cdr.Reader::from_bytes(b"\x00\x01\x00\x00\x01") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_true(reader.read_u32() is Err(_))
  let padded = match @cdr.Reader::from_bytes(b"\x00\x01\x00\x00\x00") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_true(padded.remaining_is_zero_padding(4))
  assert_true(padded.remaining_is_zero_filled())
  let nonzero = match @cdr.Reader::from_bytes(b"\x00\x01\x00\x00\x01") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_false(nonzero.remaining_is_zero_padding(4))
  assert_false(nonzero.remaining_is_zero_filled())
  let long_padding = match
    @cdr.Reader::from_bytes(b"\x00\x01\x00\x00\x00\x00\x00\x00\x00") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_true(long_padding.remaining_is_zero_filled())
}

///|
test "CDR reader rejects overflowing sequence and string lengths" {
  let malformed_payload = Bytes::from_array([0, 1, 0, 0, 0xFC, 0xFF, 0xFF, 0x7F])
  let sequence_reader = @cdr.Reader::from_bytes(malformed_payload).unwrap()
  assert_true(sequence_reader.read_byte_sequence() is Err(_))

  let string_reader = @cdr.Reader::from_bytes(malformed_payload).unwrap()
  assert_true(string_reader.read_string() is Err(_))
}

///|
test "CDR errors expose structured kinds" {
  match @cdr.Reader::from_bytes(b"bad") {
    Err(error) => assert_eq(error.kind(), InvalidData)
    Ok(_) => fail("expected truncated CDR header to fail")
  }
  match @cdr.Reader::from_bytes(b"\x00\x02\x00\x00") {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) => fail("expected unsupported CDR encapsulation to fail")
  }
  let reader = @cdr.Reader::from_bytes(b"\x00\x01\x00\x00\x01").unwrap()
  match reader.read_u32() {
    Err(error) => assert_eq(error.kind(), InvalidData)
    Ok(_) => fail("expected truncated CDR value to fail")
  }
  let bounded = @cdr.Writer::new()
  match bounded.write_bounded_string("猫犬", 1) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected string bound to be enforced")
  }
  let negative = @cdr.Writer::new()
  match negative.write_bounded_string("x", -1) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("expected negative string bound to fail")
  }
}

///|
test "CDR reader reports its position and advances on success" {
  let writer = @cdr.Writer::new()
  writer.write_u32(7U)
  writer.write_string("hi")
  let reader = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_eq(reader.offset(), 4)
  assert_eq(reader.read_u32(), Ok(7U))
  assert_eq(reader.offset(), 8)
  assert_eq(reader.read_string(), Ok("hi"))
  assert_eq(reader.offset(), 15)
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR reader restores its position when a scalar read fails" {
  let truncated = @cdr.Reader::from_bytes(b"\x00\x01\x00\x00\x01").unwrap()
  assert_true(truncated.read_u32() is Err(_))
  assert_eq(truncated.offset(), 4)
  // The failed read consumed nothing, so the byte is still readable.
  assert_eq(truncated.read_u8(), Ok(b'\x01'))
  assert_eq(truncated.offset(), 5)

  let invalid_bool = @cdr.Reader::from_bytes(b"\x00\x01\x00\x00\x02").unwrap()
  assert_true(invalid_bool.read_bool() is Err(_))
  assert_eq(invalid_bool.offset(), 4)
  assert_eq(invalid_bool.read_u8(), Ok(b'\x02'))

  let unaligned = @cdr.Reader::from_bytes(b"\x00\x01\x00\x00\x01").unwrap()
  assert_eq(unaligned.read_u8(), Ok(b'\x01'))
  assert_true(unaligned.read_u64() is Err(_))
  assert_eq(unaligned.offset(), 5)
}

///|
test "CDR reader restores its position when a string read fails" {
  let zero_length = @cdr.Reader::from_bytes(b"\x00\x01\x00\x00\x00\x00\x00\x00").unwrap()
  assert_true(zero_length.read_string() is Err(_))
  assert_eq(zero_length.offset(), 4)

  let truncated = @cdr.Reader::from_bytes(b"\x00\x01\x00\x00\x05\x00\x00\x00ab").unwrap()
  assert_true(truncated.read_string() is Err(_))
  assert_eq(truncated.offset(), 4)

  let missing_nul = @cdr.Reader::from_bytes(
    b"\x00\x01\x00\x00\x02\x00\x00\x00ab",
  ).unwrap()
  assert_true(missing_nul.read_string() is Err(_))
  assert_eq(missing_nul.offset(), 4)

  let invalid_utf8 = @cdr.Reader::from_bytes(
    b"\x00\x01\x00\x00\x02\x00\x00\x00\xFF\x00",
  ).unwrap()
  assert_true(invalid_utf8.read_string() is Err(_))
  assert_eq(invalid_utf8.offset(), 4)

  let writer = @cdr.Writer::new()
  writer.write_string("猫犬")
  let over_bound = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_true(over_bound.read_bounded_string(1) is Err(_))
  assert_eq(over_bound.offset(), 4)
  // The bounded read can be retried with a bound that accepts the string.
  assert_eq(over_bound.read_bounded_string(2), Ok("猫犬"))
  assert_eq(over_bound.remaining(), 0)
}

///|
test "CDR reader restores its position when a sequence or wide string fails" {
  let truncated_sequence = @cdr.Reader::from_bytes(
    b"\x00\x01\x00\x00\x0A\x00\x00\x00\x01\x02",
  ).unwrap()
  assert_true(truncated_sequence.read_byte_sequence() is Err(_))
  assert_eq(truncated_sequence.offset(), 4)
  assert_true(truncated_sequence.read_u32_sequence() is Err(_))
  assert_eq(truncated_sequence.offset(), 4)

  let truncated_wide = @cdr.Reader::from_bytes(
    b"\x00\x01\x00\x00\x02\x00\x00\x00\x41\x00\x00\x00",
  ).unwrap()
  assert_true(truncated_wide.read_wstring() is Err(_))
  assert_eq(truncated_wide.offset(), 4)

  let unpaired_wide = @cdr.Reader::from_bytes(
    b"\x00\x01\x00\x00\x01\x00\x00\x00\x00\xD8\x00\x00",
  ).unwrap()
  assert_true(unpaired_wide.read_wstring() is Err(_))
  assert_eq(unpaired_wide.offset(), 4)

  let writer = @cdr.Writer::new()
  writer.write_wstring("🙂").unwrap()
  let over_bound = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_true(over_bound.read_bounded_wstring(1) is Err(_))
  assert_eq(over_bound.offset(), 4)
  assert_eq(over_bound.read_bounded_wstring(2), Ok("🙂"))
}

///|
test "CDR reader reads a payload that is a view into a larger buffer" {
  let buffer = @cdr.Writer::new()
  buffer.write_u32(1U)
  let prefix = buffer.to_bytes()
  let payload = @cdr.Writer::new()
  payload.write_u32(42U)
  let encoded = payload.to_bytes()
  let combined = Buffer()
  combined.write_bytesview(prefix.exact_view())
  combined.write_bytesview(encoded.exact_view())
  let all = combined.to_bytes()
  let view = all.exact_view(start=prefix.length(), end=all.length())
  let reader = @cdr.Reader::from_view(view).unwrap()
  assert_eq(reader.offset(), 4)
  assert_eq(reader.read_u32(), Ok(42U))
  assert_eq(reader.remaining(), 0)
}
