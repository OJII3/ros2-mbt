///|
pub const INFO_DESTINATION_FLAG_LITTLE_ENDIAN : Byte = 0x01

///|
#derive(Eq, Debug)
pub struct InfoDestinationSubmessage {
  flags : Byte
  guid_prefix : GuidPrefix
}

///|
pub extend InfoDestinationSubmessage with Eq::{not_equal, equal}

///|
pub extend InfoDestinationSubmessage with @moonbitlang/core/debug.Debug::{
  to_repr,
}

///|
pub fn InfoDestinationSubmessage::new(
  guid_prefix : GuidPrefix,
) -> InfoDestinationSubmessage {
  { flags: INFO_DESTINATION_FLAG_LITTLE_ENDIAN, guid_prefix, }
}

///|
pub fn InfoDestinationSubmessage::flags(
  self : InfoDestinationSubmessage,
) -> Byte {
  self.flags
}

///|
pub fn InfoDestinationSubmessage::guid_prefix(
  self : InfoDestinationSubmessage,
) -> GuidPrefix {
  self.guid_prefix
}

///|
pub fn InfoDestinationSubmessage::to_payload(
  self : InfoDestinationSubmessage,
) -> Bytes {
  self.guid_prefix.as_bytes()
}

///|
pub fn InfoDestinationSubmessage::to_submessage(
  self : InfoDestinationSubmessage,
) -> Submessage {
  Submessage::new(InfoDestination, self.flags, self.to_payload().exact_view())
}

///|
pub fn InfoDestinationSubmessage::to_message(
  self : InfoDestinationSubmessage,
  guid_prefix : GuidPrefix,
  vendor_id : VendorId,
) -> Message {
  let message = Message::new(Header::new(guid_prefix, vendor_id))
  message.add(self.to_submessage())
  message
}

///|
pub fn InfoDestinationSubmessage::from_submessage(
  submessage : Submessage,
) -> Result[InfoDestinationSubmessage, @errors.RosError] {
  if submessage.id() != InfoDestination {
    return Err(
      @errors.RosError::protocol("expected an RTPS INFO_DST submessage"),
    )
  }
  if submessage.payload.length() != 12 {
    return Err(
      @errors.RosError::protocol("an RTPS INFO_DST body must be 12 bytes"),
    )
  }
  let guid_prefix = match GuidPrefix::new(submessage.payload.to_owned()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ flags: submessage.flags(), guid_prefix, })
}
