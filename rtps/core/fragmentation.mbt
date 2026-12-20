///|
/// RTPS HEARTBEAT_FRAG submessage flag indicating little-endian fields.
pub const HEARTBEAT_FRAG_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
/// RTPS NACK_FRAG submessage flag indicating little-endian fields.
pub const NACK_FRAG_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
/// The fixed HEARTBEAT_FRAG body length.
pub const HEARTBEAT_FRAG_BODY_LENGTH : Int32 = 24

///|
/// A decoded RTPS HEARTBEAT_FRAG submessage.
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
/// Create a little-endian HEARTBEAT_FRAG.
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
/// Return the HEARTBEAT_FRAG submessage flags.
pub fn HeartbeatFragSubmessage::flags(self : HeartbeatFragSubmessage) -> Byte {
  self.flags
}

///|
/// Return the reader entity ID.
pub fn HeartbeatFragSubmessage::reader_id(
  self : HeartbeatFragSubmessage,
) -> EntityId {
  self.reader_id
}

///|
/// Return the writer entity ID.
pub fn HeartbeatFragSubmessage::writer_id(
  self : HeartbeatFragSubmessage,
) -> EntityId {
  self.writer_id
}

///|
/// Return the writer sequence number.
pub fn HeartbeatFragSubmessage::writer_sequence_number(
  self : HeartbeatFragSubmessage,
) -> Int64 {
  self.writer_sequence_number
}

///|
/// Return the last fragment number.
pub fn HeartbeatFragSubmessage::last_fragment_number(
  self : HeartbeatFragSubmessage,
) -> UInt32 {
  self.last_fragment_number
}

///|
/// Return the heartbeat count.
pub fn HeartbeatFragSubmessage::count(self : HeartbeatFragSubmessage) -> UInt32 {
  self.count
}

///|
/// Serialize the HEARTBEAT_FRAG body without its submessage header.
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
/// Encode the HEARTBEAT_FRAG as an RTPS submessage.
pub fn HeartbeatFragSubmessage::to_submessage(
  self : HeartbeatFragSubmessage,
) -> Submessage {
  Submessage::new(HeartbeatFrag, self.flags, self.to_payload())
}

///|
/// Encode the HEARTBEAT_FRAG as an RTPS message.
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
/// Decode a HEARTBEAT_FRAG from an RTPS submessage.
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
/// A decoded RTPS NACK_FRAG submessage.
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
/// Create a little-endian NACK_FRAG with a FragmentNumberSet bitmap.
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
  if num_bits > 256U {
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
/// Return the NACK_FRAG submessage flags.
pub fn NackFragSubmessage::flags(self : NackFragSubmessage) -> Byte {
  self.flags
}

///|
/// Return the reader entity ID.
pub fn NackFragSubmessage::reader_id(self : NackFragSubmessage) -> EntityId {
  self.reader_id
}

///|
/// Return the writer entity ID.
pub fn NackFragSubmessage::writer_id(self : NackFragSubmessage) -> EntityId {
  self.writer_id
}

///|
/// Return the writer sequence number.
pub fn NackFragSubmessage::writer_sequence_number(
  self : NackFragSubmessage,
) -> Int64 {
  self.writer_sequence_number
}

///|
/// Return the first fragment number represented by the bitmap.
pub fn NackFragSubmessage::bitmap_base(self : NackFragSubmessage) -> UInt32 {
  self.bitmap_base
}

///|
/// Return the number of bitmap bits.
pub fn NackFragSubmessage::num_bits(self : NackFragSubmessage) -> UInt32 {
  self.num_bits
}

///|
/// Return the fragment bitmap words.
pub fn NackFragSubmessage::bitmap(self : NackFragSubmessage) -> Array[UInt32] {
  self.bitmap.copy()
}

///|
/// Return the NACK count.
pub fn NackFragSubmessage::count(self : NackFragSubmessage) -> UInt32 {
  self.count
}

///|
/// Serialize the NACK_FRAG body without its submessage header.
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
/// Encode the NACK_FRAG as an RTPS submessage.
pub fn NackFragSubmessage::to_submessage(
  self : NackFragSubmessage,
) -> Submessage {
  Submessage::new(NackFrag, self.flags, self.to_payload())
}

///|
/// Encode the NACK_FRAG as an RTPS message.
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
/// Decode a NACK_FRAG from an RTPS submessage.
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
  if num_bits > 256U {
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
/// Split this DATA sample's serialized payload into DATA_FRAG submessages
/// of at most `fragment_size` bytes each. Always fragments; the caller
/// decides whether fragmentation is needed.
///
/// The KEY flag of the DATA is propagated to every fragment and inline QoS
/// is attached to the first fragment.
pub fn DataSubmessage::fragment_data(
  self : DataSubmessage,
  fragment_size : Int32,
) -> Result[Array[DataFragSubmessage], @errors.RosError] {
  let payload = self.serialized_payload()
  if payload.length() == 0 {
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
  let fragment_count = @spec.fragment_count_validated(
    payload.length(),
    fragment_size,
  )
  let fragments : Array[DataFragSubmessage] = []
  for index in 0..<fragment_count {
    let offset = @spec.fragment_offset_validated(
      index,
      payload.length(),
      fragment_size,
    )
    let length = @spec.fragment_length_validated(
      index,
      payload.length(),
      fragment_size,
    )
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
      match
        DataFragSubmessage::from_submessage(
          Submessage::new(
            DataFrag,
            fragment.flags() | DATA_FRAG_FLAG_KEY,
            fragment.to_payload(),
          ),
        ) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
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
