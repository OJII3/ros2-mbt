///|
fn bench_write_string(buffer : Buffer, value : String) -> Unit {
  let bytes = @utf8.encode(value)
  buffer.write_uint_le(bytes.length().reinterpret_as_uint())
  buffer.write_bytesview(bytes)
}

///|
fn bench_write_record(buffer : Buffer, opcode : Byte, payload : Bytes) -> Unit {
  buffer.write_byte(opcode)
  buffer.write_uint64_le(payload.length().reinterpret_as_uint().to_uint64())
  buffer.write_bytesview(payload)
}

///|
fn bench_crc32(bytes : Bytes) -> UInt32 {
  let table = FixedArray::make(256, 0U)
  for index in 0..<256 {
    let mut crc = index.reinterpret_as_uint()
    for _ in 0..<8 {
      crc = if (crc & 1U) == 1U { (crc >> 1) ^ 0xEDB88320U } else { crc >> 1 }
    }
    table[index] = crc
  }
  let mut crc = 0xFFFFFFFFU
  for byte in bytes {
    let table_index = ((crc ^ byte.to_int().reinterpret_as_uint()) & 0xFFU).reinterpret_as_int()
    crc = (crc >> 8) ^ table[table_index]
  }
  crc ^ 0xFFFFFFFFU
}

///|
fn bench_mcap_records(message_count : Int32) -> Bytes {
  let out = Buffer()
  out.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  bench_write_string(header, "ros2")
  bench_write_string(header, "")
  bench_write_record(out, 0x01, header.to_bytes())
  let schema = Buffer()
  schema.write_byte(1)
  schema.write_byte(0)
  bench_write_string(schema, "std_msgs/msg/String")
  bench_write_string(schema, "ros2msg")
  schema.write_uint_le(0U)
  bench_write_record(out, 0x03, schema.to_bytes())
  let channel = Buffer()
  channel.write_byte(1)
  channel.write_byte(0)
  channel.write_byte(1)
  channel.write_byte(0)
  bench_write_string(channel, "/chatter")
  bench_write_string(channel, "cdr")
  channel.write_uint_le(0U)
  bench_write_record(out, 0x04, channel.to_bytes())
  let payload = Bytes::make(64, 0x2A)
  let message = Buffer()
  message.write_byte(1)
  message.write_byte(0)
  message.write_uint_le(0U)
  message.write_uint64_le(42UL)
  message.write_uint64_le(43UL)
  message.write_bytesview(payload)
  let message_payload = message.to_bytes()
  for _ in 0..<message_count {
    let record = Buffer()
    record.write_byte(0x05)
    record.write_uint64_le(
      message_payload.length().reinterpret_as_uint().to_uint64(),
    )
    record.write_bytesview(message_payload)
    out.write_bytesview(record.to_bytes())
  }
  bench_write_record(out, 0x0F, b"\x00\x00\x00\x00")
  out.to_bytes()
}

///|
fn bench_mcap_chunked_bytes(message_count : Int32) -> Bytes {
  let records = Buffer()
  let schema = Buffer()
  schema.write_byte(1)
  schema.write_byte(0)
  bench_write_string(schema, "std_msgs/msg/String")
  bench_write_string(schema, "ros2msg")
  schema.write_uint_le(0U)
  bench_write_record(records, 0x03, schema.to_bytes())
  let channel = Buffer()
  channel.write_byte(1)
  channel.write_byte(0)
  channel.write_byte(1)
  channel.write_byte(0)
  bench_write_string(channel, "/chatter")
  bench_write_string(channel, "cdr")
  channel.write_uint_le(0U)
  bench_write_record(records, 0x04, channel.to_bytes())
  let message = Buffer()
  message.write_byte(1)
  message.write_byte(0)
  message.write_uint_le(0U)
  message.write_uint64_le(42UL)
  message.write_uint64_le(43UL)
  message.write_bytesview(Bytes::make(64, 0x2A))
  let message_payload = message.to_bytes()
  let record = Buffer()
  record.write_byte(0x05)
  record.write_uint64_le(
    message_payload.length().reinterpret_as_uint().to_uint64(),
  )
  record.write_bytesview(message_payload)
  let encoded_message = record.to_bytes()
  for _ in 0..<message_count {
    records.write_bytesview(encoded_message)
  }
  bench_write_record(records, 0x0F, b"\x00\x00\x00\x00")
  let records_bytes = records.to_bytes()
  let chunk = Buffer()
  chunk.write_uint64_le(0UL)
  chunk.write_uint64_le(0UL)
  chunk.write_uint64_le(
    records_bytes.length().reinterpret_as_uint().to_uint64(),
  )
  chunk.write_uint_le(bench_crc32(records_bytes))
  bench_write_string(chunk, "")
  chunk.write_uint64_le(
    records_bytes.length().reinterpret_as_uint().to_uint64(),
  )
  chunk.write_bytesview(records_bytes)
  let out = Buffer()
  out.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  bench_write_string(header, "ros2")
  bench_write_string(header, "")
  bench_write_record(out, 0x01, header.to_bytes())
  bench_write_record(out, 0x06, chunk.to_bytes())
  out.to_bytes()
}

///|
fn bench_read_all_records(path : String) -> Int32 {
  let result : FixedArray[Int32] = FixedArray::make(1, 0)
  @async.run_async_main(async fn() {
    let handle = @fs.open(path, mode=ReadOnly)
    let reader = @mcap.Reader::new(handle).unwrap()
    let mut count = 0
    while true {
      match reader.next_record() {
        Ok(Some(_)) => count += 1
        Ok(None) => break
        Err(error) => abort(error.to_string())
      }
    }
    handle.close()
    result[0] = count
  })
  result[0]
}

///|
fn bench_prepare_file(
  bytes : Bytes,
  name : String,
  holder : FixedArray[String],
) -> Unit {
  @async.run_async_main(async fn() {
    let directory = @fs.tmpdir(prefix="ros2-mbt-mcap-bench")
    let path = directory + "/" + name
    @fs.write_binary(path, bytes)
    holder[0] = path
    holder[1] = directory
  })
}

///|
fn bench_cleanup_file(holder : FixedArray[String]) -> Unit {
  @async.run_async_main(async fn() {
    @fs.remove(holder[0], allow_missing=true)
    @fs.remove(holder[1], allow_missing=true)
  })
}

///|
test "bench MCAP reader unchunked 256 messages" (b : @bench.T) {
  let bytes = bench_mcap_records(256)
  let holder : FixedArray[String] = FixedArray::make(2, "")
  bench_prepare_file(bytes, "records.mcap", holder)
  defer bench_cleanup_file(holder)
  b.bench(fn() { b.keep(bench_read_all_records(holder[0])) })
}

///|
test "bench MCAP reader chunked 256 messages" (b : @bench.T) {
  let bytes = bench_mcap_chunked_bytes(256)
  let holder : FixedArray[String] = FixedArray::make(2, "")
  bench_prepare_file(bytes, "chunked.mcap", holder)
  defer bench_cleanup_file(holder)
  b.bench(fn() { b.keep(bench_read_all_records(holder[0])) })
}
