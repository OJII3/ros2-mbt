///|
/// The RTPS SequenceNumber_t value used by DDS for an unknown sequence.
pub const SAMPLE_IDENTITY_UNKNOWN_SEQUENCE : Int64 = -4294967296L

///|
/// The RTPS sample identity used to correlate a DDS-RPC reply with a request.
#derive(Eq, Debug)
pub struct SampleIdentity {
  writer_guid : Guid
  sequence_number : Int64
}

///|
pub extend SampleIdentity with Eq::{not_equal, equal}

///|
pub extend SampleIdentity with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a sample identity.
pub fn SampleIdentity::new(
  writer_guid : Guid,
  sequence_number : Int64,
) -> Result[SampleIdentity, @errors.RosError] {
  if sequence_number == 0L ||
    (
      sequence_number < 0L &&
      sequence_number != SAMPLE_IDENTITY_UNKNOWN_SEQUENCE
    ) {
    return Err(
      @errors.RosError::protocol(
        "an RTPS sample identity sequence number is invalid",
      ),
    )
  }
  Ok({ writer_guid, sequence_number, })
}

///|
/// Create the unknown-sequence identity used by ROS 2 service requests.
pub fn SampleIdentity::unknown_sequence(writer_guid : Guid) -> SampleIdentity {
  { writer_guid, sequence_number: SAMPLE_IDENTITY_UNKNOWN_SEQUENCE, }
}

///|
/// Return the sample identity writer GUID.
pub fn SampleIdentity::writer_guid(self : SampleIdentity) -> Guid {
  self.writer_guid
}

///|
/// Return the sample identity sequence number.
pub fn SampleIdentity::sequence_number(self : SampleIdentity) -> Int64 {
  self.sequence_number
}

///|
/// Serialize the CDR little-endian SampleIdentity value without an
/// encapsulation header. This is the representation required by the RTPS
/// inline-QoS parameter PID_RELATED_SAMPLE_IDENTITY.
pub fn SampleIdentity::to_bytes(self : SampleIdentity) -> Bytes {
  let buffer = @buffer.Buffer(capacity=24)
  buffer.write_bytesview(self.writer_guid.prefix.as_bytes())
  self.writer_guid.entity_id.write_to(buffer)
  let value = self.sequence_number.reinterpret_as_uint64()
  buffer.write_uint_le((value >> 32).to_uint())
  buffer.write_uint_le(value.to_uint())
  buffer.to_bytes()
}

///|
/// Parse a CDR little-endian SampleIdentity value without an encapsulation
/// header.
pub fn SampleIdentity::from_bytes(
  input : Bytes,
) -> Result[SampleIdentity, @errors.RosError] {
  SampleIdentity::from_bytes_with_endianness(input, true)
}

///|
fn SampleIdentity::from_bytes_with_endianness(
  input : Bytes,
  little_endian : Bool,
) -> Result[SampleIdentity, @errors.RosError] {
  if input.length() != 24 {
    return Err(
      @errors.RosError::protocol("an RTPS sample identity is 24 bytes"),
    )
  }
  let writer_guid = match Guid::from_bytes(bytes_from(input, 0, 16)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let high = read_u32_with_endianness(input, 16, little_endian)
  let low = read_u32_with_endianness(input, 20, little_endian)
  let sequence_number = ((high.to_uint64() << 32) | low.to_uint64()).reinterpret_as_int64()
  SampleIdentity::new(writer_guid, sequence_number)
}
