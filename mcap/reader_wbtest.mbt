///|
fn write_test_u16_le(buffer : Buffer, value : UInt32) -> Unit {
  buffer.write_byte(value.to_uint16().to_byte())
  buffer.write_byte((value >> 8).to_uint16().to_byte())
}

///|
fn write_test_string(buffer : Buffer, value : StringView) -> Unit {
  let bytes = @utf8.encode(value)
  buffer.write_uint_le(bytes.length().reinterpret_as_uint())
  buffer.write_bytesview(bytes)
}

///|
fn write_test_record(buffer : Buffer, opcode : Byte, payload : Bytes) -> Unit {
  buffer.write_byte(opcode)
  buffer.write_uint64_le(payload.length().reinterpret_as_uint().to_uint64())
  buffer.write_bytesview(payload)
}

///|
fn test_mcap_bytes() -> Bytes {
  let out = Buffer()
  out.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  write_test_string(header, "ros2")
  write_test_string(header, "")
  write_test_record(out, 0x01, header.to_bytes())
  let schema = Buffer()
  write_test_u16_le(schema, 1U)
  write_test_string(schema, "std_msgs/msg/String")
  write_test_string(schema, "ros2msg")
  schema.write_uint_le(0U)
  write_test_record(out, 0x03, schema.to_bytes())
  let channel = Buffer()
  write_test_u16_le(channel, 1U)
  write_test_u16_le(channel, 1U)
  write_test_string(channel, "/chatter")
  write_test_string(channel, "cdr")
  channel.write_uint_le(0U)
  write_test_record(out, 0x04, channel.to_bytes())
  let message = Buffer()
  write_test_u16_le(message, 1U)
  message.write_uint_le(0U)
  message.write_uint64_le(42UL)
  message.write_uint64_le(43UL)
  message.write_bytesview(b"\x00\x01\x00\x00")
  write_test_record(out, 0x05, message.to_bytes())
  write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  out.to_bytes()
}

///|
fn join_test_path(directory : String, name : String) -> String {
  if directory.has_suffix("/") {
    directory + name
  } else {
    directory + "/" + name
  }
}

///|
async test "reader yields schema, channel, message, and data end records" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-mcap")
  let path = join_test_path(directory, "reader_wbtest.mcap")
  @fs.write_binary(path, test_mcap_bytes())
  let handle = @fs.open(path, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  let reader = match Reader::new(handle) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(reader.profile(), "ros2")
  match reader.next_record() {
    Ok(Some(Schema(id, name, encoding, data))) => {
      assert_eq(id, (1 : UInt16))
      assert_eq(name, "std_msgs/msg/String")
      assert_eq(encoding, "ros2msg")
      assert_eq(data.length(), 0)
    }
    _ => fail("unexpected record")
  }
  match reader.next_record() {
    Ok(Some(Channel(id, schema_id, topic, encoding, metadata))) => {
      assert_eq(id, (1 : UInt16))
      assert_eq(schema_id, (1 : UInt16))
      assert_eq(topic, "/chatter")
      assert_eq(encoding, "cdr")
      assert_eq(metadata.length(), 0)
    }
    _ => fail("unexpected record")
  }
  match reader.next_record() {
    Ok(Some(Message(channel_id, sequence, log_time, publish_time, data))) => {
      assert_eq(channel_id, (1 : UInt16))
      assert_eq(sequence, 0U)
      assert_eq(log_time, 42UL)
      assert_eq(publish_time, 43UL)
      assert_eq(data, b"\x00\x01\x00\x00")
    }
    _ => fail("unexpected record")
  }
  match reader.next_record() {
    Ok(Some(DataEnd)) => ()
    _ => fail("unexpected record")
  }
  match reader.next_record() {
    Ok(None) => ()
    _ => fail("unexpected record")
  }
}

