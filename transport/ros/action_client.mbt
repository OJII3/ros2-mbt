///|
/// A ROS 2 action client composed from three runtime service clients and two
/// runtime subscriptions.
///
/// Creation only allocates the runtime handles and does not require a running
/// participant driver. The typed methods exchange typed goal, result, and
/// feedback values; the `*_payload` methods accept and return serialized CDR.
/// Each request/response operation uses `timeout_ms` as a deadline for both
/// the endpoint match wait and the response wait. Feedback and status
/// subscription waits remain open-ended.
pub struct RosActionClient {
  priv participant : @runtime.DdsParticipant
  priv action : @ros_endpoints.RosAction
  priv send_goal_client : @runtime.ClientHandle
  priv get_result_client : @runtime.ClientHandle
  priv cancel_goal_client : @runtime.ClientHandle
  priv feedback_subscription : @runtime.SubscriptionHandle
  priv status_subscription : @runtime.SubscriptionHandle
  priv timeout_ms : Int32
  priv mut closed : Bool
  priv feedback_pending : Array[RosActionFeedbackSample]
  priv status_pending : Array[RosActionStatusSample]
}

///|
priv struct RosActionFeedbackSample {
  goal_id : Bytes
  payload : Bytes
}

///|
priv struct RosActionStatusSample {
  goal_id : Bytes
  status : @action_msgs.RosActionGoalStatus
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
  self.status == @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED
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
fn ros_action_feedback_qos() -> @rmw.Qos {
  @rmw.Qos::reliable(depth=10)
}

///|
fn ros_action_status_qos() -> @rmw.Qos {
  @rmw.Qos::transient_local(depth=1)
}

///|
/// Wait until `predicate` accepts the current match state, the client closes,
/// or `timeout_ms` elapses.
async fn RosActionClient::wait_ready(
  self : RosActionClient,
  predicate : () -> Bool,
  deadline : Int64,
  timeout_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let result = ros_wait_for_graph_condition_until(
    self.participant,
    fn() {
      if self.closed ||
        !self.send_goal_client.is_active() ||
        !self.get_result_client.is_active() ||
        !self.cancel_goal_client.is_active() ||
        !self.feedback_subscription.is_active() ||
        !self.status_subscription.is_active() {
        return true
      }
      predicate()
    },
    deadline,
    timeout_ms,
    "the ROS action discovery wait",
  )
  match result {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  Ok(())
}

///|
/// Wait until SendGoal can be delivered and feedback/status publications are
/// matched so the server's status and feedback are not lost.
async fn RosActionClient::wait_for_send_goal_ready(
  self : RosActionClient,
  deadline : Int64,
  timeout_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  let send_goal_client = self.send_goal_client
  let feedback_subscription = self.feedback_subscription
  let status_subscription = self.status_subscription
  self.wait_ready(
    fn() {
      ros_client_matched(send_goal_client) &&
      ros_subscription_matched(feedback_subscription) &&
      ros_subscription_matched(status_subscription)
    },
    deadline,
    timeout_ms,
  )
}

///|
/// Create an action client from runtime handles.
///
/// This only allocates the handles and never waits for discovery or a running
/// participant driver; `timeout_ms` is stored and used by the operations that
/// wait for the matching endpoints.
fn RosActionClient::create(
  participant : @runtime.DdsParticipant,
  action : @ros_endpoints.RosAction,
  type_hashes : @ros_endpoints.RosActionTypeHashes,
  timeout_ms : Int32,
) -> Result[RosActionClient, @errors.RosError] {
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery wait timeout must be positive",
      ),
    )
  }
  let send_goal_client = match
    participant.create_client(
      ros_service_options(
        action.send_goal_service(),
        type_hashes.send_goal_request(),
        type_hashes.send_goal_response(),
      ),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_result_client = match
    participant.create_client(
      ros_service_options(
        action.get_result_service(),
        type_hashes.get_result_request(),
        type_hashes.get_result_response(),
      ),
    ) {
    Ok(value) => value
    Err(message) => {
      ignore(send_goal_client.close())
      return Err(message)
    }
  }
  let cancel_goal_client = match
    participant.create_client(
      ros_service_options(
        action.cancel_goal_service(),
        type_hashes.cancel_goal_request(),
        type_hashes.cancel_goal_response(),
      ),
    ) {
    Ok(value) => value
    Err(message) => {
      ignore(send_goal_client.close())
      ignore(get_result_client.close())
      return Err(message)
    }
  }
  let feedback_subscription = match
    participant.create_subscription(
      ros_topic_subscription_options(
        action.feedback_topic(),
        type_hashes.feedback(),
        ros_action_feedback_qos(),
      ),
    ) {
    Ok(value) => value
    Err(message) => {
      ignore(send_goal_client.close())
      ignore(get_result_client.close())
      ignore(cancel_goal_client.close())
      return Err(message)
    }
  }
  let status_subscription = match
    participant.create_internal_subscription(
      action.status_topic().dds_name(),
      action.status_topic().dds_type_name(),
      ros_action_status_qos(),
      type_hashes.status(),
    ) {
    Ok(value) => value
    Err(message) => {
      ignore(send_goal_client.close())
      ignore(get_result_client.close())
      ignore(cancel_goal_client.close())
      ignore(feedback_subscription.close())
      return Err(message)
    }
  }
  Ok({
    participant,
    action,
    send_goal_client,
    get_result_client,
    cancel_goal_client,
    feedback_subscription,
    status_subscription,
    timeout_ms,
    closed: false,
    feedback_pending: [],
    status_pending: [],
  })
}

