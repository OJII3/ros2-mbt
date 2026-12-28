///|
const MCAP_MAGIC : Bytes = b"\x89MCAP0\r\n"

///|
const MCAP_MAX_RECORD_BYTES : Int32 = 268_435_456

///|
const MCAP_MAX_STRING_BYTES : Int32 = 1_048_576

///|
const MCAP_PEEK_RECORD_MAX_BYTES : Int32 = 64 * 1024

///|
/// An MCAP Schema record: the message definition that a channel refers to.
pub struct Schema {
  /// Schema ID, unique within the file. A Schema record with ID 0 is invalid
  /// and ignored by the reader.
  id : UInt16
  /// Schema name, for ROS 2 recordings a type such as `std_msgs/msg/String`.
  name : String
  /// Schema encoding such as `ros2msg` or `ros2idl`.
  encoding : String
  /// Encoded message definition.
  data : Bytes
}

///|
/// An MCAP Channel record: one encoded stream of messages on a topic.
pub struct Channel {
  /// Channel ID, unique within the file.
  id : UInt16
  /// ID of the schema that message payloads on this channel follow. Zero
  /// means the channel has no schema.
  schema_id : UInt16
  /// Topic name, for ROS 2 recordings a name such as `/chatter`.
  topic : String
  /// Message encoding, `cdr` for ROS 2 recordings.
  message_encoding : String
  /// Channel metadata key/value pairs.
  metadata : Array[(String, String)]
}

///|
/// An MCAP Message record.
pub struct Message {
  /// ID of the channel this message was published on.
  channel_id : UInt16
  /// Publisher sequence number, or zero when the recorder does not track one.
  sequence : UInt32
  /// Time at which the message was recorded, in nanoseconds.
  log_time_ns : UInt64
  /// Time at which the message was published, in nanoseconds.
  publish_time_ns : UInt64
  /// Serialized message payload. The view keeps its backing bytes alive, so it
  /// stays valid after the next `Reader::next_record` call.
  data : BytesView
  /// Byte offset of `data` in the reader's source. Reading `data.length()`
  /// bytes at this offset returns the same bytes, so a caller that keeps this
  /// offset can re-read a payload with positioned reads instead of walking the
  /// record stream again. The reader only expands uncompressed chunks, whose
  /// bytes appear in the source unchanged.
  data_offset : Int64
}

///|
/// An MCAP Metadata record: arbitrary key/value pairs under a name.
pub struct Metadata {
  /// Name of the metadata record, `rosbag2` for rosbag2 recording metadata.
  name : String
  /// Metadata key/value pairs.
  entries : Array[(String, String)]
}

///|
/// One MCAP record. Unknown record types are skipped by the reader.
pub enum Record {
  Schema(Schema)
  Channel(Channel)
  Message(Message)
  Metadata(Metadata)
  DataEnd
}

///|
/// Chunk records with no compression are expanded into the same record stream
/// as unchunked files.
///
/// # Record tables
///
/// The reader keeps every Schema and Channel record it has passed in tables,
/// so callers resolve a message to its channel and schema without maintaining
/// their own maps: `Reader::channel` maps a message's channel ID to its topic,
/// `Reader::schema` maps a channel's schema ID to its message definition, and
/// `Reader::resolve_channel` does both. The tables also enforce the MCAP
/// identity rules while reading: a Schema or Channel ID that reappears with
/// different contents is an error, and a Channel must refer to a schema and a
/// Message to a channel that were already read.
pub struct Reader {
  priv source : &@io.BinaryReader
  priv profile : String
  priv mut chunk : BytesView?
  priv mut chunk_offset : Int32
  priv mut chunk_data_offset : Int64
  priv mut position : Int64
  priv mut ended : Bool
  priv schemas : Map[UInt16, Schema]
  priv channels : Map[UInt16, Channel]
}

///|
priv struct Cursor {
  bytes : BytesView
  mut offset : Int32
}

///|
fn Cursor::new(bytes : BytesView) -> Cursor {
  { bytes, offset: 0, }
}

///|
fn Cursor::remaining(self : Cursor) -> Int32 {
  self.bytes.length() - self.offset
}

///|
fn Cursor::take_view(
  self : Cursor,
  count : Int32,
) -> Result[BytesView, @errors.RosError] {
  if count < 0 || count > self.remaining() {
    return Err(@errors.RosError::invalid_data("truncated MCAP record"))
  }
  let start = self.offset
  let end = start + count
  self.offset = end
  Ok(self.bytes.unsafe_view(start~, end~))
}

