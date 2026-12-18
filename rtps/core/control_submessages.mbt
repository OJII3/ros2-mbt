///|
/// RTPS HEARTBEAT submessage flag indicating little-endian fields.
pub const HEARTBEAT_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
/// RTPS HEARTBEAT flag indicating that no immediate ACKNACK is required.
pub const HEARTBEAT_FLAG_FINAL : Byte = 0x02

///|
/// RTPS ACKNACK submessage flag indicating little-endian fields.
pub const ACKNACK_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
/// RTPS ACKNACK flag indicating that no further response is currently needed.
pub const ACKNACK_FLAG_FINAL : Byte = 0x02

///|
/// RTPS GAP submessage flag indicating little-endian fields.
pub const GAP_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
/// The RTPS HEARTBEAT body has two EntityIds, two SequenceNumbers, and Count.
pub const HEARTBEAT_BODY_LENGTH : Int32 = 28

///|
/// A decoded RTPS HEARTBEAT submessage.
#derive(Eq, Debug)
pub struct HeartbeatSubmessage {
  flags : Byte
  reader_id : EntityId
  writer_id : EntityId
  first_sequence_number : Int64
  last_sequence_number : Int64
  count : UInt32
}

///|
/// Create a little-endian HEARTBEAT with a valid available sequence range.
pub fn HeartbeatSubmessage::new(
  reader_id : EntityId,
  writer_id : EntityId,
  first_sequence_number : Int64,
  last_sequence_number : Int64,
  count : UInt32,
) -> Result[HeartbeatSubmessage, @errors.RosError] {
  if first_sequence_number < 1L || last_sequence_number < first_sequence_number {
    return Err(
      @errors.RosError::protocol("an RTPS HEARTBEAT sequence range is invalid"),
    )
  }
  Ok({
    flags: HEARTBEAT_FLAG_LITTLE_ENDIAN,
    reader_id,
    writer_id,
    first_sequence_number,
    last_sequence_number,
    count,
  })
}

///|
/// Mark a HEARTBEAT as final.
pub fn HeartbeatSubmessage::with_final(
  self : HeartbeatSubmessage,
) -> HeartbeatSubmessage {
  { ..self, flags: self.flags | HEARTBEAT_FLAG_FINAL, }
}

///|
/// Return the HEARTBEAT flags.
pub fn HeartbeatSubmessage::flags(self : HeartbeatSubmessage) -> Byte {
  self.flags
}

///|
/// Return the HEARTBEAT reader entity identifier.
pub fn HeartbeatSubmessage::reader_id(self : HeartbeatSubmessage) -> EntityId {
  self.reader_id
}

///|
/// Return the HEARTBEAT writer entity identifier.
pub fn HeartbeatSubmessage::writer_id(self : HeartbeatSubmessage) -> EntityId {
  self.writer_id
}

///|
/// Return the first available HEARTBEAT sequence number.
pub fn HeartbeatSubmessage::first_sequence_number(
  self : HeartbeatSubmessage,
) -> Int64 {
  self.first_sequence_number
}

///|
/// Return the last available HEARTBEAT sequence number.
pub fn HeartbeatSubmessage::last_sequence_number(
  self : HeartbeatSubmessage,
) -> Int64 {
  self.last_sequence_number
}

///|
/// Return the HEARTBEAT count.
pub fn HeartbeatSubmessage::count(self : HeartbeatSubmessage) -> UInt32 {
  self.count
}

///|
/// A decoded RTPS ACKNACK submessage and its missing-sequence bitmap.
#derive(Eq, Debug)
pub struct AckNackSubmessage {
  flags : Byte
  reader_id : EntityId
  writer_id : EntityId
  bitmap_base : Int64
  num_bits : UInt32
  bitmap : Array[UInt32]
  count : UInt32
}

///|
/// A decoded RTPS GAP submessage and its irrelevant-sequence bitmap.
#derive(Eq, Debug)
pub struct GapSubmessage {
  flags : Byte
  reader_id : EntityId
  writer_id : EntityId
  gap_start : Int64
  gap_list_base : Int64
  gap_list_num_bits : UInt32
  gap_list_bitmap : Array[UInt32]
}

///|
pub extend HeartbeatSubmessage with Eq::{not_equal, equal}

///|
pub extend HeartbeatSubmessage with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend AckNackSubmessage with Eq::{not_equal, equal}

///|
pub extend AckNackSubmessage with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GapSubmessage with Eq::{not_equal, equal}

