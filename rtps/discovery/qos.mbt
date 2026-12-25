///|
/// DDS reliability kind values used by PID_RELIABILITY.
pub const RELIABILITY_BEST_EFFORT : UInt32 = 1

///|
/// Reliable delivery.
pub const RELIABILITY_RELIABLE : UInt32 = 2

///|
/// DDS durability kind values used by PID_DURABILITY.
pub const DURABILITY_VOLATILE : UInt32 = 0

///|
/// Transient-local durability.
pub const DURABILITY_TRANSIENT_LOCAL : UInt32 = 1

///|
/// Transient durability.
pub const DURABILITY_TRANSIENT : UInt32 = 2

///|
/// Persistent durability.
pub const DURABILITY_PERSISTENT : UInt32 = 3

///|
/// DDS history kind values used by PID_HISTORY.
pub const HISTORY_KEEP_LAST : UInt32 = 0

///|
/// Keep-all history.
pub const HISTORY_KEEP_ALL : UInt32 = 1

///|
/// DDS liveliness kind values used by PID_LIVELINESS.
pub const LIVELINESS_AUTOMATIC : UInt32 = 0

///|
/// Manual liveliness asserted by the participant.
pub const LIVELINESS_MANUAL_BY_PARTICIPANT : UInt32 = 1

///|
/// Manual liveliness asserted by the topic.
pub const LIVELINESS_MANUAL_BY_TOPIC : UInt32 = 2

///|
/// DDS ownership kind values used by PID_OWNERSHIP.
pub const OWNERSHIP_SHARED : UInt32 = 0

///|
/// Exclusive ownership.
pub const OWNERSHIP_EXCLUSIVE : UInt32 = 1

///|
/// DDS destination-order kind values used by PID_DESTINATION_ORDER.
pub const DESTINATION_ORDER_BY_RECEPTION_TIMESTAMP : UInt32 = 0

///|
/// Order by source timestamp.
pub const DESTINATION_ORDER_BY_SOURCE_TIMESTAMP : UInt32 = 1

///|
/// DDS XCDR1 data-representation identifier.
pub const DATA_REPRESENTATION_XCDR1 : UInt16 = 0

///|
/// DDS XCDR2 data-representation identifier.
pub const DATA_REPRESENTATION_XCDR2 : UInt16 = 2

///|
fn qos_u32_le(value : UInt32) -> Bytes {
  Bytes::from_array([
    value.to_byte(),
    (value >> 8).to_byte(),
    (value >> 16).to_byte(),
    (value >> 24).to_byte(),
  ])
}

///|
fn qos_i32_le(value : Int32) -> Bytes {
  qos_u32_le(value.reinterpret_as_uint())
}

///|
fn qos_fraction_to_nanoseconds(fraction : UInt32) -> UInt32 {
  ((fraction.to_uint64() * 1_000_000_000U.to_uint64()) >> 32).to_uint()
}

///|
fn qos_nanoseconds_to_fraction(nanoseconds : UInt32) -> UInt32 {
  if nanoseconds >= 1_000_000_000U {
    return 0xFFFFFFFFU
  }
  let mut fraction = (nanoseconds.to_uint64() *
  (1U.to_uint64() << 32) /
  1_000_000_000U.to_uint64()).to_uint()
  while qos_fraction_to_nanoseconds(fraction) < nanoseconds {
    fraction += 1U
  }
  fraction
}

///|
fn qos_duration(seconds : Int32, nanoseconds : UInt32) -> Bytes {
  let bytes : Array[Byte] = []
  let seconds_bytes = qos_i32_le(seconds)
  let fraction_bytes = qos_u32_le(qos_nanoseconds_to_fraction(nanoseconds))
  bytes.push_iter(seconds_bytes[:4].iter())
  bytes.push_iter(fraction_bytes[:4].iter())
  Bytes::from_array(bytes)
}

///|
fn qos_kind(kind : UInt32) -> Bytes {
  qos_u32_le(kind)
}

///|
/// Construct a PID_RELIABILITY parameter.
pub fn qos_reliability(
  kind : UInt32,
  max_blocking_seconds : Int32,
  max_blocking_nanoseconds : UInt32,
) -> @core.Parameter {
  let bytes : Array[Byte] = []
  let kind_bytes = qos_kind(kind)
  let duration_bytes = qos_duration(
    max_blocking_seconds, max_blocking_nanoseconds,
  )
  bytes.push_iter(kind_bytes[:4].iter())
  bytes.push_iter(duration_bytes[:8].iter())
  @core.Parameter::new(@core.PID_RELIABILITY, Bytes::from_array(bytes))
}

///|
/// Construct a PID_DURABILITY parameter.
pub fn qos_durability(kind : UInt32) -> @core.Parameter {
  @core.Parameter::new(@core.PID_DURABILITY, qos_kind(kind))
}

///|
/// Construct a PID_HISTORY parameter.
pub fn qos_history(kind : UInt32, depth : Int32) -> @core.Parameter {
  let bytes : Array[Byte] = []
  let kind_bytes = qos_kind(kind)
  let depth_bytes = qos_i32_le(depth)
  bytes.push_iter(kind_bytes[:4].iter())
  bytes.push_iter(depth_bytes[:4].iter())
  @core.Parameter::new(@core.PID_HISTORY, Bytes::from_array(bytes))
}

///|
/// Construct a duration-valued QoS parameter.
pub fn qos_deadline(seconds : Int32, nanoseconds : UInt32) -> @core.Parameter {
  qos_deadline_fraction(seconds, qos_nanoseconds_to_fraction(nanoseconds))
}

