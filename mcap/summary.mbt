///|
/// A Chunk Index record: the location of one Chunk record and its Message
/// Index records. Offsets are absolute byte offsets in the file.
pub struct ChunkIndex {
  /// Earliest message log time in the chunk, or zero when it has no messages.
  message_start_time_ns : UInt64
  /// Latest message log time in the chunk, or zero when it has no messages.
  message_end_time_ns : UInt64
  chunk_start_offset : Int64
  /// Length of the Chunk record including its 9-byte record header.
  chunk_length : Int64
  /// Absolute file offsets of the Message Index records, keyed by channel ID.
  message_index_offsets : Map[UInt16, Int64]
  message_index_length : Int64
  compression : String
  compressed_size : Int64
  uncompressed_size : Int64
}

///|
/// A Message Index record for one channel inside a chunk. Each record offset
/// is relative to the start of the chunk's uncompressed records data.
pub struct MessageIndex {
  /// Channel ID of every record in `records`.
  channel_id : UInt16
  /// `(log_time_ns, relative_record_offset)` pairs.
  records : Array[(UInt64, Int64)]
}

///|
/// The Statistics record of an MCAP summary section. Times are zero when the
/// file contains no messages.
pub struct Statistics {
  message_count : UInt64
  schema_count : UInt16
  channel_count : UInt32
  attachment_count : UInt32
  metadata_count : UInt32
  chunk_count : UInt32
  message_start_time_ns : UInt64
  message_end_time_ns : UInt64
  /// Per-channel message counts; empty when the writer did not record them.
  channel_message_counts : Map[UInt16, UInt64]
}

///|
pub struct MetadataIndex {
  offset : Int64
  /// Length of the Metadata record including its 9-byte record header.
  length : Int64
  name : String
}

///|
/// Records parsed from the summary section. The section is optional and may
/// be incomplete, so fields can be empty; callers decide whether the summary
/// is usable.
pub struct Summary {
  schemas : Map[UInt16, Schema]
  channels : Map[UInt16, Channel]
  chunk_indexes : Array[ChunkIndex]
  statistics : Statistics?
  metadata_indexes : Array[MetadataIndex]
}

///|
/// A top-level data section record that affects channel order or chunk
/// placement. Schema and Metadata records are not included.
pub enum DataSectionEntry {
  /// A Schema record with this schema ID.
  Schema(UInt16)
  /// A Channel record with this channel ID.
  Channel(UInt16)
  /// A Chunk record starting at this absolute file offset.
  Chunk(Int64)
}

///|
/// One Schema, Channel, Message, or Metadata record inside a chunk in file
/// order.
pub enum ChunkEntry {
  SchemaRecord(Schema)
  ChannelRecord(Channel)
  MessageRecord(IndexedMessage)
  MetadataRecord(Metadata)
}

///|
/// Schema, channel, and metadata records found at the top level of the data
/// section. Chunk records are skipped without reading their contents.
pub struct DataIndex {
  /// Top-level Schema records keyed by ID.
  schemas : Map[UInt16, Schema]
  /// Top-level Channel records keyed by ID.
  channels : Map[UInt16, Channel]
  /// Top-level Metadata records in file order.
  metadata : Array[Metadata]
  /// Number of top-level Chunk records.
  chunk_count : UInt32
  /// Number of Message records outside chunks.
  unchunked_message_count : UInt64
  /// Top-level Channel and Chunk records in file order.
  entries : Array[DataSectionEntry]
}

///|
/// One indexed message record. `payload_offset` is the absolute file offset of
/// the payload and `payload_length` its byte length.
pub struct IndexedMessage {
  channel_id : UInt16
  log_time_ns : UInt64
  payload_offset : Int64
  payload_length : Int32
}

///|
/// The header and Message Index records of one chunk, together with its
/// messages and supporting records in file order.
pub struct ChunkData {
  /// Absolute file offset of the chunk's uncompressed records data.
  records_offset : Int64
  records_length : Int64
  message_indexes : Array[MessageIndex]
  /// Every Message record in the chunk in file order.
  messages : Array[IndexedMessage]
  /// Schema records inside the chunk in file order.
  schemas : Array[Schema]
  /// Channel records inside the chunk in file order.
  channels : Array[Channel]
  /// Metadata records inside the chunk in file order.
  metadata : Array[Metadata]
  /// Schema, Channel, Message, and Metadata records inside the chunk in file
  /// order.
  entries : Array[ChunkEntry]
  /// True when the Message Index records cover every Message record in the
  /// chunk with matching offset, channel ID, and log time.
  fully_indexed : Bool
}

