///|
pub const CDR_LE : UInt16 = 0x0001

///|
pub const ENCAPSULATION_LENGTH : Int32 = 4

///|
const CDR_ZERO_PADDING : Bytes = b"\x00\x00\x00\x00\x00\x00\x00\x00"

///|
const WRITER_INITIAL_CAPACITY : Int32 = 128

///|
const SINK_LARGE_BYTE_THRESHOLD : Int32 = 1024

///|
const SINK_BUFFER_FLUSH_THRESHOLD : Int32 = 4096

///|
/// Receives a contiguous slice of the encoded CDR stream.
///
/// Delivery contract:
///
/// - The first delivered chunk starts with the CDR encapsulation header.
/// - Chunk boundaries are arbitrary and unrelated to CDR field boundaries.
/// - Empty chunks are never delivered.
/// - The final bytes of the stream are not delivered until `flush` or
///   `finish`; intermediate chunks may be delivered while writing.
/// - The view is only valid for the duration of the call; call `to_owned()`
///   to keep it.
/// - The first `Err` returned by the sink is latched: no further chunks are
///   delivered and later `flush`/`finish` calls return that same error.
/// - If encoding fails after some bytes were delivered (for example a
///   generated `write_cdr` returns Err), the sink may already have received a
///   prefix of the payload, so the caller must discard the stream.
///
/// In sink mode, buffered scalar bytes are flushed once they reach 4096 bytes,
/// so chunks produced by scalar writes, alignment padding, and small bulk
/// appends are at most 4096 bytes. A single large bulk write may be delivered
/// as one chunk as large as its payload.
pub type WriterSink = (BytesView) -> Result[Unit, @errors.RosError]

///|
/// The writer starts with a CDR encapsulation header, so buffer mode's
/// `to_bytes()` returns a complete ROS 2 serialized payload rather than only
/// the serialized body. A sink writer streams its payload through `flush` and
/// `finish` and does not retain it for `to_bytes()`.
pub struct Writer {
  priv current : @buffer.Buffer
  priv mut chunks : Array[Bytes]?
  priv mut prefix_length : Int32
  priv mut deferred_capacity : Int32
  priv sink : WriterSink?
  priv mut sink_error : @errors.RosError?
}

///|
fn Writer::with_header(
  buffer : @buffer.Buffer,
  deferred_capacity : Int32,
  sink : WriterSink?,
) -> Writer {
  // The encapsulation header itself is written in network byte order. The
  // CDR body that follows is little-endian.
  buffer.write_byte(0)
  buffer.write_byte(1)
  buffer.write_byte(0)
  buffer.write_byte(0)
  {
    current: buffer,
    chunks: None,
    prefix_length: 0,
    deferred_capacity,
    sink,
    sink_error: None,
  }
}

///|
pub fn Writer::new() -> Writer {
  Writer::with_header(Buffer(capacity=WRITER_INITIAL_CAPACITY), 0, None)
}

///|
pub fn Writer::with_capacity(size_hint : Int32) -> Writer {
  let scalar_capacity = if size_hint > 16384 {
    4096
  } else {
    size_hint.max(WRITER_INITIAL_CAPACITY)
  }
  let deferred_capacity = if size_hint > 16384 { size_hint } else { 0 }
  Writer::with_header(Buffer(capacity=scalar_capacity), deferred_capacity, None)
}

///|
/// Creates a writer that delivers encoded chunks to `sink` as the stream is
/// written. See `WriterSink` for the delivery, error, and discard contract.
pub fn Writer::with_sink(sink : WriterSink) -> Writer {
  Writer::with_header(Buffer(capacity=WRITER_INITIAL_CAPACITY), 0, Some(sink))
}

///|
/// `size_hint` only sizes the internal scalar buffer, since bulk data is
/// delivered to the sink as it is written.
///
/// When encoding fails after some bytes were delivered (for example a generated
/// `write_cdr` returns Err), the sink may already have received a prefix of the
/// payload, so the caller must discard the stream. See `WriterSink` for the
/// full delivery contract.
pub fn Writer::with_capacity_and_sink(
  size_hint : Int32,
  sink : WriterSink,
) -> Writer {
  let scalar_capacity = if size_hint > 16384 {
    4096
  } else {
    size_hint.max(WRITER_INITIAL_CAPACITY)
  }
  Writer::with_header(Buffer(capacity=scalar_capacity), 0, Some(sink))
}

///|
/// Pad with zero bytes until the next field is aligned to `alignment`
/// bytes from the start of the CDR stream (after the encapsulation).
pub fn Writer::align_to(self : Writer, alignment : Int32) -> Unit {
  self.align(alignment)
}