///|
fn qos_duration_fraction_parameter(
  id : UInt16,
  seconds : Int32,
  fraction : UInt32,
) -> @core.Parameter {
  let bytes : Array[Byte] = []
  let seconds_bytes = qos_i32_le(seconds)
  let fraction_bytes = qos_u32_le(fraction)
  bytes.push_iter(seconds_bytes[:4].iter())
  bytes.push_iter(fraction_bytes[:4].iter())
  @core.Parameter::new(id, Bytes::from_array(bytes))
}

///|
fn qos_deadline_fraction(seconds : Int32, fraction : UInt32) -> @core.Parameter {
  qos_duration_fraction_parameter(@core.PID_DEADLINE, seconds, fraction)
}

///|
/// Construct a PID_LIFESPAN parameter.
pub fn qos_lifespan(seconds : Int32, nanoseconds : UInt32) -> @core.Parameter {
  qos_lifespan_fraction(seconds, qos_nanoseconds_to_fraction(nanoseconds))
}

///|
/// Construct a PID_LIFESPAN parameter from a raw RTPS 2^-32 second fraction.
fn qos_lifespan_fraction(seconds : Int32, fraction : UInt32) -> @core.Parameter {
  qos_duration_fraction_parameter(@core.PID_LIFESPAN, seconds, fraction)
}

///|
/// Construct a PID_USER_DATA parameter without interpreting its opaque bytes.
pub fn qos_user_data(value : Bytes) -> @core.Parameter {
  @core.Parameter::new(@core.PID_USER_DATA, value)
}

///|
/// Construct ROS 2's `typehash=<RIHS01 hash>;` USER_DATA value.
pub fn qos_user_data_type_hash(type_hash : String) -> @core.Parameter {
  qos_user_data(@utf8.encode("typehash=" + type_hash + ";"))
}

///|
/// Construct a PID_LATENCY_BUDGET parameter.
pub fn qos_latency_budget(
  seconds : Int32,
  nanoseconds : UInt32,
) -> @core.Parameter {
  @core.Parameter::new(
    @core.PID_LATENCY_BUDGET,
    qos_duration(seconds, nanoseconds),
  )
}

///|
/// Construct a PID_LIVELINESS parameter.
pub fn qos_liveliness(
  kind : UInt32,
  lease_seconds : Int32,
  lease_nanoseconds : UInt32,
) -> @core.Parameter {
  qos_liveliness_fraction(
    kind,
    lease_seconds,
    qos_nanoseconds_to_fraction(lease_nanoseconds),
  )
}

///|
fn qos_liveliness_fraction(
  kind : UInt32,
  lease_seconds : Int32,
  lease_fraction : UInt32,
) -> @core.Parameter {
  let bytes : Array[Byte] = []
  let kind_bytes = qos_kind(kind)
  let seconds_bytes = qos_i32_le(lease_seconds)
  let fraction_bytes = qos_u32_le(lease_fraction)
  bytes.push_iter(kind_bytes[:4].iter())
  bytes.push_iter(seconds_bytes[:4].iter())
  bytes.push_iter(fraction_bytes[:4].iter())
  @core.Parameter::new(@core.PID_LIVELINESS, Bytes::from_array(bytes))
}

///|
/// Construct a PID_OWNERSHIP parameter.
pub fn qos_ownership(kind : UInt32) -> @core.Parameter {
  @core.Parameter::new(@core.PID_OWNERSHIP, qos_kind(kind))
}

///|
/// Construct a PID_OWNERSHIP_STRENGTH parameter.
pub fn qos_ownership_strength(value : Int32) -> @core.Parameter {
  @core.Parameter::new(@core.PID_OWNERSHIP_STRENGTH, qos_i32_le(value))
}

///|
/// Construct a PID_DESTINATION_ORDER parameter.
pub fn qos_destination_order(kind : UInt32) -> @core.Parameter {
  @core.Parameter::new(@core.PID_DESTINATION_ORDER, qos_kind(kind))
}

///|
/// Construct a PID_RESOURCE_LIMITS parameter.
pub fn qos_resource_limits(
  max_samples : Int32,
  max_instances : Int32,
  max_samples_per_instance : Int32,
) -> @core.Parameter {
  let bytes : Array[Byte] = []
  let values = [max_samples, max_instances, max_samples_per_instance]
  for value in values {
    let encoded = qos_i32_le(value)
    bytes.push_iter(encoded[:4].iter())
  }
  @core.Parameter::new(@core.PID_RESOURCE_LIMITS, Bytes::from_array(bytes))
}

///|
/// Construct the four-byte CDR boolean PID_EXPECTS_INLINE_QOS parameter.
pub fn qos_expects_inline_qos(value : Bool) -> @core.Parameter {
  @core.Parameter::new(
    @core.PID_EXPECTS_INLINE_QOS,
    if value {
      b"\x01\x00\x00\x00"
    } else {
      b"\x00\x00\x00\x00"
    },
  )
}

///|
/// Construct a PID_DATA_REPRESENTATION sequence parameter.
pub fn qos_data_representation(
  representations : Array[UInt16],
) -> @core.Parameter {
  let bytes : Array[Byte] = []
  let length = representations.length().reinterpret_as_uint()
  let length_bytes = qos_u32_le(length)
  bytes.push_iter(length_bytes[:4].iter())
  for representation in representations {
    bytes.push(representation.to_byte())
    bytes.push((representation.to_int() >> 8).to_byte())
  }
  @core.Parameter::new(@core.PID_DATA_REPRESENTATION, Bytes::from_array(bytes))
}

///|
/// Construct a PID_TYPE_MAX_SIZE_SERIALIZED parameter.
pub fn qos_type_max_size_serialized(value : UInt32) -> @core.Parameter {
  @core.Parameter::new(@core.PID_TYPE_MAX_SIZE_SERIALIZED, qos_u32_le(value))
}
