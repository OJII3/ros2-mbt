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