///|
priv struct McapFooter {
  summary_start : Int64
  summary_offset_start : Int64
  footer_start : Int64
  header_end : Int64
}

///|
async fn mcap_file_size(file : @fs.File) -> Result[Int64, @errors.RosError] {
  let size = file.size() catch {
    err =>
      return Err(
        @errors.RosError::wrap(
          @errors.RosError::from_error(Io, err),
          Io,
          "failed to stat MCAP file",
        ),
      )
  }
  Ok(size)
}

///|
async fn mcap_read_at(
  file : @fs.File,
  offset : Int64,
  count : Int32,
  context : String,
) -> Result[Bytes, @errors.RosError] {
  if offset < 0L {
    return Err(
      @errors.RosError::invalid_data("MCAP " + context + " offset is negative"),
    )
  }
  read_exactly(file.at(offset), count, context)
}

///|
fn u64_to_offset(
  value : UInt64,
  context : String,
) -> Result[Int64, @errors.RosError] {
  if value > 0x7FFFFFFFFFFFFFFFUL {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP " + context + " exceeds the supported range",
      ),
    )
  }
  Ok(value.reinterpret_as_int64())
}

///|
fn checked_add_offset(
  a : Int64,
  b : Int64,
  context : String,
) -> Result[Int64, @errors.RosError] {
  if b < 0L || a > 0x7FFFFFFFFFFFFFFFL - b {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP " + context + " exceeds the supported range",
      ),
    )
  }
  Ok(a + b)
}

///|
async fn read_mcap_footer(
  file : @fs.File,
) -> Result[McapFooter?, @errors.RosError] {
  let size = match mcap_file_size(file) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if size < 8L {
    return Err(@errors.RosError::invalid_data("truncated MCAP file"))
  }
  let trailing = match mcap_read_at(file, size - 8L, 8, "trailing magic") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let footer_start = size - 8L - 29L
  if trailing != MCAP_MAGIC {
    if footer_start >= 0L {
      let footer_header = match
        mcap_read_at(file, footer_start, 9, "footer record header") {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if footer_header[0] == 0x02 &&
        footer_header.unsafe_read_uint64_le(1) == 20UL {
        return Err(
          @errors.RosError::invalid_data("input does not end with MCAP magic"),
        )
      }
    }
    return Ok(None)
  }
  if footer_start < 0L {
    return Err(@errors.RosError::invalid_data("truncated MCAP footer"))
  }
  let record_header = match
    mcap_read_at(file, footer_start, 9, "footer record header") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if record_header[0] != 0x02 {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP file does not end with a Footer record",
      ),
    )
  }
  let footer_length = record_header.unsafe_read_uint64_le(1)
  if footer_length != 20UL {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP Footer record has an unexpected length",
      ),
    )
  }
  let payload = match
    mcap_read_at(file, footer_start + 9L, 20, "footer record") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let summary_start = match
    u64_to_offset(payload.unsafe_read_uint64_le(0), "summary start") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let summary_offset_start = match
    u64_to_offset(payload.unsafe_read_uint64_le(8), "summary offset start") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if summary_start == 0L {
    return Ok(
      Some({
        summary_start,
        summary_offset_start,
        footer_start,
        header_end: 0L,
      }),
    )
  }
  let (_, header_end) = match read_required_header(file.at(0L)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if summary_start < header_end {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP summary start points into the file header",
      ),
    )
  }
  if summary_start > footer_start {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP summary start points past the footer",
      ),
    )
  }
  if summary_offset_start != 0L {
    if summary_offset_start < summary_start ||
      summary_offset_start > footer_start {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP summary offset start is outside the summary section",
        ),
      )
    }
  }
  Ok(Some({ summary_start, summary_offset_start, footer_start, header_end, }))
}

///|
fn parse_u16_u64_map(
  cursor : Cursor,
  context : String,
) -> Result[Map[UInt16, UInt64], @errors.RosError] {
  let byte_length = match cursor.read_u32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let byte_length = match u32_length_to_int(byte_length, context + " map") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if byte_length % 10 != 0 {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP " + context + " map length is not a multiple of 10 bytes",
      ),
    )
  }
  let bytes = match cursor.take_view(byte_length) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let entries = Cursor::new(bytes)
  let map : Map[UInt16, UInt64] = Map([])
  while entries.remaining() > 0 {
    let key = match entries.read_u16() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let value = match entries.read_u64() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if map.contains(key) {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP " + context + " map contains a duplicate key",
        ),
      )
    }
    map.set(key, value)
  }
  Ok(map)
}

