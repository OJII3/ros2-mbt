///|
/// Transport endpoints for a `RosActionClient`.
pub(all) struct RosActionClientConfig {
  action : @ros_types.RosAction
  send_goal_client : RosServiceClient
  get_result_client : RosServiceClient
  cancel_goal_client : RosServiceClient
  feedback_subscription : ReliableRosSubscription
  status_subscription : ReliableRosSubscription
}

///|
/// A ROS 2 action client composed from its three service clients and two
/// reliable topic subscriptions.
///
/// The typed methods (`send_goal`, `get_result`, `receive_feedback`,
/// `receive_goal_feedback`, and `cancel_goal`) take a `RosActionType` and
/// exchange typed goal, result, and feedback values. The `*_payload` methods
/// are low-level escape hatches for callers that already hold serialized CDR.
pub struct RosActionClient {
  priv action : @ros_types.RosAction
  priv send_goal_client : RosServiceClient
  priv get_result_client : RosServiceClient
  priv cancel_goal_client : RosServiceClient
  priv feedback_subscription : ReliableRosSubscription
  priv status_subscription : ReliableRosSubscription
  priv mut ownership : RosOwnedResources?
  priv mut closed : Bool
}

///|
/// A goal submitted through a `RosActionClient`.
pub struct RosActionGoalHandle {
  priv goal_id : Bytes
  priv accepted : Bool
}

///|
/// Return the action goal identifier.
pub fn RosActionGoalHandle::goal_id(self : RosActionGoalHandle) -> Bytes {
  self.goal_id
}

///|
/// Return whether the action goal was accepted.
pub fn RosActionGoalHandle::accepted(self : RosActionGoalHandle) -> Bool {
  self.accepted
}

///|
/// A typed action result together with its terminal `GoalStatus` code.
pub struct RosActionResult[ResultMsg] {
  priv status : Int32
  priv result : ResultMsg
}

///|
/// Return the `GoalStatus` code returned with an action result.
pub fn[ResultMsg] RosActionResult::status(
  self : RosActionResult[ResultMsg],
) -> Int32 {
  self.status
}

///|
/// Return the action result value.
pub fn[ResultMsg] RosActionResult::result(
  self : RosActionResult[ResultMsg],
) -> ResultMsg {
  self.result
}

///|
/// Return whether the result status is `SUCCEEDED`.
pub fn[ResultMsg] RosActionResult::succeeded(
  self : RosActionResult[ResultMsg],
) -> Bool {
  self.status == @ros_types.ROS_ACTION_GOAL_STATUS_SUCCEEDED
}

///|
fn[ResultMsg] ros_action_result_new(
  status : Int32,
  result : ResultMsg,
) -> Result[RosActionResult[ResultMsg], @errors.RosError] {
  if status < -128 || status > 127 {
    return Err(
      @errors.RosError::invalid_argument("a GetResult status must fit in int8"),
    )
  }
  Ok({ status, result, })
}

///|
/// Combine the five transport endpoints for one ROS 2 action client.
pub fn RosActionClient::new(
  config : RosActionClientConfig,
) -> Result[RosActionClient, @errors.RosError] {
  let action = config.action
  if config.send_goal_client.service() != action.send_goal_service() ||
    config.get_result_client.service() != action.get_result_service() ||
    config.cancel_goal_client.service() != action.cancel_goal_service() {
    return Err(
      @errors.RosError::invalid_argument(
        "the action service clients do not match the action descriptor",
      ),
    )
  }
  let feedback_topic = config.feedback_subscription.topic()
  if feedback_topic.dds_name() != action.feedback_topic().dds_name() ||
    feedback_topic.dds_type_name() != action.feedback_topic().dds_type_name() {
    return Err(
      @errors.RosError::invalid_argument(
        "the action feedback subscription does not match the action",
      ),
    )
  }
  let status_topic = config.status_subscription.topic()
  if status_topic.dds_name() != action.status_topic().dds_name() ||
    status_topic.dds_type_name() != action.status_topic().dds_type_name() {
    return Err(
      @errors.RosError::invalid_argument(
        "the action status subscription does not match the action",
      ),
    )
  }
  Ok({
    action,
    send_goal_client: config.send_goal_client,
    get_result_client: config.get_result_client,
    cancel_goal_client: config.cancel_goal_client,
    feedback_subscription: config.feedback_subscription,
    status_subscription: config.status_subscription,
    ownership: None,
    closed: false,
  })
}

///|
fn RosActionClient::ensure_open(
  self : RosActionClient,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    Err(@errors.RosError::invalid_state("the ROS action client is closed"))
  } else {
    Ok(())
  }
}