///|
#inline
fn Writer::align(self : Writer, alignment : Int32) -> Unit {
  let remainder = (
      self.prefix_length + self.current.length() - ENCAPSULATION_LENGTH
    ) %
    alignment
  if remainder != 0 {
    let padding = alignment - remainder
    // Reserve room for the padding plus the up-to-8-byte scalar that may
    // follow, so the buffered chunk stays within the soft bound.
    self.flush_before(padding + 8)
    let mut remaining = padding
    while remaining > 0 {
      let step = if remaining >= 8 { 8 } else { remaining }
      self.flush_before(step)
      if step == 8 {
        self.current.write_bytesview(CDR_ZERO_PADDING)
      } else {
        for _ in 0..<step {
          self.current.write_byte(0)
        }
      }
      remaining -= step
    }
  }
  self.flush_before(8)
}

///|
/// Flush the pending scalar buffer to the sink before appending `additional`
/// bytes, so buffered chunks stay within the soft bound. Buffer mode keeps
/// everything in memory, so this is a no-op there.
fn Writer::flush_before(self : Writer, additional : Int32) -> Unit {
  if self.sink is Some(_) &&
    self.current.length() > 0 &&
    self.current.length() + additional > SINK_BUFFER_FLUSH_THRESHOLD {
    self.flush_current()
  }
}

///|
fn Writer::is_sink_latched(self : Writer) -> Bool {
  self.sink is Some(_) && self.sink_error is Some(_)
}

///|
/// Advance the stream position without encoding or delivering bytes. Used once
/// a sink failure is latched, where only length accounting still matters.
fn Writer::skip_bulk_bytes(self : Writer, length : Int32) -> Unit {
  self.flush_current()
  self.prefix_length += length
}

///|
fn Writer::push_chunk(self : Writer, chunk : Bytes) -> Unit {
  if chunk.length() == 0 {
    return
  }
  self.prefix_length += chunk.length()
  match self.sink {
    Some(sink) =>
      // The first sink failure is latched; later writes still advance the
      // stream position so alignment stays deterministic, but nothing else is
      // delivered to the sink.
      if self.sink_error is None {
        if sink(chunk.exact_view()) is Err(error) {
          self.sink_error = Some(error)
        }
      }
    None =>
      match self.chunks {
        Some(chunks) => chunks.push(chunk)
        None => self.chunks = Some([chunk])
      }
  }
}

///|
fn Writer::flush_current(self : Writer) -> Unit {
  if self.current.length() > 0 {
    if self.is_sink_latched() {
      self.prefix_length += self.current.length()
      self.current.reset()
      return
    }
    let chunk = self.current.to_bytes()
    self.current.reset()
    self.push_chunk(chunk)
  }
}

///|
/// Returns a copy of the encoded bytes in buffer mode. The writer stays usable
/// after this call, so writes made after it are included in later calls.
///
/// In sink mode the stream is delivered only through `flush` or `finish`, so
/// this returns `InvalidState` instead of exposing buffered bytes. Use
/// `flush`/`finish` to obtain the sink result.
pub fn Writer::to_bytes(self : Writer) -> Result[Bytes, @errors.RosError] {
  if self.sink is Some(_) {
    return Err(
      @errors.RosError::invalid_state(
        "a CDR writer with a sink does not buffer its output; use flush or finish to deliver the stream",
      ),
    )
  }
  let total = self.length()
  if total == 0 {
    return Ok(b"")
  }
  let chunks = match self.chunks {
    Some(chunks) => chunks
    None => return Ok(self.current.to_bytes())
  }
  let output = FixedArray::make(total, b'\x00')
  let mut offset = 0
  for chunk in chunks {
    output.blit_from_bytesview(offset, chunk.exact_view())
    offset += chunk.length()
  }
  if self.current.length() > 0 {
    let tail = self.current.to_bytes()
    output.blit_from_bytesview(offset, tail.exact_view())
  }
  Ok(Bytes::from_array(output.exact_view()))
}

///|
/// In sink mode, delivers buffered bytes to the sink and returns the latched
/// sink error, if any. Once the sink returns Err, that error is latched: no
/// further chunks are delivered and later `flush`/`finish` calls return the
/// same error. In buffer mode this is a no-op that returns Ok and leaves the
/// data readable via `to_bytes`.
pub fn Writer::flush(self : Writer) -> Result[Unit, @errors.RosError] {
  if self.sink is Some(_) {
    self.flush_current()
    if self.sink_error is Some(error) {
      return Err(error)
    }
  }
  Ok(())
}

///|
/// In sink mode, flushes buffered bytes to the sink and returns the latched
/// sink error. Once the sink returns Err, that error is latched: no further
/// chunks are delivered and later `flush`/`finish` calls return the same error.
/// In buffer mode this is a no-op returning Ok. The writer remains usable
/// afterwards; writes made after `finish` need another `finish`/`flush` to
/// reach the sink.
pub fn Writer::finish(self : Writer) -> Result[Unit, @errors.RosError] {
  self.flush()
}

