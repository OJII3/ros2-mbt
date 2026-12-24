///|
/// Internal transport endpoints for a `RosActionClient`.
///
/// This composes endpoints in whatever mode they were constructed with; its
/// direct `handle_message` entry point is available only when none of the
/// constituents is dispatcher-bound. Each shared socket still requires a
/// single direct reader.
priv struct RosActionClientConfig {
  action : @ros_types.RosAction
  send_goal_client : @rmw_dds.RosServiceClient
  get_result_client : @rmw_dds.RosServiceClient
  cancel_goal_client : @rmw_dds.RosServiceClient
  feedback_subscription : @rmw_dds.ReliableRosSubscription
  status_subscription : @rmw_dds.ReliableRosSubscription
}

///|
/// A ROS 2 action client composed from its three service clients and two
/// reliable topic subscriptions.
///
/// Create clients with `ros_participant_create_action_client` (or
/// `ros_participant_create_action_client_for`) or
/// `RosNode::create_action_client` (or `RosNode::create_action_client_for`);
/// call `close` to unregister the endpoints they own. The typed methods
/// (`send_goal`, `get_result`, `receive_feedback`, `receive_goal_feedback`, and
/// `cancel_goal`) take a `RosActionType` and exchange typed goal, result, and
/// feedback values. The `*_payload` methods are low-level escape hatches for
/// callers that already hold serialized CDR.
pub struct RosActionClient {
  priv action : @ros_types.RosAction
  priv send_goal_client : @rmw_dds.RosServiceClient
  priv get_result_client : @rmw_dds.RosServiceClient
  priv cancel_goal_client : @rmw_dds.RosServiceClient
  priv feedback_subscription : @rmw_dds.ReliableRosSubscription
  priv status_subscription : @rmw_dds.ReliableRosSubscription
  priv mut ownership : @rmw_dds.RosOwnedResources?
  priv mut closed : Bool
  priv feedback_pending : Array[RosActionFeedbackSample]
  priv status_pending : Array[RosActionStatusSample]
  priv mut feedback_fetching : Bool
  priv mut status_fetching : Bool
  priv feedback_change : @rmw_dds.RosDispatchSignal
  priv status_change : @rmw_dds.RosDispatchSignal
}

///|
priv struct RosActionFeedbackSample {
  goal_id : Bytes
  payload : Bytes
}