///|
/// Unregister all local endpoints owned by a managed action client and stop
/// further use.
///
/// Closing an action client composed from `RosActionClientConfig` only stops
/// action use; caller-owned endpoints and subscribers remain untouched.
/// Closing is idempotent.
pub async fn RosActionClient::close(
  self : RosActionClient,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  self.abort_dispatch()
  match self.ownership {
    Some(ownership) => {
      self.ownership = None
      ownership.close()
    }
    None => Ok(())
  }
}

///|
fn RosActionClient::attach_dispatch(self : RosActionClient) -> Unit {
  self.send_goal_client.attach_dispatch()
  self.get_result_client.attach_dispatch()
  self.cancel_goal_client.attach_dispatch()
  self.feedback_subscription.attach_queued()
  self.status_subscription.attach_queued()
}

///|
fn RosActionClient::abort_dispatch(self : RosActionClient) -> Unit {
  self.send_goal_client.abort_dispatch()
  self.get_result_client.abort_dispatch()
  self.cancel_goal_client.abort_dispatch()
  self.feedback_subscription.abort_dispatch()
  self.status_subscription.abort_dispatch()
}

///|
fn RosActionClient::is_open(self : RosActionClient) -> Bool {
  !self.closed
}

///|
/// Dispatch one user-socket datagram to every service client and feedback or
/// status subscription owned by this action client.
pub async fn RosActionClient::handle_message(
  self : RosActionClient,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  self.attach_dispatch()
  if self.send_goal_client.is_open() {
    if self.send_goal_client.handle_message(message, source) is Err(message) {
      return Err(message)
    }
  }
  if self.get_result_client.is_open() {
    if self.get_result_client.handle_message(message, source) is Err(message) {
      return Err(message)
    }
  }
  if self.cancel_goal_client.is_open() {
    if self.cancel_goal_client.handle_message(message, source) is Err(message) {
      return Err(message)
    }
  }
  if self.feedback_subscription.dispatch_queued_message(message, source)
    is Err(message) {
    return Err(message)
  }
  self.status_subscription.dispatch_queued_message(message, source)
}

///|
/// Return the action descriptor used by this client.
pub fn RosActionClient::action(self : RosActionClient) -> @ros_types.RosAction {
  self.action
}

///|
fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionClient::ensure_action_type(
  self : RosActionClient,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> Result[Unit, @errors.RosError] {
  if !ros_action_matches(self.action, action_type.action()) {
    return Err(
      @errors.RosError::invalid_argument(
        "the action type does not match the action client",
      ),
    )
  }
  Ok(())
}

///|
/// Send a raw serialized SendGoal request and return its raw response.
///
/// This is a low-level escape hatch; prefer `send_goal` with a
/// `RosActionType`.
pub async fn RosActionClient::request_send_goal_payload(
  self : RosActionClient,
  serialized_request : Bytes,
) -> Result[Bytes, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  ros_action_client_request(self.send_goal_client, serialized_request)
}

///|
/// Encode and submit a typed goal, returning its reusable goal handle.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionClient::send_goal(
  self : RosActionClient,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  goal_id : Bytes,
  goal : GoalMsg,
) -> Result[RosActionGoalHandle, @errors.RosError] {
  if self.ensure_action_type(action_type) is Err(message) {
    return Err(message)
  }
  let serialized_goal = match action_type.encode_goal(goal) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.send_goal_payload(goal_id, serialized_goal)
}

///|
/// Submit raw serialized goal payload bytes and return their goal handle.
///
/// This is a low-level escape hatch; prefer `send_goal` with a
/// `RosActionType`.
pub async fn RosActionClient::send_goal_payload(
  self : RosActionClient,
  goal_id : Bytes,
  serialized_goal : Bytes,
) -> Result[RosActionGoalHandle, @errors.RosError] {
  let request_payload = match
    ros_action_send_goal_request(goal_id, serialized_goal) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_payload = match self.request_send_goal_payload(request_payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_reader = match @cdr.Reader::from_bytes(response_payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let accepted = match response_reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match (response_reader.read_i32(), response_reader.read_u32()) {
    (Ok(_), Ok(_)) => ()
    (Err(message), _) | (_, Err(message)) => return Err(message)
  }
  if !response_reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after SendGoal response"),
    )
  }
  Ok({ goal_id, accepted, })
}

///|
/// Send a raw serialized GetResult request and return its raw response.
///
/// This is a low-level escape hatch; prefer `get_result` with a
/// `RosActionType`.
pub async fn RosActionClient::request_get_result_payload(
  self : RosActionClient,
  serialized_request : Bytes,
) -> Result[Bytes, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  ros_action_client_request(self.get_result_client, serialized_request)
}