///|
/// Returns the number of encoded bytes written so far, including bytes already
/// delivered to the sink in sink mode.
pub fn Writer::length(self : Writer) -> Int32 {
  self.prefix_length + self.current.length()
}

///|
pub fn Writer::write_bool(self : Writer, value : Bool) -> Unit {
  self.write_u8(if value { 1 } else { 0 })
}

///|
pub fn Writer::write_u8(self : Writer, value : Byte) -> Unit {
  self.flush_before(1)
  self.current.write_byte(value)
}

///|
pub fn Writer::write_i8(self : Writer, value : Int32) -> Unit {
  self.flush_before(1)
  self.current.write_byte(value.reinterpret_as_uint().to_byte())
}

///|
pub fn Writer::write_i16(self : Writer, value : Int16) -> Unit {
  self.align(2)
  self.current.write_int16_le(value)
}

///|
pub fn Writer::write_i16_int(self : Writer, value : Int32) -> Unit {
  self.align(2)
  let encoded = value.reinterpret_as_uint()
  self.current.write_byte(encoded.to_byte())
  self.current.write_byte((encoded >> 8).to_byte())
}

///|
pub fn Writer::write_u16(self : Writer, value : UInt16) -> Unit {
  self.align(2)
  self.current.write_uint16_le(value)
}

///|
pub fn Writer::write_u16_uint(self : Writer, value : UInt32) -> Unit {
  self.align(2)
  self.current.write_uint16_le(value.to_uint16())
}

///|
pub fn Writer::write_i32(self : Writer, value : Int32) -> Unit {
  self.align(4)
  self.current.write_int_le(value)
}

///|
pub fn Writer::write_u32(self : Writer, value : UInt32) -> Unit {
  self.align(4)
  self.current.write_uint_le(value)
}

///|
pub fn Writer::write_i64(self : Writer, value : Int64) -> Unit {
  self.align(8)
  self.current.write_int64_le(value)
}

///|
pub fn Writer::write_u64(self : Writer, value : UInt64) -> Unit {
  self.align(8)
  self.current.write_uint64_le(value)
}

///|
pub fn Writer::write_f32(self : Writer, value : Float) -> Unit {
  self.align(4)
  self.current.write_float_le(value)
}

///|
pub fn Writer::write_f64(self : Writer, value : Double) -> Unit {
  self.align(8)
  self.current.write_double_le(value)
}

///|
pub fn Writer::write_byte_array(self : Writer, value : Bytes) -> Unit {
  match self.sink {
    Some(_) => {
      if value.length() > SINK_LARGE_BYTE_THRESHOLD {
        self.flush_current()
        self.push_chunk(value)
      } else {
        self.flush_before(value.length())
        self.current.write_bytesview(value)
      }
      return
    }
    None => ()
  }
  if self.deferred_capacity > 0 && value.length() > 1024 {
    self.deferred_capacity = 0
    self.flush_current()
    self.push_chunk(value)
  } else {
    self.current.write_bytesview(value)
  }
}

///|
pub fn Writer::write_byte_array_view(
  self : Writer,
  value : ArrayView[Byte],
) -> Unit {
  let length = value.length()
  if length == 0 {
    return
  }
  if length <= 256 {
    self.flush_before(length)
    self.write_array_view_bytes(value)
    return
  }
  if self.is_sink_latched() {
    self.skip_bulk_bytes(length)
    return
  }
  let owned = Bytes::from_array(value)
  self.flush_current()
  self.push_chunk(owned)
}

///|
/// Write an already encoded bulk field. Buffer mode keeps the existing
/// append-to-current behavior; sink mode flushes pending scalars first and
/// then hands the bulk bytes to the sink.
fn Writer::write_bulk_bytes(self : Writer, value : Bytes) -> Unit {
  match self.sink {
    None => self.current.write_bytesview(value)
    Some(_) => {
      self.flush_current()
      self.push_chunk(value)
    }
  }
}

///|
fn Writer::write_array_view_bytes(
  self : Writer,
  value : ArrayView[Byte],
) -> Unit {
  let length = value.length()
  let mut index = 0
  while index + 8 <= length {
    let encoded = value[index].to_uint64() |
      (value[index + 1].to_uint64() << 8) |
      (value[index + 2].to_uint64() << 16) |
      (value[index + 3].to_uint64() << 24) |
      (value[index + 4].to_uint64() << 32) |
      (value[index + 5].to_uint64() << 40) |
      (value[index + 6].to_uint64() << 48) |
      (value[index + 7].to_uint64() << 56)
    self.current.write_uint64_le(encoded)
    index += 8
  }
  while index < length {
    self.current.write_byte(value[index])
    index += 1
  }
}

///|
pub fn Writer::write_byte_sequence(self : Writer, value : Bytes) -> Unit {
  self.write_u32(value.length().reinterpret_as_uint())
  self.write_byte_array(value)
}

