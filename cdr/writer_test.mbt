///|
test "CDR writer writes encapsulation and aligned integers" {
  let writer = @cdr.Writer::new()
  writer.write_u8(0x7F)
  writer.write_u32(0x01020304U)
  assert_eq(
    writer.to_bytes().unwrap(),
    b"\x00\x01\x00\x00\x7F\x00\x00\x00\x04\x03\x02\x01",
  )
}

///|
test "CDR writer writes floating point values" {
  let writer = @cdr.Writer::new()
  writer.write_f32(1.0F)
  writer.write_f64(1.0)
  assert_eq(
    writer.to_bytes().unwrap(),
    b"\x00\x01\x00\x00\x00\x00\x80\x3F\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xF0\x3F",
  )
}

///|
test "CDR aligns aggregate fields after the encapsulation header" {
  let writer = @cdr.Writer::new()
  writer.write_i64(2L)
  writer.write_i64(3L)
  assert_eq(
    writer.to_bytes().unwrap(),
    b"\x00\x01\x00\x00\x02\x00\x00\x00\x00\x00\x00\x00\x03\x00\x00\x00\x00\x00\x00\x00",
  )
}

///|
test "CDR writer writes strings and byte sequences" {
  let writer = @cdr.Writer::new()
  writer.write_string("hi")
  writer.write_byte_sequence(b"\x01\x02\x03")
  assert_eq(
    writer.to_bytes().unwrap(),
    b"\x00\x01\x00\x00\x03\x00\x00\x00hi\x00\x00\x03\x00\x00\x00\x01\x02\x03",
  )
}

///|
test "CDR writer accepts non-ASCII UTF-8 strings" {
  let writer = @cdr.Writer::new()
  writer.write_string("こんにちは")
  assert_eq(
    writer.to_bytes().unwrap(),
    b"\x00\x01\x00\x00\x10\x00\x00\x00こんにちは\x00",
  )
}

///|
test "CDR writer widens UTF-16 wide-string code units to CDR wchar" {
  let writer = @cdr.Writer::new()
  assert_eq(writer.write_wstring("A猫🙂"), Ok(()))
  assert_eq(
    writer.to_bytes().unwrap(),
    b"\x00\x01\x00\x00\x04\x00\x00\x00\x41\x00\x00\x00\x2B\x73\x00\x00\x3D\xD8\x00\x00\x42\xDE\x00\x00",
  )
}

///|
test "CDR writer enforces bounded wide-string code-unit counts" {
  let writer = @cdr.Writer::new()
  assert_eq(writer.write_bounded_wstring("🙂", 2), Ok(()))
  let before = writer.to_bytes().unwrap()
  assert_true(writer.write_bounded_wstring("🙂", 1) is Err(_))
  assert_eq(writer.to_bytes().unwrap(), before)
  assert_true(writer.write_wstring("\u0000") is Err(_))
}

///|
test "CDR writer enforces bounded string character counts" {
  let writer = @cdr.Writer::new()
  assert_eq(writer.write_bounded_string("猫", 1), Ok(()))
  let before = writer.to_bytes().unwrap()
  assert_true(writer.write_bounded_string("猫犬", 1) is Err(_))
  assert_eq(writer.to_bytes().unwrap(), before)
}

///|
test "CDR writer aligns to arbitrary byte boundaries" {
  let writer = @cdr.Writer::new()
  writer.write_u8(1)
  writer.align_to(16)
  writer.write_u8(2)
  let bytes = writer.to_bytes().unwrap()
  assert_eq(bytes.length(), 21)
  assert_eq(bytes[4], 1)
  assert_eq(bytes[20], 2)
  for index in 5..<20 {
    assert_eq(bytes[index], 0)
  }
}

///|
test "CDR writer mixes byte array views and scalar fields in order" {
  let data : ReadOnlyArray[Byte] = [b'\x01', b'\x02', b'\x03']
  let writer = @cdr.Writer::new()
  writer.write_u8(9)
  writer.write_byte_array_view(data)
  writer.write_u32(0x01020304U)
  writer.write_byte_sequence_view(data)
  writer.write_u8(7)
  assert_eq(
    writer.to_bytes().unwrap(),
    b"\x00\x01\x00\x00\x09\x01\x02\x03\x04\x03\x02\x01\x03\x00\x00\x00\x01\x02\x03\x07",
  )
}

///|
test "CDR writer copies byte array views immediately" {
  let small : Array[Byte] = Array::make(16, b'\x01')
  let writer = @cdr.Writer::new()
  writer.write_byte_array_view(small)
  small[0] = b'\x02'
  assert_eq(writer.to_bytes().unwrap()[4], b'\x01')

  let large : Array[Byte] = Array::make(1024, b'\x03')
  let large_writer = @cdr.Writer::new()
  large_writer.write_byte_array_view(large)
  large[0] = b'\x04'
  assert_eq(large_writer.to_bytes().unwrap()[4], b'\x03')
}

