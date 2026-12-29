///|
fn sink_collecting(chunks : Array[Bytes]) -> @cdr.WriterSink {
  fn(view : BytesView) -> Result[Unit, @errors.RosError] {
    chunks.push(view.to_owned())
    Ok(())
  }
}

///|
fn concat_chunks(chunks : Array[Bytes]) -> Bytes {
  let mut total = 0
  for chunk in chunks {
    total += chunk.length()
  }
  if total == 0 {
    return b""
  }
  let output = FixedArray::make(total, b'\x00')
  let mut offset = 0
  for chunk in chunks {
    output.blit_from_bytesview(offset, chunk.exact_view())
    offset += chunk.length()
  }
  Bytes::from_array(output.unsafe_view(start=0, end=total))
}

///|
fn write_mixed_payload(writer : @cdr.Writer) -> Result[Unit, @errors.RosError] {
  writer.write_bool(true)
  writer.write_i8(-3)
  writer.write_i16(-1234)
  writer.write_u16(0x1234)
  writer.write_i32(-123456)
  writer.write_u32(0xDEADBEEFU)
  writer.write_i64(-9876543210L)
  writer.write_u64(0x0123456789ABCDEFUL)
  writer.write_f32(1.5F)
  writer.write_f64(-2.25)
  writer.write_string("hello こんにちは")
  writer.write_byte_sequence(b"\x01\x02\x03")
  writer.write_byte_array(Bytes::make(3000, b'\x07'))
  writer.write_byte_array_view(Array::make(300, b'\x05'))
  writer.write_i32_array(Array::makei(40, fn(i) { i - 20 }))
  writer.write_f32_sequence(Array::makei(40, fn(i) { Float::from_int(i) }))
  writer.write_f64_array(Array::makei(40, fn(i) { i.to_double() }))
  writer.write_u32_sequence(
    Array::makei(40, fn(i) { (i + 1).reinterpret_as_uint() }),
  )
  if writer.write_wstring("A猫🙂") is Err(message) {
    return Err(message)
  }
  if writer.write_bounded_string("bounded", 16) is Err(message) {
    return Err(message)
  }
  if writer.write_bounded_wstring("wide", 8) is Err(message) {
    return Err(message)
  }
  writer.align_to(16)
  writer.write_u8(0x7F)
  writer.write_string("tail")
  Ok(())
}

///|
fn write_boundary_payload(
  writer : @cdr.Writer,
  size : Int32,
) -> Result[Unit, @errors.RosError] {
  let payload = Bytes::makei(size, fn(i) { (i % 251).to_byte() })
  let text = "a".repeat(size)
  let view : Array[Byte] = Array::makei(size, fn(i) { (i % 253).to_byte() })
  let count = size % 40
  let i32_values = Array::makei(count, fn(i) { i - 10 })
  let u32_values = Array::makei(count, fn(i) { (i + 1).reinterpret_as_uint() })
  let f32_values = Array::makei(count, fn(i) { Float::from_int(i) })
  let f64_values = Array::makei(count, fn(i) { i.to_double() })
  let wide = "猫".repeat(size % 20)
  writer.write_u8(1)
  writer.write_byte_array(payload)
  writer.write_string(text)
  writer.write_byte_sequence(payload)
  writer.write_byte_array_view(view)
  writer.write_byte_sequence_view(view)
  writer.write_i32_array(i32_values)
  writer.write_i32_sequence(i32_values)
  writer.write_u32_array(u32_values)
  writer.write_u32_sequence(u32_values)
  writer.write_f32_array(f32_values)
  writer.write_f32_sequence(f32_values)
  writer.write_f64_array(f64_values)
  writer.write_f64_sequence(f64_values)
  if writer.write_wstring(wide) is Err(message) {
    return Err(message)
  }
  writer.write_u32(0x01020304U)
  Ok(())
}

