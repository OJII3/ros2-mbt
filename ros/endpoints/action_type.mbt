///|
/// A typed ROS 2 action pairing the action endpoint descriptors with goal,
/// result, and feedback message codecs.
pub struct RosActionType[GoalMsg, ResultMsg, FeedbackMsg] {
  action : RosAction
  goal_type : RosMessageType[GoalMsg]
  result_type : RosMessageType[ResultMsg]
  feedback_type : RosMessageType[FeedbackMsg]
}

///|
fn[T] ros_action_message_type_matches(
  message_type : RosMessageType[T],
  package_name : String,
  action_name : String,
  suffix : String,
) -> Bool {
  message_type.package_name() == package_name &&
  message_type.interface_namespace() == "action" &&
  message_type.type_name() == action_name + suffix
}

///|
/// Create a typed action descriptor and check its message identities against
/// `action`.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::new(
  action : RosAction,
  goal_type : RosMessageType[GoalMsg],
  result_type : RosMessageType[ResultMsg],
  feedback_type : RosMessageType[FeedbackMsg],
) -> Result[RosActionType[GoalMsg, ResultMsg, FeedbackMsg], @errors.RosError] {
  if !ros_action_message_type_matches(
      goal_type,
      action.package_name(),
      action.action_name(),
      "_Goal",
    ) {
    return Err(
      @errors.RosError::invalid_argument(
        "the action goal message type does not match the action descriptor",
      ),
    )
  }
  if !ros_action_message_type_matches(
      result_type,
      action.package_name(),
      action.action_name(),
      "_Result",
    ) {
    return Err(
      @errors.RosError::invalid_argument(
        "the action result message type does not match the action descriptor",
      ),
    )
  }
  if !ros_action_message_type_matches(
      feedback_type,
      action.package_name(),
      action.action_name(),
      "_Feedback",
    ) {
    return Err(
      @errors.RosError::invalid_argument(
        "the action feedback message type does not match the action descriptor",
      ),
    )
  }
  Ok({ action, goal_type, result_type, feedback_type, })
}

///|
/// Create a typed action descriptor from a ROS action name and package
/// identity.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::from_name(
  ros_name : String,
  package_name : String,
  action_name : String,
  goal_type : RosMessageType[GoalMsg],
  result_type : RosMessageType[ResultMsg],
  feedback_type : RosMessageType[FeedbackMsg],
) -> Result[RosActionType[GoalMsg, ResultMsg, FeedbackMsg], @errors.RosError] {
  let action = match RosAction::new(ros_name, package_name, action_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  RosActionType::new(action, goal_type, result_type, feedback_type)
}

///|
/// Return the underlying action descriptor.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::action(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> RosAction {
  self.action
}

///|
/// Return the goal message codec descriptor.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::goal_type(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> RosMessageType[GoalMsg] {
  self.goal_type
}

///|
/// Return the result message codec descriptor.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::result_type(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> RosMessageType[ResultMsg] {
  self.result_type
}

///|
/// Return the feedback message codec descriptor.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::feedback_type(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> RosMessageType[FeedbackMsg] {
  self.feedback_type
}

///|
/// Encode a goal message.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::encode_goal(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  goal : GoalMsg,
) -> Result[Bytes, @errors.RosError] {
  self.goal_type.encode(goal)
}

///|
/// Decode a goal message.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::decode_goal(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  payload : Bytes,
) -> Result[GoalMsg, @errors.RosError] {
  self.goal_type.decode(payload)
}

///|
/// Encode a result message.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::encode_result(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  result : ResultMsg,
) -> Result[Bytes, @errors.RosError] {
  self.result_type.encode(result)
}

///|
/// Decode a result message.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::decode_result(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  payload : Bytes,
) -> Result[ResultMsg, @errors.RosError] {
  self.result_type.decode(payload)
}

///|
/// The RIHS01 type hashes needed to advertise all service and topic endpoints
/// of one ROS 2 action.
///
/// `RosActionType` carries the goal, result, and feedback payload codecs, while
/// the action protocol wraps them in generated request, response,
/// `FeedbackMessage`, and `GoalStatusArray` types whose hashes cannot be derived
/// from the payload descriptors alone.
pub(all) struct RosActionTypeHashes {
  send_goal_request : String
  send_goal_response : String
  get_result_request : String
  get_result_response : String
  cancel_goal_request : String
  cancel_goal_response : String
  feedback : String
  status : String
}

///|
/// Encode a feedback message.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::encode_feedback(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  feedback : FeedbackMsg,
) -> Result[Bytes, @errors.RosError] {
  self.feedback_type.encode(feedback)
}

///|
/// Decode a feedback message.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::decode_feedback(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  payload : Bytes,
) -> Result[FeedbackMsg, @errors.RosError] {
  self.feedback_type.decode(payload)
}