///|
/// Request cancellation of one goal and decode the standard ROS response.
pub async fn RosActionClient::request_cancel_goal(
  self : RosActionClient,
  goal_id : Bytes,
) -> Result[@ros_types.RosCancelGoalResponse, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let goal_info = @ros_types.RosActionGoalInfo::new(goal_id, 0, 0U)
  let request = @ros_types.RosCancelGoalRequest::new(goal_info)
  let request_payload = match request.to_cdr_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let payload = match
    ros_action_client_request(self.cancel_goal_client, request_payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  @ros_types.RosCancelGoalResponse::from_cdr_bytes(payload)
}

///|
/// Cancel an accepted goal using its handle and typed action descriptor.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionClient::cancel_goal(
  self : RosActionClient,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  goal : RosActionGoalHandle,
) -> Result[@ros_types.RosCancelGoalResponse, @errors.RosError] {
  if self.ensure_action_type(action_type) is Err(message) {
    return Err(message)
  }
  if !goal.accepted() {
    return Err(
      @errors.RosError::invalid_state(
        "cannot cancel a goal that was not accepted",
      ),
    )
  }
  self.request_cancel_goal(goal.goal_id())
}

///|
/// Request and decode the typed result for an accepted goal handle.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionClient::get_result(
  self : RosActionClient,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  goal : RosActionGoalHandle,
) -> Result[RosActionResult[ResultMsg], @errors.RosError] {
  if self.ensure_action_type(action_type) is Err(message) {
    return Err(message)
  }
  let payload = match self.get_result_payload(goal) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ros_action_decode_get_result_response(action_type, payload)
}

///|
/// Request the raw action-specific result payload for an accepted goal.
///
/// This is a low-level escape hatch; prefer `get_result` with a
/// `RosActionType`.
pub async fn RosActionClient::get_result_payload(
  self : RosActionClient,
  goal : RosActionGoalHandle,
) -> Result[Bytes, @errors.RosError] {
  if !goal.accepted() {
    return Err(
      @errors.RosError::invalid_state(
        "cannot get a result for a goal that was not accepted",
      ),
    )
  }
  let request_writer = @cdr.Writer::new()
  request_writer.write_byte_array(goal.goal_id())
  self.request_get_result_payload(request_writer.to_bytes())
}

///|
fn[GoalMsg, ResultMsg, FeedbackMsg] ros_action_decode_get_result_response(
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  payload : Bytes,
) -> Result[RosActionResult[ResultMsg], @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let status = match reader.read_i8() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result = match action_type.result_type().read_body(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after GetResult response"),
    )
  }
  ros_action_result_new(status, result)
}

///|
/// Receive the next raw FeedbackMessage payload for `goal_id`.
///
/// This is a low-level escape hatch; prefer `receive_feedback` with a
/// `RosActionType`.
pub async fn RosActionClient::receive_feedback_payload(
  self : RosActionClient,
  goal_id : Bytes,
) -> Result[Bytes, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if goal_id.length() != 16 {
    return Err(
      @errors.RosError::invalid_argument(
        "an action goal ID must contain exactly 16 bytes",
      ),
    )
  }
  while true {
    let (payload, _) = match self.feedback_subscription.receive() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let reader = match @cdr.Reader::from_bytes(payload) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let received_goal_id = match reader.read_byte_array(16) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if received_goal_id == goal_id {
      return Ok(payload)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("action feedback receive loop stopped"))
  }
}

///|
/// Receive and decode the next typed feedback sample for a goal identifier.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionClient::receive_feedback(
  self : RosActionClient,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  goal_id : Bytes,
) -> Result[FeedbackMsg, @errors.RosError] {
  if self.ensure_action_type(action_type) is Err(message) {
    return Err(message)
  }
  let payload = match self.receive_feedback_payload(goal_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if reader.read_byte_array(16) is Err(message) {
    return Err(message)
  }
  let feedback = match action_type.feedback_type().read_body(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after FeedbackMessage"),
    )
  }
  Ok(feedback)
}

