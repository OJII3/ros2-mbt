///|
/// The server creates its handles immediately and does not wait for a remote
/// action client to be discovered.
pub struct RosActionServer {
  priv action : @ros_endpoints.RosAction
  priv send_goal_server : @dds_runtime.ServiceHandle
  priv get_result_server : @dds_runtime.ServiceHandle
  priv cancel_goal_server : @dds_runtime.ServiceHandle
  priv feedback_publisher : @dds_runtime.PublisherHandle
  priv status_publisher : @dds_runtime.PublisherHandle
  priv send_goal_pending : RosPendingServiceRequests
  priv get_result_pending : RosPendingServiceRequests
  priv cancel_goal_pending : RosPendingServiceRequests
  priv goals : RosActionGoalTable
  priv mut closed : Bool
}

///|
pub struct RosActionSendGoalPayload {
  priv goal_id : Bytes
  priv goal_payload : Bytes
}

///|
pub fn RosActionSendGoalPayload::goal_id(
  self : RosActionSendGoalPayload,
) -> Bytes {
  self.goal_id
}

///|
/// Return the requested goal as generated CDR bytes (with encapsulation).
pub fn RosActionSendGoalPayload::goal_payload(
  self : RosActionSendGoalPayload,
) -> Bytes {
  self.goal_payload
}

///|
pub struct RosActionSendGoalRequest[GoalMsg] {
  priv goal_id : Bytes
  priv goal : GoalMsg
}

///|
pub fn[GoalMsg] RosActionSendGoalRequest::goal_id(
  self : RosActionSendGoalRequest[GoalMsg],
) -> Bytes {
  self.goal_id
}

///|
pub fn[GoalMsg] RosActionSendGoalRequest::goal(
  self : RosActionSendGoalRequest[GoalMsg],
) -> GoalMsg {
  self.goal
}