///|
fn write_alignment_payload(writer : @cdr.Writer) -> Unit {
  for i in 0..<4097 {
    writer.write_u8((i % 251).to_byte())
  }
  writer.write_i64(0x0102030405060708L)
  writer.align_to(16)
  writer.write_u8(0x7F)
  writer.write_i32(0x11223344)
  writer.write_f64(3.5)
  writer.write_string("x".repeat(3000))
  writer.write_u32(0x55667788U)
}

///|
fn write_generated_style(
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_bool(true)
  writer.write_i32(42)
  writer.write_string("hello world")
  let samples : Array[Int32] = [1, 2, 3]
  if samples.length() != 3 {
    return Err(
      @errors.RosError::invalid_argument(
        "generated ROS fixed array length does not match its declaration",
      ),
    )
  }
  writer.write_i32_array(samples)
  let history : Array[Int32] = [4, 5, 6, 7]
  if history.length() > 8 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "generated ROS bounded sequence exceeds its bound",
      ),
    )
  }
  writer.write_i32_sequence(history)
  writer.write_byte_sequence_view(Array::make(300, b'\x09'))
  Ok(())
}

///|
test "CDR sink matches buffer mode for mixed payload" {
  let buffer = @cdr.Writer::new()
  assert_eq(write_mixed_payload(buffer), Ok(()))
  let expected = buffer.to_bytes().unwrap()
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  assert_eq(write_mixed_payload(writer), Ok(()))
  assert_eq(writer.finish(), Ok(()))
  assert_eq(concat_chunks(chunks), expected)
  assert_true(chunks.length() > 1)
}

///|
test "CDR with_capacity_and_sink matches buffer mode" {
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_capacity_and_sink(
    65536,
    sink_collecting(chunks),
  )
  assert_eq(write_mixed_payload(writer), Ok(()))
  let buffer = @cdr.Writer::with_capacity(65536)
  assert_eq(write_mixed_payload(buffer), Ok(()))
  assert_eq(writer.finish(), Ok(()))
  assert_eq(concat_chunks(chunks), buffer.to_bytes().unwrap())
  assert_true(chunks.length() > 1)
}

///|
test "CDR sink matches buffer mode across size thresholds" {
  let sizes : Array[Int32] = [0, 1, 255, 256, 257, 1023, 1024, 1025, 4096]
  for size in sizes {
    let buffer = @cdr.Writer::new()
    assert_eq(write_boundary_payload(buffer, size), Ok(()))
    let expected = buffer.to_bytes().unwrap()
    let chunks : Array[Bytes] = []
    let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
    assert_eq(write_boundary_payload(writer, size), Ok(()))
    assert_eq(writer.finish(), Ok(()))
    assert_eq(concat_chunks(chunks), expected)
  }
}

///|
test "CDR sink flushes a scalar stream in bounded chunks" {
  let buffer = @cdr.Writer::new()
  for i in 0..<10000 {
    buffer.write_u8((i % 251).to_byte())
  }
  let expected = buffer.to_bytes().unwrap()
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  for i in 0..<10000 {
    writer.write_u8((i % 251).to_byte())
  }
  assert_eq(writer.finish(), Ok(()))
  assert_eq(concat_chunks(chunks), expected)
  assert_true(chunks.length() > 1)
  for chunk in chunks {
    assert_true(chunk.length() > 0)
    assert_true(chunk.length() <= 4096)
  }
}

///|
test "CDR sink keeps alignment across forced flushes" {
  let buffer = @cdr.Writer::new()
  write_alignment_payload(buffer)
  let expected = buffer.to_bytes().unwrap()
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  write_alignment_payload(writer)
  assert_eq(writer.finish(), Ok(()))
  assert_eq(concat_chunks(chunks), expected)
  assert_true(chunks.length() > 1)
}

///|
test "CDR sink works with generated-style write_cdr code" {
  let buffer = @cdr.Writer::new()
  assert_eq(write_generated_style(buffer), Ok(()))
  let expected = buffer.to_bytes().unwrap()
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  assert_eq(write_generated_style(writer), Ok(()))
  assert_eq(writer.finish(), Ok(()))
  assert_eq(concat_chunks(chunks), expected)
}