///|
fn RosActionClient::ensure_open(
  self : RosActionClient,
) -> Result[Unit, @errors.RosError] {
  if self.closed ||
    !self.send_goal_client.is_active() ||
    !self.get_result_client.is_active() ||
    !self.cancel_goal_client.is_active() ||
    !self.feedback_subscription.is_active() ||
    !self.status_subscription.is_active() {
    Err(@errors.RosError::invalid_state("the ROS action client is closed"))
  } else {
    Ok(())
  }
}

///|
/// Close all runtime handles owned by the action client. Idempotent.
pub fn RosActionClient::close(
  self : RosActionClient,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  self.feedback_pending.clear()
  self.status_pending.clear()
  let mut first_error : @errors.RosError? = None
  let results = [
    self.send_goal_client.close(),
    self.get_result_client.close(),
    self.cancel_goal_client.close(),
    self.feedback_subscription.close(),
    self.status_subscription.close(),
  ]
  for result in results {
    match result {
      Ok(_) => ()
      Err(message) =>
        match first_error {
          None => first_error = Some(message)
          Some(_) => ()
        }
    }
  }
  match first_error {
    Some(message) => Err(message)
    None => Ok(())
  }
}

///|
fn RosActionClient::shutdown_with_node(self : RosActionClient) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.feedback_pending.clear()
  self.status_pending.clear()
  ignore(self.send_goal_client.close())
  ignore(self.get_result_client.close())
  ignore(self.cancel_goal_client.close())
  ignore(self.feedback_subscription.close())
  ignore(self.status_subscription.close())
}

///|
/// Return the action descriptor used by this client.
pub fn RosActionClient::action(
  self : RosActionClient,
) -> @ros_endpoints.RosAction {
  self.action
}