///|
fn RosActionServer::create(
  participant : @dds_runtime.DdsParticipant,
  action : @ros_endpoints.RosAction,
  type_hashes : @ros_endpoints.RosActionTypeHashes,
) -> Result[RosActionServer, @errors.RosError] {
  let send_goal_server = match
    participant.create_service(
      ros_service_options(
        action.send_goal_service(),
        type_hashes.send_goal_request(),
        type_hashes.send_goal_response(),
        service_type_hash="",
      ),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_result_server = match
    participant.create_service(
      ros_service_options(
        action.get_result_service(),
        type_hashes.get_result_request(),
        type_hashes.get_result_response(),
        service_type_hash="",
      ),
    ) {
    Ok(value) => value
    Err(message) => {
      ignore(send_goal_server.close())
      return Err(message)
    }
  }
  let cancel_goal_server = match
    participant.create_service(
      ros_service_options(
        action.cancel_goal_service(),
        type_hashes.cancel_goal_request(),
        type_hashes.cancel_goal_response(),
        service_type_hash="",
      ),
    ) {
    Ok(value) => value
    Err(message) => {
      ignore(send_goal_server.close())
      ignore(get_result_server.close())
      return Err(message)
    }
  }
  let feedback_publisher = match
    participant.create_publisher(
      ros_topic_publisher_options(
        action.feedback_topic(),
        type_hashes.feedback(),
        ros_action_feedback_qos(),
      ),
    ) {
    Ok(value) => value
    Err(message) => {
      ignore(send_goal_server.close())
      ignore(get_result_server.close())
      ignore(cancel_goal_server.close())
      return Err(message)
    }
  }
  let status_publisher = match
    participant.create_internal_publisher(
      action.status_topic().dds_name(),
      action.status_topic().dds_type_name(),
      ros_action_status_qos(),
      type_hashes.status(),
    ) {
    Ok(value) => value
    Err(message) => {
      ignore(send_goal_server.close())
      ignore(get_result_server.close())
      ignore(cancel_goal_server.close())
      ignore(feedback_publisher.close())
      return Err(message)
    }
  }
  Ok({
    action,
    send_goal_server,
    get_result_server,
    cancel_goal_server,
    feedback_publisher,
    status_publisher,
    send_goal_pending: RosPendingServiceRequests::new(),
    get_result_pending: RosPendingServiceRequests::new(),
    cancel_goal_pending: RosPendingServiceRequests::new(),
    goals: RosActionGoalTable::new(),
    closed: false,
  })
}

///|
fn RosActionServer::ensure_open(
  self : RosActionServer,
) -> Result[Unit, @errors.RosError] {
  if self.closed ||
    !self.send_goal_server.is_active() ||
    !self.get_result_server.is_active() ||
    !self.cancel_goal_server.is_active() ||
    !self.feedback_publisher.is_active() ||
    !self.status_publisher.is_active() {
    Err(@errors.RosError::invalid_state("the ROS action server is closed"))
  } else {
    Ok(())
  }
}

///|
/// Close all runtime handles owned by the action server. Idempotent.
pub fn RosActionServer::close(
  self : RosActionServer,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  self.send_goal_pending.clear()
  self.get_result_pending.clear()
  self.cancel_goal_pending.clear()
  self.goals.clear()
  let mut first_error : @errors.RosError? = None
  let results = [
    self.send_goal_server.close(),
    self.get_result_server.close(),
    self.cancel_goal_server.close(),
    self.feedback_publisher.close(),
    self.status_publisher.close(),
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
fn RosActionServer::shutdown_with_node(self : RosActionServer) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.send_goal_pending.clear()
  self.get_result_pending.clear()
  self.cancel_goal_pending.clear()
  self.goals.clear()
  ignore(self.send_goal_server.close())
  ignore(self.get_result_server.close())
  ignore(self.cancel_goal_server.close())
  ignore(self.feedback_publisher.close())
  ignore(self.status_publisher.close())
}

///|
pub fn RosActionServer::action(
  self : RosActionServer,
) -> @ros_endpoints.RosAction {
  self.action
}

///|
pub fn RosActionServer::goal_status(
  self : RosActionServer,
  goal_id : Bytes,
) -> Int32? {
  self.goals.status(goal_id)
}

///|
fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionServer::ensure_action_type(
  self : RosActionServer,
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> Result[Unit, @errors.RosError] {
  if !ros_action_matches(self.action, action_type.action()) {
    return Err(
      @errors.RosError::invalid_argument(
        "the action type does not match the action server",
      ),
    )
  }
  Ok(())
}

///|
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionServer::take_send_goal_request(
  self : RosActionServer,
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> Result[
  (RosActionSendGoalRequest[GoalMsg], @rmw.RequestToken)?,
  @errors.RosError,
] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.ensure_action_type(action_type) is Err(message) {
    return Err(message)
  }
  match ros_service_server_has_bidirectional_match(self.send_goal_server) {
    Ok(true) => ()
    Ok(false) => return Ok(None)
    Err(message) => return Err(message)
  }
  if self.send_goal_pending.is_full() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS action server pending SendGoal request queue is full",
      ),
    )
  }
  match self.send_goal_server.try_take_request() {
    Ok(Some(request)) => {
      let (goal_id, goal_payload) = match
        ros_action_parse_send_goal_request(request.payload()) {
        Ok(value) => value
        Err(message) => {
          ignore(self.send_goal_server.discard_request(request))
          return Err(message)
        }
      }
      let goal = match action_type.decode_goal(goal_payload) {
        Ok(value) => value
        Err(message) => {
          ignore(self.send_goal_server.discard_request(request))
          return Err(message)
        }
      }
      let token = request.token()
      match self.send_goal_pending.record(request) {
        Ok(_) => ()
        Err(message) => {
          ignore(self.send_goal_server.discard_request(request))
          return Err(message)
        }
      }
      Ok(Some(({ goal_id, goal, }, token)))
    }
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
pub fn RosActionServer::take_send_goal_request_payload(
  self : RosActionServer,
) -> Result[(RosActionSendGoalPayload, @rmw.RequestToken)?, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  match ros_service_server_has_bidirectional_match(self.send_goal_server) {
    Ok(true) => ()
    Ok(false) => return Ok(None)
    Err(message) => return Err(message)
  }
  if self.send_goal_pending.is_full() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS action server pending SendGoal request queue is full",
      ),
    )
  }
  match self.send_goal_server.try_take_request() {
    Ok(Some(request)) => {
      let (goal_id, goal_payload) = match
        ros_action_parse_send_goal_request(request.payload()) {
        Ok(value) => value
        Err(message) => {
          ignore(self.send_goal_server.discard_request(request))
          return Err(message)
        }
      }
      let token = request.token()
      match self.send_goal_pending.record(request) {
        Ok(_) => ()
        Err(message) => {
          ignore(self.send_goal_server.discard_request(request))
          return Err(message)
        }
      }
      Ok(Some(({ goal_id, goal_payload, }, token)))
    }
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Answer a SendGoal request taken by `take_send_goal_request` or
/// `take_send_goal_request_payload`.
///
/// Accepting records the goal as `ACCEPTED` in the server's goal table, which
/// requires the goal to be new or still `UNKNOWN`; accepting a goal that
/// already reached another status fails with `InvalidState` and leaves the
/// request unanswered. Rejecting leaves the table unchanged. An unknown request
/// token fails with `InvalidArgument`.
pub fn RosActionServer::respond_send_goal(
  self : RosActionServer,
  request_token : @rmw.RequestToken,
  accepted : Bool,
  stamp_sec : Int32,
  stamp_nanosec : UInt32,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let goal_id = match self.send_goal_pending.find(request_token) {
    Some(request) =>
      match ros_action_goal_id_from_request(request.payload()) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
    None =>
      return Err(
        @errors.RosError::invalid_argument(
          "the request token does not belong to this service server",
        ),
      )
  }
  if accepted {
    if self.goals.validate(
        goal_id,
        @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED,
      )
      is Err(message) {
      return Err(message)
    }
  }
  let writer = @cdr.Writer::new()
  writer.write_bool(accepted)
  writer.write_i32(stamp_sec)
  writer.write_u32(stamp_nanosec)
  let payload = match writer.to_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match
    ros_respond_pending_service_request(
      self.send_goal_server,
      self.send_goal_pending,
      request_token,
      payload,
    ) {
    Ok(_) => {
      if accepted {
        self.goals.record(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED)
      }
      Ok(())
    }
    Err(message) => Err(message)
  }
}

///|
fn[GoalMsg, ResultMsg, FeedbackMsg] ros_action_typed_feedback_message(
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  goal_id : Bytes,
  feedback : FeedbackMsg,
) -> Result[Bytes, @errors.RosError] {
  if goal_id.length() != 16 {
    return Err(
      @errors.RosError::invalid_argument(
        "an action goal ID must contain exactly 16 bytes",
      ),
    )
  }
  let writer = @cdr.Writer::new()
  writer.write_byte_array(goal_id)
  match action_type.feedback_type().write_body(writer, feedback) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  writer.to_bytes()
}

///|
fn[GoalMsg, ResultMsg, FeedbackMsg] ros_action_typed_get_result_response(
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  status : Int32,
  result : ResultMsg,
) -> Result[Bytes, @errors.RosError] {
  if status < -128 || status > 127 {
    return Err(
      @errors.RosError::invalid_argument("a GetResult status must fit in int8"),
    )
  }
  let writer = @cdr.Writer::new()
  writer.write_i8(status)
  match action_type.result_type().write_body(writer, result) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  writer.to_bytes()
}

///|
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionServer::publish_feedback(
  self : RosActionServer,
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  goal_id : Bytes,
  feedback : FeedbackMsg,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.ensure_action_type(action_type) is Err(message) {
    return Err(message)
  }
  let payload = match
    ros_action_typed_feedback_message(action_type, goal_id, feedback) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.feedback_publisher.publish(payload)
}

///|
/// Publish one raw feedback sample for `goal_id` as generated CDR bytes.
pub fn RosActionServer::publish_feedback_payload(
  self : RosActionServer,
  goal_id : Bytes,
  serialized_feedback : Bytes,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let payload = match
    ros_action_feedback_payload(goal_id, serialized_feedback) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.feedback_publisher.publish(payload)
}

///|
/// Publish one `GoalStatusArray` sample for `goal_id` and record the status in
/// the server's goal table.
///
/// The transition must be valid for the goal's tracked status (a goal never
/// recorded is `UNKNOWN`); an invalid transition fails with `InvalidState`
/// without publishing, and an unknown status code or a goal ID that is not 16
/// bytes fails with `InvalidArgument`. The table is updated only when the
/// publish succeeds. See `RosActionGoalTable` for the allowed transitions.
pub fn RosActionServer::publish_goal_status(
  self : RosActionServer,
  goal_id : Bytes,
  status : Int32,
  stamp_sec : Int32,
  stamp_nanosec : UInt32,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.goals.validate(goal_id, status) is Err(message) {
    return Err(message)
  }
  let goal_info = @action_msgs.RosActionGoalInfo::new(
    goal_id, stamp_sec, stamp_nanosec,
  )
  let goal_status = @action_msgs.RosActionGoalStatus::new(goal_info, status)
  let status_array = @action_msgs.RosActionGoalStatusArray::new([goal_status])
  let payload = match status_array.to_cdr_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match self.status_publisher.publish(payload) {
    Ok(_) => {
      self.goals.record(goal_id, status)
      Ok(())
    }
    Err(message) => Err(message)
  }
}

///|
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionServer::take_get_result_request(
  self : RosActionServer,
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> Result[(Bytes, @rmw.RequestToken)?, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.ensure_action_type(action_type) is Err(message) {
    return Err(message)
  }
  self.take_get_result_request_payload()
}

///|
pub fn RosActionServer::take_get_result_request_payload(
  self : RosActionServer,
) -> Result[(Bytes, @rmw.RequestToken)?, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  match ros_service_server_has_bidirectional_match(self.get_result_server) {
    Ok(true) => ()
    Ok(false) => return Ok(None)
    Err(message) => return Err(message)
  }
  if self.get_result_pending.is_full() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS action server pending GetResult request queue is full",
      ),
    )
  }
  match self.get_result_server.try_take_request() {
    Ok(Some(request)) => {
      let goal_id = match ros_action_goal_id_from_request(request.payload()) {
        Ok(value) => value
        Err(message) => {
          ignore(self.get_result_server.discard_request(request))
          return Err(message)
        }
      }
      let token = request.token()
      match self.get_result_pending.record(request) {
        Ok(_) => ()
        Err(message) => {
          ignore(self.get_result_server.discard_request(request))
          return Err(message)
        }
      }
      Ok(Some((goal_id, token)))
    }
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionServer::respond_get_result(
  self : RosActionServer,
  action_type : @ros_endpoints.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  request_token : @rmw.RequestToken,
  status : Int32,
  result : ResultMsg,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.ensure_action_type(action_type) is Err(message) {
    return Err(message)
  }
  let payload = match
    ros_action_typed_get_result_response(action_type, status, result) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ros_respond_pending_service_request(
    self.get_result_server,
    self.get_result_pending,
    request_token,
    payload,
  )
}

///|
/// Answer a GetResult request with a status byte and raw generated result
/// bytes.
pub fn RosActionServer::respond_get_result_payload(
  self : RosActionServer,
  request_token : @rmw.RequestToken,
  status : Int32,
  serialized_result : Bytes,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let payload = match
    ros_action_get_result_response(status, serialized_result) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ros_respond_pending_service_request(
    self.get_result_server,
    self.get_result_pending,
    request_token,
    payload,
  )
}

///|
pub fn RosActionServer::take_cancel_goal_request(
  self : RosActionServer,
) -> Result[
  (@action_msgs.RosCancelGoalRequest, @rmw.RequestToken)?,
  @errors.RosError,
] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  match ros_service_server_has_bidirectional_match(self.cancel_goal_server) {
    Ok(true) => ()
    Ok(false) => return Ok(None)
    Err(message) => return Err(message)
  }
  if self.cancel_goal_pending.is_full() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS action server pending CancelGoal request queue is full",
      ),
    )
  }
  match self.cancel_goal_server.try_take_request() {
    Ok(Some(request)) => {
      let cancel_request = match
        @action_msgs.RosCancelGoalRequest::from_cdr_bytes(request.payload()) {
        Ok(value) => value
        Err(message) => {
          ignore(self.cancel_goal_server.discard_request(request))
          return Err(message)
        }
      }
      let token = request.token()
      match self.cancel_goal_pending.record(request) {
        Ok(_) => ()
        Err(message) => {
          ignore(self.cancel_goal_server.discard_request(request))
          return Err(message)
        }
      }
      Ok(Some((cancel_request, token)))
    }
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
pub fn RosActionServer::respond_cancel_goal(
  self : RosActionServer,
  request_token : @rmw.RequestToken,
  response : @action_msgs.RosCancelGoalResponse,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let payload = match response.to_cdr_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ros_respond_pending_service_request(
    self.cancel_goal_server,
    self.cancel_goal_pending,
    request_token,
    payload,
  )
}

///|
fn ros_action_parse_send_goal_request(
  payload : Bytes,
) -> Result[(Bytes, Bytes), @errors.RosError] {
  if payload.length() < 4 {
    return Err(@errors.RosError::invalid_data("truncated SendGoal request"))
  }
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let goal_id = match reader.read_byte_array(16) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let goal_body = match reader.read_byte_array(reader.remaining()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((goal_id, Bytes::from_array([0, 1, 0, 0]) + goal_body))
}

///|
fn ros_action_goal_id_from_request(
  payload : Bytes,
) -> Result[Bytes, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  reader.read_byte_array(16)
}

///|
fn ros_action_feedback_payload(
  goal_id : Bytes,
  serialized_feedback : Bytes,
) -> Result[Bytes, @errors.RosError] {
  if goal_id.length() != 16 {
    return Err(
      @errors.RosError::invalid_argument(
        "an action goal ID must contain exactly 16 bytes",
      ),
    )
  }
  if serialized_feedback.length() < 4 ||
    serialized_feedback[0] != 0 ||
    serialized_feedback[1] != 1 {
    return Err(
      @errors.RosError::invalid_data(
        "an action feedback payload must use little-endian ROS CDR",
      ),
    )
  }
  let writer = @cdr.Writer::new()
  writer.write_byte_array(goal_id)
  writer.write_byte_array(serialized_feedback[4:].to_owned())
  writer.to_bytes()
}

///|
fn ros_action_get_result_response(
  status : Int32,
  serialized_result : Bytes,
) -> Result[Bytes, @errors.RosError] {
  if status < -128 || status > 127 {
    return Err(
      @errors.RosError::invalid_argument("a GetResult status must fit in int8"),
    )
  }
  if serialized_result.length() < 4 ||
    serialized_result[0] != 0 ||
    serialized_result[1] != 1 {
    return Err(
      @errors.RosError::invalid_data(
        "an action result payload must use little-endian ROS CDR",
      ),
    )
  }
  let writer = @cdr.Writer::new()
  writer.write_i8(status)
  writer.align_to(4)
  writer.write_byte_array(serialized_result[4:].to_owned())
  writer.to_bytes()
}

///|
test "action SendGoal parsing splits goal id and restores the CDR goal" {
  let goal_id = Bytes::from_array([
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
  ])
  let writer = @cdr.Writer::new()
  writer.write_byte_array(goal_id)
  writer.write_i32(6)
  let (parsed_id, goal_payload) = ros_action_parse_send_goal_request(
    writer.to_bytes().unwrap(),
  ).unwrap()
  assert_eq(parsed_id, goal_id)
  let reader = @cdr.Reader::from_bytes(goal_payload).unwrap()
  assert_eq(reader.read_i32(), Ok(6))
}

///|
test "action feedback payload prefixes the goal id" {
  let goal_id = Bytes::from_array([
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
  ])
  let feedback_writer = @cdr.Writer::new()
  feedback_writer.write_u32(2U)
  feedback_writer.write_i32(0)
  feedback_writer.write_i32(1)
  let payload = ros_action_feedback_payload(
    goal_id,
    feedback_writer.to_bytes().unwrap(),
  ).unwrap()
  let reader = @cdr.Reader::from_bytes(payload).unwrap()
  assert_eq(reader.read_byte_array(16), Ok(goal_id))
  assert_eq(reader.read_u32(), Ok(2U))
  assert_true(
    ros_action_feedback_payload(
      Bytes::from_array([1]),
      feedback_writer.to_bytes().unwrap(),
    )
    is Err(_),
  )
}

///|
test "GetResult response aligns the result body after the status byte" {
  let result_writer = @cdr.Writer::new()
  result_writer.write_u32(3U)
  result_writer.write_i32(0)
  result_writer.write_i32(1)
  result_writer.write_i32(1)
  let payload = ros_action_get_result_response(
    4,
    result_writer.to_bytes().unwrap(),
  ).unwrap()
  let reader = @cdr.Reader::from_bytes(payload).unwrap()
  assert_eq(reader.read_i8(), Ok(4))
  assert_eq(reader.read_u32(), Ok(3U))
  assert_eq(reader.read_i32(), Ok(0))
  assert_eq(reader.read_i32(), Ok(1))
  assert_eq(reader.read_i32(), Ok(1))
}
