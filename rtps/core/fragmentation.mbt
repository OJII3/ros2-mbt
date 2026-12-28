///|
pub const HEARTBEAT_FRAG_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
pub const NACK_FRAG_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
pub const HEARTBEAT_FRAG_BODY_LENGTH : Int32 = 24

///|
#derive(Eq, Debug)
pub struct HeartbeatFragSubmessage {
  flags : Byte
  reader_id : EntityId
  writer_id : EntityId
  writer_sequence_number : Int64
  last_fragment_number : UInt32
  count : UInt32
}

///|
pub extend HeartbeatFragSubmessage with Eq::{not_equal, equal}

///|
pub extend HeartbeatFragSubmessage with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn HeartbeatFragSubmessage::new(
  reader_id : EntityId,
  writer_id : EntityId,
  writer_sequence_number : Int64,
  last_fragment_number : UInt32,
  count : UInt32,
) -> Result[HeartbeatFragSubmessage, @errors.RosError] {
  if !@spec.sequence_number_is_valid(writer_sequence_number) ||
    last_fragment_number < 1U {
    return Err(
      @errors.RosError::protocol(
        "an RTPS HEARTBEAT_FRAG sequence number must be positive",
      ),
    )
  }
  Ok({
    flags: HEARTBEAT_FRAG_FLAG_LITTLE_ENDIAN,
    reader_id,
    writer_id,
    writer_sequence_number,
    last_fragment_number,
    count,
  })
}

///|
pub fn HeartbeatFragSubmessage::flags(self : HeartbeatFragSubmessage) -> Byte {
  self.flags
}

///|
pub fn HeartbeatFragSubmessage::reader_id(
  self : HeartbeatFragSubmessage,
) -> EntityId {
  self.reader_id
}

///|
pub fn HeartbeatFragSubmessage::writer_id(
  self : HeartbeatFragSubmessage,
) -> EntityId {
  self.writer_id
}

///|
pub fn HeartbeatFragSubmessage::writer_sequence_number(
  self : HeartbeatFragSubmessage,
) -> Int64 {
  self.writer_sequence_number
}

///|
pub fn HeartbeatFragSubmessage::last_fragment_number(
  self : HeartbeatFragSubmessage,
) -> UInt32 {
  self.last_fragment_number
}

///|
pub fn HeartbeatFragSubmessage::count(self : HeartbeatFragSubmessage) -> UInt32 {
  self.count
}

///|
pub fn HeartbeatFragSubmessage::to_payload(
  self : HeartbeatFragSubmessage,
) -> Bytes {
  let bytes : Array[Byte] = []
  let reader_id = self.reader_id.to_bytes()
  let writer_id = self.writer_id.to_bytes()
  bytes.push_iter(reader_id[:4].iter())
  bytes.push_iter(writer_id[:4].iter())
  reliability_append_i64(bytes, self.writer_sequence_number)
  append_u32_le(bytes, self.last_fragment_number)
  append_u32_le(bytes, self.count)
  Bytes::from_array(bytes)
}

///|
pub fn HeartbeatFragSubmessage::to_submessage(
  self : HeartbeatFragSubmessage,
) -> Submessage {
  Submessage::new(HeartbeatFrag, self.flags, self.to_payload())
}

///|
pub fn HeartbeatFragSubmessage::to_message(
  self : HeartbeatFragSubmessage,
  guid_prefix : GuidPrefix,
  vendor_id : VendorId,
) -> Message {
  let message = Message::new(Header::new(guid_prefix, vendor_id))
  message.add(self.to_submessage())
  message
}