///|
test "CDR sink latches the first error and stops delivery" {
  let chunks : Array[Bytes] = []
  let calls : Array[Int32] = [0]
  let sink = fn(view : BytesView) -> Result[Unit, @errors.RosError] {
    calls[0] = calls[0] + 1
    if calls[0] == 1 {
      Err(@errors.RosError::io("first sink failure"))
    } else {
      chunks.push(view.to_owned())
      Ok(())
    }
  }
  let writer = @cdr.Writer::with_sink(sink)
  writer.write_string("a".repeat(2000))
  match writer.flush() {
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_true(error.to_string().contains("first sink failure"))
    }
    Ok(_) => fail("expected the sink failure to be reported")
  }
  assert_eq(calls[0], 1)
  assert_eq(chunks.length(), 0)
  writer.write_string("b".repeat(2000))
  writer.write_u8(1)
  assert_eq(calls[0], 1)
  match writer.finish() {
    Err(error) => assert_eq(error.kind(), Io)
    Ok(_) => fail("expected finish to return the latched error")
  }
  assert_eq(calls[0], 1)
  assert_eq(chunks.length(), 0)
}

///|
test "CDR sink reports buffered data failure from finish" {
  let calls : Array[Int32] = [0]
  let sink = fn(_view : BytesView) -> Result[Unit, @errors.RosError] {
    calls[0] = calls[0] + 1
    Err(@errors.RosError::io("buffered sink failure"))
  }
  let writer = @cdr.Writer::with_sink(sink)
  writer.write_u32(7U)
  assert_eq(calls[0], 0)
  match writer.finish() {
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_true(error.to_string().contains("buffered sink failure"))
    }
    Ok(_) => fail("expected finish to report the buffered sink failure")
  }
  assert_eq(calls[0], 1)
  assert_true(writer.flush() is Err(_))
  assert_eq(calls[0], 1)
}

///|
test "CDR buffer mode flush and finish are no-ops" {
  let writer = @cdr.Writer::new()
  writer.write_u32(1U)
  let before = writer.to_bytes().unwrap()
  assert_eq(writer.flush(), Ok(()))
  assert_eq(writer.finish(), Ok(()))
  assert_eq(writer.to_bytes().unwrap(), before)
  writer.write_u32(2U)
  assert_eq(writer.to_bytes().unwrap().length(), before.length() + 4)
}

///|
test "CDR sink flush and finish deliver pending bytes" {
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  writer.write_u8(1)
  assert_eq(chunks.length(), 0)
  assert_eq(writer.flush(), Ok(()))
  assert_eq(chunks.length(), 1)
  assert_eq(concat_chunks(chunks), b"\x00\x01\x00\x00\x01")
  assert_eq(writer.flush(), Ok(()))
  assert_eq(chunks.length(), 1)
  writer.write_u16(0x0203)
  assert_eq(writer.finish(), Ok(()))
  assert_eq(concat_chunks(chunks), b"\x00\x01\x00\x00\x01\x00\x03\x02")
  writer.write_u8(4)
  assert_eq(writer.finish(), Ok(()))
  assert_eq(concat_chunks(chunks), b"\x00\x01\x00\x00\x01\x00\x03\x02\x04")
}

///|
test "CDR sink keeps length and rejects to_bytes" {
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  writer.write_u32(1U)
  writer.write_string("hello")
  writer.write_byte_array(Bytes::make(2000, b'\x01'))
  match writer.to_bytes() {
    Err(error) => {
      assert_eq(error.kind(), InvalidState)
      assert_true(error.to_string().contains("use flush or finish"))
    }
    Ok(_) => fail("expected sink mode to_bytes to be rejected")
  }
  assert_eq(writer.length(), 4 + 4 + 4 + 5 + 1 + 2000)
  assert_eq(writer.finish(), Ok(()))
  assert_true(writer.to_bytes() is Err(_))
  assert_eq(writer.length(), 4 + 4 + 4 + 5 + 1 + 2000)
  assert_eq(concat_chunks(chunks).length(), 4 + 4 + 4 + 5 + 1 + 2000)
}

