///|
test "CDR numeric arrays round trip" {
  let writer = @cdr.Writer::new()
  writer.write_u8(7)
  writer.write_f64_array([1.5, -2.25, 3.0])
  writer.write_f32_array([0.5F, -1.25F])
  writer.write_i32_array([-1, 2, -3])
  writer.write_u32_array([4U, 5U, 6U])
  writer.write_f64_sequence([7.5, 8.5])
  writer.write_f32_sequence([9.5F])
  writer.write_i32_sequence([10, 11])
  writer.write_u32_sequence([12U, 13U])
  let reader = @cdr.Reader::from_bytes(writer.to_bytes().unwrap()).unwrap()
  assert_eq(reader.read_u8().unwrap(), 7)
  assert_eq(reader.read_f64_array(3).unwrap(), [1.5, -2.25, 3.0])
  assert_eq(reader.read_f32_array(2).unwrap(), [0.5F, -1.25F])
  assert_eq(reader.read_i32_array(3).unwrap(), [-1, 2, -3])
  assert_eq(reader.read_u32_array(3).unwrap(), [4U, 5U, 6U])
  assert_eq(reader.read_f64_sequence().unwrap(), [7.5, 8.5])
  assert_eq(reader.read_f32_sequence().unwrap(), [9.5F])
  assert_eq(reader.read_i32_sequence().unwrap(), [10, 11])
  assert_eq(reader.read_u32_sequence().unwrap(), [12U, 13U])
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR numeric arrays decode big-endian payloads" {
  let payload = Bytes::from_array([
    0, 0, 0, 0, 0x3F, 0xF8, 0, 0, 0, 0, 0, 0, 0xC0, 0x02, 0, 0, 0, 0, 0, 0, 0x3F,
    0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0, 0, 2, 0, 0, 0, 4, 1, 2, 3, 4,
  ])
  let reader = @cdr.Reader::from_bytes(payload).unwrap()
  assert_eq(reader.read_f64_array(2).unwrap(), [1.5, -2.25])
  assert_eq(reader.read_f32_array(1).unwrap(), [0.5F])
  assert_eq(reader.read_i32_array(2).unwrap(), [-1, 2])
  assert_eq(reader.read_u32_array(2).unwrap(), [4U, 0x01020304U])
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR numeric arrays reject truncated or negative lengths" {
  let writer = @cdr.Writer::new()
  writer.write_f64_array([1.0, 2.0])
  let reader = @cdr.Reader::from_bytes(writer.to_bytes().unwrap()).unwrap()
  assert_true(reader.read_f64_array(3) is Err(_))

  let negative = @cdr.Reader::from_bytes(writer.to_bytes().unwrap()).unwrap()
  assert_true(negative.read_f64_array(-1) is Err(_))

  let writer = @cdr.Writer::new()
  writer.write_u32(3U)
  writer.write_f64_array([1.0, 2.0])
  let truncated = @cdr.Reader::from_bytes(writer.to_bytes().unwrap()).unwrap()
  assert_true(truncated.read_f64_sequence() is Err(_))
}

///|
fn assert_cdr_bytes_at(
  bytes : Bytes,
  offset : Int32,
  expected : Bytes,
) -> Unit raise {
  for index in 0..<expected.length() {
    assert_eq(bytes[offset + index], expected[index])
  }
}

///|
test "CDR numeric arrays round trip at bulk threshold" {
  let small_f64 = Array::makei(31, fn(i) { i.to_double() - 15.0 })
  let large_f64 = Array::makei(32, fn(i) { i.to_double() - 16.0 })
  let small_f32 = Array::makei(31, fn(i) { Float::from_int(i - 15) })
  let large_f32 = Array::makei(32, fn(i) { Float::from_int(i - 16) })
  let small_i32 = Array::makei(31, fn(i) { i - 15 })
  let large_i32 = Array::makei(32, fn(i) { i - 16 })
  let small_u32 = Array::makei(31, fn(i) { i.reinterpret_as_uint() })
  let large_u32 = Array::makei(32, fn(i) { (i + 1).reinterpret_as_uint() })
  let writer = @cdr.Writer::new()
  writer.write_f64_array(small_f64)
  writer.write_f64_array(large_f64)
  writer.write_f32_array(small_f32)
  writer.write_f32_array(large_f32)
  writer.write_i32_array(small_i32)
  writer.write_i32_array(large_i32)
  writer.write_u32_array(small_u32)
  writer.write_u32_array(large_u32)
  let reader = @cdr.Reader::from_bytes(writer.to_bytes().unwrap()).unwrap()
  assert_eq(reader.read_f64_array(31).unwrap(), small_f64)
  assert_eq(reader.read_f64_array(32).unwrap(), large_f64)
  assert_eq(reader.read_f32_array(31).unwrap(), small_f32)
  assert_eq(reader.read_f32_array(32).unwrap(), large_f32)
  assert_eq(reader.read_i32_array(31).unwrap(), small_i32)
  assert_eq(reader.read_i32_array(32).unwrap(), large_i32)
  assert_eq(reader.read_u32_array(31).unwrap(), small_u32)
  assert_eq(reader.read_u32_array(32).unwrap(), large_u32)
  assert_eq(reader.remaining(), 0)
}

///|
test "CDR numeric array bulk writers encode little-endian bytes" {
  let f64_values = Array::make(32, 1.5)
  f64_values[1] = -2.25
  let f32_values = Array::make(32, -1.25F)
  f32_values[1] = 0.5F
  let i32_values = Array::makei(32, fn(i) {
    if i == 0 {
      -1
    } else if i == 1 {
      0x01020304
    } else {
      i - 16
    }
  })
  let u32_values = Array::makei(32, fn(i) {
    if i == 0 {
      0xFFFFFFFFU
    } else if i == 1 {
      0x01020304U
    } else {
      i.reinterpret_as_uint()
    }
  })
  let writer = @cdr.Writer::new()
  writer.write_f64_array(f64_values)
  writer.write_f32_array(f32_values)
  writer.write_i32_array(i32_values)
  writer.write_u32_array(u32_values)
  let bytes = writer.to_bytes().unwrap()
  assert_eq(bytes.length(), 4 + 32 * 8 + 32 * 4 * 3)
  assert_cdr_bytes_at(bytes, 4, b"\x00\x00\x00\x00\x00\x00\xF8\x3F")
  assert_cdr_bytes_at(bytes, 12, b"\x00\x00\x00\x00\x00\x00\x02\xC0")
  let f32_offset = 4 + 32 * 8
  assert_cdr_bytes_at(bytes, f32_offset, b"\x00\x00\xA0\xBF")
  assert_cdr_bytes_at(bytes, f32_offset + 4, b"\x00\x00\x00\x3F")
  let i32_offset = f32_offset + 32 * 4
  assert_cdr_bytes_at(bytes, i32_offset, b"\xFF\xFF\xFF\xFF")
  assert_cdr_bytes_at(bytes, i32_offset + 4, b"\x04\x03\x02\x01")
  let u32_offset = i32_offset + 32 * 4
  assert_cdr_bytes_at(bytes, u32_offset, b"\xFF\xFF\xFF\xFF")
  assert_cdr_bytes_at(bytes, u32_offset + 4, b"\x04\x03\x02\x01")
}