///|
pub fn Writer::write_byte_sequence_view(
  self : Writer,
  value : ArrayView[Byte],
) -> Unit {
  self.write_u32(value.length().reinterpret_as_uint())
  self.write_byte_array_view(value)
}

///|
/// Include the terminating NUL byte.
pub fn Writer::write_string(self : Writer, value : String) -> Unit {
  let encoded = @utf8.encode(value)
  self.write_encoded_string(encoded)
}

///|
fn Writer::write_encoded_string(self : Writer, encoded : Bytes) -> Unit {
  self.write_u32((encoded.length() + 1).reinterpret_as_uint())
  if encoded.length() > 1024 {
    self.flush_current()
    self.push_chunk(encoded)
    self.current.write_byte(0)
  } else {
    self.flush_before(encoded.length() + 1)
    self.current.write_bytesview(encoded)
    self.write_u8(0)
  }
}

///|
/// The bound counts UTF-8 characters.
pub fn Writer::write_bounded_string(
  self : Writer,
  value : String,
  maximum_length : Int32,
) -> Result[Unit, @errors.RosError] {
  if maximum_length < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "a CDR string bound must not be negative",
      ),
    )
  }
  let encoded = @utf8.encode(value)
  if cdr_utf8_character_count(encoded) > maximum_length {
    return Err(
      @errors.RosError::capacity_exceeded(
        "CDR string exceeds its character bound",
      ),
    )
  }
  self.write_encoded_string(encoded)
  Ok(())
}

///|
/// ROS wide strings are UTF-16 code units widened to 32-bit CDR wchar.
pub fn Writer::write_wstring(
  self : Writer,
  value : String,
) -> Result[Unit, @errors.RosError] {
  let units = value.code_units()
  if cdr_validate_wstring_units(units) is Err(message) {
    return Err(message)
  }
  self.write_utf16_units(units)
  Ok(())
}

///|
fn Writer::write_utf16_units(self : Writer, units : ArrayView[UInt16]) -> Unit {
  self.write_u32(units.length().reinterpret_as_uint())
  let length = units.length()
  if self.sink is Some(_) && length >= CDR_BULK_ARRAY_THRESHOLD {
    let byte_length = length * 4
    if self.is_sink_latched() {
      self.skip_bulk_bytes(byte_length)
      return
    }
    let bytes = FixedArray::make(byte_length, b'\x00')
    let mut offset = 0
    for unit in units {
      bytes.unsafe_write_uint32_le(offset, unit.to_uint())
      offset += 4
    }
    self.write_bulk_bytes(
      Bytes::from_array(bytes.unsafe_view(start=0, end=byte_length)),
    )
    return
  }
  if length > 0 {
    self.flush_before(length * 4)
  }
  for unit in units {
    self.current.write_uint_le(unit.to_uint())
  }
}

///|
/// The bound counts UTF-16 code units.
pub fn Writer::write_bounded_wstring(
  self : Writer,
  value : String,
  maximum_length : Int32,
) -> Result[Unit, @errors.RosError] {
  if maximum_length < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "a CDR wide-string bound must not be negative",
      ),
    )
  }
  let units = value.code_units()
  if cdr_validate_wstring_units(units) is Err(message) {
    return Err(message)
  }
  if units.length() > maximum_length {
    return Err(
      @errors.RosError::capacity_exceeded(
        "CDR wide string exceeds its code-unit bound",
      ),
    )
  }
  self.write_utf16_units(units)
  Ok(())
}

///|
fn cdr_validate_wstring_units(
  units : ArrayView[UInt16],
) -> Result[Unit, @errors.RosError] {
  let length = units.length()
  let mut index = 0
  while index < length {
    let code = units[index].to_int()
    if code == 0 {
      return Err(
        @errors.RosError::invalid_argument(
          "CDR wide strings must not contain NUL",
        ),
      )
    }
    if code >= 0xD800 && code <= 0xDBFF {
      if index + 1 >= length {
        return Err(
          @errors.RosError::invalid_data("invalid UTF-16 in CDR wide string"),
        )
      }
      let next = units[index + 1].to_int()
      if next < 0xDC00 || next > 0xDFFF {
        return Err(
          @errors.RosError::invalid_data("invalid UTF-16 in CDR wide string"),
        )
      }
      index += 2
    } else if code >= 0xDC00 && code <= 0xDFFF {
      return Err(
        @errors.RosError::invalid_data("invalid UTF-16 in CDR wide string"),
      )
    } else {
      index += 1
    }
  }
  Ok(())
}

///|
fn cdr_utf8_character_count(encoded : Bytes) -> Int32 {
  let mut count = 0
  for byte in encoded {
    if byte < 0x80 || byte > 0xBF {
      count += 1
    }
  }
  count
}
