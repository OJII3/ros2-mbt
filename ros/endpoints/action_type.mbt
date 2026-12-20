///|
/// A typed ROS 2 action pairing the action endpoint descriptors with goal,
/// result, and feedback message codecs.
pub struct RosActionType[GoalMsg, ResultMsg, FeedbackMsg] {
  action : RosAction
  goal_type : @message_type.RosMessageType[GoalMsg]
  result_type : @message_type.RosMessageType[ResultMsg]
  feedback_type : @message_type.RosMessageType[FeedbackMsg]
}

///|
fn[T] ros_action_message_type_matches(
  message_type : @message_type.RosMessageType[T],
  action : RosAction,
  suffix : String,
) -> Bool {
  let expected = match
    action.action_identity().with_type_name(action.action_name() + suffix) {
    Ok(value) => value
    Err(_) => return false
  }
  message_type.identity() == expected
}

///|
/// Create a typed action descriptor and check its message identities against
/// `action`.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::new(
  action : RosAction,
  goal_type : @message_type.RosMessageType[GoalMsg],
  result_type : @message_type.RosMessageType[ResultMsg],
  feedback_type : @message_type.RosMessageType[FeedbackMsg],
) -> Result[RosActionType[GoalMsg, ResultMsg, FeedbackMsg], @errors.RosError] {
  if !ros_action_message_type_matches(goal_type, action, "_Goal") {
    return Err(
      @errors.RosError::invalid_argument(
        "the action goal message type does not match the action descriptor",
      ),
    )
  }
  if !ros_action_message_type_matches(result_type, action, "_Result") {
    return Err(
      @errors.RosError::invalid_argument(
        "the action result message type does not match the action descriptor",
      ),
    )
  }
  if !ros_action_message_type_matches(feedback_type, action, "_Feedback") {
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
  goal_type : @message_type.RosMessageType[GoalMsg],
  result_type : @message_type.RosMessageType[ResultMsg],
  feedback_type : @message_type.RosMessageType[FeedbackMsg],
) -> Result[RosActionType[GoalMsg, ResultMsg, FeedbackMsg], @errors.RosError] {
  let action = match RosAction::from_name(ros_name, package_name, action_name) {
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
) -> @message_type.RosMessageType[GoalMsg] {
  self.goal_type
}

///|
/// Return the result message codec descriptor.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::result_type(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> @message_type.RosMessageType[ResultMsg] {
  self.result_type
}

///|
/// Return the feedback message codec descriptor.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionType::feedback_type(
  self : RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> @message_type.RosMessageType[FeedbackMsg] {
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
pub struct RosActionTypeHashes {
  priv send_goal_request : @names.RosTypeHash
  priv send_goal_response : @names.RosTypeHash
  priv get_result_request : @names.RosTypeHash
  priv get_result_response : @names.RosTypeHash
  priv cancel_goal_request : @names.RosTypeHash
  priv cancel_goal_response : @names.RosTypeHash
  priv feedback : @names.RosTypeHash
  priv status : @names.RosTypeHash
}

///|
/// Create action type hashes from validated hash values.
pub fn RosActionTypeHashes::new(
  send_goal_request : @names.RosTypeHash,
  send_goal_response : @names.RosTypeHash,
  get_result_request : @names.RosTypeHash,
  get_result_response : @names.RosTypeHash,
  cancel_goal_request : @names.RosTypeHash,
  cancel_goal_response : @names.RosTypeHash,
  feedback : @names.RosTypeHash,
  status : @names.RosTypeHash,
) -> RosActionTypeHashes {
  {
    send_goal_request,
    send_goal_response,
    get_result_request,
    get_result_response,
    cancel_goal_request,
    cancel_goal_response,
    feedback,
    status,
  }
}

///|
/// Validate string action hashes and create the descriptor.
pub fn RosActionTypeHashes::from_parts(
  send_goal_request : String,
  send_goal_response : String,
  get_result_request : String,
  get_result_response : String,
  cancel_goal_request : String,
  cancel_goal_response : String,
  feedback : String,
  status : String,
) -> Result[RosActionTypeHashes, @errors.RosError] {
  let send_goal_request = match @names.RosTypeHash::new(send_goal_request) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let send_goal_response = match @names.RosTypeHash::new(send_goal_response) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_result_request = match @names.RosTypeHash::new(get_result_request) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_result_response = match @names.RosTypeHash::new(get_result_response) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let cancel_goal_request = match @names.RosTypeHash::new(cancel_goal_request) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let cancel_goal_response = match
    @names.RosTypeHash::new(cancel_goal_response) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let feedback = match @names.RosTypeHash::new(feedback) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let status = match @names.RosTypeHash::new(status) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(
    RosActionTypeHashes::new(
      send_goal_request, send_goal_response, get_result_request, get_result_response,
      cancel_goal_request, cancel_goal_response, feedback, status,
    ),
  )
}

///|
/// Return the send-goal request type hash.
pub fn RosActionTypeHashes::send_goal_request(
  self : RosActionTypeHashes,
) -> String {
  self.send_goal_request.value()
}

///|
/// Return the send-goal response type hash.
pub fn RosActionTypeHashes::send_goal_response(
  self : RosActionTypeHashes,
) -> String {
  self.send_goal_response.value()
}

///|
/// Return the get-result request type hash.
pub fn RosActionTypeHashes::get_result_request(
  self : RosActionTypeHashes,
) -> String {
  self.get_result_request.value()
}

///|
/// Return the get-result response type hash.
pub fn RosActionTypeHashes::get_result_response(
  self : RosActionTypeHashes,
) -> String {
  self.get_result_response.value()
}

///|
/// Return the cancel-goal request type hash.
pub fn RosActionTypeHashes::cancel_goal_request(
  self : RosActionTypeHashes,
) -> String {
  self.cancel_goal_request.value()
}

///|
/// Return the cancel-goal response type hash.
pub fn RosActionTypeHashes::cancel_goal_response(
  self : RosActionTypeHashes,
) -> String {
  self.cancel_goal_response.value()
}

///|
/// Return the feedback message type hash.
pub fn RosActionTypeHashes::feedback(self : RosActionTypeHashes) -> String {
  self.feedback.value()
}

///|
/// Return the status message type hash.
pub fn RosActionTypeHashes::status(self : RosActionTypeHashes) -> String {
  self.status.value()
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
