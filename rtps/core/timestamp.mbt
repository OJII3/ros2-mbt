///|
pub const INFO_TIMESTAMP_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
pub const INFO_TIMESTAMP_FLAG_INVALIDATE : Byte = 0x02

///|
/// The RTPS INFO_TS timestamp carried in NTP seconds and fractional seconds.
#derive(Eq, Debug)
pub struct InfoTimestampSubmessage {
  flags : Byte
  seconds : Int32
  fraction : UInt32
  valid : Bool
}

///|
pub extend InfoTimestampSubmessage with Eq::{not_equal, equal}

///|
pub extend InfoTimestampSubmessage with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn InfoTimestampSubmessage::new(
  seconds : Int32,
  fraction : UInt32,
) -> InfoTimestampSubmessage {
  { flags: INFO_TIMESTAMP_FLAG_LITTLE_ENDIAN, seconds, fraction, valid: true, }
}

///|
/// Build an RTPS INFO_TS timestamp from Unix epoch nanoseconds.
///
/// Returns `None` when the value predates the Unix epoch or its NTP seconds
/// do not fit the 32-bit RTPS field. The fractional field is rounded up so
/// that an integer nanosecond value round-trips through the 2^-32 second
/// fraction encoding.
pub fn InfoTimestampSubmessage::from_unix_ns(
  timestamp_ns : Int64,
) -> InfoTimestampSubmessage? {
  if timestamp_ns < 0L {
    return None
  }
  let unix_seconds = timestamp_ns / 1_000_000_000L
  let subsecond_ns = timestamp_ns % 1_000_000_000L
  let ntp_seconds = unix_seconds + 2_208_988_800L
  if ntp_seconds > 0xFFFFFFFFL {
    return None
  }
  let numerator = subsecond_ns.reinterpret_as_uint64() * 4_294_967_296UL
  let fraction = (numerator + 999_999_999UL) / 1_000_000_000UL
  Some(
    InfoTimestampSubmessage::new(
      ntp_seconds.to_uint().reinterpret_as_int(),
      fraction.to_uint(),
    ),
  )
}

///|
/// Prepend an INFO_TS submessage carrying `timestamp_ns` to `message`.
///
/// When the timestamp cannot be represented the message is returned unchanged
/// so receivers fall back to the reception timestamp.
fn message_with_info_timestamp(
  message : Message,
  timestamp_ns : Int64,
) -> Message {
  let timestamp = match InfoTimestampSubmessage::from_unix_ns(timestamp_ns) {
    Some(value) => value
    None => return message
  }
  let stamped = Message::new(message.header())
  stamped.add(timestamp.to_submessage())
  for submessage in message.submessages() {
    stamped.add(submessage)
  }
  stamped
}

///|
pub fn InfoTimestampSubmessage::invalid() -> InfoTimestampSubmessage {
  {
    flags: INFO_TIMESTAMP_FLAG_LITTLE_ENDIAN | INFO_TIMESTAMP_FLAG_INVALIDATE,
    seconds: 0,
    fraction: 0,
    valid: false,
  }
}

///|
pub fn InfoTimestampSubmessage::flags(self : InfoTimestampSubmessage) -> Byte {
  self.flags
}

///|
pub fn InfoTimestampSubmessage::seconds(
  self : InfoTimestampSubmessage,
) -> Int32 {
  self.seconds
}

///|
pub fn InfoTimestampSubmessage::fraction(
  self : InfoTimestampSubmessage,
) -> UInt32 {
  self.fraction
}

///|
pub fn InfoTimestampSubmessage::is_valid(
  self : InfoTimestampSubmessage,
) -> Bool {
  self.valid
}

///|
pub fn InfoTimestampSubmessage::to_payload(
  self : InfoTimestampSubmessage,
) -> Bytes {
  if !self.valid {
    return b""
  }
  let bytes : Array[Byte] = []
  let little_endian = (self.flags & INFO_TIMESTAMP_FLAG_LITTLE_ENDIAN) != 0
  append_u32(bytes, self.seconds.reinterpret_as_uint(), little_endian)
  append_u32(bytes, self.fraction, little_endian)
  Bytes::from_array(bytes)
}

///|
pub fn InfoTimestampSubmessage::to_submessage(
  self : InfoTimestampSubmessage,
) -> Submessage {
  Submessage::new(InfoTimestamp, self.flags, self.to_payload().exact_view())
}

///|
pub fn InfoTimestampSubmessage::to_message(
  self : InfoTimestampSubmessage,
  guid_prefix : GuidPrefix,
  vendor_id : VendorId,
) -> Message {
  let message = Message::new(Header::new(guid_prefix, vendor_id))
  message.add(self.to_submessage())
  message
}

///|
pub fn InfoTimestampSubmessage::from_submessage(
  submessage : Submessage,
) -> Result[InfoTimestampSubmessage, @errors.RosError] {
  if submessage.id() != InfoTimestamp {
    return Err(
      @errors.RosError::protocol("expected an RTPS INFO_TS submessage"),
    )
  }
  let invalidate = (submessage.flags() & INFO_TIMESTAMP_FLAG_INVALIDATE) != 0
  if invalidate {
    if submessage.payload.length() != 0 {
      return Err(
        @errors.RosError::protocol(
          "an invalid RTPS INFO_TS must not contain a timestamp",
        ),
      )
    }
    return Ok({
      flags: submessage.flags(),
      seconds: 0,
      fraction: 0,
      valid: false,
    })
  }
  if submessage.payload.length() != 8 {
    return Err(
      @errors.RosError::protocol(
        "a valid RTPS INFO_TS timestamp must be 8 bytes",
      ),
    )
  }
  let little_endian = (submessage.flags() & INFO_TIMESTAMP_FLAG_LITTLE_ENDIAN) !=
    0
  let seconds = read_u32_with_endianness(submessage.payload, 0, little_endian).reinterpret_as_int()
  let fraction = read_u32_with_endianness(submessage.payload, 4, little_endian)
  Ok({ flags: submessage.flags(), seconds, fraction, valid: true, })
}
