///|
/// DATA_FRAG uses bit 2 for KeyFlag (unlike DATA, whose KeyFlag is bit 3).
pub const DATA_FRAG_FLAG_KEY : Byte = 0x04

///|
/// The fixed DATA_FRAG submessage body before inline QoS or fragment data.
pub const DATA_FRAG_FIXED_BODY_LENGTH : Int32 = 32

///|
/// The DATA_FRAG offset from the octetsToInlineQos field to the next body element.
pub const DATA_FRAG_INLINE_QOS_OFFSET : Int32 = DATA_FRAG_FIXED_BODY_LENGTH - 4

///|
/// A decoded RTPS DATA_FRAG submessage.
#derive(Eq, Debug)
pub struct DataFragSubmessage {
  flags : Byte
  extra_flags : UInt16
  octets_to_inline_qos : UInt16
  reader_id : EntityId
  writer_id : EntityId
  writer_sequence_number : Int64
  fragment_starting_number : UInt32
  fragments_in_submessage : UInt16
  fragment_size : UInt16
  sample_size : UInt32
  inline_qos : Bytes
  serialized_payload : Bytes
}

///|
pub extend DataFragSubmessage with Eq::{not_equal, equal}

///|
pub extend DataFragSubmessage with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a little-endian DATA_FRAG carrying one or more sample fragments.
pub fn DataFragSubmessage::new(
  reader_id : EntityId,
  writer_id : EntityId,
  writer_sequence_number : Int64,
  fragment_starting_number : UInt32,
  fragments_in_submessage : UInt16,
  fragment_size : UInt16,
  sample_size : UInt32,
  serialized_payload : Bytes,
) -> Result[DataFragSubmessage, @errors.RosError] {
  if !@spec.sequence_number_is_valid(writer_sequence_number) ||
    fragment_starting_number < 1U {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA_FRAG sequence number must be positive",
      ),
    )
  }
  if !@spec.data_frag_range_valid(
      fragment_starting_number.to_int64(),
      fragments_in_submessage.to_int64(),
      fragment_size.to_int64(),
      sample_size.to_int64(),
      serialized_payload.length().to_int64(),
    ) {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA_FRAG fragment range or payload length is invalid",
      ),
    )
  }
  Ok({
    flags: DATA_FLAG_LITTLE_ENDIAN,
    extra_flags: 0,
    octets_to_inline_qos: DATA_FRAG_INLINE_QOS_OFFSET.to_uint16(),
    reader_id,
    writer_id,
    writer_sequence_number,
    fragment_starting_number,
    fragments_in_submessage,
    fragment_size,
    sample_size,
    inline_qos: b"",
    serialized_payload,
  })
}

///|
fn DataFragSubmessage::with_key_flag(
  self : DataFragSubmessage,
) -> DataFragSubmessage {
  { ..self, flags: self.flags | DATA_FRAG_FLAG_KEY, }
}

///|
/// Return a copy carrying an RTPS inline QoS parameter list.
pub fn DataFragSubmessage::with_inline_qos(
  self : DataFragSubmessage,
  inline_qos : Bytes,
) -> DataFragSubmessage {
  {
    ..self,
    flags: self.flags | DATA_FLAG_INLINE_QOS,
    octets_to_inline_qos: DATA_FRAG_INLINE_QOS_OFFSET.to_uint16(),
    inline_qos,
  }
}

///|
/// Return the DATA_FRAG submessage flags.
pub fn DataFragSubmessage::flags(self : DataFragSubmessage) -> Byte {
  self.flags
}

///|
/// Return the reader entity ID.
pub fn DataFragSubmessage::reader_id(self : DataFragSubmessage) -> EntityId {
  self.reader_id
}

///|
/// Return the writer entity ID.
pub fn DataFragSubmessage::writer_id(self : DataFragSubmessage) -> EntityId {
  self.writer_id
}

///|
/// Return the writer sequence number.
pub fn DataFragSubmessage::writer_sequence_number(
  self : DataFragSubmessage,
) -> Int64 {
  self.writer_sequence_number
}

///|
/// Return the first fragment number in this submessage.
pub fn DataFragSubmessage::fragment_starting_number(
  self : DataFragSubmessage,
) -> UInt32 {
  self.fragment_starting_number
}

///|
/// Return the number of fragments carried by this submessage.
pub fn DataFragSubmessage::fragments_in_submessage(
  self : DataFragSubmessage,
) -> UInt16 {
  self.fragments_in_submessage
}

///|
/// Return the fragment size in bytes.
pub fn DataFragSubmessage::fragment_size(self : DataFragSubmessage) -> UInt16 {
  self.fragment_size
}

///|
/// Return the complete sample size in bytes.
pub fn DataFragSubmessage::sample_size(self : DataFragSubmessage) -> UInt32 {
  self.sample_size
}

///|
/// Return the inline QoS parameter bytes.
pub fn DataFragSubmessage::inline_qos(self : DataFragSubmessage) -> Bytes {
  self.inline_qos
}

///|
/// Return the serialized fragment payload bytes.
pub fn DataFragSubmessage::serialized_payload(
  self : DataFragSubmessage,
) -> Bytes {
  self.serialized_payload
}

///|
/// Return the serialized DATA_FRAG body length without allocating it.
pub fn DataFragSubmessage::to_payload_length(
  self : DataFragSubmessage,
) -> Int32 {
  DATA_FRAG_FIXED_BODY_LENGTH +
  self.inline_qos.length() +
  self.serialized_payload.length()
}

