///|
const MCAP_MAGIC : Bytes = b"\x89MCAP0\r\n"

///|
const MCAP_MAX_RECORD_BYTES : Int32 = 268_435_456

///|
const MCAP_MAX_STRING_BYTES : Int32 = 1_048_576

///|
/// Records up to this size are parsed from the reader's peeked buffer without
/// an intermediate allocation; larger records use the owned read path so the
/// buffered reader does not retain a huge buffer.
const MCAP_PEEK_RECORD_MAX_BYTES : Int32 = 64 * 1024

///|
/// MCAP records needed to read a message stream.
pub enum Record {
  Schema(UInt16, String, String, Bytes)
  Channel(UInt16, UInt16, String, String, Array[(String, String)])
  Message(UInt16, UInt32, UInt64, UInt64, Bytes)
  Metadata(String, Array[(String, String)])
  DataEnd
}

///|
/// A streaming MCAP reader. Chunk records with no compression are expanded
/// into the same record stream as unchunked files.
pub struct Reader {
  priv source : &@io.BinaryReader
  priv profile : String
  priv mut chunk : BytesView?
  priv mut chunk_offset : Int32
  priv mut ended : Bool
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
          @errors.RosError::new(InvalidData, Error::to_string(err)),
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
          @errors.RosError::new(Io, Error::to_string(err)),
          Io,
          "failed to read MCAP " + context,
        ),
      )
  }
  Ok(bytes)
}

///|
async fn read_raw_record_sequential(
  source : &@io.BinaryReader,
) -> Result[(Byte, Bytes), @errors.RosError] {
  let opcode = match read_exactly(source, 1, "record opcode") {
    Ok(value) => value[0]
    Err(message) => return Err(message)
  }
  let encoded_length = match read_exactly(source, 8, "record length") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let length = match Cursor::new(encoded_length).read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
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
async fn read_raw_record(
  source : &@io.BinaryReader,
) -> Result[(Byte, Bytes), @errors.RosError] {
  let header = source.peek_exactly(9) catch {
    UnexpectedEof => return read_raw_record_sequential(source)
    LengthLimitExceeded => return read_raw_record_sequential(source)
    err =>
      return Err(
        @errors.RosError::wrap(
          @errors.RosError::new(Io, Error::to_string(err)),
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
          @errors.RosError::new(Io, Error::to_string(err)),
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
) -> Result[String, @errors.RosError] {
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
  let cursor = Cursor::new(payload)
  let profile = match cursor.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if cursor.read_string() is Err(message) {
    return Err(message)
  }
  match cursor.finish() {
    Ok(_) => Ok(profile)
    Err(message) => Err(message)
  }
}

///|
/// Open an MCAP stream from any async reader, including a file or memory reader.
pub async fn Reader::new(
  source : &@io.BinaryReader,
) -> Result[Reader, @errors.RosError] {
  let profile = match read_required_header(source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ source, profile, chunk: None, chunk_offset: 0, ended: false, })
}

///|
/// Return the MCAP profile from the file Header record.
pub fn Reader::profile(self : Reader) -> String {
  self.profile
}

///|
fn parse_record(
  opcode : Byte,
  payload : BytesView,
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
      match cursor.finish() {
        Ok(_) => Ok(Some(Schema(id, name, encoding, data)))
        Err(message) => Err(message)
      }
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
      let metadata_cursor = Cursor::new(metadata_bytes)
      let metadata : Array[(String, String)] = []
      while metadata_cursor.remaining() > 0 {
        let key = match metadata_cursor.read_string() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        let value = match metadata_cursor.read_string() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        metadata.push((key, value))
      }
      Ok(Some(Channel(id, schema_id, topic, message_encoding, metadata)))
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
      let log_time = match cursor.read_u64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let publish_time = match cursor.read_u64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let data = match cursor.take_view(cursor.remaining()) {
        Ok(value) => value.to_owned()
        Err(message) => return Err(message)
      }
      Ok(Some(Message(channel_id, sequence, log_time, publish_time, data)))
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
      let metadata_cursor = Cursor::new(metadata_bytes)
      let metadata : Array[(String, String)] = []
      while metadata_cursor.remaining() > 0 {
        let key = match metadata_cursor.read_string() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        let value = match metadata_cursor.read_string() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        metadata.push((key, value))
      }
      Ok(Some(Metadata(name, metadata)))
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
          @errors.RosError::new(Io, Error::to_string(err)),
          Io,
          "failed to read MCAP record",
        ),
      )
  }
  Ok(())
}

///|
fn parse_chunk(payload : BytesView) -> Result[Bytes, @errors.RosError] {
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
  Ok(records.to_owned())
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
/// Unknown MCAP records are skipped.
pub async fn Reader::next_record(
  self : Reader,
) -> Result[Record?, @errors.RosError] {
  if self.ended {
    return Ok(None)
  }
  while true {
    match self.chunk {
      Some(bytes) if self.chunk_offset < bytes.length() => {
        let (opcode, payload, next_offset) = match
          next_record_in_chunk(bytes, self.chunk_offset) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        self.chunk_offset = next_offset
        match parse_record(opcode, payload) {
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
                @errors.RosError::new(Io, Error::to_string(err)),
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
                        @errors.RosError::new(Io, Error::to_string(err)),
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
                    if opcode == 0x06 {
                      let parsed_chunk = parse_chunk(payload)
                      if drop_record_bytes(self.source, total) is Err(message) {
                        return Err(message)
                      }
                      match parsed_chunk {
                        Ok(bytes) => {
                          self.chunk = Some(bytes.exact_view())
                          self.chunk_offset = 0
                          continue
                        }
                        Err(message) => return Err(message)
                      }
                    }
                    let parsed = parse_record(opcode, payload)
                    if drop_record_bytes(self.source, total) is Err(message) {
                      return Err(message)
                    }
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
        let (opcode, payload) = match read_raw_record(self.source) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        if opcode == 0x06 {
          self.chunk = match parse_chunk(payload.exact_view()) {
            Ok(value) => Some(value.exact_view())
            Err(message) => return Err(message)
          }
          self.chunk_offset = 0
          continue
        }
        match parse_record(opcode, payload.exact_view()) {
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