///|
test "CDR sink to_bytes reports InvalidState" {
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  match writer.to_bytes() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("expected sink mode to_bytes to be rejected")
  }
  writer.write_u8(1)
  match writer.to_bytes() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("expected sink mode to_bytes to be rejected")
  }
  assert_eq(chunks.length(), 0)
}

///|
test "CDR sink copies byte array views before delivery" {
  let large : Array[Byte] = Array::make(1024, b'\x01')
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  writer.write_u32(0U)
  writer.write_byte_array_view(large)
  large[0] = b'\x02'
  assert_eq(writer.finish(), Ok(()))
  let sunk = concat_chunks(chunks)
  assert_eq(sunk.length(), 4 + 4 + 1024)
  assert_eq(sunk[8], b'\x01')

  let small : Array[Byte] = Array::make(16, b'\x03')
  let small_chunks : Array[Bytes] = []
  let small_writer = @cdr.Writer::with_sink(sink_collecting(small_chunks))
  small_writer.write_byte_array_view(small)
  small[0] = b'\x04'
  assert_eq(small_writer.finish(), Ok(()))
  let small_sunk = concat_chunks(small_chunks)
  assert_eq(small_sunk.length(), 4 + 16)
  assert_eq(small_sunk[4], b'\x03')
}

///|
test "CDR sink retained copies survive later writes" {
  let retained : Array[Bytes] = []
  let sink = fn(view : BytesView) -> Result[Unit, @errors.RosError] {
    retained.push(view.to_owned())
    Ok(())
  }
  let writer = @cdr.Writer::with_sink(sink)
  for i in 0..<5 {
    writer.write_u8((i + 1).to_byte())
    assert_eq(writer.flush(), Ok(()))
  }
  writer.write_byte_array(Bytes::make(2000, b'\x11'))
  writer.write_byte_array(Bytes::make(2000, b'\x22'))
  assert_eq(writer.finish(), Ok(()))
  let buffer = @cdr.Writer::new()
  for i in 0..<5 {
    buffer.write_u8((i + 1).to_byte())
  }
  buffer.write_byte_array(Bytes::make(2000, b'\x11'))
  buffer.write_byte_array(Bytes::make(2000, b'\x22'))
  assert_eq(concat_chunks(retained), buffer.to_bytes().unwrap())
  assert_true(retained.length() > 1)
}

///|
test "CDR sink leaves validation errors to the caller" {
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  assert_true(writer.write_bounded_string("too long", 3) is Err(_))
  assert_true(writer.write_bounded_wstring("too wide", 3) is Err(_))
  writer.write_u8(7)
  assert_eq(writer.finish(), Ok(()))
  assert_eq(concat_chunks(chunks), b"\x00\x01\x00\x00\x07")
}

///|
fn write_failing_after_bulk(
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_string("a".repeat(2000))
  writer.write_byte_array(Bytes::make(2000, b'\x01'))
  Err(
    @errors.RosError::invalid_argument("generated bound violated after writes"),
  )
}

///|
test "CDR sink may deliver a prefix before a caller error" {
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  assert_true(write_failing_after_bulk(writer) is Err(_))
  assert_true(chunks.length() > 0)
  assert_eq(writer.finish(), Ok(()))
}

///|
test "CDR sink matches buffer mode for bulk wstrings" {
  let wide = "猫".repeat(38) + "🙂"
  assert_eq(wide.length(), 40)
  let buffer = @cdr.Writer::new()
  assert_eq(buffer.write_wstring(wide), Ok(()))
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  assert_eq(writer.write_wstring(wide), Ok(()))
  assert_eq(writer.finish(), Ok(()))
  assert_eq(concat_chunks(chunks), buffer.to_bytes().unwrap())

  let bounded_buffer = @cdr.Writer::new()
  assert_eq(bounded_buffer.write_bounded_wstring(wide, 40), Ok(()))
  let bounded_chunks : Array[Bytes] = []
  let bounded_writer = @cdr.Writer::with_sink(sink_collecting(bounded_chunks))
  assert_eq(bounded_writer.write_bounded_wstring(wide, 40), Ok(()))
  assert_eq(bounded_writer.finish(), Ok(()))
  assert_eq(concat_chunks(bounded_chunks), bounded_buffer.to_bytes().unwrap())
}