///|
pub extend GapSubmessage with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a little-endian GAP with a valid SequenceNumberSet.
pub fn GapSubmessage::new(
  reader_id : EntityId,
  writer_id : EntityId,
  gap_start : Int64,
  gap_list_base : Int64,
  gap_list_num_bits : UInt32,
  gap_list_bitmap : Array[UInt32],
) -> Result[GapSubmessage, @errors.RosError] {
  GapSubmessage::new_owned(
    reader_id,
    writer_id,
    gap_start,
    gap_list_base,
    gap_list_num_bits,
    gap_list_bitmap.copy(),
  )
}

///|
/// Create a GAP from a bitmap already owned by the message.
fn GapSubmessage::new_owned(
  reader_id : EntityId,
  writer_id : EntityId,
  gap_start : Int64,
  gap_list_base : Int64,
  gap_list_num_bits : UInt32,
  gap_list_bitmap : Array[UInt32],
) -> Result[GapSubmessage, @errors.RosError] {
  if gap_start < 1L || gap_list_base < 1L {
    return Err(
      @errors.RosError::protocol("an RTPS GAP sequence number must be positive"),
    )
  }
  if gap_list_base < gap_start {
    return Err(
      @errors.RosError::protocol(
        "an RTPS GAP bitmap base cannot precede gapStart",
      ),
    )
  }
  if gap_list_num_bits > 256U {
    return Err(
      @errors.RosError::capacity_exceeded(
        "an RTPS GAP bitmap cannot exceed 256 bits",
      ),
    )
  }
  let expected_words = (gap_list_num_bits.reinterpret_as_int() + 31) / 32
  if gap_list_bitmap.length() != expected_words {
    return Err(
      @errors.RosError::protocol(
        "an RTPS GAP bitmap has the wrong number of words",
      ),
    )
  }
  Ok({
    flags: GAP_FLAG_LITTLE_ENDIAN,
    reader_id,
    writer_id,
    gap_start,
    gap_list_base,
    gap_list_num_bits,
    gap_list_bitmap,
  })
}

///|
/// Return the GAP flags.
pub fn GapSubmessage::flags(self : GapSubmessage) -> Byte {
  self.flags
}

///|
/// Return the GAP reader entity identifier.
pub fn GapSubmessage::reader_id(self : GapSubmessage) -> EntityId {
  self.reader_id
}

///|
/// Return the GAP writer entity identifier.
pub fn GapSubmessage::writer_id(self : GapSubmessage) -> EntityId {
  self.writer_id
}

///|
/// Return the first sequence number covered by the GAP.
pub fn GapSubmessage::gap_start(self : GapSubmessage) -> Int64 {
  self.gap_start
}

///|
/// Return the base sequence number of the GAP bitmap.
pub fn GapSubmessage::gap_list_base(self : GapSubmessage) -> Int64 {
  self.gap_list_base
}

///|
/// Return the number of valid bits in the GAP bitmap.
pub fn GapSubmessage::gap_list_num_bits(self : GapSubmessage) -> UInt32 {
  self.gap_list_num_bits
}

///|
/// Return the words of the GAP bitmap.
pub fn GapSubmessage::gap_list_bitmap(self : GapSubmessage) -> Array[UInt32] {
  self.gap_list_bitmap.copy()
}

///|
/// Return whether a sequence number is declared irrelevant by this GAP.
pub fn GapSubmessage::contains_sequence(
  self : GapSubmessage,
  sequence_number : Int64,
) -> Bool {
  if sequence_number < self.gap_start {
    return false
  }
  if sequence_number < self.gap_list_base {
    return true
  }
  let offset = (sequence_number - self.gap_list_base).to_int()
  if offset < 0 || offset >= self.gap_list_num_bits.reinterpret_as_int() {
    return false
  }
  let word_index = offset / 32
  let bit_index = offset % 32
  (self.gap_list_bitmap[word_index] & (0x80000000U >> bit_index)) != 0U
}

///|
/// Create a little-endian ACKNACK with an RTPS SequenceNumberSet bitmap.
/// An empty bitmap may use base zero for a preemptive ACKNACK.
pub fn AckNackSubmessage::new(
  reader_id : EntityId,
  writer_id : EntityId,
  bitmap_base : Int64,
  num_bits : UInt32,
  bitmap : Array[UInt32],
  count : UInt32,
) -> Result[AckNackSubmessage, @errors.RosError] {
  AckNackSubmessage::new_owned(
    reader_id,
    writer_id,
    bitmap_base,
    num_bits,
    bitmap.copy(),
    count,
  )
}

