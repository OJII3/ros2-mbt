///|
/// Return the `builtin_interfaces/msg/Time` wire identity and codecs.
pub fn Time::type_support() -> @message_type.RosMessageType[Time] {
  @message_type.RosMessageType::new(
    "builtin_interfaces",
    "msg",
    "Time",
    Time_TYPE_HASH,
    fn(message) { Time::to_cdr_bytes(message) },
    Time::from_cdr_bytes,
    write_cdr=Time::write_cdr,
    read_cdr=Time::read_cdr,
  )
}

///|
/// Return the `builtin_interfaces/msg/Duration` wire identity and codecs.
pub fn Duration::type_support() -> @message_type.RosMessageType[Duration] {
  @message_type.RosMessageType::new(
    "builtin_interfaces",
    "msg",
    "Duration",
    Duration_TYPE_HASH,
    fn(message) { Duration::to_cdr_bytes(message) },
    Duration::from_cdr_bytes,
    write_cdr=Duration::write_cdr,
    read_cdr=Duration::read_cdr,
  )
}
