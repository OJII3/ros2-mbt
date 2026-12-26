///|
/// Return the `std_msgs/msg/Header` wire identity and codecs.
pub fn Header::type_support() -> Result[
  @message_type.RosMessageType[Header],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "std_msgs",
    "msg",
    "Header",
    Header_TYPE_HASH,
    Header::to_cdr_bytes,
    Header::from_cdr_bytes,
    Header::write_cdr,
    Header::read_cdr,
  )
}

///|
/// Return the `std_msgs/msg/StringMessage` wire identity and codecs.
pub fn StringMessage::type_support() -> Result[
  @message_type.RosMessageType[StringMessage],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "std_msgs",
    "msg",
    "String",
    STD_MSGS_STRING_TYPE_HASH,
    StringMessage::to_cdr_bytes,
    StringMessage::from_cdr_bytes,
    StringMessage::write_cdr,
    StringMessage::read_cdr,
  )
}
