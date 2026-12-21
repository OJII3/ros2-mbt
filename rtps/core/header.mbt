///|
/// The fixed RTPS protocol version used by this library.
pub const PROTOCOL_VERSION_MAJOR : Byte = 2

///|
/// The fixed minor component of the RTPS protocol version.
pub const PROTOCOL_VERSION_MINOR : Byte = 3

///|
/// The size of an RTPS message header in bytes.
pub const HEADER_LENGTH : Int32 = 20

///|
/// The size of an RTPS submessage header in bytes.
pub const SUBMESSAGE_HEADER_LENGTH : Int32 = 4

///|
/// RTPS submessage flag indicating little-endian fields.
pub const SUBMESSAGE_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
/// The RTPS protocol version.
#derive(Eq, Debug)
pub struct ProtocolVersion {
  major : Byte
  minor : Byte
}

///|
/// The vendor identifier carried by an RTPS message header.
#derive(Eq, Debug)
pub struct VendorId {
  major : Byte
  minor : Byte
}

///|
/// The 12-byte prefix shared by all GUIDs in one DDS domain participant.
#derive(Eq, Debug)
pub struct GuidPrefix {
  bytes : Bytes
}

///|
/// The RTPS message header.
#derive(Eq, Debug)
pub struct Header {
  protocol_version : ProtocolVersion
  vendor_id : VendorId
  guid_prefix : GuidPrefix
}

///|
/// Create an RTPS protocol version.
pub fn ProtocolVersion::new(major : Byte, minor : Byte) -> ProtocolVersion {
  { major, minor, }
}

///|
/// Create a vendor identifier.
pub fn VendorId::new(major : Byte, minor : Byte) -> VendorId {
  { major, minor, }
}

///|
/// Create a GUID prefix from its wire-format bytes.
pub fn GuidPrefix::new(bytes : Bytes) -> Result[GuidPrefix, @errors.RosError] {
  if bytes.length() != 12 {
    Err(
      @errors.RosError::protocol("a GUID prefix must contain exactly 12 bytes"),
    )
  } else {
    Ok({ bytes, })
  }
}

///|
/// Create a GUID prefix from an array of bytes.
pub fn GuidPrefix::from_array(
  bytes : Array[Byte],
) -> Result[GuidPrefix, @errors.RosError] {
  GuidPrefix::new(Bytes::from_array(bytes))
}

///|
/// Return the GUID prefix bytes.
pub fn GuidPrefix::as_bytes(self : GuidPrefix) -> Bytes {
  self.bytes
}

///|
/// Create an RTPS message header.
pub fn Header::new(guid_prefix : GuidPrefix, vendor_id : VendorId) -> Header {
  {
    protocol_version: ProtocolVersion::new(
      PROTOCOL_VERSION_MAJOR,
      PROTOCOL_VERSION_MINOR,
    ),
    vendor_id,
    guid_prefix,
  }
}

///|
/// Return the participant prefix carried by this RTPS message.
pub fn Header::guid_prefix(self : Header) -> GuidPrefix {
  self.guid_prefix
}

///|
fn Header::write_to_array(
  self : Header,
  bytes : FixedArray[Byte],
  offset : Int32,
) -> Unit {
  bytes[offset] = b'R'
  bytes[offset + 1] = b'T'
  bytes[offset + 2] = b'P'
  bytes[offset + 3] = b'S'
  bytes[offset + 4] = self.protocol_version.major
  bytes[offset + 5] = self.protocol_version.minor
  bytes[offset + 6] = self.vendor_id.major
  bytes[offset + 7] = self.vendor_id.minor
  bytes.blit_from_bytes(offset + 8, self.guid_prefix.as_bytes(), 0, 12)
}

///|
/// Serialize an RTPS message header in network byte order.
pub fn Header::to_bytes(self : Header) -> Bytes {
  let bytes = FixedArray::make(HEADER_LENGTH, b'\x00')
  self.write_to_array(bytes, 0)
  Bytes::from_array(bytes.unsafe_view(start=0, end=HEADER_LENGTH))
}

///|
/// Parse one RTPS message header.
pub fn Header::from_bytes(input : Bytes) -> Result[Header, @errors.RosError] {
  if input.length() < HEADER_LENGTH {
    return Err(@errors.RosError::protocol("an RTPS header is 20 bytes"))
  }
  if input[0] != b'R' ||
    input[1] != b'T' ||
    input[2] != b'P' ||
    input[3] != b'S' {
    return Err(@errors.RosError::protocol("invalid RTPS magic"))
  }
  let prefix = match GuidPrefix::new(input[8:20].to_owned()) {
    Ok(prefix) => prefix
    Err(message) => return Err(message)
  }
  Ok({
    protocol_version: ProtocolVersion::new(input[4], input[5]),
    vendor_id: VendorId::new(input[6], input[7]),
    guid_prefix: prefix,
  })
}

///|
/// The RTPS submessage identifiers defined by the core protocol.
#derive(Eq, Debug)
pub(all) enum SubmessageId {
  Pad
  InfoTimestamp
  InfoDestination
  AckNack
  Heartbeat
  Gap
  InfoReply
  Data
  NackFrag
  HeartbeatFrag
  DataFrag
  Unknown(Byte)
}

///|
/// Convert a submessage identifier to its wire byte.
pub fn SubmessageId::to_byte(self : SubmessageId) -> Byte {
  match self {
    Pad => 0x01
    InfoTimestamp => 0x09
    InfoDestination => 0x0E
    AckNack => 0x06
    Heartbeat => 0x07
    Gap => 0x08
    InfoReply => 0x0F
    Data => 0x15
    NackFrag => 0x12
    HeartbeatFrag => 0x13
    DataFrag => 0x16
    Unknown(value) => value
  }
}

