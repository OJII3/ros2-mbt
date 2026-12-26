///|
/// Standard status values from `action_msgs/msg/GoalStatus`.
pub const ROS_ACTION_GOAL_STATUS_UNKNOWN : Int32 = 0

///|
pub const ROS_ACTION_GOAL_STATUS_ACCEPTED : Int32 = 1

///|
pub const ROS_ACTION_GOAL_STATUS_EXECUTING : Int32 = 2

///|
pub const ROS_ACTION_GOAL_STATUS_CANCELING : Int32 = 3

///|
pub const ROS_ACTION_GOAL_STATUS_SUCCEEDED : Int32 = 4

///|
pub const ROS_ACTION_GOAL_STATUS_CANCELED : Int32 = 5

///|
pub const ROS_ACTION_GOAL_STATUS_ABORTED : Int32 = 6

///|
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
pub fn RosActionGoalInfo::new(
  goal_id : Bytes,
  stamp_sec : Int32,
  stamp_nanosec : UInt32,
) -> RosActionGoalInfo {
  { goal_id, stamp_sec, stamp_nanosec, }
}

///|
pub fn RosActionGoalInfo::goal_id(self : RosActionGoalInfo) -> Bytes {
  self.goal_id
}

///|
pub fn RosActionGoalInfo::stamp_sec(self : RosActionGoalInfo) -> Int32 {
  self.stamp_sec
}

///|
pub fn RosActionGoalInfo::stamp_nanosec(self : RosActionGoalInfo) -> UInt32 {
  self.stamp_nanosec
}

///|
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
pub fn RosActionGoalStatus::new(
  goal_info : RosActionGoalInfo,
  status : Int32,
) -> RosActionGoalStatus {
  { goal_info, status, }
}

///|
pub fn RosActionGoalStatus::goal_info(
  self : RosActionGoalStatus,
) -> RosActionGoalInfo {
  self.goal_info
}

///|
pub fn RosActionGoalStatus::status(self : RosActionGoalStatus) -> Int32 {
  self.status
}

///|
pub fn RosActionGoalStatus::is_terminal(self : RosActionGoalStatus) -> Bool {
  self.status == ROS_ACTION_GOAL_STATUS_SUCCEEDED ||
  self.status == ROS_ACTION_GOAL_STATUS_CANCELED ||
  self.status == ROS_ACTION_GOAL_STATUS_ABORTED
}

///|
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
pub fn RosActionGoalStatusArray::new(
  status_list : Array[RosActionGoalStatus],
) -> RosActionGoalStatusArray {
  { status_list: status_list.copy(), }
}

///|
pub fn RosActionGoalStatusArray::status_list(
  self : RosActionGoalStatusArray,
) -> Array[RosActionGoalStatus] {
  self.status_list.copy()
}

///|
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
#derive(Eq, Debug)
pub struct RosCancelGoalRequest {
  goal_info : RosActionGoalInfo
}

///|
pub extend RosCancelGoalRequest with Eq::{not_equal, equal}

///|
pub extend RosCancelGoalRequest with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn RosCancelGoalRequest::new(
  goal_info : RosActionGoalInfo,
) -> RosCancelGoalRequest {
  { goal_info, }
}

///|
pub fn RosCancelGoalRequest::goal_info(
  self : RosCancelGoalRequest,
) -> RosActionGoalInfo {
  self.goal_info
}

///|
pub fn RosCancelGoalRequest::write_cdr(
  self : RosCancelGoalRequest,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  self.goal_info.write_cdr(writer)
}

///|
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
pub fn RosCancelGoalResponse::new(
  return_code : Int32,
  goals_canceling : Array[RosActionGoalInfo],
) -> RosCancelGoalResponse {
  { return_code, goals_canceling: goals_canceling.copy(), }
}

///|
pub fn RosCancelGoalResponse::return_code(
  self : RosCancelGoalResponse,
) -> Int32 {
  self.return_code
}

///|
pub fn RosCancelGoalResponse::goals_canceling(
  self : RosCancelGoalResponse,
) -> Array[RosActionGoalInfo] {
  self.goals_canceling.copy()
}

///|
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
