///|
/// Return the `action_msgs/msg/GoalInfo` wire identity and codecs.
pub fn RosActionGoalInfo::type_support() -> Result[
  @message_type.RosMessageType[RosActionGoalInfo],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "action_msgs",
    "msg",
    "GoalInfo",
    "RIHS01_6398fe763154554353930716b225947f93b672f0fb2e49fdd01bb7a7e37933e9",
    RosActionGoalInfo::to_cdr_bytes,
    RosActionGoalInfo::from_cdr_bytes,
    RosActionGoalInfo::write_cdr,
    RosActionGoalInfo::read_cdr,
  )
}

///|
/// Return the `action_msgs/msg/GoalStatus` wire identity and codecs.
pub fn RosActionGoalStatus::type_support() -> Result[
  @message_type.RosMessageType[RosActionGoalStatus],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "action_msgs",
    "msg",
    "GoalStatus",
    "RIHS01_32f4cfd717735d17657e1178f24431c1ce996c878c515230f6c5b3476819dbb9",
    RosActionGoalStatus::to_cdr_bytes,
    RosActionGoalStatus::from_cdr_bytes,
    RosActionGoalStatus::write_cdr,
    RosActionGoalStatus::read_cdr,
  )
}

///|
/// Return the `action_msgs/msg/GoalStatusArray` wire identity and codecs.
pub fn RosActionGoalStatusArray::type_support() -> Result[
  @message_type.RosMessageType[RosActionGoalStatusArray],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "action_msgs",
    "msg",
    "GoalStatusArray",
    "RIHS01_6c1684b00f177d37438febe6e709fc4e2b0d4248dca4854946f9ed8b30cda83e",
    RosActionGoalStatusArray::to_cdr_bytes,
    RosActionGoalStatusArray::from_cdr_bytes,
    RosActionGoalStatusArray::write_cdr,
    RosActionGoalStatusArray::read_cdr,
  )
}

///|
/// Return the `action_msgs/srv/CancelGoal_Request` wire identity and codecs.
pub fn RosCancelGoalRequest::type_support() -> Result[
  @message_type.RosMessageType[RosCancelGoalRequest],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "action_msgs",
    "srv",
    "CancelGoal_Request",
    "RIHS01_3d3c84653c1f96918086887e1dcb236faec88b81a5b14fd4cf4840065bcdf8af",
    RosCancelGoalRequest::to_cdr_bytes,
    RosCancelGoalRequest::from_cdr_bytes,
    RosCancelGoalRequest::write_cdr,
    RosCancelGoalRequest::read_cdr,
  )
}

///|
/// Return the `action_msgs/srv/CancelGoal_Response` wire identity and codecs.
pub fn RosCancelGoalResponse::type_support() -> Result[
  @message_type.RosMessageType[RosCancelGoalResponse],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "action_msgs",
    "srv",
    "CancelGoal_Response",
    "RIHS01_35e682cf3f510e83c70a82a4aac888496dedee56773bf9d8e5e0aa81f9e1c960",
    RosCancelGoalResponse::to_cdr_bytes,
    RosCancelGoalResponse::from_cdr_bytes,
    RosCancelGoalResponse::write_cdr,
    RosCancelGoalResponse::read_cdr,
  )
}
