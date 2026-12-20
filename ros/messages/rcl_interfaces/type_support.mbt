///|
/// Return the `rcl_interfaces/msg/ParameterValue` wire identity and codecs.
pub fn RosParameterValue::type_support() -> Result[
  @message_type.RosMessageType[RosParameterValue],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "rcl_interfaces",
    "msg",
    "ParameterValue",
    "RIHS01_823de0f489059cda6b5f43dbe2989642a9cfd66ee678a80c637140b4c61b3dd8",
    RosParameterValue::to_cdr_bytes,
    RosParameterValue::from_cdr_bytes,
    RosParameterValue::write_cdr,
    RosParameterValue::read_cdr,
  )
}

///|
/// Return the `rcl_interfaces/msg/ParameterDescriptor` wire identity and
/// codecs.
pub fn RosParameterDescriptor::type_support() -> Result[
  @message_type.RosMessageType[RosParameterDescriptor],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "rcl_interfaces",
    "msg",
    "ParameterDescriptor",
    "RIHS01_945ecbb027e2801ad3a3840d8c4d1522ed60a56b67c62d44e451aa68e90934c1",
    RosParameterDescriptor::to_cdr_bytes,
    RosParameterDescriptor::from_cdr_bytes,
    RosParameterDescriptor::write_cdr,
    RosParameterDescriptor::read_cdr,
  )
}

///|
/// Return the `rcl_interfaces/msg/FloatingPointRange` wire identity and codecs.
pub fn RosParameterFloatingPointRange::type_support() -> Result[
  @message_type.RosMessageType[RosParameterFloatingPointRange],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "rcl_interfaces",
    "msg",
    "FloatingPointRange",
    "RIHS01_e6af23a23c177fee5f3075c8b1e435162a9b63c863d78c06017460b49684262d",
    RosParameterFloatingPointRange::to_cdr_bytes,
    RosParameterFloatingPointRange::from_cdr_bytes,
    RosParameterFloatingPointRange::write_cdr,
    RosParameterFloatingPointRange::read_cdr,
  )
}

///|
/// Return the `rcl_interfaces/msg/IntegerRange` wire identity and codecs.
pub fn RosParameterIntegerRange::type_support() -> Result[
  @message_type.RosMessageType[RosParameterIntegerRange],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "rcl_interfaces",
    "msg",
    "IntegerRange",
    "RIHS01_f7b7fdc0f65f07702e099218e13288c3963bcb9345bde78b560e6cd19800fc5a",
    RosParameterIntegerRange::to_cdr_bytes,
    RosParameterIntegerRange::from_cdr_bytes,
    RosParameterIntegerRange::write_cdr,
    RosParameterIntegerRange::read_cdr,
  )
}

///|
/// Return the `rcl_interfaces/msg/ListParametersResult` wire identity and
/// codecs.
pub fn RosParameterListResult::type_support() -> Result[
  @message_type.RosMessageType[RosParameterListResult],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "rcl_interfaces",
    "msg",
    "ListParametersResult",
    "RIHS01_237ae3428413dcbcfb452b510c42355f3a2b021dc091afa3e18526d57022f1cd",
    RosParameterListResult::to_cdr_bytes,
    RosParameterListResult::from_cdr_bytes,
    RosParameterListResult::write_cdr,
    RosParameterListResult::read_cdr,
  )
}

///|
/// Return the `rcl_interfaces/msg/SetParametersResult` wire identity and
/// codecs.
pub fn RosParameterSetResult::type_support() -> Result[
  @message_type.RosMessageType[RosParameterSetResult],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "rcl_interfaces",
    "msg",
    "SetParametersResult",
    "RIHS01_cfcc0fb0371ee5159b403960ef4300f8f9d2f1fd6117c8666b7f9654d528a9b1",
    RosParameterSetResult::to_cdr_bytes,
    RosParameterSetResult::from_cdr_bytes,
    RosParameterSetResult::write_cdr,
    RosParameterSetResult::read_cdr,
  )
}
