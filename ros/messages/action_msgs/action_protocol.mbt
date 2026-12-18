///|
/// Standard status values from `action_msgs/msg/GoalStatus`.
pub const ROS_ACTION_GOAL_STATUS_UNKNOWN : Int32 = 0

///|
/// Goal status for an accepted goal.
pub const ROS_ACTION_GOAL_STATUS_ACCEPTED : Int32 = 1

///|
/// Goal status for a goal currently executing.
pub const ROS_ACTION_GOAL_STATUS_EXECUTING : Int32 = 2

///|
/// Goal status for a goal being canceled.
pub const ROS_ACTION_GOAL_STATUS_CANCELING : Int32 = 3

///|
/// Goal status for a successfully completed goal.
pub const ROS_ACTION_GOAL_STATUS_SUCCEEDED : Int32 = 4

///|
/// Goal status for a canceled goal.
pub const ROS_ACTION_GOAL_STATUS_CANCELED : Int32 = 5

///|
/// Goal status for an aborted goal.
pub const ROS_ACTION_GOAL_STATUS_ABORTED : Int32 = 6

///|
/// The goal identifier and timestamp carried by ROS 2 action control messages.
#derive(Eq, Debug)
pub struct RosActionGoalInfo {
  goal_id : Bytes
  stamp_sec : Int32
  stamp_nanosec : UInt32
}

///|
/// Create action goal information.
pub fn RosActionGoalInfo::new(
  goal_id : Bytes,
  stamp_sec : Int32,
  stamp_nanosec : UInt32,
) -> Result[RosActionGoalInfo, @errors.RosError] {
  if goal_id.length() != 16 {
    return Err(
      @errors.RosError::invalid_argument(
        "an action goal ID must contain exactly 16 bytes",
      ),
    )
  }
  Ok({ goal_id, stamp_sec, stamp_nanosec, })
}

///|
/// Return the action goal identifier.
pub fn RosActionGoalInfo::goal_id(self : RosActionGoalInfo) -> Bytes {
  self.goal_id
}

///|
/// Return the goal timestamp seconds.
pub fn RosActionGoalInfo::stamp_sec(self : RosActionGoalInfo) -> Int32 {
  self.stamp_sec
}

///|
/// Return the goal timestamp nanoseconds.
pub fn RosActionGoalInfo::stamp_nanosec(self : RosActionGoalInfo) -> UInt32 {
  self.stamp_nanosec
}

///|
/// A goal and its current status in `action_msgs/msg/GoalStatus`.
#derive(Eq, Debug)
pub struct RosActionGoalStatus {
  goal_info : RosActionGoalInfo
  status : Int32
}

///|
/// Create a goal status value.
pub fn RosActionGoalStatus::new(
  goal_info : RosActionGoalInfo,
  status : Int32,
) -> Result[RosActionGoalStatus, @errors.RosError] {
  if status < -128 || status > 127 {
    return Err(
      @errors.RosError::invalid_argument(
        "an action goal status must fit in int8",
      ),
    )
  }
  Ok({ goal_info, status, })
}

///|
/// Return the goal information.
pub fn RosActionGoalStatus::goal_info(
  self : RosActionGoalStatus,
) -> RosActionGoalInfo {
  self.goal_info
}

///|
/// Return the goal status code.
pub fn RosActionGoalStatus::status(self : RosActionGoalStatus) -> Int32 {
  self.status
}

///|
/// Whether this goal status represents a completed action goal.
pub fn RosActionGoalStatus::is_terminal(self : RosActionGoalStatus) -> Bool {
  self.status == ROS_ACTION_GOAL_STATUS_SUCCEEDED ||
  self.status == ROS_ACTION_GOAL_STATUS_CANCELED ||
  self.status == ROS_ACTION_GOAL_STATUS_ABORTED
}

///|
/// The status sequence published on a ROS 2 action's status topic.
#derive(Eq, Debug)
pub struct RosActionGoalStatusArray {
  status_list : Array[RosActionGoalStatus]
}

///|
/// Create an action goal status array.
pub fn RosActionGoalStatusArray::new(
  status_list : Array[RosActionGoalStatus],
) -> RosActionGoalStatusArray {
  { status_list: status_list.copy(), }
}

///|
/// Return the goal status entries.
pub fn RosActionGoalStatusArray::status_list(
  self : RosActionGoalStatusArray,
) -> Array[RosActionGoalStatus] {
  self.status_list.copy()
}

///|
/// Serialize `action_msgs/msg/GoalStatusArray` using ROS 2 CDR.
pub fn RosActionGoalStatusArray::to_cdr_bytes(
  self : RosActionGoalStatusArray,
) -> Bytes {
  let writer = @cdr.Writer::new()
  writer.write_u32(self.status_list.length().reinterpret_as_uint())
  for status in self.status_list {
    ros_action_goal_info_write(writer, status.goal_info)
    writer.write_i8(status.status)
  }
  writer.to_bytes()
}

///|
/// Parse `action_msgs/msg/GoalStatusArray` from ROS 2 CDR.
pub fn RosActionGoalStatusArray::from_cdr_bytes(
  input : Bytes,
) -> Result[RosActionGoalStatusArray, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if count < 0 || count > reader.remaining() / 25 {
    return Err(
      @errors.RosError::invalid_data(
        "invalid GoalStatusArray status_list sequence length",
      ),
    )
  }
  let status_list : Array[RosActionGoalStatus] = []
  for _ in 0..<count {
    let goal_info = match ros_action_goal_info_read(reader) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let status = match reader.read_i8() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    status_list.push({ goal_info, status, })
  }
  if !reader.remaining_is_zero_padding(4) {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after GoalStatusArray"),
    )
  }
  Ok({ status_list, })
}

