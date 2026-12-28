///|
/// A goal status table: the current `GoalStatus` code for each 16-byte goal ID
/// an action server tracks.
///
/// A goal that is not in the table is treated as
/// `ROS_ACTION_GOAL_STATUS_UNKNOWN`. Transitions follow the ROS action goal
/// lifecycle and only allow:
///
/// - `UNKNOWN` to `ACCEPTED`, `CANCELING`, or `ABORTED`
/// - `ACCEPTED` to `EXECUTING`, `CANCELING`, `SUCCEEDED`, `CANCELED`, or
///   `ABORTED`
/// - `EXECUTING` to `CANCELING`, `SUCCEEDED`, `CANCELED`, or `ABORTED`
/// - `CANCELING` to `CANCELED`, `SUCCEEDED`, or `ABORTED`
/// - a terminal status (`SUCCEEDED`, `CANCELED`, `ABORTED`) to itself only
///
/// Re-recording the current status is always allowed, so a server can
/// republish a status without a transition. Any other change is rejected with
/// `InvalidState`; an unknown status code or a goal ID that is not 16 bytes is
/// rejected with `InvalidArgument`.
pub struct RosActionGoalTable {
  priv goals : Array[RosActionGoalEntry]
}

///|
priv struct RosActionGoalEntry {
  goal_id : Bytes
  mut status : Int32
}

///|
pub fn RosActionGoalTable::new() -> RosActionGoalTable {
  { goals: [], }
}

///|
/// Return the tracked status of `goal_id`, or `None` when the goal is not
/// tracked.
pub fn RosActionGoalTable::status(
  self : RosActionGoalTable,
  goal_id : Bytes,
) -> Int32? {
  for entry in self.goals {
    if entry.goal_id == goal_id {
      return Some(entry.status)
    }
  }
  None
}

///|
/// Return the number of tracked goals.
pub fn RosActionGoalTable::length(self : RosActionGoalTable) -> Int32 {
  self.goals.length()
}

///|
/// Check that moving `goal_id` to `status` is a valid lifecycle transition
/// without recording it.
pub fn RosActionGoalTable::validate(
  self : RosActionGoalTable,
  goal_id : Bytes,
  status : Int32,
) -> Result[Unit, @errors.RosError] {
  if goal_id.length() != 16 {
    return Err(
      @errors.RosError::invalid_argument(
        "an action goal ID must contain exactly 16 bytes",
      ),
    )
  }
  if !ros_action_goal_status_is_known(status) {
    return Err(
      @errors.RosError::invalid_argument(
        "unknown ROS action goal status " + status.to_string(),
      ),
    )
  }
  let current = match self.status(goal_id) {
    Some(value) => value
    None => @action_msgs.ROS_ACTION_GOAL_STATUS_UNKNOWN
  }
  if !ros_action_goal_status_transition_allowed(current, status) {
    return Err(
      @errors.RosError::invalid_state(
        "cannot move an action goal from status " +
        current.to_string() +
        " to " +
        status.to_string(),
      ),
    )
  }
  Ok(())
}

///|
/// Validate and record the transition.
pub fn RosActionGoalTable::transition(
  self : RosActionGoalTable,
  goal_id : Bytes,
  status : Int32,
) -> Result[Unit, @errors.RosError] {
  if self.validate(goal_id, status) is Err(message) {
    return Err(message)
  }
  self.record(goal_id, status)
  Ok(())
}

///|
/// Record `status` for `goal_id` without checking the transition.
fn RosActionGoalTable::record(
  self : RosActionGoalTable,
  goal_id : Bytes,
  status : Int32,
) -> Unit {
  for entry in self.goals {
    if entry.goal_id == goal_id {
      entry.status = status
      return
    }
  }
  self.goals.push({ goal_id, status, })
}

///|
/// Remove `goal_id` from the table. Idempotent.
pub fn RosActionGoalTable::remove(
  self : RosActionGoalTable,
  goal_id : Bytes,
) -> Unit {
  let mut index = 0
  while index < self.goals.length() {
    if self.goals[index].goal_id == goal_id {
      ignore(self.goals.remove(index))
      return
    }
    index += 1
  }
}

///|
/// Remove every goal from the table. Idempotent.
pub fn RosActionGoalTable::clear(self : RosActionGoalTable) -> Unit {
  self.goals.clear()
}

///|
fn ros_action_goal_status_is_known(status : Int32) -> Bool {
  status >= @action_msgs.ROS_ACTION_GOAL_STATUS_UNKNOWN &&
  status <= @action_msgs.ROS_ACTION_GOAL_STATUS_ABORTED
}

///|
fn ros_action_goal_status_is_terminal(status : Int32) -> Bool {
  status == @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED ||
  status == @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED ||
  status == @action_msgs.ROS_ACTION_GOAL_STATUS_ABORTED
}

///|
fn ros_action_goal_status_transition_allowed(from : Int32, to : Int32) -> Bool {
  if from == to {
    return true
  }
  if ros_action_goal_status_is_terminal(from) {
    return false
  }
  if from == @action_msgs.ROS_ACTION_GOAL_STATUS_UNKNOWN {
    return to == @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED ||
      to == @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELING ||
      to == @action_msgs.ROS_ACTION_GOAL_STATUS_ABORTED
  }
  if from == @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED {
    return to == @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING ||
      to == @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELING ||
      to == @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED ||
      to == @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED ||
      to == @action_msgs.ROS_ACTION_GOAL_STATUS_ABORTED
  }
  if from == @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING {
    return to == @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELING ||
      to == @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED ||
      to == @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED ||
      to == @action_msgs.ROS_ACTION_GOAL_STATUS_ABORTED
  }
  if from == @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELING {
    return to == @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED ||
      to == @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED ||
      to == @action_msgs.ROS_ACTION_GOAL_STATUS_ABORTED
  }
  false
}

///|
/// Generate a random 16-byte ROS action goal ID.
///
/// The bytes come from the runtime's secure random source, so two calls do not
/// repeat; the result is valid wherever an action API requires a 16-byte goal
/// ID. Returns `Io` when secure randomness is unavailable.
pub fn generate_action_goal_id() -> Result[Bytes, @errors.RosError] {
  match @env.rand(16) {
    Some(value) => Ok(value)
    None =>
      Err(
        @errors.RosError::io(
          "secure randomness is unavailable for an action goal ID",
        ),
      )
  }
}