///|
fn parse_chunk_index_record(
  payload : BytesView,
) -> Result[ChunkIndex, @errors.RosError] {
  let cursor = Cursor::new(payload)
  let message_start_time_ns = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message_end_time_ns = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let chunk_start_offset = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let chunk_length = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let offsets = match
    parse_u16_u64_map(cursor, "chunk index message index offsets") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message_index_length = match cursor.read_u64() {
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
  let uncompressed_size = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if cursor.finish() is Err(message) {
    return Err(message)
  }
  let chunk_start_offset = match
    u64_to_offset(chunk_start_offset, "chunk start offset") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let chunk_length = match u64_to_offset(chunk_length, "chunk length") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message_index_length = match
    u64_to_offset(message_index_length, "message index length") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let compressed_size = match
    u64_to_offset(compressed_size, "compressed size") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let uncompressed_size = match
    u64_to_offset(uncompressed_size, "uncompressed size") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message_index_offsets : Map[UInt16, Int64] = Map([])
  for (channel_id, offset) in offsets.to_array() {
    let offset = match u64_to_offset(offset, "message index offset") {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    message_index_offsets.set(channel_id, offset)
  }
  Ok({
    message_start_time_ns,
    message_end_time_ns,
    chunk_start_offset,
    chunk_length,
    message_index_offsets,
    message_index_length,
    compression,
    compressed_size,
    uncompressed_size,
  })
}

///|
fn parse_statistics_record(
  payload : BytesView,
) -> Result[Statistics, @errors.RosError] {
  let cursor = Cursor::new(payload)
  let message_count = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let schema_count = match cursor.read_u16() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let channel_count = match cursor.read_u32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let attachment_count = match cursor.read_u32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let metadata_count = match cursor.read_u32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let chunk_count = match cursor.read_u32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message_start_time_ns = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message_end_time_ns = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let channel_message_counts = match
    parse_u16_u64_map(cursor, "statistics channel message counts") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if cursor.finish() is Err(message) {
    return Err(message)
  }
  Ok({
    message_count,
    schema_count,
    channel_count,
    attachment_count,
    metadata_count,
    chunk_count,
    message_start_time_ns,
    message_end_time_ns,
    channel_message_counts,
  })
}

///|
fn parse_message_index_record(
  payload : BytesView,
) -> Result[MessageIndex, @errors.RosError] {
  let cursor = Cursor::new(payload)
  let channel_id = match cursor.read_u16() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let byte_length = match cursor.read_u32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let byte_length = match
    u32_length_to_int(byte_length, "message index records") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if byte_length % 16 != 0 {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP message index records length is not a multiple of 16 bytes",
      ),
    )
  }
  let bytes = match cursor.take_view(byte_length) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if cursor.finish() is Err(message) {
    return Err(message)
  }
  let entries = Cursor::new(bytes)
  let records : Array[(UInt64, Int64)] = []
  while entries.remaining() > 0 {
    let timestamp = match entries.read_u64() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let offset = match entries.read_u64() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let offset = match u64_to_offset(offset, "message record offset") {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    records.push((timestamp, offset))
  }
  Ok({ channel_id, records, })
}

///|
fn parse_metadata_index_record(
  payload : BytesView,
) -> Result[MetadataIndex, @errors.RosError] {
  let cursor = Cursor::new(payload)
  let offset = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let length = match cursor.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let name = match cursor.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if cursor.finish() is Err(message) {
    return Err(message)
  }
  let offset = match u64_to_offset(offset, "metadata index offset") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let length = match u64_to_offset(length, "metadata index length") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ offset, length, name, })
}