///|
async test "reader rejects a stream without the MCAP magic" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-mcap")
  let path = join_test_path(directory, "reader_wbtest_bad.mcap")
  @fs.write_binary(path, b"not an mcap stream at all")
  let handle = @fs.open(path, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  assert_true(Reader::new(handle) is Err(_))
}

///|
async test "reader falls back to sequential reads for a truncated record header" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-mcap")
  let path = join_test_path(directory, "reader_wbtest_truncated.mcap")
  @fs.write_binary(path, b"\x89MCAP0\r\n\x01")
  let handle = @fs.open(path, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  guard Reader::new(handle) is Err(error) else {
    fail("expected truncated record header error")
  }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("truncated"))
  assert_true(error.message().contains("record length"))
}

///|
/// A test reader whose `peek_exactly` always fails to exercise the fallback.
pub struct NoPeekReader {
  priv bytes : Bytes
  priv mut offset : Int32
  priv controller : @io.BinaryReaderController
}

///|
impl @io.BinaryReaderImpl for NoPeekReader with fn name(_self) {
  "test.NoPeekReader"
}

///|
impl @io.BinaryReaderImpl for NoPeekReader with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryReaderImpl for NoPeekReader with fn raw_read_impl(
  self,
  buf,
  offset~,
  max_len~,
) {
  let remaining = self.bytes.length() - self.offset
  if remaining <= 0 {
    return 0
  }
  let count = if max_len < remaining { max_len } else { remaining }
  buf.blit_from_bytes(offset, self.bytes, self.offset, count)
  self.offset += count
  count
}

///|
pub impl @io.BinaryReader for NoPeekReader with fn peek_exactly(self, len) {
  let _ = (self, len)
  raise LengthLimitExceeded
}

///|
async test "reader falls back when peek_exactly is unavailable" {
  let source = NoPeekReader::{
    bytes: test_mcap_bytes(),
    offset: 0,
    controller: BinaryReaderController(),
  }
  let reader = match Reader::new(source) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(reader.profile(), "ros2")
  match reader.next_record() {
    Ok(Some(Schema(_, name, _, _))) => assert_eq(name, "std_msgs/msg/String")
    _ => fail("unexpected record")
  }
}

///|
fn write_test_chunk(
  buffer : Buffer,
  records : Bytes,
  checksum : UInt32,
) -> Unit {
  let chunk = Buffer()
  chunk.write_uint64_le(0UL)
  chunk.write_uint64_le(0UL)
  chunk.write_uint64_le(records.length().reinterpret_as_uint().to_uint64())
  chunk.write_uint_le(checksum)
  write_test_string(chunk, "")
  chunk.write_uint64_le(records.length().reinterpret_as_uint().to_uint64())
  chunk.write_bytesview(records)
  write_test_record(buffer, 0x06, chunk.to_bytes())
}

///|
fn test_mcap_with_chunk(checksum_offset : UInt32) -> Bytes {
  let out = Buffer()
  out.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  write_test_string(header, "ros2")
  write_test_string(header, "")
  write_test_record(out, 0x01, header.to_bytes())
  let metadata = Buffer()
  write_test_string(metadata, "meta")
  metadata.write_uint_le(0U)
  write_test_record(out, 0x0C, metadata.to_bytes())
  let message = Buffer()
  write_test_u16_le(message, 1U)
  message.write_uint_le(0U)
  message.write_uint64_le(42UL)
  message.write_uint64_le(43UL)
  message.write_bytesview(b"\x00\x01\x00\x00")
  let message_payload = message.to_bytes()
  let chunk_records = Buffer()
  write_test_record(chunk_records, 0x05, message_payload)
  let chunk_bytes = chunk_records.to_bytes()
  write_test_chunk(
    out,
    chunk_bytes,
    crc32(chunk_bytes.exact_view()) ^ checksum_offset,
  )
  write_test_record(out, 0x05, message_payload)
  write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  out.to_bytes()
}