///|
/// Receive the raw feedback payload for an accepted goal handle.
///
/// This is a low-level escape hatch; prefer `receive_goal_feedback` with a
/// `RosActionType`.
pub async fn RosActionClient::receive_goal_feedback_payload(
  self : RosActionClient,
  goal : RosActionGoalHandle,
) -> Result[Bytes, @errors.RosError] {
  if !goal.accepted() {
    return Err(
      @errors.RosError::invalid_state(
        "cannot receive feedback for a goal that was not accepted",
      ),
    )
  }
  let payload = match self.receive_feedback_payload(goal.goal_id()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if reader.read_byte_array(16) is Err(message) {
    return Err(message)
  }
  let feedback_payload = match reader.read_byte_array(reader.remaining()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer = @cdr.Writer::new()
  writer.write_byte_array(feedback_payload)
  Ok(writer.to_bytes())
}

///|
/// Receive and decode the typed feedback sample for an accepted goal handle.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionClient::receive_goal_feedback(
  self : RosActionClient,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  goal : RosActionGoalHandle,
) -> Result[FeedbackMsg, @errors.RosError] {
  if self.ensure_action_type(action_type) is Err(message) {
    return Err(message)
  }
  if !goal.accepted() {
    return Err(
      @errors.RosError::invalid_state(
        "cannot receive feedback for a goal that was not accepted",
      ),
    )
  }
  self.receive_feedback(action_type, goal.goal_id())
}

///|
/// Receive the next status entry for `goal_id` from GoalStatusArray samples.
pub async fn RosActionClient::receive_next_goal_status(
  self : RosActionClient,
  goal_id : Bytes,
) -> Result[@ros_types.RosActionGoalStatus, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if goal_id.length() != 16 {
    return Err(
      @errors.RosError::invalid_argument(
        "an action goal ID must contain exactly 16 bytes",
      ),
    )
  }
  while true {
    let (payload, _) = match self.status_subscription.receive() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let status_array = match
      @ros_types.RosActionGoalStatusArray::from_cdr_bytes(payload) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for goal_status in status_array.status_list() {
      if goal_status.goal_info().goal_id() == goal_id {
        return Ok(goal_status)
      }
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("GoalStatusArray receive loop stopped"))
  }
}

///|
/// Wait until `goal_id` reaches Succeeded, Canceled, or Aborted.
pub async fn RosActionClient::receive_terminal_goal_status(
  self : RosActionClient,
  goal_id : Bytes,
) -> Result[@ros_types.RosActionGoalStatus, @errors.RosError] {
  while true {
    let status = match self.receive_next_goal_status(goal_id) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if status.is_terminal() {
      return Ok(status)
    }
  } nobreak {
    Err(
      @errors.RosError::invalid_state(
        "GoalStatusArray receive loop stopped before a terminal status",
      ),
    )
  }
}

///|
/// Wait for an accepted goal handle to reach a terminal status.
pub async fn RosActionClient::receive_goal_terminal_status(
  self : RosActionClient,
  goal : RosActionGoalHandle,
) -> Result[@ros_types.RosActionGoalStatus, @errors.RosError] {
  if !goal.accepted() {
    return Err(
      @errors.RosError::invalid_state(
        "cannot wait for the status of a goal that was not accepted",
      ),
    )
  }
  self.receive_terminal_goal_status(goal.goal_id())
}

///|
/// Receive statuses for `goal_id` until `expected_status` is published.
pub async fn RosActionClient::receive_goal_status(
  self : RosActionClient,
  goal_id : Bytes,
  expected_status : Int32,
) -> Result[@ros_types.RosActionGoalStatus, @errors.RosError] {
  while true {
    let status = match self.receive_next_goal_status(goal_id) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if status.status() == expected_status {
      return Ok(status)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("GoalStatusArray receive loop stopped"))
  }
}

///|
async fn ros_action_client_request(
  client : RosServiceClient,
  serialized_request : Bytes,
) -> Result[Bytes, @errors.RosError] {
  let identity = match client.request(serialized_request) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (payload, _) = match client.receive_response(identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(payload)
}

///|
fn ros_action_send_goal_request(
  goal_id : Bytes,
  serialized_goal : Bytes,
) -> Result[Bytes, @errors.RosError] {
  if goal_id.length() != 16 {
    return Err(
      @errors.RosError::invalid_argument(
        "an action goal ID must contain exactly 16 bytes",
      ),
    )
  }
  if @cdr.Reader::from_bytes(serialized_goal) is Err(message) {
    return Err(message)
  }
  if serialized_goal[0] != 0 || serialized_goal[1] != 1 {
    return Err(
      @errors.RosError::invalid_data(
        "an action goal payload must use little-endian ROS CDR",
      ),
    )
  }
  let writer = @cdr.Writer::new()
  writer.write_byte_array(goal_id)
  writer.write_byte_array(serialized_goal[4:].to_owned())
  Ok(writer.to_bytes())
}

///|
test "action SendGoal request wraps a generated goal payload" {
  let goal_id = Bytes::from_array([
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
  ])
  let goal_writer = @cdr.Writer::new()
  goal_writer.write_i32(6)
  let request = ros_action_send_goal_request(goal_id, goal_writer.to_bytes()).unwrap()
  assert_eq(
    request,
    Bytes::from_array([
      0, 1, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 6, 0, 0,
      0,
    ]),
  )
}

///|
test "action SendGoal request rejects invalid IDs and CDR encapsulations" {
  let goal_id = Bytes::from_array([
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
  ])
  let goal_writer = @cdr.Writer::new()
  goal_writer.write_i32(6)
  let goal = goal_writer.to_bytes()
  assert_true(
    ros_action_send_goal_request(Bytes::from_array([1]), goal) is Err(_),
  )
  assert_true(
    ros_action_send_goal_request(
      goal_id,
      Bytes::from_array([0, 0, 0, 0, 0, 0, 0, 0]),
    )
    is Err(_),
  )
}