///|
fn Cursor::take(
  self : Cursor,
  count : Int32,
) -> Result[Bytes, @errors.RosError] {
  match self.take_view(count) {
    Ok(view) => Ok(view.to_owned())
    Err(message) => Err(message)
  }
}

///|
fn Cursor::read_u8(self : Cursor) -> Result[Byte, @errors.RosError] {
  let offset = self.offset
  if offset >= self.bytes.length() {
    return Err(@errors.RosError::invalid_data("truncated MCAP record"))
  }
  self.offset = offset + 1
  Ok(self.bytes[offset])
}

///|
fn Cursor::read_u16(self : Cursor) -> Result[UInt16, @errors.RosError] {
  if self.remaining() < 2 {
    return Err(@errors.RosError::invalid_data("truncated MCAP record"))
  }
  let offset = self.offset
  self.offset = offset + 2
  Ok(self.bytes.unsafe_read_uint16_le(offset))
}

///|
fn Cursor::read_u32(self : Cursor) -> Result[UInt32, @errors.RosError] {
  if self.remaining() < 4 {
    return Err(@errors.RosError::invalid_data("truncated MCAP record"))
  }
  let offset = self.offset
  self.offset = offset + 4
  Ok(self.bytes.unsafe_read_uint32_le(offset))
}

///|
fn Cursor::read_u64(self : Cursor) -> Result[UInt64, @errors.RosError] {
  if self.remaining() < 8 {
    return Err(@errors.RosError::invalid_data("truncated MCAP record"))
  }
  let offset = self.offset
  self.offset = offset + 8
  Ok(self.bytes.unsafe_read_uint64_le(offset))
}

///|
fn Cursor::read_string(self : Cursor) -> Result[String, @errors.RosError] {
  let length = match self.read_u32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if length > MCAP_MAX_STRING_BYTES.reinterpret_as_uint() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "MCAP string exceeds the supported size limit",
      ),
    )
  }
  let bytes = match self.take_view(length.reinterpret_as_int()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let decoded = @utf8.decode(bytes) catch {
    err =>
      return Err(
        @errors.RosError::wrap(
          @errors.RosError::from_error(InvalidData, err),
          InvalidData,
          "MCAP string is not valid UTF-8",
        ),
      )
  }
  Ok(decoded)
}

///|
fn Cursor::finish(self : Cursor) -> Result[Unit, @errors.RosError] {
  if self.remaining() != 0 {
    return Err(
      @errors.RosError::invalid_data("unexpected trailing bytes in MCAP record"),
    )
  }
  Ok(())
}

///|
async fn read_exactly(
  source : &@io.BinaryReader,
  count : Int32,
  context : String,
) -> Result[Bytes, @errors.RosError] {
  let bytes = source.read_exactly(count) catch {
    UnexpectedEof =>
      return Err(@errors.RosError::invalid_data("truncated MCAP " + context))
    LengthLimitExceeded =>
      return Err(
        @errors.RosError::capacity_exceeded(
          "MCAP " + context + " exceeds the supported size limit",
        ),
      )
    err =>
      return Err(
        @errors.RosError::wrap(
          @errors.RosError::from_error(Io, err),
          Io,
          "failed to read MCAP " + context,
        ),
      )
  }
  Ok(bytes)
}

///|
async fn read_raw_record(
  source : &@io.BinaryReader,
) -> Result[(Byte, Bytes), @errors.RosError] {
  let header = source.peek_exactly(9) catch {
    UnexpectedEof =>
      return Err(@errors.RosError::invalid_data("truncated MCAP record header"))
    LengthLimitExceeded =>
      return Err(
        @errors.RosError::capacity_exceeded(
          "MCAP record header cannot be peeked within the supported size limit",
        ),
      )
    err =>
      return Err(
        @errors.RosError::wrap(
          @errors.RosError::from_error(Io, err),
          Io,
          "failed to peek MCAP record header",
        ),
      )
  }
  let opcode = header[0]
  let length = header.unsafe_read_uint64_le(1)
  source.drop_exactly(9) catch {
    UnexpectedEof =>
      return Err(@errors.RosError::invalid_data("truncated MCAP record header"))
    LengthLimitExceeded =>
      return Err(
        @errors.RosError::capacity_exceeded(
          "MCAP record header exceeds the supported size limit",
        ),
      )
    err =>
      return Err(
        @errors.RosError::wrap(
          @errors.RosError::from_error(Io, err),
          Io,
          "failed to read MCAP record header",
        ),
      )
  }
  if length > MCAP_MAX_RECORD_BYTES.to_uint64() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "MCAP record exceeds the 256 MiB size limit",
      ),
    )
  }
  let payload = match read_exactly(source, length.to_int(), "record payload") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((opcode, payload))
}