///|
test "crc32 matches the standard check value" {
  assert_eq(crc32(b"123456789".exact_view()), 0xCBF43926U)
}

///|
async test "reader reads metadata and chunked and unchunked records in order" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-mcap")
  let path = join_test_path(directory, "reader_wbtest_chunk.mcap")
  @fs.write_binary(path, test_mcap_with_chunk(0U))
  let handle = @fs.open(path, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  let reader = match Reader::new(handle) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match reader.next_record() {
    Ok(Some(Metadata(name, entries))) => {
      assert_eq(name, "meta")
      assert_eq(entries.length(), 0)
    }
    _ => fail("unexpected record")
  }
  for _ in 0..<2 {
    match reader.next_record() {
      Ok(Some(Message(channel_id, _, log_time, publish_time, data))) => {
        assert_eq(channel_id, (1 : UInt16))
        assert_eq(log_time, 42UL)
        assert_eq(publish_time, 43UL)
        assert_eq(data, b"\x00\x01\x00\x00")
      }
      _ => fail("unexpected record")
    }
  }
  match reader.next_record() {
    Ok(Some(DataEnd)) => ()
    _ => fail("unexpected record")
  }
  match reader.next_record() {
    Ok(None) => ()
    _ => fail("unexpected record")
  }
}

///|
async test "reader rejects a chunk with a CRC32 mismatch" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-mcap")
  let path = join_test_path(directory, "reader_wbtest_bad_crc.mcap")
  @fs.write_binary(path, test_mcap_with_chunk(1U))
  let handle = @fs.open(path, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  let reader = match Reader::new(handle) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  guard reader.next_record() is Ok(Some(Metadata(_, _))) else {
    fail("expected metadata record")
  }
  guard reader.next_record() is Err(error) else {
    fail("expected CRC mismatch error")
  }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("CRC32"))
}

///|
async test "reader reports truncated payloads and trailing record bytes" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-mcap")
  let truncated_path = join_test_path(
    directory, "reader_wbtest_truncated_payload.mcap",
  )
  let trailing_path = join_test_path(directory, "reader_wbtest_trailing.mcap")
  let truncated = Buffer()
  truncated.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  write_test_string(header, "ros2")
  write_test_string(header, "")
  write_test_record(truncated, 0x01, header.to_bytes())
  truncated.write_byte(0x05)
  truncated.write_uint64_le(16UL)
  truncated.write_bytesview(b"\x00\x01")
  @fs.write_binary(truncated_path, truncated.to_bytes())
  let trailing = Buffer()
  trailing.write_bytesview(b"\x89MCAP0\r\n")
  write_test_record(trailing, 0x01, header.to_bytes())
  let schema = Buffer()
  write_test_u16_le(schema, 1U)
  write_test_string(schema, "name")
  write_test_string(schema, "encoding")
  schema.write_uint_le(0U)
  schema.write_byte(0x7F)
  write_test_record(trailing, 0x03, schema.to_bytes())
  @fs.write_binary(trailing_path, trailing.to_bytes())
  defer {
    @fs.remove(truncated_path, allow_missing=true)
    @fs.remove(trailing_path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  let truncated_handle = @fs.open(truncated_path, mode=ReadOnly) catch {
    _ => fail("could not open truncated MCAP file")
  }
  defer truncated_handle.close()
  let truncated_reader = match Reader::new(truncated_handle) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  guard truncated_reader.next_record() is Err(error) else {
    fail("expected truncated payload error")
  }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("truncated"))
  assert_true(error.message().contains("payload"))
  let trailing_handle = @fs.open(trailing_path, mode=ReadOnly) catch {
    _ => fail("could not open malformed MCAP file")
  }
  defer trailing_handle.close()
  let trailing_reader = match Reader::new(trailing_handle) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  guard trailing_reader.next_record() is Err(error) else {
    fail("expected trailing bytes error")
  }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("trailing bytes"))
}
