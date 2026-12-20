///|
/// Return the `builtin_interfaces/msg/Time` wire identity and codecs.
pub fn Time::type_support() -> Result[
  @message_type.RosMessageType[Time],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "builtin_interfaces",
    "msg",
    "Time",
    Time_TYPE_HASH,
    Time::to_cdr_bytes,
    Time::from_cdr_bytes,
    Time::write_cdr,
    Time::read_cdr,
  )
}

///|
/// Return the `builtin_interfaces/msg/Duration` wire identity and codecs.
pub fn Duration::type_support() -> Result[
  @message_type.RosMessageType[Duration],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "builtin_interfaces",
    "msg",
    "Duration",
    Duration_TYPE_HASH,
    Duration::to_cdr_bytes,
    Duration::from_cdr_bytes,
    Duration::write_cdr,
    Duration::read_cdr,
  )
}