///|
priv struct RosActionStatusSample {
  goal_id : Bytes
  status : @ros_types.RosActionGoalStatus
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
fn RosActionClient::new(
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
    feedback_pending: [],
    status_pending: [],
    feedback_fetching: false,
    status_fetching: false,
    feedback_change: @rmw_dds.RosDispatchSignal::new(),
    status_change: @rmw_dds.RosDispatchSignal::new(),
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
/// Unregister all local endpoints owned by the action client and stop further
/// use.
///
/// The handle is marked closed immediately, while failed unregister attempts
/// remain owned and are retried by a later `close`.
pub async fn RosActionClient::close(
  self : RosActionClient,
) -> Result[Unit, @errors.RosError] {
  if !self.closed {
    self.closed = true
    self.feedback_change.close()
    self.status_change.close()
    self.close_constituent_dispatch()
  }
  match self.ownership {
    Some(ownership) =>
      match ownership.close() {
        Ok(_) => {
          self.ownership = None
          Ok(())
        }
        Err(message) => Err(message)
      }
    None => Ok(())
  }
}

///|
async fn RosActionClient::close_constituent_dispatch(
  self : RosActionClient,
) -> Unit {
  ignore(self.send_goal_client.close())
  ignore(self.get_result_client.close())
  ignore(self.cancel_goal_client.close())
  self.feedback_subscription.abort_dispatch()
  self.status_subscription.abort_dispatch()
}

///|
fn RosActionClient::shutdown_with_node(self : RosActionClient) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.feedback_change.close()
  self.status_change.close()
  self.send_goal_client.shutdown_with_node()
  self.get_result_client.shutdown_with_node()
  self.cancel_goal_client.shutdown_with_node()
  self.feedback_subscription.abort_dispatch()
  self.status_subscription.abort_dispatch()
  self.ownership = None
}

///|
fn RosActionClient::is_dispatched(self : RosActionClient) -> Bool {
  self.send_goal_client.is_dispatched() ||
  self.get_result_client.is_dispatched() ||
  self.cancel_goal_client.is_dispatched() ||
  self.feedback_subscription.is_dispatched() ||
  self.status_subscription.is_dispatched()
}

///|
/// Process one datagram in direct-socket mode without reading the socket.
/// Dispatcher-owned action clients reject this internal entry point.
#warnings("-unused_value")
async fn RosActionClient::handle_message(
  self : RosActionClient,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.is_dispatched() {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS action client is owned by an executor dispatcher",
      ),
    )
  }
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
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the ROS action client is closed"),
      )
    }
    let mut found : Int32? = None
    for index in 0..<self.feedback_pending.length() {
      if self.feedback_pending[index].goal_id == goal_id {
        found = Some(index)
        break
      }
    }
    match found {
      Some(index) => {
        let sample = self.feedback_pending.remove(index)
        return Ok(sample.payload)
      }
      None => ()
    }
    if self.feedback_fetching {
      let version = self.feedback_change.version
      if self.feedback_change.closed {
        return Err(
          @errors.RosError::invalid_state("the ROS action client is closed"),
        )
      }
      self.feedback_change.wait_after(version)
      continue
    }
    self.feedback_fetching = true
    let received = self.feedback_subscription.receive()
    let (payload, source) = match received {
      Ok(value) => value
      Err(message) => {
        self.feedback_fetching = false
        self.feedback_change.notify()
        return Err(message)
      }
    }
    let reader = match @cdr.Reader::from_bytes(payload) {
      Ok(value) => value
      Err(message) => {
        self.feedback_fetching = false
        self.feedback_change.notify()
        return Err(message)
      }
    }
    let received_goal_id = match reader.read_byte_array(16) {
      Ok(value) => value
      Err(message) => {
        self.feedback_fetching = false
        self.feedback_change.notify()
        return Err(message)
      }
    }
    if received_goal_id == goal_id {
      self.feedback_fetching = false
      self.feedback_change.notify()
      return Ok(payload)
    }
    if self.feedback_pending.length() >=
      @rmw_dds.ROS_ACTION_FEEDBACK_QUEUE_CAPACITY {
      self.feedback_subscription.requeue_consumed_sample_front(payload, source)
      self.feedback_fetching = false
      self.feedback_change.notify()
      return Err(
        @errors.RosError::capacity_exceeded(
          "the action client feedback queue is full",
        ),
      )
    }
    self.feedback_pending.push({ goal_id: received_goal_id, payload, })
    self.feedback_fetching = false
    self.feedback_change.notify()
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
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the ROS action client is closed"),
      )
    }
    let mut found : Int32? = None
    for index in 0..<self.status_pending.length() {
      if self.status_pending[index].goal_id == goal_id {
        found = Some(index)
        break
      }
    }
    match found {
      Some(index) => {
        let sample = self.status_pending.remove(index)
        return Ok(sample.status)
      }
      None => ()
    }
    if self.status_fetching {
      let version = self.status_change.version
      if self.status_change.closed {
        return Err(
          @errors.RosError::invalid_state("the ROS action client is closed"),
        )
      }
      self.status_change.wait_after(version)
      continue
    }
    self.status_fetching = true
    let received = self.status_subscription.receive()
    let (payload, source) = match received {
      Ok(value) => value
      Err(message) => {
        self.status_fetching = false
        self.status_change.notify()
        return Err(message)
      }
    }
    let status_array = match
      @ros_types.RosActionGoalStatusArray::from_cdr_bytes(payload) {
      Ok(value) => value
      Err(message) => {
        self.status_fetching = false
        self.status_change.notify()
        return Err(message)
      }
    }
    let statuses = status_array.status_list()
    if self.status_pending.length() + statuses.length() >
      @rmw_dds.ROS_ACTION_STATUS_QUEUE_CAPACITY {
      self.status_subscription.requeue_consumed_sample_front(payload, source)
      self.status_fetching = false
      self.status_change.notify()
      return Err(
        @errors.RosError::capacity_exceeded(
          "the action client status queue is full",
        ),
      )
    }
    for status in statuses {
      self.status_pending.push({
        goal_id: status.goal_info().goal_id(),
        status,
      })
    }
    self.status_fetching = false
    self.status_change.notify()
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
  client : @rmw_dds.RosServiceClient,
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