///|
async fn read_required_header(
  source : &@io.BinaryReader,
) -> Result[(String, Int64), @errors.RosError] {
  let magic = match read_exactly(source, MCAP_MAGIC.length(), "header magic") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if magic != MCAP_MAGIC {
    return Err(
      @errors.RosError::invalid_data("input does not start with MCAP magic"),
    )
  }
  let (opcode, payload) = match read_raw_record(source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if opcode != 0x01 {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP Header record must be the first record",
      ),
    )
  }
  let consumed = MCAP_MAGIC.length().to_int64() +
    9L +
    payload.length().to_int64()
  let cursor = Cursor::new(payload)
  let profile = match cursor.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if cursor.read_string() is Err(message) {
    return Err(message)
  }
  match cursor.finish() {
    Ok(_) => Ok((profile, consumed))
    Err(message) => Err(message)
  }
}

///|
pub async fn Reader::new(
  source : &@io.BinaryReader,
) -> Result[Reader, @errors.RosError] {
  let (profile, position) = match read_required_header(source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    source,
    profile,
    chunk: None,
    chunk_offset: 0,
    chunk_data_offset: 0L,
    position,
    ended: false,
    schemas: Map([]),
    channels: Map([]),
  })
}

///|
pub fn Reader::profile(self : Reader) -> String {
  self.profile
}

///|
/// Look up the schema with the given ID, if a Schema record with that ID has
/// been read.
pub fn Reader::schema(self : Reader, id : UInt16) -> Schema? {
  self.schemas.get(id)
}

///|
/// Look up the channel with the given ID, if a Channel record with that ID
/// has been read. This is how a message's channel ID becomes its topic.
pub fn Reader::channel(self : Reader, id : UInt16) -> Channel? {
  self.channels.get(id)
}

///|
/// Resolve a message's channel ID to the channel and its schema in one step.
///
/// Fails with `NotFound` when the channel has not been read or the channel
/// declares no schema.
pub fn Reader::resolve_channel(
  self : Reader,
  channel_id : UInt16,
) -> Result[(Channel, Schema), @errors.RosError] {
  let channel = match self.channels.get(channel_id) {
    Some(channel) => channel
    None =>
      return Err(
        @errors.RosError::not_found(
          "MCAP message references an unknown channel",
        ),
      )
  }
  let schema = match self.schemas.get(channel.schema_id) {
    Some(schema) => schema
    None =>
      return Err(
        @errors.RosError::not_found("MCAP channel references a missing schema"),
      )
  }
  Ok((channel, schema))
}

///|
/// Record a Schema in the reader table. Duplicate IDs must be identical.
fn Reader::observe_schema(
  self : Reader,
  schema : Schema,
) -> Result[Unit, @errors.RosError] {
  if schema.id == 0U.to_uint16() {
    return Ok(())
  }
  match self.schemas.get(schema.id) {
    Some(existing) if existing.name != schema.name ||
      existing.encoding != schema.encoding ||
      existing.data != schema.data =>
      Err(
        @errors.RosError::invalid_data(
          "MCAP schema ID is reused with different contents",
        ),
      )
    Some(_) => Ok(())
    None => {
      self.schemas.set(schema.id, schema)
      Ok(())
    }
  }
}

///|
/// Record a Channel in the reader table. Duplicate IDs must be identical and
/// the channel must refer to a schema that was already read.
fn Reader::observe_channel(
  self : Reader,
  channel : Channel,
) -> Result[Unit, @errors.RosError] {
  if channel.schema_id != 0U.to_uint16() &&
    self.schemas.get(channel.schema_id) is None {
    return Err(
      @errors.RosError::not_found("MCAP channel references a missing schema"),
    )
  }
  match self.channels.get(channel.id) {
    Some(existing) if existing.schema_id != channel.schema_id ||
      existing.topic != channel.topic ||
      existing.message_encoding != channel.message_encoding ||
      existing.metadata != channel.metadata =>
      Err(
        @errors.RosError::invalid_data(
          "MCAP channel ID is reused with different contents",
        ),
      )
    Some(_) => Ok(())
    None => {
      self.channels.set(channel.id, channel)
      Ok(())
    }
  }
}