///|
/// Create an ACKNACK from a bitmap already owned by the message.
fn AckNackSubmessage::new_owned(
  reader_id : EntityId,
  writer_id : EntityId,
  bitmap_base : Int64,
  num_bits : UInt32,
  bitmap : Array[UInt32],
  count : UInt32,
) -> Result[AckNackSubmessage, @errors.RosError] {
  if bitmap_base < 0L || (bitmap_base == 0L && num_bits != 0U) {
    return Err(
      @errors.RosError::protocol(
        "an RTPS ACKNACK bitmap base must be positive unless preemptive",
      ),
    )
  }
  if num_bits > 256U {
    return Err(
      @errors.RosError::capacity_exceeded(
        "an RTPS ACKNACK bitmap cannot exceed 256 bits",
      ),
    )
  }
  let expected_words = (num_bits.reinterpret_as_int() + 31) / 32
  if bitmap.length() != expected_words {
    return Err(
      @errors.RosError::protocol(
        "an RTPS ACKNACK bitmap has the wrong number of words",
      ),
    )
  }
  Ok({
    flags: ACKNACK_FLAG_LITTLE_ENDIAN,
    reader_id,
    writer_id,
    bitmap_base,
    num_bits,
    bitmap,
    count,
  })
}

///|
/// Mark an ACKNACK as final.
pub fn AckNackSubmessage::with_final(
  self : AckNackSubmessage,
) -> AckNackSubmessage {
  { ..self, flags: self.flags | ACKNACK_FLAG_FINAL, }
}

///|
/// Return the ACKNACK flags.
pub fn AckNackSubmessage::flags(self : AckNackSubmessage) -> Byte {
  self.flags
}

///|
/// Return the ACKNACK reader entity identifier.
pub fn AckNackSubmessage::reader_id(self : AckNackSubmessage) -> EntityId {
  self.reader_id
}

///|
/// Return the ACKNACK writer entity identifier.
pub fn AckNackSubmessage::writer_id(self : AckNackSubmessage) -> EntityId {
  self.writer_id
}

///|
/// Return the base sequence number of the ACKNACK bitmap.
pub fn AckNackSubmessage::bitmap_base(self : AckNackSubmessage) -> Int64 {
  self.bitmap_base
}

///|
/// Return the number of valid bits in the ACKNACK bitmap.
pub fn AckNackSubmessage::num_bits(self : AckNackSubmessage) -> UInt32 {
  self.num_bits
}

///|
/// Return the words of the ACKNACK bitmap.
pub fn AckNackSubmessage::bitmap(self : AckNackSubmessage) -> Array[UInt32] {
  self.bitmap.copy()
}

///|
/// Check whether `offset` is set in an RTPS sequence-number bitmap.
///
/// Bit zero is the most significant bit of the first bitmap word.
pub fn bitmap_contains(bitmap : Array[UInt32], offset : Int32) -> Bool {
  (bitmap[offset / 32] & (0x80000000U >> (offset % 32))) != 0U
}

///|
/// Return the ACKNACK count.
pub fn AckNackSubmessage::count(self : AckNackSubmessage) -> UInt32 {
  self.count
}

///|
fn reliability_append_i64(bytes : Array[Byte], value : Int64) -> Unit {
  append_sequence_number_le(bytes, value)
}

///|
fn reliability_read_i64(
  input : Bytes,
  offset : Int32,
  little_endian : Bool,
) -> Int64 {
  let high = read_u32_with_endianness(input, offset, little_endian).to_uint64()
  let low = read_u32_with_endianness(input, offset + 4, little_endian).to_uint64()
  ((high << 32) | low).reinterpret_as_int64()
}

///|
/// Serialize the HEARTBEAT body without its four-byte submessage header.
pub fn HeartbeatSubmessage::to_payload(self : HeartbeatSubmessage) -> Bytes {
  let bytes : Array[Byte] = []
  let reader_id = self.reader_id.to_bytes()
  let writer_id = self.writer_id.to_bytes()
  bytes.push_iter(reader_id[:4].iter())
  bytes.push_iter(writer_id[:4].iter())
  reliability_append_i64(bytes, self.first_sequence_number)
  reliability_append_i64(bytes, self.last_sequence_number)
  append_u32_le(bytes, self.count)
  Bytes::from_array(bytes)
}

