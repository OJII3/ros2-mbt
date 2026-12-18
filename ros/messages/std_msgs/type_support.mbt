///|
/// Return the `std_msgs/msg/Header` wire identity and codecs.
pub fn Header::type_support() -> @message_type.RosMessageType[Header] {
  @message_type.RosMessageType::new(
    "std_msgs",
    "msg",
    "Header",
    Header_TYPE_HASH,
    fn(message) { Header::to_cdr_bytes(message) },
    Header::from_cdr_bytes,
    write_cdr=Header::write_cdr,
    read_cdr=Header::read_cdr,
  )
}

///|
/// Return the `std_msgs/msg/StringMessage` wire identity and codecs.
pub fn StringMessage::type_support() -> @message_type.RosMessageType[
  StringMessage,
] {
  @message_type.RosMessageType::new(
    "std_msgs",
    "msg",
    "String",
    STD_MSGS_STRING_TYPE_HASH,
    fn(message) { Ok(StringMessage::to_cdr_bytes(message)) },
    StringMessage::from_cdr_bytes,
    write_cdr=StringMessage::write_cdr,
    read_cdr=StringMessage::read_cdr,
  )
}
