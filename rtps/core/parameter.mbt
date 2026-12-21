///|
/// RTPS parameter identifiers used by SPDP and SEDP.
pub const PID_SENTINEL : UInt16 = 0x0001

///|
/// Participant lease duration advertised in discovery data.
pub const PID_PARTICIPANT_LEASE_DURATION : UInt16 = 0x0002

///|
/// DDS domain identifier.
pub const PID_DOMAIN_ID : UInt16 = 0x000F

///|
/// Topic name.
pub const PID_TOPIC_NAME : UInt16 = 0x0005

///|
/// Type name.
pub const PID_TYPE_NAME : UInt16 = 0x0007

///|
/// Unicast locator for an endpoint.
pub const PID_UNICAST_LOCATOR : UInt16 = 0x002F

///|
/// Multicast locator for an endpoint.
pub const PID_MULTICAST_LOCATOR : UInt16 = 0x0030

///|
/// Reliability QoS policy.
pub const PID_RELIABILITY : UInt16 = 0x001A

///|
/// Durability QoS policy.
pub const PID_DURABILITY : UInt16 = 0x001D

///|
/// Deadline QoS policy.
pub const PID_DEADLINE : UInt16 = 0x0023

///|
/// Latency budget QoS policy.
pub const PID_LATENCY_BUDGET : UInt16 = 0x0027

///|
/// Liveliness QoS policy.
pub const PID_LIVELINESS : UInt16 = 0x001B

///|
/// Lifespan QoS policy.
pub const PID_LIFESPAN : UInt16 = 0x002B

///|
/// Entity user data, such as the ROS 2 type hash advertised in SEDP.
pub const PID_USER_DATA : UInt16 = 0x002C

///|
/// Destination order QoS policy.
pub const PID_DESTINATION_ORDER : UInt16 = 0x0025

///|
/// History QoS policy.
pub const PID_HISTORY : UInt16 = 0x0040

///|
/// Resource limits QoS policy.
pub const PID_RESOURCE_LIMITS : UInt16 = 0x0041

///|
/// Whether inline QoS parameters are expected.
pub const PID_EXPECTS_INLINE_QOS : UInt16 = 0x0043

///|
/// Ownership QoS policy.
pub const PID_OWNERSHIP : UInt16 = 0x001F

///|
/// Ownership strength QoS policy.
pub const PID_OWNERSHIP_STRENGTH : UInt16 = 0x0006

///|
/// Participant GUID.
pub const PID_PARTICIPANT_GUID : UInt16 = 0x0050

///|
/// Endpoint GUID.
pub const PID_ENDPOINT_GUID : UInt16 = 0x005A

///|
/// Supported data representation identifiers.
pub const PID_DATA_REPRESENTATION : UInt16 = 0x0073

///|
/// DDS-RPC service instance name used by enhanced service discovery.
pub const PID_SERVICE_INSTANCE_NAME : UInt16 = 0x0080

///|
/// GUID of the related request or response endpoint in DDS-RPC discovery.
pub const PID_RELATED_ENTITY_GUID : UInt16 = 0x0081

///|
/// Alternate topic names used by enhanced DDS-RPC service discovery.
pub const PID_TOPIC_ALIASES : UInt16 = 0x0082

///|
/// Related request identity carried by DDS-RPC reply samples.
pub const PID_RELATED_SAMPLE_IDENTITY : UInt16 = 0x0083

///|
/// Maximum serialized size of the data type.
pub const PID_TYPE_MAX_SIZE_SERIALIZED : UInt16 = 0x0060

///|
/// Endpoint instance key hash, normally derived from the endpoint GUID.
pub const PID_KEY_HASH : UInt16 = 0x0070

///|
/// Entity lifecycle state carried in an RTPS DATA inline-QoS list.
pub const PID_STATUS_INFO : UInt16 = 0x0071

///|
/// RTPS protocol version.
pub const PID_PROTOCOL_VERSION : UInt16 = 0x0015

///|
/// Vendor identifier.
pub const PID_VENDOR_ID : UInt16 = 0x0016

///|
/// Unicast locator for metatraffic.
pub const PID_METATRAFFIC_UNICAST_LOCATOR : UInt16 = 0x0032

///|
/// Multicast locator for metatraffic.
pub const PID_METATRAFFIC_MULTICAST_LOCATOR : UInt16 = 0x0033

///|
/// Default unicast locator for user traffic.
pub const PID_DEFAULT_UNICAST_LOCATOR : UInt16 = 0x0031

///|
/// Default multicast locator for user traffic.
pub const PID_DEFAULT_MULTICAST_LOCATOR : UInt16 = 0x0048

///|
/// Set of builtin endpoints enabled by a participant.
pub const PID_BUILTIN_ENDPOINT_SET : UInt16 = 0x0058

///|
/// One RTPS parameter value; known scalar fields are normalized to little-endian.
#derive(Eq, Debug)
pub struct Parameter {
  id : UInt16
  value : Bytes
}

