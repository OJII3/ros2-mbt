///|
test "bench CDR reader scalar fields" (b : @bench.T) {
  let writer = @cdr.Writer::with_capacity(32 * 96)
  for i in 0..<32 {
    writer.write_u32(i.reinterpret_as_uint())
    writer.write_i32(-i)
    writer.write_f64(i.to_double())
  }
  let payload = writer.to_bytes().unwrap()
  b.bench(fn() {
    let reader = @cdr.Reader::from_bytes(payload).unwrap()
    let mut total = 0L
    for _ in 0..<32 {
      total += reader.read_u32().unwrap().reinterpret_as_int().to_int64()
      total += reader.read_i32().unwrap().to_int64()
      total += reader.read_f64().unwrap().to_int64()
    }
    b.keep(total)
  })
}

///|
test "bench CDR writer scalar fields" (b : @bench.T) {
  b.bench(fn() {
    let writer = @cdr.Writer::with_capacity(32 * 96)
    for i in 0..<32 {
      writer.write_u32(i.reinterpret_as_uint())
      writer.write_i32(-i)
      writer.write_f64(i.to_double())
    }
    b.keep(writer)
  })
}

///|
test "bench CDR reader 1 MiB byte sequence" (b : @bench.T) {
  let payload_bytes = Bytes::from_array(Array::make(1024 * 1024, b'\x5A'))
  let writer = @cdr.Writer::new()
  writer.write_byte_sequence(payload_bytes)
  let payload = writer.to_bytes().unwrap()
  b.bench(fn() {
    let reader = @cdr.Reader::from_bytes(payload).unwrap()
    b.keep(reader.read_byte_sequence().unwrap())
  })
}

///|
test "bench CDR writer 1 MiB byte sequence" (b : @bench.T) {
  let payload_bytes = Bytes::from_array(Array::make(1024 * 1024, b'\x5A'))
  b.bench(fn() {
    let writer = @cdr.Writer::with_capacity(1024 * 1024 + 8)
    writer.write_byte_sequence(payload_bytes)
    b.keep(writer)
  })
}

///|
test "bench CDR reader 1080 f64 array" (b : @bench.T) {
  let values = Array::make(1080, 1.5)
  let writer = @cdr.Writer::with_capacity(1080 * 8 + 8)
  writer.write_f64_array(values)
  let payload = writer.to_bytes().unwrap()
  b.bench(fn() {
    let reader = @cdr.Reader::from_bytes(payload).unwrap()
    b.keep(reader.read_f64_array(1080).unwrap())
  })
}

///|
test "bench CDR writer 1080 f64 array" (b : @bench.T) {
  let values = Array::make(1080, 1.5)
  b.bench(fn() {
    let writer = @cdr.Writer::with_capacity(1080 * 8 + 8)
    writer.write_f64_array(values)
    b.keep(writer)
  })
}

///|
fn bench_big_endian_f64_payload(count : Int32) -> Bytes {
  let bytes = Array::make(4 + count * 8, b'\x00')
  for index in 0..<count {
    let offset = 4 + index * 8
    bytes[offset] = b'\x3F'
    bytes[offset + 1] = b'\xF8'
  }
  Bytes::from_array(bytes)
}

///|
test "bench CDR reader 1080 f64 array big-endian" (b : @bench.T) {
  let payload = bench_big_endian_f64_payload(1080)
  b.bench(fn() {
    let reader = @cdr.Reader::from_bytes(payload).unwrap()
    b.keep(reader.read_f64_array(1080).unwrap())
  })
}

///|
test "bench CDR writer bounded string" (b : @bench.T) {
  b.bench(fn() {
    let writer = @cdr.Writer::with_capacity(1024)
    for _ in 0..<32 {
      ignore(writer.write_bounded_string("sensor_msgs/msg/Image", 64))
    }
    b.keep(writer)
  })
}

///|
test "bench CDR writer 1 MiB byte sequence view" (b : @bench.T) {
  let data = Array::make(1024 * 1024, b'\x5A')
  b.bench(fn() {
    let writer = @cdr.Writer::with_capacity(1024 * 1024 + 8)
    writer.write_byte_sequence_view(data)
    b.keep(writer.to_bytes().unwrap())
  })
}

///|
test "bench CDR writer align_to" (b : @bench.T) {
  b.bench(fn() {
    let writer = @cdr.Writer::with_capacity(4096)
    for _ in 0..<64 {
      writer.write_u8(1)
      writer.align_to(8)
    }
    b.keep(writer)
  })
}

///|
test "bench CDR writer small message with byte array and byte[N]" (b : @bench.T) {
  let fixed : ReadOnlyArray[Byte] = [1, 2, 3, 4]
  let small : Array[Byte] = Array::make(16, b'\x5A')
  b.bench(fn() {
    let writer = @cdr.Writer::with_capacity(64)
    writer.write_u32(7U)
    writer.write_byte_array_view(fixed)
    writer.write_u32(16U)
    writer.write_byte_sequence_view(small)
    b.keep(writer.to_bytes().unwrap())
  })
}

///|
test "bench CDR writer large string and byte array with large hint" (
  b : @bench.T,
) {
  let text = "x".repeat(64 * 1024)
  let data = Array::make(256 * 1024, b'\x5A')
  b.bench(fn() {
    let writer = @cdr.Writer::with_capacity(1024 * 1024)
    writer.write_string(text)
    writer.write_byte_sequence_view(data)
    b.keep(writer.to_bytes().unwrap())
  })
}