///|
fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionClient::ensure_action_type(
  self : RosActionClient,
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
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
async fn ros_action_client_request(
  participant : @runtime.DdsParticipant,
  client : @runtime.ClientHandle,
  serialized_request : Bytes,
  timeout_ms : Int32,
) -> Result[Bytes, @errors.RosError] {
  let deadline = @async.now() + timeout_ms.to_int64()
  ros_action_client_request_until(
    participant, client, serialized_request, deadline, timeout_ms, "the ROS action request",
  )
}

///|
async fn ros_action_client_request_until(
  participant : @runtime.DdsParticipant,
  client : @runtime.ClientHandle,
  serialized_request : Bytes,
  deadline : Int64,
  timeout_ms : Int32,
  label : String,
) -> Result[Bytes, @errors.RosError] {
  match
    ros_wait_for_client_ready_until(
      participant, client, deadline, timeout_ms, label,
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let token = match client.request_until(serialized_request, deadline) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match ros_receive_response_until(client, token, deadline, timeout_ms, label) {
    Ok(response) => Ok(response)
    Err(message) => {
      ignore(client.cancel_request(token))
      Err(message)
    }
  }
}

///|
/// Send a raw serialized SendGoal request and return its raw response.
pub async fn RosActionClient::request_send_goal_payload(
  self : RosActionClient,
  serialized_request : Bytes,
) -> Result[Bytes, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let deadline = @async.now() + self.timeout_ms.to_int64()
  match self.wait_for_send_goal_ready(deadline, self.timeout_ms) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  ros_action_client_request_until(
    self.participant,
    self.send_goal_client,
    serialized_request,
    deadline,
    self.timeout_ms,
    "the ROS action request",
  )
}

///|
/// Encode and submit a typed goal, returning its reusable goal handle.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionClient::send_goal(
  self : RosActionClient,
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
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
pub async fn RosActionClient::request_get_result_payload(
  self : RosActionClient,
  serialized_request : Bytes,
) -> Result[Bytes, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  ros_action_client_request(
    self.participant,
    self.get_result_client,
    serialized_request,
    self.timeout_ms,
  )
}

///|
/// Request cancellation of one goal and decode the standard ROS response.
pub async fn RosActionClient::request_cancel_goal(
  self : RosActionClient,
  goal_id : Bytes,
) -> Result[@action_msgs.RosCancelGoalResponse, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let goal_info = @action_msgs.RosActionGoalInfo::new(goal_id, 0, 0U)
  let request = @action_msgs.RosCancelGoalRequest::new(goal_info)
  let request_payload = match request.to_cdr_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let payload = match
    ros_action_client_request(
      self.participant,
      self.cancel_goal_client,
      request_payload,
      self.timeout_ms,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  @action_msgs.RosCancelGoalResponse::from_cdr_bytes(payload)
}

///|
/// Cancel an accepted goal using its handle and typed action descriptor.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionClient::cancel_goal(
  self : RosActionClient,
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  goal : RosActionGoalHandle,
) -> Result[@action_msgs.RosCancelGoalResponse, @errors.RosError] {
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
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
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
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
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
    let received = match self.feedback_subscription.take() {
      Ok(Some(payload)) => payload
      Ok(None) => continue
      Err(message) => return Err(message)
    }
    let reader = match @cdr.Reader::from_bytes(received) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let received_goal_id = match reader.read_byte_array(16) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if received_goal_id == goal_id {
      return Ok(received)
    }
    if self.feedback_pending.length() >= ROS_ACTION_FEEDBACK_QUEUE_CAPACITY {
      return Err(
        @errors.RosError::capacity_exceeded(
          "the action client feedback queue is full",
        ),
      )
    }
    self.feedback_pending.push({ goal_id: received_goal_id, payload: received, })
  } nobreak {
    Err(@errors.RosError::invalid_state("action feedback receive loop stopped"))
  }
}

///|
/// Receive and decode the next typed feedback sample for a goal identifier.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionClient::receive_feedback(
  self : RosActionClient,
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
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
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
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
) -> Result[@action_msgs.RosActionGoalStatus, @errors.RosError] {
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
    let received = match self.status_subscription.take() {
      Ok(Some(payload)) => payload
      Ok(None) => continue
      Err(message) => return Err(message)
    }
    let status_array = match
      @action_msgs.RosActionGoalStatusArray::from_cdr_bytes(received) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let statuses = status_array.status_list()
    if self.status_pending.length() + statuses.length() >
      ROS_ACTION_STATUS_QUEUE_CAPACITY {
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
  } nobreak {
    Err(@errors.RosError::invalid_state("GoalStatusArray receive loop stopped"))
  }
}

///|
/// Wait until `goal_id` reaches Succeeded, Canceled, or Aborted.
pub async fn RosActionClient::receive_terminal_goal_status(
  self : RosActionClient,
  goal_id : Bytes,
) -> Result[@action_msgs.RosActionGoalStatus, @errors.RosError] {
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
) -> Result[@action_msgs.RosActionGoalStatus, @errors.RosError] {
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
) -> Result[@action_msgs.RosActionGoalStatus, @errors.RosError] {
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