///|
/// Parse a submessage identifier from its wire byte.
pub fn SubmessageId::from_byte(
  value : Byte,
) -> Result[SubmessageId, @errors.RosError] {
  match value {
    0x01 => Ok(Pad)
    0x09 => Ok(InfoTimestamp)
    0x0E => Ok(InfoDestination)
    0x06 => Ok(AckNack)
    0x07 => Ok(Heartbeat)
    0x08 => Ok(Gap)
    0x0F => Ok(InfoReply)
    0x15 => Ok(Data)
    0x12 => Ok(NackFrag)
    0x13 => Ok(HeartbeatFrag)
    0x16 => Ok(DataFrag)
    _ => Ok(Unknown(value))
  }
}

///|
/// A raw RTPS submessage. The payload is kept opaque until its type is implemented.
#derive(Eq, Debug)
pub struct Submessage {
  id : SubmessageId
  flags : Byte
  payload : Bytes
}

///|
pub extend ProtocolVersion with Eq::{not_equal, equal}

///|
pub extend ProtocolVersion with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend VendorId with Eq::{not_equal, equal}

///|
pub extend VendorId with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GuidPrefix with Eq::{not_equal, equal}

///|
pub impl Hash for GuidPrefix with fn hash(self : GuidPrefix) -> Int32 {
  Hash::hash(self.bytes)
}

///|
pub impl Hash for GuidPrefix with fn hash_combine(
  self : GuidPrefix,
  hasher : Hasher,
) -> Unit {
  hasher.combine_bytes(self.bytes)
}

///|
pub extend GuidPrefix with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Header with Eq::{not_equal, equal}

///|
pub extend Header with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend SubmessageId with Eq::{not_equal, equal}

///|
pub extend SubmessageId with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Submessage with Eq::{not_equal, equal}

///|
pub extend Submessage with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create an opaque RTPS submessage.
pub fn Submessage::new(
  id : SubmessageId,
  flags : Byte,
  payload : Bytes,
) -> Submessage {
  { id, flags, payload, }
}

///|
/// Return a copy with the RTPS little-endian flag set.
pub fn Submessage::little_endian(self : Submessage) -> Submessage {
  { ..self, flags: self.flags | SUBMESSAGE_FLAG_LITTLE_ENDIAN, }
}

///|
/// Return the submessage identifier.
pub fn Submessage::id(self : Submessage) -> SubmessageId {
  self.id
}

///|
/// Return the submessage flags.
pub fn Submessage::flags(self : Submessage) -> Byte {
  self.flags
}

///|
/// Serialize an RTPS submessage header followed by its opaque payload.
pub fn Submessage::to_bytes(
  self : Submessage,
) -> Result[Bytes, @errors.RosError] {
  if self.payload.length() > 0xFFFF {
    return Err(
      @errors.RosError::capacity_exceeded(
        "an RTPS submessage payload cannot exceed 65535 bytes",
      ),
    )
  }
  let payload_length = self.payload.length()
  let length = SUBMESSAGE_HEADER_LENGTH + payload_length
  let bytes = FixedArray::make(length, b'\x00')
  bytes[0] = self.id.to_byte()
  bytes[1] = self.flags
  if (self.flags & SUBMESSAGE_FLAG_LITTLE_ENDIAN) != 0 {
    bytes.unsafe_write_uint16_le(2, payload_length.to_uint16())
  } else {
    bytes.unsafe_write_uint16_be(2, payload_length.to_uint16())
  }
  bytes.blit_from_bytes(
    SUBMESSAGE_HEADER_LENGTH,
    self.payload,
    0,
    payload_length,
  )
  Ok(Bytes::from_array(bytes.unsafe_view(start=0, end=length)))
}

///|
fn bytes_from(input : Bytes, start : Int32, length : Int32) -> Bytes {
  input[start:start + length].to_owned()
}

///|
/// Parse the first RTPS submessage in an input buffer.
pub fn Submessage::from_bytes(
  input : Bytes,
) -> Result[(Submessage, Int32), @errors.RosError] {
  Submessage::from_bytes_at(input, 0)
}

///|
fn Submessage::from_bytes_at(
  input : Bytes,
  offset : Int32,
) -> Result[(Submessage, Int32), @errors.RosError] {
  if input.length() - offset < SUBMESSAGE_HEADER_LENGTH {
    return Err(
      @errors.RosError::protocol("an RTPS submessage header is 4 bytes"),
    )
  }
  let id = match SubmessageId::from_byte(input[offset]) {
    Ok(id) => id
    Err(message) => return Err(message)
  }
  let flags = input[offset + 1]
  let encoded_payload_length = if (flags & SUBMESSAGE_FLAG_LITTLE_ENDIAN) != 0 {
    input[offset + 2].to_int() | (input[offset + 3].to_int() << 8)
  } else {
    (input[offset + 2].to_int() << 8) | input[offset + 3].to_int()
  }
  let payload_length = if encoded_payload_length == 0 {
    match id {
      Pad | InfoTimestamp => 0
      _ => input.length() - offset - SUBMESSAGE_HEADER_LENGTH
    }
  } else {
    encoded_payload_length
  }
  let total_length = SUBMESSAGE_HEADER_LENGTH + payload_length
  if input.length() - offset < total_length {
    return Err(@errors.RosError::protocol("truncated RTPS submessage payload"))
  }
  let payload_start = offset + SUBMESSAGE_HEADER_LENGTH
  Ok(
    (
      {
        id,
        flags,
        payload: input[payload_start:payload_start + payload_length].to_owned(),
      },
      total_length,
    ),
  )
}
