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
pub extend RosActionGoalInfo with Eq::{not_equal, equal}

///|
pub extend RosActionGoalInfo with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create action goal information.
pub fn RosActionGoalInfo::new(
  goal_id : Bytes,
  stamp_sec : Int32,
  stamp_nanosec : UInt32,
) -> RosActionGoalInfo {
  { goal_id, stamp_sec, stamp_nanosec, }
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
/// Write `action_msgs/msg/GoalInfo` fields into a CDR stream.
pub fn RosActionGoalInfo::write_cdr(
  self : RosActionGoalInfo,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.goal_id.length() != 16 {
    return Err(
      @errors.RosError::invalid_argument(
        "an action goal ID must contain exactly 16 bytes",
      ),
    )
  }
  writer.write_byte_array(self.goal_id)
  writer.write_i32(self.stamp_sec)
  writer.write_u32(self.stamp_nanosec)
  Ok(())
}

///|
/// Read `action_msgs/msg/GoalInfo` fields from a CDR stream.
pub fn RosActionGoalInfo::read_cdr(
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

///|
/// Serialize `action_msgs/msg/GoalInfo` as CDR bytes.
pub fn RosActionGoalInfo::to_cdr_bytes(
  self : RosActionGoalInfo,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(28 + 16 + 4 + 4)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse `action_msgs/msg/GoalInfo` from CDR bytes.
pub fn RosActionGoalInfo::from_cdr_bytes(
  input : Bytes,
) -> Result[RosActionGoalInfo, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match RosActionGoalInfo::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(@errors.RosError::invalid_data("trailing bytes after GoalInfo"))
  }
  Ok(value)
}

///|
/// A goal and its current status in `action_msgs/msg/GoalStatus`.
#derive(Eq, Debug)
pub struct RosActionGoalStatus {
  goal_info : RosActionGoalInfo
  status : Int32
}

///|
pub extend RosActionGoalStatus with Eq::{not_equal, equal}

///|
pub extend RosActionGoalStatus with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a goal status value.
pub fn RosActionGoalStatus::new(
  goal_info : RosActionGoalInfo,
  status : Int32,
) -> RosActionGoalStatus {
  { goal_info, status, }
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
/// Write `action_msgs/msg/GoalStatus` fields into a CDR stream.
pub fn RosActionGoalStatus::write_cdr(
  self : RosActionGoalStatus,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.status < -128 || self.status > 127 {
    return Err(
      @errors.RosError::invalid_argument(
        "an action goal status must fit in int8",
      ),
    )
  }
  if self.goal_info.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.write_i8(self.status)
  Ok(())
}

///|
/// Read `action_msgs/msg/GoalStatus` fields from a CDR stream.
pub fn RosActionGoalStatus::read_cdr(
  reader : @cdr.Reader,
) -> Result[RosActionGoalStatus, @errors.RosError] {
  let goal_info = match RosActionGoalInfo::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let status = match reader.read_i8() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ goal_info, status, })
}

///|
/// Serialize `action_msgs/msg/GoalStatus` as CDR bytes.
pub fn RosActionGoalStatus::to_cdr_bytes(
  self : RosActionGoalStatus,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20 + 1)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse `action_msgs/msg/GoalStatus` from CDR bytes.
pub fn RosActionGoalStatus::from_cdr_bytes(
  input : Bytes,
) -> Result[RosActionGoalStatus, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match RosActionGoalStatus::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after GoalStatus"),
    )
  }
  Ok(value)
}

///|
/// The status sequence published on a ROS 2 action's status topic.
#derive(Eq, Debug)
pub struct RosActionGoalStatusArray {
  status_list : Array[RosActionGoalStatus]
}

///|
pub extend RosActionGoalStatusArray with Eq::{not_equal, equal}