///|
fn Reader::parse_record(
  self : Reader,
  opcode : Byte,
  payload : BytesView,
  payload_offset : Int64,
) -> Result[Record?, @errors.RosError] {
  let cursor = Cursor::new(payload)
  match opcode {
    0x03 => {
      let id = match cursor.read_u16() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let name = match cursor.read_string() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let encoding = match cursor.read_string() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let data_length = match cursor.read_u32() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let data = match cursor.take(data_length.reinterpret_as_int()) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if cursor.finish() is Err(message) {
        return Err(message)
      }
      let schema = Schema::{ id, name, encoding, data, }
      if self.observe_schema(schema) is Err(message) {
        return Err(message)
      }
      Ok(Some(Schema(schema)))
    }
    0x04 => {
      let id = match cursor.read_u16() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let schema_id = match cursor.read_u16() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let topic = match cursor.read_string() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let message_encoding = match cursor.read_string() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let metadata_length = match cursor.read_u32() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let metadata_bytes = match
        cursor.take_view(metadata_length.reinterpret_as_int()) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if cursor.finish() is Err(message) {
        return Err(message)
      }
      let metadata = match parse_string_map(metadata_bytes) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let channel = Channel::{
        id,
        schema_id,
        topic,
        message_encoding,
        metadata,
      }
      if self.observe_channel(channel) is Err(message) {
        return Err(message)
      }
      Ok(Some(Channel(channel)))
    }
    0x05 => {
      let channel_id = match cursor.read_u16() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let sequence = match cursor.read_u32() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let log_time_ns = match cursor.read_u64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let publish_time_ns = match cursor.read_u64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if self.channels.get(channel_id) is None {
        return Err(
          @errors.RosError::not_found(
            "MCAP message references an unknown channel",
          ),
        )
      }
      let data_offset = payload_offset + cursor.offset.to_int64()
      let data = match cursor.take_view(cursor.remaining()) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      Ok(
        Some(
          Message({
            channel_id,
            sequence,
            log_time_ns,
            publish_time_ns,
            data,
            data_offset,
          }),
        ),
      )
    }
    0x0C => {
      let name = match cursor.read_string() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let metadata_length = match cursor.read_u32() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let metadata_bytes = match
        cursor.take_view(metadata_length.reinterpret_as_int()) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if cursor.finish() is Err(message) {
        return Err(message)
      }
      let entries = match parse_string_map(metadata_bytes) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      Ok(Some(Metadata({ name, entries, })))
    }
    0x0F => {
      if cursor.take_view(4) is Err(message) {
        return Err(message)
      }
      match cursor.finish() {
        Ok(_) => Ok(Some(DataEnd))
        Err(message) => Err(message)
      }
    }
    _ => Ok(None)
  }
}

///|
/// Decode an MCAP `Map<string, string>` payload.
fn parse_string_map(
  bytes : BytesView,
) -> Result[Array[(String, String)], @errors.RosError] {
  let cursor = Cursor::new(bytes)
  let entries : Array[(String, String)] = []
  while cursor.remaining() > 0 {
    let key = match cursor.read_string() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let value = match cursor.read_string() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    entries.push((key, value))
  }
  Ok(entries)
}

///|
async fn drop_record_bytes(
  source : &@io.BinaryReader,
  count : Int32,
) -> Result[Unit, @errors.RosError] {
  source.drop_exactly(count) catch {
    UnexpectedEof =>
      return Err(@errors.RosError::invalid_data("truncated MCAP record"))
    LengthLimitExceeded =>
      return Err(
        @errors.RosError::capacity_exceeded(
          "MCAP record exceeds the supported size limit",
        ),
      )
    err =>
      return Err(
        @errors.RosError::wrap(
          @errors.RosError::from_error(Io, err),
          Io,
          "failed to read MCAP record",
        ),
      )
  }
  Ok(())
}

///|

///|
/// The uncompressed record region of a Chunk record and the byte offset of
/// that region inside the chunk payload.
priv struct ChunkBody {
  records : BytesView
  records_offset : Int64
}

