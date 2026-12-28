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
    Ok(Some(Schema(schema))) => {
      assert_eq(schema.id, (1 : UInt16))
      assert_eq(schema.name, "std_msgs/msg/String")
      assert_eq(schema.encoding, "ros2msg")
      assert_eq(schema.data.length(), 0)
    }
    _ => fail("unexpected record")
  }
  match reader.next_record() {
    Ok(Some(Channel(channel))) => {
      assert_eq(channel.id, (1 : UInt16))
      assert_eq(channel.schema_id, (1 : UInt16))
      assert_eq(channel.topic, "/chatter")
      assert_eq(channel.message_encoding, "cdr")
      assert_eq(channel.metadata.length(), 0)
    }
    _ => fail("unexpected record")
  }
  match reader.next_record() {
    Ok(Some(Message(message))) => {
      assert_eq(message.channel_id, (1 : UInt16))
      assert_eq(message.sequence, 0U)
      assert_eq(message.log_time_ns, 42UL)
      assert_eq(message.publish_time_ns, 43UL)
      assert_eq(message.data.to_owned(), b"\x00\x01\x00\x00")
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
async test "reader reports a truncated record header" {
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
  assert_true(error.message().contains("record header"))
}

///|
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
async test "reader rejects a record header that cannot be peeked" {
  let source = NoPeekReader::{
    bytes: test_mcap_bytes(),
    offset: 0,
    controller: BinaryReaderController(),
  }
  guard Reader::new(source) is Err(error) else {
    fail("expected capacity exceeded error")
  }
  assert_eq(error.kind(), CapacityExceeded)
  assert_true(error.message().contains("peeked"))
  assert_true(error.message().contains("record header"))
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
  guard reader.next_record() is Ok(Some(Schema(_))) else {
    fail("expected schema record")
  }
  guard reader.next_record() is Ok(Some(Channel(_))) else {
    fail("expected channel record")
  }
  match reader.next_record() {
    Ok(Some(Metadata(metadata))) => {
      assert_eq(metadata.name, "meta")
      assert_eq(metadata.entries.length(), 0)
    }
    _ => fail("unexpected record")
  }
  for _ in 0..<2 {
    match reader.next_record() {
      Ok(Some(Message(message))) => {
        assert_eq(message.channel_id, (1 : UInt16))
        assert_eq(message.log_time_ns, 42UL)
        assert_eq(message.publish_time_ns, 43UL)
        assert_eq(message.data.to_owned(), b"\x00\x01\x00\x00")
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
  guard reader.next_record() is Ok(Some(Schema(_))) else {
    fail("expected schema record")
  }
  guard reader.next_record() is Ok(Some(Channel(_))) else {
    fail("expected channel record")
  }
  guard reader.next_record() is Ok(Some(Metadata(_))) else {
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

///|
fn write_test_header(buffer : Buffer) -> Unit {
  buffer.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  write_test_string(header, "ros2")
  write_test_string(header, "")
  write_test_record(buffer, 0x01, header.to_bytes())
}

///|
fn write_test_schema(
  buffer : Buffer,
  id : UInt32,
  name : StringView,
  encoding : StringView,
) -> Unit {
  let schema = Buffer()
  write_test_u16_le(schema, id)
  write_test_string(schema, name)
  write_test_string(schema, encoding)
  schema.write_uint_le(0U)
  write_test_record(buffer, 0x03, schema.to_bytes())
}

///|
fn write_test_channel(
  buffer : Buffer,
  id : UInt32,
  schema_id : UInt32,
  topic : StringView,
) -> Unit {
  let channel = Buffer()
  write_test_u16_le(channel, id)
  write_test_u16_le(channel, schema_id)
  write_test_string(channel, topic)
  write_test_string(channel, "cdr")
  channel.write_uint_le(0U)
  write_test_record(buffer, 0x04, channel.to_bytes())
}

///|
fn write_test_message(
  buffer : Buffer,
  channel_id : UInt32,
  log_time_ns : UInt64,
  payload : Bytes,
) -> Unit {
  let message = Buffer()
  write_test_u16_le(message, channel_id)
  message.write_uint_le(0U)
  message.write_uint64_le(log_time_ns)
  message.write_uint64_le(log_time_ns)
  message.write_bytesview(payload)
  write_test_record(buffer, 0x05, message.to_bytes())
}

///|
async fn write_test_reader_file(
  name : String,
  bytes : Bytes,
) -> (Reader, @fs.File, String, String) {
  let directory = @fs.tmpdir(prefix="ros2-mbt-mcap")
  let path = join_test_path(directory, name)
  @fs.write_binary(path, bytes)
  let handle = @fs.open(path, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  let reader = match Reader::new(handle) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  (reader, handle, path, directory)
}

///|
async test "reader resolves messages through its channel and schema tables" {
  let out = Buffer()
  write_test_header(out)
  write_test_schema(out, 1U, "std_msgs/msg/String", "ros2msg")
  write_test_channel(out, 1U, 1U, "/chatter")
  write_test_message(out, 1U, 42UL, b"payload")
  write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  let (reader, handle, path, directory) = write_test_reader_file(
    "reader_wbtest_tables.mcap",
    out.to_bytes(),
  )
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  assert_true(reader.channel((1 : UInt16)) is None)
  assert_true(reader.schema((1 : UInt16)) is None)
  guard reader.next_record() is Ok(Some(Schema(schema))) else {
    fail("expected schema record")
  }
  assert_eq(schema.name, "std_msgs/msg/String")
  assert_eq(reader.schema((1 : UInt16)).unwrap().encoding, "ros2msg")
  guard reader.next_record() is Ok(Some(Channel(_))) else {
    fail("expected channel record")
  }
  assert_eq(reader.channel((1 : UInt16)).unwrap().topic, "/chatter")
  guard reader.next_record() is Ok(Some(Message(message))) else {
    fail("expected message record")
  }
  let (resolved_channel, resolved_schema) = reader
    .resolve_channel(message.channel_id)
    .unwrap()
  assert_eq(resolved_channel.topic, "/chatter")
  assert_eq(resolved_schema.name, "std_msgs/msg/String")
  guard reader.resolve_channel((7 : UInt16)) is Err(error) else {
    fail("expected an unknown channel error")
  }
  assert_eq(error.kind(), NotFound)
  assert_true(reader.channel((7 : UInt16)) is None)
}

///|
async test "reader rejects conflicting or dangling schema and channel definitions" {
  let duplicate_schema = Buffer()
  write_test_header(duplicate_schema)
  write_test_schema(duplicate_schema, 1U, "std_msgs/msg/String", "ros2msg")
  write_test_schema(duplicate_schema, 1U, "std_msgs/msg/Int32", "ros2msg")
  let (reader, handle, path, directory) = write_test_reader_file(
    "reader_wbtest_duplicate_schema.mcap",
    duplicate_schema.to_bytes(),
  )
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  guard reader.next_record() is Ok(Some(Schema(_))) else {
    fail("expected schema record")
  }
  guard reader.next_record() is Err(error) else {
    fail("expected conflicting schema error")
  }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("schema ID is reused"))

  let duplicate_channel = Buffer()
  write_test_header(duplicate_channel)
  write_test_schema(duplicate_channel, 1U, "std_msgs/msg/String", "ros2msg")
  write_test_channel(duplicate_channel, 1U, 1U, "/chatter")
  write_test_channel(duplicate_channel, 1U, 1U, "/other")
  let (reader, handle, path, directory) = write_test_reader_file(
    "reader_wbtest_duplicate_channel.mcap",
    duplicate_channel.to_bytes(),
  )
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  guard reader.next_record() is Ok(Some(Schema(_))) else {
    fail("expected schema record")
  }
  guard reader.next_record() is Ok(Some(Channel(_))) else {
    fail("expected channel record")
  }
  guard reader.next_record() is Err(error) else {
    fail("expected conflicting channel error")
  }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("channel ID is reused"))

  let missing_schema = Buffer()
  write_test_header(missing_schema)
  write_test_channel(missing_schema, 1U, 9U, "/chatter")
  let (reader, handle, path, directory) = write_test_reader_file(
    "reader_wbtest_missing_schema.mcap",
    missing_schema.to_bytes(),
  )
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  guard reader.next_record() is Err(error) else {
    fail("expected missing schema error")
  }
  assert_eq(error.kind(), NotFound)
  assert_true(error.message().contains("missing schema"))

  let unknown_channel = Buffer()
  write_test_header(unknown_channel)
  write_test_message(unknown_channel, 1U, 1UL, b"payload")
  let (reader, handle, path, directory) = write_test_reader_file(
    "reader_wbtest_unknown_channel.mcap",
    unknown_channel.to_bytes(),
  )
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  guard reader.next_record() is Err(error) else {
    fail("expected unknown channel error")
  }
  assert_eq(error.kind(), NotFound)
  assert_true(error.message().contains("unknown channel"))
}

///|
async test "message payload views outlive later records" {
  let out = Buffer()
  write_test_header(out)
  write_test_schema(out, 1U, "std_msgs/msg/String", "ros2msg")
  write_test_channel(out, 1U, 1U, "/chatter")
  write_test_message(out, 1U, 1UL, b"first-payload")
  write_test_message(out, 1U, 2UL, b"second-payload")
  let chunk_records = Buffer()
  write_test_message(chunk_records, 1U, 3UL, b"chunk-payload")
  let chunk_bytes = chunk_records.to_bytes()
  write_test_chunk(out, chunk_bytes, crc32(chunk_bytes.exact_view()))
  write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  let (reader, handle, path, directory) = write_test_reader_file(
    "reader_wbtest_views.mcap",
    out.to_bytes(),
  )
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  guard reader.next_record() is Ok(Some(Schema(_))) else {
    fail("expected schema record")
  }
  guard reader.next_record() is Ok(Some(Channel(_))) else {
    fail("expected channel record")
  }
  let first = match reader.next_record() {
    Ok(Some(Message(message))) => message
    _ => fail("expected message record")
  }
  let second = match reader.next_record() {
    Ok(Some(Message(message))) => message
    _ => fail("expected message record")
  }
  let chunked = match reader.next_record() {
    Ok(Some(Message(message))) => message
    _ => fail("expected message record")
  }
  guard reader.next_record() is Ok(Some(DataEnd)) else {
    fail("expected data end record")
  }
  // Reading further records must not invalidate earlier payload views.
  assert_eq(first.data.to_owned(), b"first-payload")
  assert_eq(second.data.to_owned(), b"second-payload")
  assert_eq(chunked.data.to_owned(), b"chunk-payload")
  assert_eq(first.data.equal_to_bytes(b"first-payload"), true)
}

///|
async test "message data offsets locate payloads in the source" {
  let out = Buffer()
  write_test_header(out)
  write_test_schema(out, 1U, "std_msgs/msg/String", "ros2msg")
  write_test_channel(out, 1U, 1U, "/chatter")
  write_test_message(out, 1U, 1UL, b"first-payload")
  let chunk_records = Buffer()
  write_test_message(chunk_records, 1U, 2UL, b"chunk-payload")
  let chunk_bytes = chunk_records.to_bytes()
  write_test_chunk(out, chunk_bytes, crc32(chunk_bytes.exact_view()))
  write_test_message(out, 1U, 3UL, b"last-payload")
  write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  let (reader, handle, path, directory) = write_test_reader_file(
    "reader_wbtest_offsets.mcap",
    out.to_bytes(),
  )
  defer handle.close()
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  guard reader.next_record() is Ok(Some(Schema(_))) else {
    fail("expected schema record")
  }
  guard reader.next_record() is Ok(Some(Channel(_))) else {
    fail("expected channel record")
  }
  let payloads : Array[Bytes] = []
  while true {
    match reader.next_record() {
      Ok(Some(Message(message))) => {
        let payload = handle
          .at(message.data_offset)
          .read_exactly(message.data.length()) catch {
            _ => fail("could not read the indexed payload")
          }
        assert_eq(payload, message.data.to_owned())
        payloads.push(payload)
      }
      Ok(Some(DataEnd)) => break
      Ok(_) => fail("unexpected record")
      Err(message) => fail(message.to_string())
    }
  }
  assert_eq(payloads, [b"first-payload", b"chunk-payload", b"last-payload"])
}