///|
pub extend Parameter with Eq::{not_equal, equal}

///|
pub extend Parameter with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create an RTPS parameter.
pub fn Parameter::new(id : UInt16, value : Bytes) -> Parameter {
  { id, value, }
}

///|
/// Return the parameter identifier.
pub fn Parameter::id(self : Parameter) -> UInt16 {
  self.id
}

///|
/// Return the parameter value bytes.
pub fn Parameter::value(self : Parameter) -> Bytes {
  self.value
}

///|
/// A CDR parameter list used by RTPS builtin discovery data.
pub struct ParameterList {
  priv values : Array[Parameter]
}

///|
/// Create an empty parameter list.
pub fn ParameterList::new() -> ParameterList {
  { values: [], }
}

///|
/// Append one parameter before the final sentinel.
pub fn ParameterList::add(self : ParameterList, parameter : Parameter) -> Unit {
  self.values.push(parameter)
}

///|
/// Return the parameters in insertion order.
pub fn ParameterList::values(self : ParameterList) -> Array[Parameter] {
  self.values.copy()
}

///|
fn parameter_normalize_u32_words(
  value : Bytes,
  offset : Int32,
  word_count : Int32,
) -> Bytes {
  let byte_count = word_count * 4
  if word_count == 0 || offset < 0 || value.length() < offset + byte_count {
    return value
  }
  let normalized : Array[Byte] = []
  for index in 0..<value.length() {
    if index >= offset && index < offset + byte_count {
      let word_offset = offset + (index - offset) / 4 * 4
      normalized.push(value[word_offset + 3 - (index - offset) % 4])
    } else {
      normalized.push(value[index])
    }
  }
  Bytes::from_array(normalized)
}

///|
fn parameter_normalize_data_representation(value : Bytes) -> Bytes {
  if value.length() < 4 {
    return value
  }
  let count = read_u32_with_endianness(value, 0, false).reinterpret_as_int()
  let normalized = parameter_normalize_u32_words(value, 0, 1)
  if count < 0 || count > (value.length() - 4) / 2 {
    return normalized
  }
  let result : Array[Byte] = []
  for index in 0..<normalized.length() {
    if index >= 4 && index < 4 + count * 2 {
      result.push(normalized[4 + (index - 4) / 2 * 2 + 1 - (index - 4) % 2])
    } else {
      result.push(normalized[index])
    }
  }
  Bytes::from_array(result)
}

///|

///|
fn parameter_normalize_big_endian_value(id : UInt16, value : Bytes) -> Bytes {
  if id == PID_DATA_REPRESENTATION {
    return parameter_normalize_data_representation(value)
  }
  if id == PID_RELATED_SAMPLE_IDENTITY {
    return parameter_normalize_u32_words(value, 16, 2)
  }
  let word_count = match id {
    PID_PARTICIPANT_LEASE_DURATION
    | PID_DEADLINE
    | PID_LATENCY_BUDGET
    | PID_LIFESPAN => 2
    PID_UNICAST_LOCATOR
    | PID_MULTICAST_LOCATOR
    | PID_METATRAFFIC_UNICAST_LOCATOR
    | PID_METATRAFFIC_MULTICAST_LOCATOR
    | PID_DEFAULT_UNICAST_LOCATOR
    | PID_DEFAULT_MULTICAST_LOCATOR => 2
    PID_RELIABILITY | PID_LIVELINESS | PID_RESOURCE_LIMITS => 3
    PID_HISTORY => 2
    PID_TOPIC_NAME
    | PID_TYPE_NAME
    | PID_USER_DATA
    | PID_SERVICE_INSTANCE_NAME => 1
    PID_DOMAIN_ID
    | PID_BUILTIN_ENDPOINT_SET
    | PID_TYPE_MAX_SIZE_SERIALIZED
    | PID_STATUS_INFO
    | PID_DURABILITY
    | PID_DESTINATION_ORDER
    | PID_OWNERSHIP
    | PID_OWNERSHIP_STRENGTH => 1
    _ => 0
  }
  parameter_normalize_u32_words(value, 0, word_count)
}

///|
fn append_parameter(bytes : Array[Byte], parameter : Parameter) -> Unit {
  let value = parameter.value
  let padded_length = (value.length() + 3) / 4 * 4
  append_u16_le(bytes, parameter.id)
  append_u16_le(bytes, padded_length.to_uint16())
  bytes.push_iter(value.iter())
  if padded_length != value.length() {
    for _ in 0..<(padded_length - value.length()) {
      bytes.push(0)
    }
  }
}

///|
const PL_CDR_BE_ENCAPSULATION_ID : UInt16 = 0x0002

///|
const PL_CDR_LE_ENCAPSULATION_ID : UInt16 = 0x0003

///|
fn is_pl_cdr_encapsulation_id(id : UInt16) -> Bool {
  id == PL_CDR_BE_ENCAPSULATION_ID || id == PL_CDR_LE_ENCAPSULATION_ID
}