///|
pub extend RosActionGoalStatusArray with @moonbitlang/core/debug.Debug::{
  to_repr,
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
/// Write `action_msgs/msg/GoalStatusArray` fields into a CDR stream.
pub fn RosActionGoalStatusArray::write_cdr(
  self : RosActionGoalStatusArray,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_u32(self.status_list.length().reinterpret_as_uint())
  for status in self.status_list {
    if status.write_cdr(writer) is Err(message) {
      return Err(message)
    }
  }
  Ok(())
}

///|
/// Read `action_msgs/msg/GoalStatusArray` fields from a CDR stream.
pub fn RosActionGoalStatusArray::read_cdr(
  reader : @cdr.Reader,
) -> Result[RosActionGoalStatusArray, @errors.RosError] {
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
    status_list.push(
      match RosActionGoalStatus::read_cdr(reader) {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    )
  }
  Ok({ status_list, })
}

///|
/// Serialize `action_msgs/msg/GoalStatusArray` using ROS 2 CDR.
pub fn RosActionGoalStatusArray::to_cdr_bytes(
  self : RosActionGoalStatusArray,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(12)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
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
  let value = match RosActionGoalStatusArray::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after GoalStatusArray"),
    )
  }
  Ok(value)
}

///|
/// A request for the standard `action_msgs/srv/CancelGoal` service.
#derive(Eq, Debug)
pub struct RosCancelGoalRequest {
  goal_info : RosActionGoalInfo
}

///|
pub extend RosCancelGoalRequest with Eq::{not_equal, equal}

///|
pub extend RosCancelGoalRequest with @moonbitlang/core/debug.Debug::{to_repr}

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
/// Write `action_msgs/srv/CancelGoal_Request` fields into a CDR stream.
pub fn RosCancelGoalRequest::write_cdr(
  self : RosCancelGoalRequest,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  self.goal_info.write_cdr(writer)
}

///|
/// Read `action_msgs/srv/CancelGoal_Request` fields from a CDR stream.
pub fn RosCancelGoalRequest::read_cdr(
  reader : @cdr.Reader,
) -> Result[RosCancelGoalRequest, @errors.RosError] {
  let goal_info = match RosActionGoalInfo::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ goal_info, })
}

///|
/// Serialize `action_msgs/srv/CancelGoal`'s request.
pub fn RosCancelGoalRequest::to_cdr_bytes(
  self : RosCancelGoalRequest,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(12)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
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
  let value = match RosCancelGoalRequest::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after CancelGoal request"),
    )
  }
  Ok(value)
}

///|
/// A response from the standard `action_msgs/srv/CancelGoal` service.
#derive(Eq, Debug)
pub struct RosCancelGoalResponse {
  return_code : Int32
  goals_canceling : Array[RosActionGoalInfo]
}

///|
pub extend RosCancelGoalResponse with Eq::{not_equal, equal}

///|
pub extend RosCancelGoalResponse with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a CancelGoal response.
pub fn RosCancelGoalResponse::new(
  return_code : Int32,
  goals_canceling : Array[RosActionGoalInfo],
) -> RosCancelGoalResponse {
  { return_code, goals_canceling: goals_canceling.copy(), }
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
/// Write `action_msgs/srv/CancelGoal_Response` fields into a CDR stream.
pub fn RosCancelGoalResponse::write_cdr(
  self : RosCancelGoalResponse,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.return_code < -128 || self.return_code > 127 {
    return Err(
      @errors.RosError::invalid_argument(
        "a CancelGoal return code must fit in int8",
      ),
    )
  }
  writer.write_i8(self.return_code)
  writer.write_u32(self.goals_canceling.length().reinterpret_as_uint())
  for goal_info in self.goals_canceling {
    if goal_info.write_cdr(writer) is Err(message) {
      return Err(message)
    }
  }
  Ok(())
}

///|
/// Read `action_msgs/srv/CancelGoal_Response` fields from a CDR stream.
pub fn RosCancelGoalResponse::read_cdr(
  reader : @cdr.Reader,
) -> Result[RosCancelGoalResponse, @errors.RosError] {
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
    goals_canceling.push(
      match RosActionGoalInfo::read_cdr(reader) {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    )
  }
  Ok({ return_code, goals_canceling, })
}

///|
/// Serialize `action_msgs/srv/CancelGoal`'s response.
pub fn RosCancelGoalResponse::to_cdr_bytes(
  self : RosCancelGoalResponse,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20 + 1)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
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
  let value = match RosCancelGoalResponse::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after CancelGoal response"),
    )
  }
  Ok(value)
}