///|
/// Wrap the HEARTBEAT body in an RTPS submessage.
pub fn HeartbeatSubmessage::to_submessage(
  self : HeartbeatSubmessage,
) -> Submessage {
  Submessage::new(Heartbeat, self.flags, self.to_payload())
}

///|
/// Build an RTPS message containing this HEARTBEAT.
pub fn HeartbeatSubmessage::to_message(
  self : HeartbeatSubmessage,
  guid_prefix : GuidPrefix,
  vendor_id : VendorId,
) -> Message {
  let message = Message::new(Header::new(guid_prefix, vendor_id))
  message.add(self.to_submessage())
  message
}

///|
/// Parse a HEARTBEAT submessage.
pub fn HeartbeatSubmessage::from_submessage(
  submessage : Submessage,
) -> Result[HeartbeatSubmessage, @errors.RosError] {
  if submessage.id() != Heartbeat {
    return Err(
      @errors.RosError::protocol("expected an RTPS HEARTBEAT submessage"),
    )
  }
  if submessage.payload.length() != HEARTBEAT_BODY_LENGTH {
    return Err(
      @errors.RosError::protocol("an RTPS HEARTBEAT body must be 28 bytes"),
    )
  }
  let reader_id = match
    EntityId::from_bytes(bytes_from(submessage.payload, 0, 4)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer_id = match
    EntityId::from_bytes(bytes_from(submessage.payload, 4, 4)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let little_endian = (submessage.flags() & HEARTBEAT_FLAG_LITTLE_ENDIAN) != 0
  let first_sequence_number = reliability_read_i64(
    submessage.payload,
    8,
    little_endian,
  )
  let last_sequence_number = reliability_read_i64(
    submessage.payload,
    16,
    little_endian,
  )
  let count = read_u32_with_endianness(submessage.payload, 24, little_endian)
  let result = match
    HeartbeatSubmessage::new(
      reader_id, writer_id, first_sequence_number, last_sequence_number, count,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ ..result, flags: submessage.flags() | HEARTBEAT_FLAG_LITTLE_ENDIAN, })
}

///|
/// Serialize the ACKNACK body without its four-byte submessage header.
pub fn AckNackSubmessage::to_payload(self : AckNackSubmessage) -> Bytes {
  let bytes : Array[Byte] = []
  let reader_id = self.reader_id.to_bytes()
  let writer_id = self.writer_id.to_bytes()
  bytes.push_iter(reader_id[:4].iter())
  bytes.push_iter(writer_id[:4].iter())
  reliability_append_i64(bytes, self.bitmap_base)
  append_u32_le(bytes, self.num_bits)
  for word in self.bitmap {
    append_u32_le(bytes, word)
  }
  append_u32_le(bytes, self.count)
  Bytes::from_array(bytes)
}

///|
/// Wrap the ACKNACK body in an RTPS submessage.
pub fn AckNackSubmessage::to_submessage(self : AckNackSubmessage) -> Submessage {
  Submessage::new(AckNack, self.flags, self.to_payload())
}

///|
/// Build an RTPS message containing this ACKNACK.
pub fn AckNackSubmessage::to_message(
  self : AckNackSubmessage,
  guid_prefix : GuidPrefix,
  vendor_id : VendorId,
) -> Message {
  let message = Message::new(Header::new(guid_prefix, vendor_id))
  message.add(self.to_submessage())
  message
}

///|
/// Parse an ACKNACK submessage.
pub fn AckNackSubmessage::from_submessage(
  submessage : Submessage,
) -> Result[AckNackSubmessage, @errors.RosError] {
  if submessage.id() != AckNack {
    return Err(
      @errors.RosError::protocol("expected an RTPS ACKNACK submessage"),
    )
  }
  if submessage.payload.length() < 24 {
    return Err(
      @errors.RosError::protocol(
        "an RTPS ACKNACK body is shorter than its fixed fields",
      ),
    )
  }
  let reader_id = match
    EntityId::from_bytes(bytes_from(submessage.payload, 0, 4)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer_id = match
    EntityId::from_bytes(bytes_from(submessage.payload, 4, 4)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let little_endian = (submessage.flags() & ACKNACK_FLAG_LITTLE_ENDIAN) != 0
  let bitmap_base = reliability_read_i64(submessage.payload, 8, little_endian)
  let num_bits = read_u32_with_endianness(submessage.payload, 16, little_endian)
  if num_bits > 256U {
    return Err(
      @errors.RosError::capacity_exceeded(
        "an RTPS ACKNACK bitmap cannot exceed 256 bits",
      ),
    )
  }
  let word_count = (num_bits.reinterpret_as_int() + 31) / 32
  let expected_length = 24 + word_count * 4
  if submessage.payload.length() != expected_length {
    return Err(
      @errors.RosError::protocol(
        "an RTPS ACKNACK body has an invalid bitmap length",
      ),
    )
  }
  let bitmap : Array[UInt32] = []
  for i in 0..<word_count {
    bitmap.push(
      read_u32_with_endianness(submessage.payload, 20 + i * 4, little_endian),
    )
  }
  let count = read_u32_with_endianness(
    submessage.payload,
    20 + word_count * 4,
    little_endian,
  )
  let result = match
    AckNackSubmessage::new_owned(
      reader_id, writer_id, bitmap_base, num_bits, bitmap, count,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ ..result, flags: submessage.flags() | ACKNACK_FLAG_LITTLE_ENDIAN, })
}

///|
/// Serialize the GAP body without its four-byte submessage header.
pub fn GapSubmessage::to_payload(self : GapSubmessage) -> Bytes {
  let bytes : Array[Byte] = []
  let reader_id = self.reader_id.to_bytes()
  let writer_id = self.writer_id.to_bytes()
  bytes.push_iter(reader_id[:4].iter())
  bytes.push_iter(writer_id[:4].iter())
  reliability_append_i64(bytes, self.gap_start)
  reliability_append_i64(bytes, self.gap_list_base)
  append_u32_le(bytes, self.gap_list_num_bits)
  for word in self.gap_list_bitmap {
    append_u32_le(bytes, word)
  }
  Bytes::from_array(bytes)
}

///|
/// Wrap the GAP body in an RTPS submessage.
pub fn GapSubmessage::to_submessage(self : GapSubmessage) -> Submessage {
  Submessage::new(Gap, self.flags, self.to_payload())
}

///|
/// Build an RTPS message containing this GAP.
pub fn GapSubmessage::to_message(
  self : GapSubmessage,
  guid_prefix : GuidPrefix,
  vendor_id : VendorId,
) -> Message {
  let message = Message::new(Header::new(guid_prefix, vendor_id))
  message.add(self.to_submessage())
  message
}

///|
/// Parse a GAP submessage.
pub fn GapSubmessage::from_submessage(
  submessage : Submessage,
) -> Result[GapSubmessage, @errors.RosError] {
  if submessage.id() != Gap {
    return Err(@errors.RosError::protocol("expected an RTPS GAP submessage"))
  }
  if submessage.payload.length() < 28 {
    return Err(
      @errors.RosError::protocol(
        "an RTPS GAP body is shorter than its fixed fields",
      ),
    )
  }
  let reader_id = match
    EntityId::from_bytes(bytes_from(submessage.payload, 0, 4)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer_id = match
    EntityId::from_bytes(bytes_from(submessage.payload, 4, 4)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let little_endian = (submessage.flags() & GAP_FLAG_LITTLE_ENDIAN) != 0
  let gap_start = reliability_read_i64(submessage.payload, 8, little_endian)
  let gap_list_base = reliability_read_i64(
    submessage.payload,
    16,
    little_endian,
  )
  let gap_list_num_bits = read_u32_with_endianness(
    submessage.payload,
    24,
    little_endian,
  )
  if gap_list_num_bits > 256U {
    return Err(
      @errors.RosError::capacity_exceeded(
        "an RTPS GAP bitmap cannot exceed 256 bits",
      ),
    )
  }
  let word_count = (gap_list_num_bits.reinterpret_as_int() + 31) / 32
  let expected_length = 28 + word_count * 4
  if submessage.payload.length() != expected_length {
    return Err(
      @errors.RosError::protocol(
        "an RTPS GAP body has an invalid bitmap length",
      ),
    )
  }
  let gap_list_bitmap : Array[UInt32] = []
  for i in 0..<word_count {
    gap_list_bitmap.push(
      read_u32_with_endianness(submessage.payload, 28 + i * 4, little_endian),
    )
  }
  let result = match
    GapSubmessage::new_owned(
      reader_id, writer_id, gap_start, gap_list_base, gap_list_num_bits, gap_list_bitmap,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ ..result, flags: submessage.flags() | GAP_FLAG_LITTLE_ENDIAN, })
}