///|
fn pl_cdr_encapsulation_header(encapsulation_id : UInt16) -> Array[Byte] {
  let id = encapsulation_id.to_int()
  [((id >> 8) & 0xFF).to_byte(), (id & 0xFF).to_byte(), 0, 0]
}

///|
/// Serialize the parameter list body, including a PID_SENTINEL.
pub fn ParameterList::to_bytes(self : ParameterList) -> Bytes {
  let bytes : Array[Byte] = []
  for parameter in self.values {
    append_parameter(bytes, parameter)
  }
  append_u16_le(bytes, PID_SENTINEL)
  append_u16_le(bytes, (0 : UInt16))
  Bytes::from_array(bytes)
}

///|
/// Serialize the parameter list with a little-endian PL_CDR_LE header.
///
/// RTPS parameter lists use the PL_CDR_LE encapsulation identifier (0x0003),
/// not the ordinary CDR_LE identifier (0x0001).
pub fn ParameterList::to_cdr_bytes(self : ParameterList) -> Bytes {
  let body = self.to_bytes()
  let bytes = pl_cdr_encapsulation_header(PL_CDR_LE_ENCAPSULATION_ID)
  bytes.push_iter(body.iter())
  Bytes::from_array(bytes)
}

///|
/// Parse a parameter list body and return the consumed byte count.
pub fn ParameterList::from_bytes(
  input : Bytes,
) -> Result[(ParameterList, Int32), @errors.RosError] {
  ParameterList::from_bytes_with_endianness(input, true)
}

///|
fn ParameterList::from_bytes_with_endianness(
  input : Bytes,
  little_endian : Bool,
) -> Result[(ParameterList, Int32), @errors.RosError] {
  ParameterList::from_bytes_with_endianness_range(
    input,
    0,
    input.length(),
    little_endian,
  )
}

///|
fn ParameterList::from_bytes_with_endianness_range(
  input : Bytes,
  start : Int32,
  end : Int32,
  little_endian : Bool,
) -> Result[(ParameterList, Int32), @errors.RosError] {
  let result = ParameterList::new()
  let mut offset = start
  while offset + 4 <= end {
    let id = read_u16_with_endianness(input, offset, little_endian)
    let length = read_u16_with_endianness(input, offset + 2, little_endian).to_int()
    offset += 4
    if id == PID_SENTINEL {
      if length != 0 {
        return Err(
          @errors.RosError::protocol("RTPS PID_SENTINEL must have zero length"),
        )
      }
      return Ok((result, offset - start))
    }
    if length % 4 != 0 {
      return Err(
        @errors.RosError::protocol(
          "RTPS parameter length must be a multiple of four",
        ),
      )
    }
    if offset + length > end {
      return Err(@errors.RosError::protocol("truncated RTPS parameter value"))
    }
    let value = bytes_from(input, offset, length)
    let value = if little_endian {
      value
    } else {
      parameter_normalize_big_endian_value(id, value)
    }
    result.add(Parameter::new(id, value))
    offset += length
  }
  Err(@errors.RosError::protocol("RTPS parameter list has no PID_SENTINEL"))
}

///|
/// Parse a PL_CDR_BE (0x0002) or PL_CDR_LE (0x0003) parameter list into
/// normalized values.
pub fn ParameterList::from_cdr_bytes(
  input : Bytes,
) -> Result[ParameterList, @errors.RosError] {
  if input.length() < 4 {
    return Err(
      @errors.RosError::protocol(
        "a CDR parameter list must have a 4-byte encapsulation header",
      ),
    )
  }
  let encapsulation_id = read_u16_with_endianness(input, 0, false)
  if !is_pl_cdr_encapsulation_id(encapsulation_id) {
    return Err(
      @errors.RosError::unsupported(
        "only RTPS PL_CDR_BE and PL_CDR_LE encodings are supported",
      ),
    )
  }
  let little_endian = encapsulation_id == PL_CDR_LE_ENCAPSULATION_ID
  let body = bytes_from(input, 4, input.length() - 4)
  match ParameterList::from_bytes_with_endianness(body, little_endian) {
    Ok((parameters, _)) => Ok(parameters)
    Err(message) => Err(message)
  }
}

///|
/// Parse a ParameterList carried directly in an RTPS DATA payload.
///
/// RTPS implementations use both PL_CDR encapsulation forms and the
/// DATA form whose payload starts at the first parameter identifier. Keep
/// `from_cdr_bytes` strict for standalone CDR values, while accepting both
/// wire forms at the DATA boundary.
pub fn ParameterList::from_data_bytes(
  input : Bytes,
) -> Result[ParameterList, @errors.RosError] {
  if input.length() >= 4 &&
    is_pl_cdr_encapsulation_id(read_u16_with_endianness(input, 0, false)) {
    return ParameterList::from_cdr_bytes(input)
  }
  match ParameterList::from_bytes(input) {
    Ok((parameters, _)) => Ok(parameters)
    Err(message) => Err(message)
  }
}