///|
pub fn HeartbeatFragSubmessage::from_submessage(
  submessage : Submessage,
) -> Result[HeartbeatFragSubmessage, @errors.RosError] {
  if submessage.id() != HeartbeatFrag {
    return Err(
      @errors.RosError::protocol("expected an RTPS HEARTBEAT_FRAG submessage"),
    )
  }
  if submessage.payload.length() != HEARTBEAT_FRAG_BODY_LENGTH {
    return Err(
      @errors.RosError::protocol("an RTPS HEARTBEAT_FRAG body must be 24 bytes"),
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
  let little_endian = (submessage.flags() & HEARTBEAT_FRAG_FLAG_LITTLE_ENDIAN) !=
    0
  let result = match
    HeartbeatFragSubmessage::new(
      reader_id,
      writer_id,
      reliability_read_i64(submessage.payload, 8, little_endian),
      read_u32_with_endianness(submessage.payload, 16, little_endian),
      read_u32_with_endianness(submessage.payload, 20, little_endian),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    ..result,
    flags: submessage.flags() | HEARTBEAT_FRAG_FLAG_LITTLE_ENDIAN,
  })
}

///|
#derive(Eq, Debug)
pub struct NackFragSubmessage {
  flags : Byte
  reader_id : EntityId
  writer_id : EntityId
  writer_sequence_number : Int64
  bitmap_base : UInt32
  num_bits : UInt32
  bitmap : Array[UInt32]
  count : UInt32
}

///|
pub extend NackFragSubmessage with Eq::{not_equal, equal}

///|
pub extend NackFragSubmessage with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn NackFragSubmessage::new(
  reader_id : EntityId,
  writer_id : EntityId,
  writer_sequence_number : Int64,
  bitmap_base : UInt32,
  num_bits : UInt32,
  bitmap : Array[UInt32],
  count : UInt32,
) -> Result[NackFragSubmessage, @errors.RosError] {
  NackFragSubmessage::new_owned(
    reader_id,
    writer_id,
    writer_sequence_number,
    bitmap_base,
    num_bits,
    bitmap.copy(),
    count,
  )
}

///|
fn NackFragSubmessage::new_owned(
  reader_id : EntityId,
  writer_id : EntityId,
  writer_sequence_number : Int64,
  bitmap_base : UInt32,
  num_bits : UInt32,
  bitmap : Array[UInt32],
  count : UInt32,
) -> Result[NackFragSubmessage, @errors.RosError] {
  if !@spec.sequence_number_is_valid(writer_sequence_number) || bitmap_base < 1U {
    return Err(
      @errors.RosError::protocol(
        "an RTPS NACK_FRAG sequence number must be positive",
      ),
    )
  }
  if num_bits > @spec.RTPS_MAX_BITMAP_BITS_U32 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "an RTPS NACK_FRAG bitmap cannot exceed 256 bits",
      ),
    )
  }
  let expected_words = (num_bits.reinterpret_as_int() + 31) / 32
  if bitmap.length() != expected_words {
    return Err(
      @errors.RosError::protocol(
        "an RTPS NACK_FRAG bitmap has the wrong number of words",
      ),
    )
  }
  Ok({
    flags: NACK_FRAG_FLAG_LITTLE_ENDIAN,
    reader_id,
    writer_id,
    writer_sequence_number,
    bitmap_base,
    num_bits,
    bitmap,
    count,
  })
}

///|
pub fn NackFragSubmessage::flags(self : NackFragSubmessage) -> Byte {
  self.flags
}

///|
pub fn NackFragSubmessage::reader_id(self : NackFragSubmessage) -> EntityId {
  self.reader_id
}

///|
pub fn NackFragSubmessage::writer_id(self : NackFragSubmessage) -> EntityId {
  self.writer_id
}

///|
pub fn NackFragSubmessage::writer_sequence_number(
  self : NackFragSubmessage,
) -> Int64 {
  self.writer_sequence_number
}

///|
pub fn NackFragSubmessage::bitmap_base(self : NackFragSubmessage) -> UInt32 {
  self.bitmap_base
}

///|
pub fn NackFragSubmessage::num_bits(self : NackFragSubmessage) -> UInt32 {
  self.num_bits
}

///|
pub fn NackFragSubmessage::bitmap(self : NackFragSubmessage) -> Array[UInt32] {
  self.bitmap.copy()
}

///|
pub fn NackFragSubmessage::count(self : NackFragSubmessage) -> UInt32 {
  self.count
}

///|
pub fn NackFragSubmessage::to_payload(self : NackFragSubmessage) -> Bytes {
  let bytes : Array[Byte] = []
  let reader_id = self.reader_id.to_bytes()
  let writer_id = self.writer_id.to_bytes()
  bytes.push_iter(reader_id[:4].iter())
  bytes.push_iter(writer_id[:4].iter())
  reliability_append_i64(bytes, self.writer_sequence_number)
  append_u32_le(bytes, self.bitmap_base)
  append_u32_le(bytes, self.num_bits)
  for word in self.bitmap {
    append_u32_le(bytes, word)
  }
  append_u32_le(bytes, self.count)
  Bytes::from_array(bytes)
}

///|
pub fn NackFragSubmessage::to_submessage(
  self : NackFragSubmessage,
) -> Submessage {
  Submessage::new(NackFrag, self.flags, self.to_payload())
}

///|
pub fn NackFragSubmessage::to_message(
  self : NackFragSubmessage,
  guid_prefix : GuidPrefix,
  vendor_id : VendorId,
) -> Message {
  let message = Message::new(Header::new(guid_prefix, vendor_id))
  message.add(self.to_submessage())
  message
}