///|
test "CDR sink keeps successful chunks and stops after a later failure" {
  let chunks : Array[Bytes] = []
  let calls : Array[Int32] = [0]
  let sink = fn(view : BytesView) -> Result[Unit, @errors.RosError] {
    calls[0] = calls[0] + 1
    if calls[0] == 1 {
      chunks.push(view.to_owned())
      Ok(())
    } else {
      Err(@errors.RosError::io("second sink failure"))
    }
  }
  let writer = @cdr.Writer::with_sink(sink)
  writer.write_string("a".repeat(2000))
  assert_eq(calls[0], 2)
  assert_eq(chunks.length(), 1)
  assert_eq(chunks[0], b"\x00\x01\x00\x00\xd1\x07\x00\x00")
  writer.write_string("b".repeat(2000))
  writer.write_u8(1)
  assert_eq(calls[0], 2)
  assert_eq(chunks.length(), 1)
  match writer.finish() {
    Err(error) => assert_eq(error.kind(), Io)
    Ok(_) => fail("expected the latched sink error")
  }
  assert_eq(calls[0], 2)
  assert_eq(chunks.length(), 1)
}

///|
test "CDR sink latches a failure from a bulk byte array" {
  let calls : Array[Int32] = [0]
  let sink = fn(_view : BytesView) -> Result[Unit, @errors.RosError] {
    calls[0] = calls[0] + 1
    Err(@errors.RosError::io("bulk sink failure"))
  }
  let writer = @cdr.Writer::with_sink(sink)
  writer.write_byte_array(Bytes::make(2000, b'\x01'))
  assert_eq(calls[0], 1)
  assert_eq(writer.length(), 4 + 2000)
  writer.write_byte_array(Bytes::make(2000, b'\x02'))
  assert_eq(calls[0], 1)
  match writer.finish() {
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_true(error.to_string().contains("bulk sink failure"))
    }
    Ok(_) => fail("expected the bulk sink failure to be latched")
  }
  assert_eq(calls[0], 1)
  assert_eq(writer.length(), 4 + 4000)
}

///|
test "CDR with_capacity_and_sink accepts a small size hint" {
  let buffer = @cdr.Writer::new()
  assert_eq(write_mixed_payload(buffer), Ok(()))
  let expected = buffer.to_bytes().unwrap()
  let hints : Array[Int32] = [0, 1, 16, 64]
  for hint in hints {
    let chunks : Array[Bytes] = []
    let writer = @cdr.Writer::with_capacity_and_sink(
      hint,
      sink_collecting(chunks),
    )
    assert_eq(write_mixed_payload(writer), Ok(()))
    assert_eq(writer.finish(), Ok(()))
    assert_eq(concat_chunks(chunks), expected)
  }
}

///|
test "CDR sink delivers only the header when finish is called without writes" {
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  assert_eq(writer.length(), 4)
  assert_eq(chunks.length(), 0)
  assert_eq(writer.finish(), Ok(()))
  assert_eq(chunks.length(), 1)
  assert_eq(chunks[0], b"\x00\x01\x00\x00")
  assert_eq(writer.length(), 4)
}

///|
fn write_alignment_boundary_payload(writer : @cdr.Writer) -> Unit {
  writer.write_u8(1)
  writer.align_to(16)
  writer.write_u8(2)
  writer.write_u8(3)
  writer.align_to(5000)
  writer.write_u32(0x01020304U)
  writer.write_u8(4)
  writer.align_to(8)
  writer.write_u8(5)
}