///|
/// Parse a Chunk record and return a view of its uncompressed records. The
/// view keeps the chunk bytes alive, so records inside the chunk are returned
/// as views instead of copies.
fn parse_chunk(payload : BytesView) -> Result[ChunkBody, @errors.RosError] {
  let cursor = Cursor::new(payload)
  for _ in 0..<2 {
    if cursor.read_u64() is Err(message) {
      return Err(message)
    }
  }
  let uncompressed_size = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let expected_crc = match cursor.read_u32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let compression = match cursor.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let compressed_size = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if compression != "" {
    return Err(
      @errors.RosError::unsupported(
        "unsupported MCAP chunk compression: " + compression,
      ),
    )
  }
  if compressed_size > MCAP_MAX_RECORD_BYTES.to_uint64() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "MCAP chunk exceeds the 256 MiB size limit",
      ),
    )
  }
  if uncompressed_size != compressed_size {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP uncompressed chunk size does not match its record data",
      ),
    )
  }
  let records_offset = cursor.offset.to_int64()
  let records = match cursor.take_view(compressed_size.to_int()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if cursor.finish() is Err(message) {
    return Err(message)
  }
  if expected_crc != 0 && crc32(records) != expected_crc {
    return Err(@errors.RosError::invalid_data("MCAP chunk CRC32 mismatch"))
  }
  Ok({ records, records_offset, })
}

///|
fn crc32_tables() -> FixedArray[FixedArray[UInt32]] {
  let tables = FixedArray::make(8, FixedArray::make(256, 0U))
  for table_index in 0..<8 {
    tables[table_index] = FixedArray::make(256, 0U)
  }
  for index in 0..<256 {
    let mut crc = index.reinterpret_as_uint()
    for _ in 0..<8 {
      crc = if (crc & 1U) == 1U { (crc >> 1) ^ 0xEDB88320U } else { crc >> 1 }
    }
    tables[0][index] = crc
  }
  for table_index in 1..<8 {
    for index in 0..<256 {
      let previous = tables[table_index - 1][index]
      tables[table_index][index] = (previous >> 8) ^
        tables[0][(previous & 0xFFU).reinterpret_as_int()]
    }
  }
  tables
}

///|
let crc32_lookup : FixedArray[FixedArray[UInt32]] = crc32_tables()

///|
fn crc32(bytes : BytesView) -> UInt32 {
  let mut crc = 0xFFFFFFFFU
  let length = bytes.length()
  let mut index = 0
  while index + 8 <= length {
    crc = crc ^ bytes.unsafe_read_uint32_le(index)
    crc = crc32_lookup[7][(crc & 0xFFU).reinterpret_as_int()] ^
      crc32_lookup[6][((crc >> 8) & 0xFFU).reinterpret_as_int()] ^
      crc32_lookup[5][((crc >> 16) & 0xFFU).reinterpret_as_int()] ^
      crc32_lookup[4][(crc >> 24).reinterpret_as_int()] ^
      crc32_lookup[3][bytes[index + 4].to_int() & 0xFF] ^
      crc32_lookup[2][bytes[index + 5].to_int() & 0xFF] ^
      crc32_lookup[1][bytes[index + 6].to_int() & 0xFF] ^
      crc32_lookup[0][bytes[index + 7].to_int() & 0xFF]
    index += 8
  }
  while index < length {
    let table_index = ((crc ^ bytes[index].to_int().reinterpret_as_uint()) &
    0xFFU).reinterpret_as_int()
    crc = (crc >> 8) ^ crc32_lookup[0][table_index]
    index += 1
  }
  crc ^ 0xFFFFFFFFU
}

///|
fn next_record_in_chunk(
  bytes : BytesView,
  offset : Int32,
) -> Result[(Byte, BytesView, Int32), @errors.RosError] {
  let cursor = Cursor::new(bytes)
  cursor.offset = offset
  let opcode = match cursor.read_u8() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let length = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if length > MCAP_MAX_RECORD_BYTES.to_uint64() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "MCAP record inside chunk exceeds the size limit",
      ),
    )
  }
  let payload = match cursor.take_view(length.to_int()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((opcode, payload, cursor.offset))
}

