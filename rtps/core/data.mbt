///|
pub const DATA_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
pub const DATA_FLAG_INLINE_QOS : Byte = 0x02

///|
pub const DATA_FLAG_DATA : Byte = 0x04

///|
pub const DATA_FLAG_KEY : Byte = 0x08

///|
pub const STATUS_INFO_ALIVE : UInt32 = 0x00000000U

///|
pub const STATUS_INFO_DISPOSED : UInt32 = 0x00000001U

///|
pub const STATUS_INFO_UNREGISTERED : UInt32 = 0x00000002U

///|
pub const DATA_FIXED_BODY_LENGTH : Int32 = 20

///|
pub const DATA_INLINE_QOS_OFFSET : Int32 = DATA_FIXED_BODY_LENGTH - 4

///|
#derive(Eq, Debug)
pub struct DataSubmessage {
  flags : Byte
  extra_flags : UInt16
  octets_to_inline_qos : UInt16
  reader_id : EntityId
  writer_id : EntityId
  writer_sequence_number : Int64
  inline_qos : Bytes
  priv serialized_payload : BytesView
}

///|
pub extend DataSubmessage with Eq::{not_equal, equal}

///|
pub extend DataSubmessage with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn DataSubmessage::new(
  reader_id : EntityId,
  writer_id : EntityId,
  writer_sequence_number : Int64,
  serialized_payload : Bytes,
) -> DataSubmessage {
  DataSubmessage::new_view(
    reader_id,
    writer_id,
    writer_sequence_number,
    serialized_payload.exact_view(),
  )
}

///|
/// Store `serialized_payload` as a view without copying it. The view keeps the
/// backing bytes alive, and later changes to those bytes are visible through
/// `serialized_payload_view` and `to_payload`.
pub fn DataSubmessage::new_view(
  reader_id : EntityId,
  writer_id : EntityId,
  writer_sequence_number : Int64,
  serialized_payload : BytesView,
) -> DataSubmessage {
  {
    flags: DATA_FLAG_LITTLE_ENDIAN | DATA_FLAG_DATA,
    extra_flags: 0,
    octets_to_inline_qos: DATA_INLINE_QOS_OFFSET.to_uint16(),
    reader_id,
    writer_id,
    writer_sequence_number,
    inline_qos: b"",
    serialized_payload,
  }
}

///|
pub fn DataSubmessage::with_inline_qos(
  self : DataSubmessage,
  inline_qos : Bytes,
) -> DataSubmessage {
  {
    ..self,
    flags: self.flags | DATA_FLAG_INLINE_QOS,
    octets_to_inline_qos: DATA_INLINE_QOS_OFFSET.to_uint16(),
    inline_qos,
  }
}

///|
pub fn DataSubmessage::with_key(
  self : DataSubmessage,
  serialized_key : Bytes,
) -> DataSubmessage {
  self.with_key_view(serialized_key.exact_view())
}

///|
/// Replace the payload with a key view without copying it. The view keeps the
/// backing bytes alive, and later changes to those bytes are visible through
/// `serialized_payload_view` and `to_payload`.
pub fn DataSubmessage::with_key_view(
  self : DataSubmessage,
  serialized_key : BytesView,
) -> DataSubmessage {
  {
    ..self,
    flags: (self.flags & 0xFB) | DATA_FLAG_KEY,
    serialized_payload: serialized_key,
  }
}

///|
fn DataSubmessage::with_inline_parameter(
  self : DataSubmessage,
  parameter : Parameter,
) -> DataSubmessage {
  let parameters = ParameterList::new()
  if self.inline_qos.length() > 0 {
    match ParameterList::from_bytes(self.inline_qos) {
      Ok((existing, _)) =>
        for existing_parameter in existing.values() {
          parameters.add(existing_parameter)
        }
      Err(_) => ()
    }
  }
  parameters.add(parameter)
  self.with_inline_qos(parameters.to_bytes())
}

///|
pub fn DataSubmessage::with_related_sample_identity(
  self : DataSubmessage,
  identity : SampleIdentity,
) -> DataSubmessage {
  self.with_inline_parameter(
    Parameter::new(PID_RELATED_SAMPLE_IDENTITY, identity.to_bytes()),
  )
}

///|
pub fn DataSubmessage::with_status_info(
  self : DataSubmessage,
  status : UInt32,
) -> DataSubmessage {
  self.with_inline_parameter(
    Parameter::new(PID_STATUS_INFO, u32_le_bytes(status)),
  )
}

///|
pub fn DataSubmessage::flags(self : DataSubmessage) -> Byte {
  self.flags
}

///|
pub fn DataSubmessage::reader_id(self : DataSubmessage) -> EntityId {
  self.reader_id
}

///|
pub fn DataSubmessage::writer_id(self : DataSubmessage) -> EntityId {
  self.writer_id
}

///|
pub fn DataSubmessage::writer_sequence_number(self : DataSubmessage) -> Int64 {
  self.writer_sequence_number
}

///|
pub fn DataSubmessage::inline_qos(self : DataSubmessage) -> Bytes {
  self.inline_qos
}

///|
pub fn DataSubmessage::serialized_payload(self : DataSubmessage) -> Bytes {
  self.serialized_payload.to_owned()
}

///|
/// Return the stored payload view without copying it. The returned view shares
/// the backing bytes with this submessage and keeps them alive.
pub fn DataSubmessage::serialized_payload_view(
  self : DataSubmessage,
) -> BytesView {
  self.serialized_payload
}