///|
test "CDR sink align_to emits real padding across chunk boundaries" {
  let buffer = @cdr.Writer::new()
  write_alignment_boundary_payload(buffer)
  assert_eq(buffer.length(), 5013)
  let expected = buffer.to_bytes().unwrap()
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  write_alignment_boundary_payload(writer)
  assert_eq(writer.finish(), Ok(()))
  assert_eq(writer.length(), 5013)
  assert_eq(concat_chunks(chunks), expected)
  assert_true(chunks.length() > 1)
  for chunk in chunks {
    assert_true(chunk.length() > 0)
    assert_true(chunk.length() <= 4096)
  }
}

///|
fn write_near_threshold_payload(writer : @cdr.Writer) -> Unit {
  for i in 0..<4091 {
    writer.write_u8((i % 251).to_byte())
  }
  writer.write_byte_array(Bytes::make(1000, b'\x11'))
  writer.write_string("s".repeat(1000))
  writer.write_byte_array_view(Array::make(200, b'\x22'))
  writer.write_u32(0x01020304U)
}

///|
test "CDR sink bounds chunks when bulk fields follow near-threshold scalars" {
  let buffer = @cdr.Writer::new()
  write_near_threshold_payload(buffer)
  let expected = buffer.to_bytes().unwrap()
  let chunks : Array[Bytes] = []
  let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
  write_near_threshold_payload(writer)
  assert_eq(writer.finish(), Ok(()))
  assert_eq(concat_chunks(chunks), expected)
  assert_true(chunks.length() > 1)
  for chunk in chunks {
    assert_true(chunk.length() > 0)
    assert_true(chunk.length() <= 4096)
  }
}

///|
test "CDR sink advances length without delivery after latching" {
  let calls : Array[Int32] = [0]
  let sink = fn(_view : BytesView) -> Result[Unit, @errors.RosError] {
    calls[0] = calls[0] + 1
    Err(@errors.RosError::io("sink failure"))
  }
  let writer = @cdr.Writer::with_sink(sink)
  let buffer = @cdr.Writer::new()
  let apply = fn(target : @cdr.Writer) -> Result[Unit, @errors.RosError] {
    target.write_byte_array(Bytes::make(2000, b'\x01'))
    target.write_f64_array(Array::makei(40, fn(i) { i.to_double() }))
    target.write_string("c".repeat(2000))
    if target.write_wstring("猫".repeat(40)) is Err(message) {
      return Err(message)
    }
    Ok(())
  }
  assert_eq(apply(writer), Ok(()))
  assert_eq(apply(buffer), Ok(()))
  assert_eq(writer.length(), buffer.length())
  assert_eq(calls[0], 1)
  match writer.finish() {
    Err(error) => assert_eq(error.kind(), Io)
    Ok(_) => fail("expected the latched sink error")
  }
  assert_eq(calls[0], 1)
}

///|
fn write_small_array_near_threshold(writer : @cdr.Writer, kind : Int32) -> Unit {
  for i in 0..<4080 {
    writer.write_u8((i % 251).to_byte())
  }
  let count : Int32 = 31
  match kind {
    0 => writer.write_f64_array(Array::makei(count, fn(i) { i.to_double() }))
    1 =>
      writer.write_f32_array(Array::makei(count, fn(i) { Float::from_int(i) }))
    2 => writer.write_i32_array(Array::makei(count, fn(i) { i - 10 }))
    _ =>
      writer.write_u32_array(
        Array::makei(count, fn(i) { (i + 1).reinterpret_as_uint() }),
      )
  }
}

///|
test "CDR sink bounds chunks for small arrays appended near the threshold" {
  for kind in 0..<4 {
    let buffer = @cdr.Writer::new()
    write_small_array_near_threshold(buffer, kind)
    let expected = buffer.to_bytes().unwrap()
    let chunks : Array[Bytes] = []
    let writer = @cdr.Writer::with_sink(sink_collecting(chunks))
    write_small_array_near_threshold(writer, kind)
    assert_eq(writer.finish(), Ok(()))
    assert_eq(concat_chunks(chunks), expected)
    assert_true(chunks.length() > 1)
    for chunk in chunks {
      assert_true(chunk.length() > 0)
      assert_true(chunk.length() <= 4096)
    }
  }
}