///|
/// Read the next record. Unknown MCAP records are skipped, and chunk records
/// without compression are expanded into the same record stream as unchunked
/// files.
///
/// A `Record::Message` payload is a view of the bytes read from the file. The
/// view keeps its backing bytes alive, so it stays valid after later calls;
/// reading a message never copies its payload.
///
/// Every message also carries `Message::data_offset`, the byte offset of its
/// payload in the source, so a caller that stores it can read the payload again
/// without walking the record stream a second time.
pub async fn Reader::next_record(
  self : Reader,
) -> Result[Record?, @errors.RosError] {
  if self.ended {
    return Ok(None)
  }
  while true {
    match self.chunk {
      Some(bytes) if self.chunk_offset < bytes.length() => {
        let payload_offset = self.chunk_data_offset +
          self.chunk_offset.to_int64() +
          9L
        let (opcode, payload, next_offset) = match
          next_record_in_chunk(bytes, self.chunk_offset) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        self.chunk_offset = next_offset
        match self.parse_record(opcode, payload, payload_offset) {
          Ok(Some(DataEnd)) => {
            self.ended = true
            self.chunk = None
            return Ok(Some(DataEnd))
          }
          Ok(Some(record)) => return Ok(Some(record))
          Ok(None) => ()
          Err(message) => return Err(message)
        }
      }
      Some(_) => {
        self.chunk = None
        self.chunk_offset = 0
      }
      None => {
        let header_opt = try self.source.peek_exactly(9) catch {
          UnexpectedEof => None
          LengthLimitExceeded => None
          err =>
            return Err(
              @errors.RosError::wrap(
                @errors.RosError::from_error(Io, err),
                Io,
                "failed to peek MCAP record header",
              ),
            )
        } noraise {
          header => Some(header)
        }
        match header_opt {
          Some(header) => {
            let opcode = header[0]
            let length = header.unsafe_read_uint64_le(1)
            if length <= MCAP_MAX_RECORD_BYTES.to_uint64() {
              let total = 9 + length.to_int()
              if total <= MCAP_PEEK_RECORD_MAX_BYTES {
                let record_opt = try self.source.peek_exactly(total) catch {
                  UnexpectedEof => None
                  LengthLimitExceeded => None
                  err =>
                    return Err(
                      @errors.RosError::wrap(
                        @errors.RosError::from_error(Io, err),
                        Io,
                        "failed to peek MCAP record",
                      ),
                    )
                } noraise {
                  record_view => Some(record_view)
                }
                match record_opt {
                  Some(record_view) => {
                    let payload = record_view.unsafe_view(start=9, end=total)
                    let payload_offset = self.position + 9L
                    if opcode == 0x06 {
                      // The peeked payload is invalidated by the next read, so
                      // the chunk is copied once and its records are views.
                      let owned = payload.to_owned()
                      let parsed_chunk = parse_chunk(owned.exact_view())
                      if drop_record_bytes(self.source, total) is Err(message) {
                        return Err(message)
                      }
                      self.position += total.to_int64()
                      match parsed_chunk {
                        Ok(chunk) => {
                          self.chunk = Some(chunk.records)
                          self.chunk_data_offset = payload_offset +
                            chunk.records_offset
                          self.chunk_offset = 0
                          continue
                        }
                        Err(message) => return Err(message)
                      }
                    }
                    // Message payload views must outlive the peek buffer, so a
                    // message record is copied before it is parsed.
                    let parsed = if opcode == 0x05 {
                      let owned = payload.to_owned()
                      self.parse_record(
                        opcode,
                        owned.exact_view(),
                        payload_offset,
                      )
                    } else {
                      self.parse_record(opcode, payload, payload_offset)
                    }
                    if drop_record_bytes(self.source, total) is Err(message) {
                      return Err(message)
                    }
                    self.position += total.to_int64()
                    match parsed {
                      Ok(Some(DataEnd)) => {
                        self.ended = true
                        return Ok(Some(DataEnd))
                      }
                      Ok(Some(record)) => return Ok(Some(record))
                      Ok(None) => continue
                      Err(message) => return Err(message)
                    }
                  }
                  None => ()
                }
              }
            }
          }
          None => ()
        }
        let payload_offset = self.position + 9L
        let (opcode, payload) = match read_raw_record(self.source) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        self.position += 9L + payload.length().to_int64()
        if opcode == 0x06 {
          let chunk = match parse_chunk(payload.exact_view()) {
            Ok(value) => value
            Err(message) => return Err(message)
          }
          self.chunk = Some(chunk.records)
          self.chunk_data_offset = payload_offset + chunk.records_offset
          self.chunk_offset = 0
          continue
        }
        match self.parse_record(opcode, payload.exact_view(), payload_offset) {
          Ok(Some(DataEnd)) => {
            self.ended = true
            return Ok(Some(DataEnd))
          }
          Ok(Some(record)) => return Ok(Some(record))
          Ok(None) => ()
          Err(message) => return Err(message)
        }
      }
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("MCAP reader stopped unexpectedly"))
  }
}
