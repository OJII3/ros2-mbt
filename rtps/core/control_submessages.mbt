///|
pub const HEARTBEAT_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
pub const HEARTBEAT_FLAG_FINAL : Byte = 0x02

///|
pub const ACKNACK_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
pub const ACKNACK_FLAG_FINAL : Byte = 0x02

///|
pub const GAP_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
pub const HEARTBEAT_BODY_LENGTH : Int32 = 28

///|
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
pub fn HeartbeatSubmessage::new(
  reader_id : EntityId,
  writer_id : EntityId,
  first_sequence_number : Int64,
  last_sequence_number : Int64,
  count : UInt32,
) -> Result[HeartbeatSubmessage, @errors.RosError] {
  if !@rtps_contracts.heartbeat_range_is_valid(
      first_sequence_number, last_sequence_number,
    ) {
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
pub fn HeartbeatSubmessage::with_final(
  self : HeartbeatSubmessage,
) -> HeartbeatSubmessage {
  { ..self, flags: self.flags | HEARTBEAT_FLAG_FINAL, }
}

///|
pub fn HeartbeatSubmessage::flags(self : HeartbeatSubmessage) -> Byte {
  self.flags
}

///|
pub fn HeartbeatSubmessage::reader_id(self : HeartbeatSubmessage) -> EntityId {
  self.reader_id
}

///|
pub fn HeartbeatSubmessage::writer_id(self : HeartbeatSubmessage) -> EntityId {
  self.writer_id
}

///|
pub fn HeartbeatSubmessage::first_sequence_number(
  self : HeartbeatSubmessage,
) -> Int64 {
  self.first_sequence_number
}

///|
pub fn HeartbeatSubmessage::last_sequence_number(
  self : HeartbeatSubmessage,
) -> Int64 {
  self.last_sequence_number
}

///|
pub fn HeartbeatSubmessage::count(self : HeartbeatSubmessage) -> UInt32 {
  self.count
}

///|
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
#derive(Eq, Debug)
pub struct GapSubmessage {
  flags : Byte
  reader_id : EntityId
  writer_id : EntityId
  gap_start : Int64
  gap_list_base : Int64
  gap_list_num_bits : UInt32
  gap_list_bitmap : ReadOnlyArray[UInt32]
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
  if gap_list_num_bits > @rtps_contracts.RTPS_MAX_BITMAP_BITS_U32 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "an RTPS GAP bitmap cannot exceed 256 bits",
      ),
    )
  }
  let words = ReadOnlyArray::from_array(gap_list_bitmap)
  if !@rtps_contracts.gap_layout_valid(
      gap_start,
      gap_list_base,
      gap_list_num_bits,
      words.length(),
    ) {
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
    gap_list_bitmap: words,
  })
}

///|
pub fn GapSubmessage::flags(self : GapSubmessage) -> Byte {
  self.flags
}

///|
pub fn GapSubmessage::reader_id(self : GapSubmessage) -> EntityId {
  self.reader_id
}

///|
pub fn GapSubmessage::writer_id(self : GapSubmessage) -> EntityId {
  self.writer_id
}

///|
pub fn GapSubmessage::gap_start(self : GapSubmessage) -> Int64 {
  self.gap_start
}

///|
pub fn GapSubmessage::gap_list_base(self : GapSubmessage) -> Int64 {
  self.gap_list_base
}

///|
pub fn GapSubmessage::gap_list_num_bits(self : GapSubmessage) -> UInt32 {
  self.gap_list_num_bits
}

///|
pub fn GapSubmessage::gap_list_bitmap(self : GapSubmessage) -> Array[UInt32] {
  let result : Array[UInt32] = []
  for word in self.gap_list_bitmap {
    result.push(word)
  }
  result
}

///|
pub fn GapSubmessage::contains_sequence(
  self : GapSubmessage,
  sequence_number : Int64,
) -> Bool {
  @rtps_contracts.gap_contains_sequence(
    self.gap_start,
    self.gap_list_base,
    self.gap_list_num_bits,
    self.gap_list_bitmap,
    sequence_number,
  )
}

///|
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
  if num_bits > @rtps_contracts.RTPS_MAX_BITMAP_BITS_U32 {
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
pub fn AckNackSubmessage::with_final(
  self : AckNackSubmessage,
) -> AckNackSubmessage {
  { ..self, flags: self.flags | ACKNACK_FLAG_FINAL, }
}

///|
pub fn AckNackSubmessage::flags(self : AckNackSubmessage) -> Byte {
  self.flags
}

///|
pub fn AckNackSubmessage::reader_id(self : AckNackSubmessage) -> EntityId {
  self.reader_id
}

///|
pub fn AckNackSubmessage::writer_id(self : AckNackSubmessage) -> EntityId {
  self.writer_id
}

///|
pub fn AckNackSubmessage::bitmap_base(self : AckNackSubmessage) -> Int64 {
  self.bitmap_base
}

///|
pub fn AckNackSubmessage::num_bits(self : AckNackSubmessage) -> UInt32 {
  self.num_bits
}

///|
pub fn AckNackSubmessage::bitmap(self : AckNackSubmessage) -> Array[UInt32] {
  self.bitmap.copy()
}

///|
/// Bit zero is the most significant bit of the first bitmap word.
pub fn bitmap_contains(bitmap : Array[UInt32], offset : Int32) -> Bool {
  (bitmap[offset / 32] & (0x80000000U >> (offset % 32))) != 0U
}

///|
pub fn AckNackSubmessage::count(self : AckNackSubmessage) -> UInt32 {
  self.count
}

///|
fn reliability_append_i64(bytes : Array[Byte], value : Int64) -> Unit {
  append_sequence_number_le(bytes, value)
}

///|
fn reliability_read_i64(
  input : BytesView,
  offset : Int32,
  little_endian : Bool,
) -> Int64 {
  let high = read_u32_with_endianness(input, offset, little_endian).to_uint64()
  let low = read_u32_with_endianness(input, offset + 4, little_endian).to_uint64()
  ((high << 32) | low).reinterpret_as_int64()
}

///|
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
pub fn HeartbeatSubmessage::to_submessage(
  self : HeartbeatSubmessage,
) -> Submessage {
  Submessage::new(Heartbeat, self.flags, self.to_payload().exact_view())
}

///|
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
pub fn AckNackSubmessage::to_submessage(self : AckNackSubmessage) -> Submessage {
  Submessage::new(AckNack, self.flags, self.to_payload().exact_view())
}

///|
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
  if num_bits > @rtps_contracts.RTPS_MAX_BITMAP_BITS_U32 {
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
pub fn GapSubmessage::to_submessage(self : GapSubmessage) -> Submessage {
  Submessage::new(Gap, self.flags, self.to_payload().exact_view())
}

///|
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
  if gap_list_num_bits > @rtps_contracts.RTPS_MAX_BITMAP_BITS_U32 {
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