///|
/// Serialize the DATA_FRAG body without its four-byte submessage header.
pub fn DataFragSubmessage::to_payload(self : DataFragSubmessage) -> Bytes {
  let inline_qos_length = self.inline_qos.length()
  let serialized_payload_length = self.serialized_payload.length()
  let length = DATA_FRAG_FIXED_BODY_LENGTH +
    inline_qos_length +
    serialized_payload_length
  let bytes = FixedArray::make(length, b'\x00')
  bytes.unsafe_write_uint16_le(0, self.extra_flags)
  bytes.unsafe_write_uint16_le(2, self.octets_to_inline_qos)
  bytes.blit_from_bytes(4, self.reader_id.key, 0, 3)
  bytes[7] = self.reader_id.kind
  bytes.blit_from_bytes(8, self.writer_id.key, 0, 3)
  bytes[11] = self.writer_id.kind
  let sequence_number = self.writer_sequence_number.reinterpret_as_uint64()
  bytes.unsafe_write_uint32_le(12, (sequence_number >> 32).to_uint())
  bytes.unsafe_write_uint32_le(16, sequence_number.to_uint())
  bytes.unsafe_write_uint32_le(20, self.fragment_starting_number)
  bytes.unsafe_write_uint16_le(24, self.fragments_in_submessage)
  bytes.unsafe_write_uint16_le(26, self.fragment_size)
  bytes.unsafe_write_uint32_le(28, self.sample_size)
  bytes.blit_from_bytes(32, self.inline_qos, 0, inline_qos_length)
  bytes.blit_from_bytes(
    32 + inline_qos_length,
    self.serialized_payload,
    0,
    serialized_payload_length,
  )
  Bytes::from_array(bytes.unsafe_view(start=0, end=length))
}

///|
/// Wrap the DATA_FRAG body in an RTPS submessage.
pub fn DataFragSubmessage::to_submessage(
  self : DataFragSubmessage,
) -> Submessage {
  Submessage::new(DataFrag, self.flags, self.to_payload())
}

///|
/// Build an RTPS message containing this DATA_FRAG.
pub fn DataFragSubmessage::to_message(
  self : DataFragSubmessage,
  guid_prefix : GuidPrefix,
  vendor_id : VendorId,
) -> Message {
  let message = Message::new(Header::new(guid_prefix, vendor_id))
  message.add(self.to_submessage())
  message
}

///|
/// Parse a DATA_FRAG submessage.
pub fn DataFragSubmessage::from_submessage(
  submessage : Submessage,
) -> Result[DataFragSubmessage, @errors.RosError] {
  if submessage.id() != DataFrag {
    return Err(
      @errors.RosError::protocol("expected an RTPS DATA_FRAG submessage"),
    )
  }
  if submessage.payload.length() < DATA_FRAG_FIXED_BODY_LENGTH {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA_FRAG body is shorter than its fixed fields",
      ),
    )
  }
  let little_endian = (submessage.flags() & DATA_FLAG_LITTLE_ENDIAN) != 0
  let extra_flags = read_u16_with_endianness(
    submessage.payload,
    0,
    little_endian,
  )
  let octets_to_inline_qos = read_u16_with_endianness(
    submessage.payload,
    2,
    little_endian,
  )
  let reader_id = match EntityId::from_bytes_at(submessage.payload, 4) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer_id = match EntityId::from_bytes_at(submessage.payload, 8) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let sequence_number = read_sequence_number(
    submessage.payload,
    12,
    little_endian,
  )
  let fragment_starting_number = read_u32_with_endianness(
    submessage.payload,
    20,
    little_endian,
  )
  let fragments_in_submessage = read_u16_with_endianness(
    submessage.payload,
    24,
    little_endian,
  )
  let fragment_size = read_u16_with_endianness(
    submessage.payload,
    26,
    little_endian,
  )
  let sample_size = read_u32_with_endianness(
    submessage.payload,
    28,
    little_endian,
  )
  if octets_to_inline_qos.to_int() < DATA_FRAG_INLINE_QOS_OFFSET {
    return Err(
      @errors.RosError::protocol(
        "RTPS DATA_FRAG octetsToInlineQos is too small",
      ),
    )
  }
  let inline_qos_offset = 4 + octets_to_inline_qos.to_int()
  if inline_qos_offset > submessage.payload.length() {
    return Err(
      @errors.RosError::protocol(
        "RTPS DATA_FRAG octetsToInlineQos points outside the body",
      ),
    )
  }
  let mut inline_qos = b""
  let mut payload_offset = inline_qos_offset
  if (submessage.flags() & DATA_FLAG_INLINE_QOS) != 0 {
    let (decoded_inline_qos, consumed) = match
      data_inline_qos_from_payload(
        submessage.payload,
        inline_qos_offset,
        little_endian,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    inline_qos = decoded_inline_qos
    payload_offset = inline_qos_offset + consumed
  }
  let result = match
    DataFragSubmessage::new(
      reader_id,
      writer_id,
      sequence_number,
      fragment_starting_number,
      fragments_in_submessage,
      fragment_size,
      sample_size,
      bytes_from(
        submessage.payload,
        payload_offset,
        submessage.payload.length() - payload_offset,
      ),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    ..result,
    flags: submessage.flags() | DATA_FLAG_LITTLE_ENDIAN,
    extra_flags,
    octets_to_inline_qos,
    inline_qos,
  })
}