///|
/// Read the Footer and the summary section of an MCAP file.
///
/// Returns `Ok(None)` when the file has no Footer or the Footer declares no
/// summary section. Returns `Err(InvalidData)` for malformed summary offsets
/// or record boundaries, and duplicate schema or channel IDs with different
/// contents. A summary that lacks Statistics, Chunk Index, or Channel records
/// is returned as-is; consumers decide whether it is complete enough to use.
/// The Footer `summary_crc` and Summary Offset records are not verified.
pub async fn read_summary(
  file : @fs.File,
) -> Result[Summary?, @errors.RosError] {
  let footer = match read_mcap_footer(file) {
    Ok(Some(value)) => value
    Ok(None) => return Ok(None)
    Err(message) => return Err(message)
  }
  if footer.summary_start == 0L {
    return Ok(None)
  }
  let summary_end = if footer.summary_offset_start != 0L {
    footer.summary_offset_start
  } else {
    footer.footer_start
  }
  let schemas_raw : Array[Schema] = []
  let channels_raw : Array[Channel] = []
  let chunk_indexes : Array[ChunkIndex] = []
  let metadata_indexes : Array[MetadataIndex] = []
  let mut statistics : Statistics? = None
  let mut position = footer.summary_start
  while position < summary_end {
    if position > summary_end - 9L {
      return Err(
        @errors.RosError::invalid_data("truncated MCAP summary record header"),
      )
    }
    let record_header = match
      mcap_read_at(file, position, 9, "summary record header") {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let opcode = record_header[0]
    let length = record_header.unsafe_read_uint64_le(1)
    if length > MCAP_MAX_RECORD_BYTES.to_uint64() {
      return Err(
        @errors.RosError::capacity_exceeded(
          "MCAP summary record exceeds the 256 MiB size limit",
        ),
      )
    }
    let payload_offset = position + 9L
    let payload_end = match
      checked_add_offset(
        payload_offset,
        length.reinterpret_as_int64(),
        "summary record end",
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if payload_end > summary_end {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP summary record crosses the end of the summary section",
        ),
      )
    }
    match opcode {
      0x03 | 0x04 | 0x08 | 0x0B | 0x0D => {
        let payload = match
          mcap_read_at(
            file,
            payload_offset,
            length.to_int(),
            "summary record payload",
          ) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        match opcode {
          0x03 =>
            match parse_schema_record(payload.exact_view()) {
              Ok(schema) => schemas_raw.push(schema)
              Err(message) => return Err(message)
            }
          0x04 =>
            match parse_channel_record(payload.exact_view()) {
              Ok(channel) => channels_raw.push(channel)
              Err(message) => return Err(message)
            }
          0x08 =>
            match parse_chunk_index_record(payload.exact_view()) {
              Ok(chunk) => chunk_indexes.push(chunk)
              Err(message) => return Err(message)
            }
          0x0B =>
            if statistics is Some(_) {
              return Err(
                @errors.RosError::invalid_data(
                  "MCAP summary contains more than one Statistics record",
                ),
              )
            } else {
              match parse_statistics_record(payload.exact_view()) {
                Ok(value) => statistics = Some(value)
                Err(message) => return Err(message)
              }
            }
          _ =>
            match parse_metadata_index_record(payload.exact_view()) {
              Ok(index) => metadata_indexes.push(index)
              Err(message) => return Err(message)
            }
        }
      }
      _ => ()
    }
    position = payload_end
  }
  let schemas : Map[UInt16, Schema] = Map([])
  for schema in schemas_raw {
    if merge_schema_record(schemas, schema) is Err(message) {
      return Err(message)
    }
  }
  let channels : Map[UInt16, Channel] = Map([])
  for channel in channels_raw {
    if merge_channel_record(channels, channel) is Err(message) {
      return Err(message)
    }
  }
  let data_limit = footer.summary_start
  let seen_chunk_offsets : Set[Int64] = Set([])
  for chunk in chunk_indexes {
    if chunk.chunk_start_offset < footer.header_end || chunk.chunk_length < 9L {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP chunk index points outside the data section",
        ),
      )
    }
    if chunk.message_start_time_ns > chunk.message_end_time_ns {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP chunk index message time range is reversed",
        ),
      )
    }
    let chunk_end = match
      checked_add_offset(
        chunk.chunk_start_offset,
        chunk.chunk_length,
        "chunk end",
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if chunk_end > data_limit {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP chunk index points outside the data section",
        ),
      )
    }
    if seen_chunk_offsets.contains(chunk.chunk_start_offset) {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP summary contains duplicate chunk indexes",
        ),
      )
    }
    seen_chunk_offsets.insert(chunk.chunk_start_offset)
    let message_index_end = match
      checked_add_offset(
        chunk_end,
        chunk.message_index_length,
        "chunk message index end",
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if message_index_end > data_limit {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP chunk message indexes point outside the data section",
        ),
      )
    }
    for (_, offset) in chunk.message_index_offsets.to_array() {
      if offset < chunk_end || offset >= message_index_end {
        return Err(
          @errors.RosError::invalid_data(
            "MCAP message index offset is outside the chunk's message index range",
          ),
        )
      }
    }
    if chunk.compression == "" &&
      chunk.compressed_size != chunk.uncompressed_size {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP uncompressed chunk size does not match its record data",
        ),
      )
    }
  }
  match statistics {
    Some(value) =>
      if value.message_start_time_ns > value.message_end_time_ns {
        return Err(
          @errors.RosError::invalid_data(
            "MCAP statistics message time range is reversed",
          ),
        )
      }
    None => ()
  }
  for index in metadata_indexes {
    if index.offset < footer.header_end || index.length < 9L {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP metadata index points outside the data section",
        ),
      )
    }
    let metadata_end = match
      checked_add_offset(index.offset, index.length, "metadata index end") {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if metadata_end > data_limit {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP metadata index points outside the data section",
        ),
      )
    }
  }
  Ok(Some({ schemas, channels, chunk_indexes, statistics, metadata_indexes, }))
}

