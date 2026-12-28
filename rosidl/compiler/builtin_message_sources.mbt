///|
/// Canonical `.msg` source text for the ROS messages that the service type
/// hash synthesizes on its own: the standard timestamp and the service event
/// metadata. The same text is stored under `rosidl/message_sources/`, and the
/// `rosidl/codegen_golden` package fails when the two copies drift apart.
///
/// `ServiceEventInfo` names its timestamp field with the fully qualified
/// `builtin_interfaces/msg/Time`, because the type hash embeds that spelling.
pub fn builtin_message_source(
  package_name : String,
  type_name : String,
) -> String? {
  match (package_name, type_name) {
    ("builtin_interfaces", "Time") => Some("int32 sec\nuint32 nanosec\n")
    ("service_msgs", "ServiceEventInfo") =>
      Some(
        "uint8 event_type\n" +
        "builtin_interfaces/msg/Time stamp\n" +
        "char[16] client_gid\n" +
        "int64 sequence_number\n",
      )
    _ => None
  }
}