///|
/// A request for the standard `action_msgs/srv/CancelGoal` service.
#derive(Eq, Debug)
pub struct RosCancelGoalRequest {
  goal_info : RosActionGoalInfo
}

///|
/// Create a CancelGoal request.
pub fn RosCancelGoalRequest::new(
  goal_info : RosActionGoalInfo,
) -> RosCancelGoalRequest {
  { goal_info, }
}

///|
/// Return the CancelGoal request goal information.
pub fn RosCancelGoalRequest::goal_info(
  self : RosCancelGoalRequest,
) -> RosActionGoalInfo {
  self.goal_info
}

///|
/// Serialize `action_msgs/srv/CancelGoal`'s request.
pub fn RosCancelGoalRequest::to_cdr_bytes(self : RosCancelGoalRequest) -> Bytes {
  let writer = @cdr.Writer::new()
  ros_action_goal_info_write(writer, self.goal_info)
  writer.to_bytes()
}

///|
/// Parse `action_msgs/srv/CancelGoal`'s request.
pub fn RosCancelGoalRequest::from_cdr_bytes(
  input : Bytes,
) -> Result[RosCancelGoalRequest, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let goal_info = match ros_action_goal_info_read(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_padding(4) {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after CancelGoal request"),
    )
  }
  Ok({ goal_info, })
}

///|
/// A response from the standard `action_msgs/srv/CancelGoal` service.
#derive(Eq, Debug)
pub struct RosCancelGoalResponse {
  return_code : Int32
  goals_canceling : Array[RosActionGoalInfo]
}

///|
pub extend RosActionGoalInfo with Eq::{not_equal, equal}

///|
pub extend RosActionGoalInfo with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend RosActionGoalStatus with Eq::{not_equal, equal}

///|
pub extend RosActionGoalStatus with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend RosActionGoalStatusArray with Eq::{not_equal, equal}

///|
pub extend RosActionGoalStatusArray with @moonbitlang/core/debug.Debug::{
  to_repr,
}

///|
pub extend RosCancelGoalRequest with Eq::{not_equal, equal}

///|
pub extend RosCancelGoalRequest with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend RosCancelGoalResponse with Eq::{not_equal, equal}

///|
pub extend RosCancelGoalResponse with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a CancelGoal response.
pub fn RosCancelGoalResponse::new(
  return_code : Int32,
  goals_canceling : Array[RosActionGoalInfo],
) -> Result[RosCancelGoalResponse, @errors.RosError] {
  if return_code < -128 || return_code > 127 {
    return Err(
      @errors.RosError::invalid_argument(
        "a CancelGoal return code must fit in int8",
      ),
    )
  }
  Ok({ return_code, goals_canceling: goals_canceling.copy(), })
}

///|
/// Return the CancelGoal response code.
pub fn RosCancelGoalResponse::return_code(
  self : RosCancelGoalResponse,
) -> Int32 {
  self.return_code
}

///|
/// Return the goals that are being canceled.
pub fn RosCancelGoalResponse::goals_canceling(
  self : RosCancelGoalResponse,
) -> Array[RosActionGoalInfo] {
  self.goals_canceling.copy()
}

///|
/// Serialize `action_msgs/srv/CancelGoal`'s response.
pub fn RosCancelGoalResponse::to_cdr_bytes(
  self : RosCancelGoalResponse,
) -> Bytes {
  let writer = @cdr.Writer::new()
  writer.write_i8(self.return_code)
  writer.write_u32(self.goals_canceling.length().reinterpret_as_uint())
  for goal_info in self.goals_canceling {
    ros_action_goal_info_write(writer, goal_info)
  }
  writer.to_bytes()
}

///|
/// Parse `action_msgs/srv/CancelGoal`'s response.
pub fn RosCancelGoalResponse::from_cdr_bytes(
  input : Bytes,
) -> Result[RosCancelGoalResponse, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let return_code = match reader.read_i8() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if count < 0 || count > reader.remaining() / 24 {
    return Err(
      @errors.RosError::invalid_data(
        "invalid CancelGoal goals_canceling sequence length",
      ),
    )
  }
  let goals_canceling : Array[RosActionGoalInfo] = []
  for _ in 0..<count {
    match ros_action_goal_info_read(reader) {
      Ok(value) => goals_canceling.push(value)
      Err(message) => return Err(message)
    }
  }
  if !reader.remaining_is_zero_padding(4) {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after CancelGoal response"),
    )
  }
  Ok({ return_code, goals_canceling, })
}

///|
fn ros_action_goal_info_write(
  writer : @cdr.Writer,
  goal_info : RosActionGoalInfo,
) -> Unit {
  writer.write_byte_array(goal_info.goal_id)
  writer.write_i32(goal_info.stamp_sec)
  writer.write_u32(goal_info.stamp_nanosec)
}

///|
fn ros_action_goal_info_read(
  reader : @cdr.Reader,
) -> Result[RosActionGoalInfo, @errors.RosError] {
  let goal_id = match reader.read_byte_array(16) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let stamp_sec = match reader.read_i32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let stamp_nanosec = match reader.read_u32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ goal_id, stamp_sec, stamp_nanosec, })
}