///|
pub fn NackFragSubmessage::from_submessage(
  submessage : Submessage,
) -> Result[NackFragSubmessage, @errors.RosError] {
  if submessage.id() != NackFrag {
    return Err(
      @errors.RosError::protocol("expected an RTPS NACK_FRAG submessage"),
    )
  }
  if submessage.payload.length() < 28 {
    return Err(
      @errors.RosError::protocol(
        "an RTPS NACK_FRAG body is shorter than its fixed fields",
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
  let little_endian = (submessage.flags() & NACK_FRAG_FLAG_LITTLE_ENDIAN) != 0
  let writer_sequence_number = reliability_read_i64(
    submessage.payload,
    8,
    little_endian,
  )
  let bitmap_base = read_u32_with_endianness(
    submessage.payload,
    16,
    little_endian,
  )
  let num_bits = read_u32_with_endianness(submessage.payload, 20, little_endian)
  if num_bits > @spec.RTPS_MAX_BITMAP_BITS_U32 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "an RTPS NACK_FRAG bitmap cannot exceed 256 bits",
      ),
    )
  }
  let word_count = (num_bits.reinterpret_as_int() + 31) / 32
  let expected_length = 28 + word_count * 4
  if submessage.payload.length() != expected_length {
    return Err(
      @errors.RosError::protocol(
        "an RTPS NACK_FRAG body has an invalid bitmap length",
      ),
    )
  }
  let bitmap : Array[UInt32] = []
  for i in 0..<word_count {
    bitmap.push(
      read_u32_with_endianness(submessage.payload, 24 + i * 4, little_endian),
    )
  }
  let count = read_u32_with_endianness(
    submessage.payload,
    24 + word_count * 4,
    little_endian,
  )
  let result = match
    NackFragSubmessage::new_owned(
      reader_id, writer_id, writer_sequence_number, bitmap_base, num_bits, bitmap,
      count,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ ..result, flags: submessage.flags() | NACK_FRAG_FLAG_LITTLE_ENDIAN, })
}

///|
/// Number of fragments a non-empty RTPS payload of `payload_length` bytes is
/// split into when every fragment carries at most `fragment_size` bytes.
///
/// The count is the `@spec` fragmentation model. An empty payload or a
/// `fragment_size` outside 1..=65535 fails with `InvalidArgument`, and a count
/// above the 65535 representable fragment numbers fails with
/// `CapacityExceeded`. Both the eager `DataSubmessage::fragment_data` path and
/// the lazy reliable writer path call this function, so their split, limits,
/// and errors cannot diverge.
fn validated_fragment_count(
  payload_length : Int32,
  fragment_size : Int32,
) -> Result[Int32, @errors.RosError] {
  if payload_length <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "cannot fragment an empty RTPS DATA payload",
      ),
    )
  }
  if !@spec.fragment_size_is_valid(fragment_size) {
    return Err(
      @errors.RosError::invalid_argument(
        "an RTPS fragment size must be between 1 and 65535 bytes",
      ),
    )
  }
  let count = @spec.fragment_count_validated(payload_length, fragment_size)
  if count > 65535 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "an RTPS DATA sample has too many fragments",
      ),
    )
  }
  Ok(count)
}

///|
/// Byte offset and length of the zero-based fragment `index` inside a payload
/// of `payload_length` bytes split at `fragment_size`.
///
/// `payload_length` and `fragment_size` must already satisfy
/// `validated_fragment_count`; an `index` outside that fragment count fails
/// with `Protocol`.
fn validated_fragment_range(
  index : Int32,
  payload_length : Int32,
  fragment_size : Int32,
) -> Result[(Int32, Int32), @errors.RosError] {
  let count = @spec.fragment_count_validated(payload_length, fragment_size)
  if index < 0 || index >= count {
    return Err(
      @errors.RosError::protocol("an RTPS fragment index is out of range"),
    )
  }
  let offset = @spec.fragment_offset_validated(
    index, payload_length, fragment_size,
  )
  let length = @spec.fragment_length_validated(
    index, payload_length, fragment_size,
  )
  Ok((offset, length))
}

///|
pub fn DataSubmessage::fragment_data(
  self : DataSubmessage,
  fragment_size : Int32,
) -> Result[Array[DataFragSubmessage], @errors.RosError] {
  let payload = self.serialized_payload()
  let fragment_count = match
    validated_fragment_count(payload.length(), fragment_size) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let fragments : Array[DataFragSubmessage] = []
  for index in 0..<fragment_count {
    let (offset, length) = match
      validated_fragment_range(index, payload.length(), fragment_size) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let fragment = match
      DataFragSubmessage::new(
        self.reader_id(),
        self.writer_id(),
        self.writer_sequence_number(),
        (index + 1).reinterpret_as_uint(),
        (1 : Int32).to_uint16(),
        fragment_size.to_uint16(),
        payload.length().reinterpret_as_uint(),
        payload[offset:offset + length].to_owned(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let fragment = if (self.flags() & DATA_FLAG_KEY) != 0 {
      fragment.with_key_flag()
    } else {
      fragment
    }
    fragments.push(
      if index == 0 && self.inline_qos().length() > 0 {
        fragment.with_inline_qos(self.inline_qos())
      } else {
        fragment
      },
    )
  }
  Ok(fragments)
}