///|
fn DataSubmessage::inline_parameter(
  self : DataSubmessage,
  id : UInt16,
) -> Result[Bytes?, @errors.RosError] {
  if self.inline_qos.length() == 0 {
    return Ok(None)
  }
  let parameters = match ParameterList::from_bytes(self.inline_qos) {
    Ok((value, _)) => value
    Err(message) => return Err(message)
  }
  for parameter in parameters.values() {
    if parameter.id() == id {
      return Ok(Some(parameter.value()))
    }
  }
  Ok(None)
}

///|
pub fn DataSubmessage::related_sample_identity(
  self : DataSubmessage,
) -> Result[SampleIdentity?, @errors.RosError] {
  let value = match self.inline_parameter(PID_RELATED_SAMPLE_IDENTITY) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match value {
    Some(value) =>
      SampleIdentity::from_bytes(value).map(fn(identity) { Some(identity) })
    None => Ok(None)
  }
}

///|
pub fn DataSubmessage::status_info(
  self : DataSubmessage,
) -> Result[UInt32?, @errors.RosError] {
  let value = match self.inline_parameter(PID_STATUS_INFO) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match value {
    Some(value) =>
      if value.length() != 4 {
        Err(
          @errors.RosError::protocol(
            "RTPS PID_STATUS_INFO must contain 4 bytes",
          ),
        )
      } else {
        Ok(Some(read_u32_le(value.exact_view(), 0)))
      }
    None => Ok(None)
  }
}

///|
pub fn DataSubmessage::sample_identity(
  self : DataSubmessage,
  guid_prefix : GuidPrefix,
) -> Result[SampleIdentity, @errors.RosError] {
  SampleIdentity::new(
    Guid::new(guid_prefix, self.writer_id),
    self.writer_sequence_number,
  )
}

///|
pub fn DataSubmessage::to_payload_length(self : DataSubmessage) -> Int32 {
  DATA_FIXED_BODY_LENGTH +
  self.inline_qos.length() +
  self.serialized_payload.length()
}

///|
pub fn DataSubmessage::to_payload(self : DataSubmessage) -> Bytes {
  let inline_qos_length = self.inline_qos.length()
  let serialized_payload_length = self.serialized_payload.length()
  let length = DATA_FIXED_BODY_LENGTH +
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
  bytes.blit_from_bytes(20, self.inline_qos, 0, inline_qos_length)
  bytes.blit_from_bytesview(20 + inline_qos_length, self.serialized_payload)
  Bytes::from_array(bytes.unsafe_view(start=0, end=length))
}

///|
pub fn DataSubmessage::to_submessage(self : DataSubmessage) -> Submessage {
  Submessage::new(Data, self.flags, self.to_payload())
}

///|
pub fn DataSubmessage::to_message(
  self : DataSubmessage,
  guid_prefix : GuidPrefix,
  vendor_id : VendorId,
) -> Message {
  let message = Message::new(Header::new(guid_prefix, vendor_id))
  message.add(self.to_submessage())
  message
}

///|
fn data_inline_qos_from_payload(
  payload : BytesView,
  offset : Int32,
  little_endian : Bool,
) -> Result[(Bytes, Int32), @errors.RosError] {
  let (parameters, consumed) = match
    ParameterList::from_bytes_with_endianness_range(
      payload,
      offset,
      payload.length(),
      little_endian,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if little_endian {
    return Ok((bytes_from(payload, offset, consumed), consumed))
  }
  Ok((parameters.to_bytes(), consumed))
}

///|
pub fn DataSubmessage::from_submessage(
  submessage : Submessage,
) -> Result[DataSubmessage, @errors.RosError] {
  if submessage.id != Data {
    return Err(@errors.RosError::protocol("expected an RTPS DATA submessage"))
  }
  if submessage.payload.length() < DATA_FIXED_BODY_LENGTH {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA body is shorter than its fixed fields",
      ),
    )
  }
  let little_endian = (submessage.flags & DATA_FLAG_LITTLE_ENDIAN) != 0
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
  if !@spec.sequence_number_is_valid(sequence_number) {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  let inline_qos_offset = 4 + octets_to_inline_qos.to_int()
  if octets_to_inline_qos.to_int() < DATA_INLINE_QOS_OFFSET ||
    inline_qos_offset > submessage.payload.length() {
    return Err(
      @errors.RosError::protocol(
        "RTPS DATA octetsToInlineQos points outside the DATA body",
      ),
    )
  }
  let (inline_qos, payload_offset) = if (
      submessage.flags & DATA_FLAG_INLINE_QOS
    ) !=
    0 {
    let (decoded_inline_qos, consumed) = match
      data_inline_qos_from_payload(
        submessage.payload,
        inline_qos_offset,
        little_endian,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    (decoded_inline_qos, inline_qos_offset + consumed)
  } else {
    (b"", inline_qos_offset)
  }
  let data_and_key_flags = submessage.flags & (DATA_FLAG_DATA | DATA_FLAG_KEY)
  if data_and_key_flags == 0 {
    return Err(
      @errors.RosError::protocol("RTPS DATA must contain data or a key"),
    )
  }
  if data_and_key_flags == (DATA_FLAG_DATA | DATA_FLAG_KEY) {
    return Err(
      @errors.RosError::protocol("RTPS DATA cannot contain both data and key"),
    )
  }
  Ok({
    flags: submessage.flags | DATA_FLAG_LITTLE_ENDIAN,
    extra_flags,
    octets_to_inline_qos,
    reader_id,
    writer_id,
    writer_sequence_number: sequence_number,
    inline_qos,
    serialized_payload: submessage.payload.exact_view(
      start=payload_offset,
      end=submessage.payload.length(),
    ),
  })
}