///|
test "CDR writer aligns after empty byte array views" {
  let empty : Array[Byte] = []
  let writer = @cdr.Writer::new()
  writer.write_u8(1)
  writer.write_byte_array_view(empty)
  writer.write_u32(0x01020304U)
  assert_eq(
    writer.to_bytes().unwrap(),
    b"\x00\x01\x00\x00\x01\x00\x00\x00\x04\x03\x02\x01",
  )

  let sequence_writer = @cdr.Writer::new()
  sequence_writer.write_u8(1)
  sequence_writer.write_byte_sequence_view(empty)
  sequence_writer.write_u32(0x01020304U)
  assert_eq(
    sequence_writer.to_bytes().unwrap(),
    b"\x00\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x04\x03\x02\x01",
  )
}

///|
test "CDR writer with_capacity deferred path serializes byte arrays" {
  let payload = Bytes::makei(4096, fn(index) { (index % 251).to_byte() })
  let writer = @cdr.Writer::with_capacity(65536)
  writer.write_u32(0x11223344U)
  writer.write_byte_array(payload)
  writer.write_u16(0x5566)
  let bytes = writer.to_bytes().unwrap()
  assert_eq(bytes.length(), 4106)
  assert_eq(bytes[4], 0x44)
  assert_eq(bytes[5], 0x33)
  assert_eq(bytes[6], 0x22)
  assert_eq(bytes[7], 0x11)
  for index in 0..<4096 {
    assert_eq(bytes[8 + index], payload[index])
  }
  assert_eq(bytes[4104], 0x66)
  assert_eq(bytes[4105], 0x55)
}

///|
test "CDR writer writes large strings before following fields" {
  let text = "x".repeat(2048)
  let writer = @cdr.Writer::with_capacity(65536)
  writer.write_string(text)
  writer.write_u32(0x01020304U)
  let bytes = writer.to_bytes().unwrap()
  assert_eq(bytes.length(), 2064)
  assert_eq(bytes[4], 0x01)
  assert_eq(bytes[5], 0x08)
  assert_eq(bytes[8], b'x')
  assert_eq(bytes[2055], b'x')
  assert_eq(bytes[2056], 0)
  assert_eq(bytes[2057], 0)
  assert_eq(bytes[2059], 0)
  assert_eq(bytes[2060], 0x04)
  assert_eq(bytes[2063], 0x01)
}

///|
#trust_unsafe
test "CDR writer rejects lone UTF-16 surrogates" {
  let leading = String::from_array([(0xD800).unsafe_to_char()])
  let trailing = String::from_array([(0xDC00).unsafe_to_char()])
  let writer = @cdr.Writer::new()
  match writer.write_wstring(leading) {
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(
        error.to_string().contains("invalid UTF-16 in CDR wide string"),
      )
    }
    Ok(_) => fail("expected lone leading surrogate to be rejected")
  }
  assert_eq(writer.to_bytes().unwrap(), b"\x00\x01\x00\x00")
  match writer.write_bounded_wstring(trailing, 2) {
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(
        error.to_string().contains("invalid UTF-16 in CDR wide string"),
      )
    }
    Ok(_) => fail("expected lone trailing surrogate to be rejected")
  }
  assert_eq(writer.to_bytes().unwrap(), b"\x00\x01\x00\x00")
}

///|
test "CDR writer keeps large byte payloads without copying them" {
  let payload = Bytes::make(4096, b'\x2A')
  let writer = @cdr.Writer::with_capacity(8192)
  writer.write_u32(7U)
  writer.write_byte_array(payload)
  writer.write_u32(8U)
  let encoded = writer.to_bytes().unwrap()
  assert_eq(encoded.length(), 4 + 4 + 4096 + 4)
  assert_eq(encoded[4:8], b"\x07\x00\x00\x00")
  assert_eq(encoded[8:8 + 4096], payload)
  assert_eq(encoded[8 + 4096:], b"\x08\x00\x00\x00")
  writer.write_u32(9U)
  assert_eq(writer.length(), 4 + 4 + 4096 + 4 + 4)
  assert_eq(
    writer.to_bytes().unwrap()[8 + 4096:],
    b"\x08\x00\x00\x00\x09\x00\x00\x00",
  )
}

///|
test "CDR writer keeps large strings and views across chunks" {
  let text = "a".repeat(2048)
  let writer = @cdr.Writer::new()
  writer.write_u32(1U)
  writer.write_string(text)
  writer.write_u32(2U)
  let bytes = writer.to_bytes().unwrap()
  let expected = @cdr.Writer::new()
  expected.write_u32(1U)
  expected.write_string(text)
  expected.write_u32(2U)
  assert_eq(bytes, expected.to_bytes().unwrap())

  let values : Array[Byte] = Array::make(2048, b'\x11')
  let writer = @cdr.Writer::new()
  writer.write_u32(1U)
  writer.write_byte_sequence_view(values)
  writer.write_u32(2U)
  let reader = @cdr.Reader::from_bytes(writer.to_bytes().unwrap()).unwrap()
  assert_eq(reader.read_u32(), Ok(1U))
  assert_eq(reader.read_byte_sequence(), Ok(Bytes::make(2048, b'\x11')))
  assert_eq(reader.read_u32(), Ok(2U))
}