///|
/// Read Schema, Channel, and Metadata records from the top level of the data
/// section. Chunk records are skipped by their record length, so message
/// payloads are not read. Top-level Channel and Chunk records are reported in
/// file order.
///
/// Returns `Ok(None)` when a Data End record is not found before EOF or the
/// end of the data section, so callers can fall back to sequential reading.
/// Malformed records return `Err`.
pub async fn read_data_index(
  file : @fs.File,
) -> Result[DataIndex?, @errors.RosError] {
  let size = match mcap_file_size(file) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let data_limit = match read_mcap_footer(file) {
    Ok(Some(footer)) =>
      if footer.summary_start != 0L {
        footer.summary_start
      } else {
        footer.footer_start
      }
    Ok(None) => size
    Err(message) => return Err(message)
  }
  let (_, header_end) = match read_required_header(file.at(0L)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let schemas : Map[UInt16, Schema] = Map([])
  let channels : Map[UInt16, Channel] = Map([])
  let metadata : Array[Metadata] = []
  let entries : Array[DataSectionEntry] = []
  let mut chunk_count = 0U
  let mut unchunked_message_count = 0UL
  let mut position = header_end
  while true {
    if position >= data_limit || position > data_limit - 9L {
      return Ok(None)
    }
    let record_header = match mcap_read_at(file, position, 9, "record header") {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let opcode = record_header[0]
    let length_u64 = record_header.unsafe_read_uint64_le(1)
    if length_u64 > MCAP_MAX_RECORD_BYTES.to_uint64() {
      return Err(
        @errors.RosError::capacity_exceeded(
          "MCAP record exceeds the 256 MiB size limit",
        ),
      )
    }
    let payload_offset = position + 9L
    let length = length_u64.reinterpret_as_int64()
    if length > data_limit - payload_offset {
      return Ok(None)
    }
    match opcode {
      0x03 => {
        let payload = match
          mcap_read_at(file, payload_offset, length.to_int(), "record payload") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        let schema = match parse_schema_record(payload.exact_view()) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        entries.push(Schema(schema.id))
        if merge_schema_record(schemas, schema) is Err(message) {
          return Err(message)
        }
      }
      0x04 => {
        let payload = match
          mcap_read_at(file, payload_offset, length.to_int(), "record payload") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        let channel = match parse_channel_record(payload.exact_view()) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        entries.push(Channel(channel.id))
        if merge_channel_record(channels, channel) is Err(message) {
          return Err(message)
        }
      }
      0x0C => {
        let payload = match
          mcap_read_at(file, payload_offset, length.to_int(), "record payload") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        match parse_metadata_record(payload.exact_view()) {
          Ok(value) => metadata.push(value)
          Err(message) => return Err(message)
        }
      }
      0x05 => unchunked_message_count += 1UL
      0x06 => {
        chunk_count += 1U
        entries.push(Chunk(position))
      }
      0x0F => {
        if length != 4L {
          return Err(
            @errors.RosError::invalid_data(
              "MCAP Data End record must be 4 bytes",
            ),
          )
        }
        return Ok(
          Some({
            schemas,
            channels,
            metadata,
            chunk_count,
            unchunked_message_count,
            entries,
          }),
        )
      }
      _ => ()
    }
    position = payload_offset + length
  } nobreak {
    Err(@errors.RosError::invalid_state("MCAP data scan stopped unexpectedly"))
  }
}

///|
/// Read one chunk's header, its records, and its Message Index records.
///
/// Every record header inside the chunk is walked without reading message
/// payloads. Schema, Channel, and Metadata records are parsed in file order,
/// and all Message records are validated against the Message Index records.
/// `fully_indexed` is false when the index does not cover every Message record
/// with matching offset, channel ID, and log time; callers should then use the
/// sequential reader. The chunk CRC is not verified.
///
/// Fails with `Unsupported` for compressed chunks and `InvalidData` when the
/// chunk header, chunk index, message index records, or message records are
/// malformed or disagree with each other.
pub async fn read_chunk_data(
  file : @fs.File,
  chunk : ChunkIndex,
) -> Result[ChunkData, @errors.RosError] {
  let size = match mcap_file_size(file) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (data_limit, lower_bound) = match read_mcap_footer(file) {
    Ok(Some(footer)) =>
      (
        if footer.summary_start != 0L {
          footer.summary_start
        } else {
          footer.footer_start
        },
        if footer.header_end > 0L {
          footer.header_end
        } else {
          8L
        },
      )
    Ok(None) => (size, 8L)
    Err(message) => return Err(message)
  }
  if chunk.chunk_start_offset < lower_bound || chunk.chunk_length < 49L {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP chunk index points outside the data section",
      ),
    )
  }
  let chunk_end = match
    checked_add_offset(
      chunk.chunk_start_offset,
      chunk.chunk_length,
      "chunk end",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if chunk_end > data_limit {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP chunk index points outside the data section",
      ),
    )
  }
  let record_header = match
    mcap_read_at(file, chunk.chunk_start_offset, 9, "chunk record header") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if record_header[0] != 0x06 {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP chunk index does not point to a Chunk record",
      ),
    )
  }
  let chunk_payload_length = record_header.unsafe_read_uint64_le(1)
  if chunk_payload_length > MCAP_MAX_RECORD_BYTES.to_uint64() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "MCAP chunk exceeds the 256 MiB size limit",
      ),
    )
  }
  if chunk_payload_length.reinterpret_as_int64() + 9L != chunk.chunk_length {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP chunk length does not match the Chunk record",
      ),
    )
  }
  let payload_offset = chunk.chunk_start_offset + 9L
  let fixed = match mcap_read_at(file, payload_offset, 28, "chunk header") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message_start_time_ns = fixed.unsafe_read_uint64_le(0)
  let message_end_time_ns = fixed.unsafe_read_uint64_le(8)
  let uncompressed_size_u64 = fixed.unsafe_read_uint64_le(16)
  let compression_length_bytes = match
    mcap_read_at(file, payload_offset + 28L, 4, "chunk compression length") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let compression_length_u32 = compression_length_bytes.unsafe_read_uint32_le(0)
  if compression_length_u32 > MCAP_MAX_STRING_BYTES.reinterpret_as_uint() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "MCAP chunk compression exceeds the supported size limit",
      ),
    )
  }
  let compression_length = compression_length_u32.reinterpret_as_int()
  if 40L + compression_length.to_int64() > chunk.chunk_length - 9L {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP chunk header exceeds the chunk payload",
      ),
    )
  }
  let compression_bytes = match
    mcap_read_at(
      file,
      payload_offset + 32L,
      compression_length,
      "chunk compression",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let compression = @utf8.decode(compression_bytes.exact_view()) catch {
    err =>
      return Err(
        @errors.RosError::wrap(
          @errors.RosError::from_error(InvalidData, err),
          InvalidData,
          "MCAP chunk compression is not valid UTF-8",
        ),
      )
  }
  let records_length_bytes = match
    mcap_read_at(
      file,
      payload_offset + 32L + compression_length.to_int64(),
      8,
      "chunk records length",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let compressed_size_u64 = records_length_bytes.unsafe_read_uint64_le(0)
  let compressed_size = match
    u64_to_offset(compressed_size_u64, "chunk records size") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let uncompressed_size = match
    u64_to_offset(uncompressed_size_u64, "chunk uncompressed size") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let records_offset = payload_offset + 32L + compression_length.to_int64() + 8L
  if compression != chunk.compression {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP chunk compression does not match its chunk index",
      ),
    )
  }
  if compressed_size != chunk.compressed_size ||
    uncompressed_size != chunk.uncompressed_size {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP chunk sizes do not match its chunk index",
      ),
    )
  }
  if message_start_time_ns != chunk.message_start_time_ns ||
    message_end_time_ns != chunk.message_end_time_ns {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP chunk message times do not match its chunk index",
      ),
    )
  }
  let records_end = match
    checked_add_offset(records_offset, compressed_size, "chunk records end") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if records_end != chunk_end {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP chunk length does not match its record data",
      ),
    )
  }
  if compression != "" {
    return Err(
      @errors.RosError::unsupported(
        "unsupported MCAP chunk compression: " + compression,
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
  if compressed_size > MCAP_MAX_RECORD_BYTES.to_int64() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "MCAP chunk exceeds the 256 MiB size limit",
      ),
    )
  }
  let message_index_end = match
    checked_add_offset(
      chunk_end,
      chunk.message_index_length,
      "chunk message index end",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if message_index_end > data_limit {
    return Err(
      @errors.RosError::invalid_data(
        "MCAP chunk message indexes point outside the data section",
      ),
    )
  }
  let message_indexes : Array[MessageIndex] = []
  for (channel_id, offset) in chunk.message_index_offsets.to_array() {
    if offset < chunk_end || offset >= message_index_end {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP message index offset is outside the chunk's message index range",
        ),
      )
    }
    let header = match
      mcap_read_at(file, offset, 9, "message index record header") {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if header[0] != 0x07 {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP chunk index does not point to a Message Index record",
        ),
      )
    }
    let length_u64 = header.unsafe_read_uint64_le(1)
    if length_u64 > MCAP_MAX_RECORD_BYTES.to_uint64() {
      return Err(
        @errors.RosError::capacity_exceeded(
          "MCAP message index record exceeds the 256 MiB size limit",
        ),
      )
    }
    let record_end = match
      checked_add_offset(
        offset,
        9L + length_u64.reinterpret_as_int64(),
        "message index end",
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if record_end > message_index_end {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP message index record crosses the end of its message index range",
        ),
      )
    }
    let payload = match
      mcap_read_at(
        file,
        offset + 9L,
        length_u64.to_int(),
        "message index record",
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let index = match parse_message_index_record(payload.exact_view()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if index.channel_id != channel_id {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP message index channel ID does not match its chunk index",
        ),
      )
    }
    message_indexes.push(index)
  }
  let body_messages : Array[IndexedMessage] = []
  let body_relative_offsets : Array[Int64] = []
  let body_message_ends : Array[Int64] = []
  let body_schemas : Array[Schema] = []
  let body_channels : Array[Channel] = []
  let body_metadata : Array[Metadata] = []
  let body_entries : Array[ChunkEntry] = []
  let mut min_log_time : UInt64? = None
  let mut max_log_time : UInt64? = None
  let mut position = records_offset
  while position < records_end {
    if position > records_end - 9L {
      return Err(
        @errors.RosError::invalid_data("truncated MCAP chunk record header"),
      )
    }
    let record_header = match
      mcap_read_at(file, position, 9, "chunk record header") {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let opcode = record_header[0]
    let length_u64 = record_header.unsafe_read_uint64_le(1)
    if length_u64 > MCAP_MAX_RECORD_BYTES.to_uint64() {
      return Err(
        @errors.RosError::capacity_exceeded(
          "MCAP chunk record exceeds the 256 MiB size limit",
        ),
      )
    }
    let payload_offset = position + 9L
    let length = length_u64.reinterpret_as_int64()
    let record_end = match
      checked_add_offset(payload_offset, length, "chunk record end") {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if record_end > records_end {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP chunk record crosses the end of the chunk records",
        ),
      )
    }
    match opcode {
      0x03 => {
        let payload = match
          mcap_read_at(file, payload_offset, length.to_int(), "chunk schema") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        match parse_schema_record(payload.exact_view()) {
          Ok(value) => {
            body_schemas.push(value)
            body_entries.push(SchemaRecord(value))
          }
          Err(message) => return Err(message)
        }
      }
      0x04 => {
        let payload = match
          mcap_read_at(file, payload_offset, length.to_int(), "chunk channel") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        match parse_channel_record(payload.exact_view()) {
          Ok(value) => {
            body_channels.push(value)
            body_entries.push(ChannelRecord(value))
          }
          Err(message) => return Err(message)
        }
      }
      0x0C => {
        let payload = match
          mcap_read_at(file, payload_offset, length.to_int(), "chunk metadata") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        match parse_metadata_record(payload.exact_view()) {
          Ok(value) => {
            body_metadata.push(value)
            body_entries.push(MetadataRecord(value))
          }
          Err(message) => return Err(message)
        }
      }
      0x05 => {
        if length < 22L {
          return Err(
            @errors.RosError::invalid_data(
              "MCAP message record is shorter than its header",
            ),
          )
        }
        let prefix = match
          mcap_read_at(file, payload_offset, 14, "message record header") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        let channel_id = prefix.unsafe_read_uint16_le(0)
        let log_time_ns = prefix.unsafe_read_uint64_le(6)
        let message = IndexedMessage::{
          channel_id,
          log_time_ns,
          payload_offset: payload_offset + 22L,
          payload_length: (length - 22L).to_int(),
        }
        body_messages.push(message)
        body_entries.push(MessageRecord(message))
        body_relative_offsets.push(position - records_offset)
        body_message_ends.push(record_end - records_offset)
        min_log_time = match min_log_time {
          Some(existing) =>
            Some(if log_time_ns < existing { log_time_ns } else { existing })
          None => Some(log_time_ns)
        }
        max_log_time = match max_log_time {
          Some(existing) =>
            Some(if log_time_ns > existing { log_time_ns } else { existing })
          None => Some(log_time_ns)
        }
      }
      _ => ()
    }
    position = record_end
  }
  match min_log_time {
    None =>
      if chunk.message_start_time_ns != 0UL || chunk.message_end_time_ns != 0UL {
        return Err(
          @errors.RosError::invalid_data(
            "MCAP chunk index message times do not match its messages",
          ),
        )
      }
    Some(start) => {
      let end = match max_log_time {
        Some(value) => value
        None =>
          return Err(
            @errors.RosError::invalid_state(
              "MCAP chunk message times could not be determined",
            ),
          )
      }
      if chunk.message_start_time_ns != start ||
        chunk.message_end_time_ns != end {
        return Err(
          @errors.RosError::invalid_data(
            "MCAP chunk index message times do not match its messages",
          ),
        )
      }
    }
  }
  let index_entries : Array[(UInt16, UInt64, Int64)] = []
  for index in message_indexes {
    for (timestamp, relative_offset) in index.records {
      index_entries.push((index.channel_id, timestamp, relative_offset))
    }
  }
  index_entries.sort_by(fn(a, b) {
    let (_, _, offset_a) = a
    let (_, _, offset_b) = b
    if offset_a < offset_b {
      -1
    } else if offset_a > offset_b {
      1
    } else {
      0
    }
  })
  let mut fully_indexed = true
  let indexed_offsets : Set[Int64] = Set([])
  let mut previous_index_offset = -1L
  let mut body_cursor = 0
  for entry in index_entries {
    let (channel_id, timestamp, relative_offset) = entry
    if relative_offset < 0L || relative_offset > compressed_size - 31L {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP message index points outside the chunk records",
        ),
      )
    }
    if relative_offset == previous_index_offset {
      return Err(
        @errors.RosError::invalid_data(
          "MCAP message index contains overlapping message records",
        ),
      )
    }
    previous_index_offset = relative_offset
    indexed_offsets.insert(relative_offset)
    while body_cursor < body_relative_offsets.length() &&
          body_message_ends[body_cursor] <= relative_offset {
      body_cursor += 1
    }
    if body_cursor >= body_relative_offsets.length() {
      fully_indexed = false
    } else {
      let body_start = body_relative_offsets[body_cursor]
      let body_end = body_message_ends[body_cursor]
      if body_start == relative_offset {
        if body_messages[body_cursor].channel_id != channel_id ||
          body_messages[body_cursor].log_time_ns != timestamp {
          fully_indexed = false
        }
      } else if body_start < relative_offset && relative_offset < body_end {
        return Err(
          @errors.RosError::invalid_data(
            "MCAP message index points inside a message record",
          ),
        )
      } else {
        fully_indexed = false
      }
    }
  }
  if index_entries.length() != body_messages.length() {
    fully_indexed = false
  } else {
    for offset in body_relative_offsets {
      if !indexed_offsets.contains(offset) {
        fully_indexed = false
      }
    }
  }
  Ok({
    records_offset,
    records_length: compressed_size,
    message_indexes,
    messages: body_messages,
    schemas: body_schemas,
    channels: body_channels,
    metadata: body_metadata,
    entries: body_entries,
    fully_indexed,
  })
}
