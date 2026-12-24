///|
/// Internal transport endpoints for a `RosActionServer`.
///
/// This composes endpoints in whatever mode they were constructed with; its
/// direct `handle_message` entry point is available only when none of the
/// constituents is dispatcher-bound. Each shared socket still requires a
/// single direct reader.
priv struct RosActionServerConfig {
  action : @ros_types.RosAction
  send_goal_server : @rmw_dds.RosServiceServer
  get_result_server : @rmw_dds.RosServiceServer
  cancel_goal_server : @rmw_dds.RosServiceServer
  feedback_publisher : @rmw_dds.ReliableRosPublisher
  status_publisher : @rmw_dds.ReliableRosPublisher
}

///|
/// ROS action server dispatch and action state handling.
///
/// Create servers with `RosNode::create_action_server` (or
/// `RosNode::create_action_server_for`);
/// call `close` to unregister the endpoints they own. Servers are bound to a
/// route dispatcher whose constituent service/topic routes are registered once;
/// callers consume requests with the non-blocking `take_*` APIs from callbacks
/// or timers. The `*_payload` methods are low-level escape hatches for callers
/// that already hold serialized CDR.
pub struct RosActionServer {
  priv action : @ros_types.RosAction
  priv send_goal_server : @rmw_dds.RosServiceServer
  priv get_result_server : @rmw_dds.RosServiceServer
  priv cancel_goal_server : @rmw_dds.RosServiceServer
  priv feedback_publisher : @rmw_dds.ReliableRosPublisher
  priv status_publisher : @rmw_dds.ReliableRosPublisher
  priv mut ownership : @rmw_dds.RosOwnedResources?
  priv mut closed : Bool
}

///|
/// A raw SendGoal request received by a `RosActionServer`.
///
/// This is the low-level payload form used by `take_send_goal_request_payload`;
/// prefer `RosActionSendGoalRequest` from `take_send_goal_request`.
pub struct RosActionSendGoalPayload {
  priv goal_id : Bytes
  priv goal_payload : Bytes
}

///|
/// Return the requested goal's identifier.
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
/// A typed SendGoal request received by a `RosActionServer`.
pub struct RosActionSendGoalRequest[GoalMsg] {
  priv goal_id : Bytes
  priv goal : GoalMsg
}

///|
/// Return the requested goal's identifier.
pub fn[GoalMsg] RosActionSendGoalRequest::goal_id(
  self : RosActionSendGoalRequest[GoalMsg],
) -> Bytes {
  self.goal_id
}

///|
/// Return the decoded goal value.
pub fn[GoalMsg] RosActionSendGoalRequest::goal(
  self : RosActionSendGoalRequest[GoalMsg],
) -> GoalMsg {
  self.goal
}

///|
/// Combine the five transport endpoints for one ROS 2 action server.
fn RosActionServer::new(
  config : RosActionServerConfig,
) -> Result[RosActionServer, @errors.RosError] {
  let action = config.action
  if config.send_goal_server.service() != action.send_goal_service() ||
    config.get_result_server.service() != action.get_result_service() ||
    config.cancel_goal_server.service() != action.cancel_goal_service() {
    return Err(
      @errors.RosError::invalid_argument(
        "the action service servers do not match the action descriptor",
      ),
    )
  }
  let feedback_topic = config.feedback_publisher.topic()
  if feedback_topic.dds_name() != action.feedback_topic().dds_name() ||
    feedback_topic.dds_type_name() != action.feedback_topic().dds_type_name() {
    return Err(
      @errors.RosError::invalid_argument(
        "the action feedback publisher does not match the action",
      ),
    )
  }
  let status_topic = config.status_publisher.topic()
  if status_topic.dds_name() != action.status_topic().dds_name() ||
    status_topic.dds_type_name() != action.status_topic().dds_type_name() {
    return Err(
      @errors.RosError::invalid_argument(
        "the action status publisher does not match the action",
      ),
    )
  }
  Ok({
    action,
    send_goal_server: config.send_goal_server,
    get_result_server: config.get_result_server,
    cancel_goal_server: config.cancel_goal_server,
    feedback_publisher: config.feedback_publisher,
    status_publisher: config.status_publisher,
    ownership: None,
    closed: false,
  })
}

///|
fn RosActionServer::ensure_open(
  self : RosActionServer,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    Err(@errors.RosError::invalid_state("the ROS action server is closed"))
  } else {
    Ok(())
  }
}

///|
/// Unregister all local endpoints owned by the action server and stop further
/// use.
///
/// The handle is marked closed immediately, while failed unregister attempts
/// remain owned and are retried by a later `close`.
pub async fn RosActionServer::close(
  self : RosActionServer,
) -> Result[Unit, @errors.RosError] {
  if !self.closed {
    self.closed = true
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
async fn RosActionServer::close_constituent_dispatch(
  self : RosActionServer,
) -> Unit {
  ignore(self.send_goal_server.close())
  ignore(self.get_result_server.close())
  ignore(self.cancel_goal_server.close())
  self.feedback_publisher.stop_dispatch()
  self.status_publisher.stop_dispatch()
}

///|
fn RosActionServer::shutdown_with_node(self : RosActionServer) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.send_goal_server.shutdown_with_node()
  self.get_result_server.shutdown_with_node()
  self.cancel_goal_server.shutdown_with_node()
  self.feedback_publisher.stop_dispatch()
  self.status_publisher.stop_dispatch()
  self.ownership = None
}

///|
fn RosActionServer::is_dispatched(self : RosActionServer) -> Bool {
  self.send_goal_server.is_dispatched() ||
  self.get_result_server.is_dispatched() ||
  self.cancel_goal_server.is_dispatched() ||
  self.feedback_publisher.is_dispatched() ||
  self.status_publisher.is_dispatched()
}

///|
fn RosActionServer::is_open(self : RosActionServer) -> Bool {
  !self.closed
}

///|
/// Send periodic HEARTBEATs for the action's service responses, feedback, and
/// status writers.
pub async fn RosActionServer::send_heartbeats(
  self : RosActionServer,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.send_goal_server.send_heartbeats() is Err(message) {
    return Err(message)
  }
  if self.get_result_server.send_heartbeats() is Err(message) {
    return Err(message)
  }
  if self.cancel_goal_server.send_heartbeats() is Err(message) {
    return Err(message)
  }
  if self.feedback_publisher.send_heartbeat() is Err(message) {
    return Err(message)
  }
  self.status_publisher.send_heartbeat()
}

///|
/// Return the action descriptor used by this server.
pub fn RosActionServer::action(self : RosActionServer) -> @ros_types.RosAction {
  self.action
}

///|
fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionServer::ensure_action_type(
  self : RosActionServer,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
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
/// Process one datagram in direct-socket mode without reading the socket.
/// Dispatcher-owned action servers reject this internal entry point; their
/// owner routes datagrams internally.
#warnings("-unused_value")
async fn RosActionServer::handle_message(
  self : RosActionServer,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.is_dispatched() {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS action server is owned by an executor dispatcher",
      ),
    )
  }
  if self.send_goal_server.handle_message(message, source) is Err(message) {
    return Err(message)
  }
  if self.get_result_server.handle_message(message, source) is Err(message) {
    return Err(message)
  }
  if self.cancel_goal_server.handle_message(message, source) is Err(message) {
    return Err(message)
  }
  if self.feedback_publisher.handle_message(message) is Err(message) {
    return Err(message)
  }
  self.status_publisher.handle_message(message)
}

///|
/// Take and decode one retained SendGoal request, if available.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionServer::take_send_goal_request(
  self : RosActionServer,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> Result[
  (RosActionSendGoalRequest[GoalMsg], @rmw.RequestToken)?,
  @errors.RosError,
] {
  if self.ensure_action_type(action_type) is Err(message) {
    return Err(message)
  }
  let request = match self.take_send_goal_request_payload_identity() {
    Ok(Some(value)) => value
    Ok(None) => return Ok(None)
    Err(message) => return Err(message)
  }
  let (payload, identity) = request
  let goal = match action_type.decode_goal(payload.goal_payload()) {
    Ok(value) => value
    Err(message) => {
      self.send_goal_server.discard_pending_payload_header(identity)
      return Err(message)
    }
  }
  Ok(
    Some(
      (
        { goal_id: payload.goal_id(), goal, },
        request_token_from_sample_identity(identity),
      ),
    ),
  )
}

///|
/// Take one raw retained SendGoal request, if available.
///
/// This is a low-level escape hatch; prefer `take_send_goal_request` with a
/// `RosActionType`.
pub fn RosActionServer::take_send_goal_request_payload(
  self : RosActionServer,
) -> Result[(RosActionSendGoalPayload, @rmw.RequestToken)?, @errors.RosError] {
  match self.take_send_goal_request_payload_identity() {
    Ok(Some((payload, identity))) =>
      Ok(Some((payload, request_token_from_sample_identity(identity))))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Take one raw retained SendGoal request together with its internal sample
/// identity.
fn RosActionServer::take_send_goal_request_payload_identity(
  self : RosActionServer,
) -> Result[(RosActionSendGoalPayload, @core.SampleIdentity)?, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let request = match self.send_goal_server.take_request() {
    Ok(Some(value)) => value
    Ok(None) => return Ok(None)
    Err(message) => return Err(message)
  }
  let (payload, identity, _) = request
  let (goal_id, goal_payload) = match
    ros_action_parse_send_goal_request(payload) {
    Ok(value) => value
    Err(message) => {
      self.send_goal_server.discard_pending_payload_header(identity)
      return Err(message)
    }
  }
  Ok(Some(({ goal_id, goal_payload, }, identity)))
}

///|
/// Answer a SendGoal request with the standard accepted/stamp response.
pub async fn RosActionServer::respond_send_goal(
  self : RosActionServer,
  request_token : @rmw.RequestToken,
  accepted : Bool,
  stamp_sec : Int32,
  stamp_nanosec : UInt32,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let writer = @cdr.Writer::new()
  writer.write_bool(accepted)
  writer.write_i32(stamp_sec)
  writer.write_u32(stamp_nanosec)
  let identity = match sample_identity_from_request_token(request_token) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.send_goal_server.respond(identity, writer.to_bytes())
}

///|
fn[GoalMsg, ResultMsg, FeedbackMsg] ros_action_typed_feedback_message(
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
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
  Ok(writer.to_bytes())
}

///|
fn[GoalMsg, ResultMsg, FeedbackMsg] ros_action_typed_get_result_response(
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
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
  Ok(writer.to_bytes())
}

///|
/// Encode and publish one typed feedback sample for `goal_id`.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionServer::publish_feedback(
  self : RosActionServer,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  goal_id : Bytes,
  feedback : FeedbackMsg,
) -> Result[Unit, @errors.RosError] {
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
///
/// This is a low-level escape hatch; prefer `publish_feedback` with a
/// `RosActionType`.
pub async fn RosActionServer::publish_feedback_payload(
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
/// Publish a one-entry GoalStatusArray with `status` for `goal_id`.
pub async fn RosActionServer::publish_goal_status(
  self : RosActionServer,
  goal_id : Bytes,
  status : Int32,
  stamp_sec : Int32,
  stamp_nanosec : UInt32,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let goal_info = @ros_types.RosActionGoalInfo::new(
    goal_id, stamp_sec, stamp_nanosec,
  )
  let goal_status = @ros_types.RosActionGoalStatus::new(goal_info, status)
  let status_array = @ros_types.RosActionGoalStatusArray::new([goal_status])
  let payload = match status_array.to_cdr_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.status_publisher.publish(payload)
}

///|
/// Take one retained GetResult request and validate its action type.
pub fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionServer::take_get_result_request(
  self : RosActionServer,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
) -> Result[(Bytes, @rmw.RequestToken)?, @errors.RosError] {
  if self.ensure_action_type(action_type) is Err(message) {
    return Err(message)
  }
  self.take_get_result_request_payload()
}

///|
/// Take one raw retained GetResult request, returning its goal identifier.
///
/// This is a low-level escape hatch; prefer `take_get_result_request` with a
/// `RosActionType`.
pub fn RosActionServer::take_get_result_request_payload(
  self : RosActionServer,
) -> Result[(Bytes, @rmw.RequestToken)?, @errors.RosError] {
  match self.take_get_result_request_payload_identity() {
    Ok(Some((goal_id, identity))) =>
      Ok(Some((goal_id, request_token_from_sample_identity(identity))))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Take one raw retained GetResult request together with its internal sample
/// identity.
fn RosActionServer::take_get_result_request_payload_identity(
  self : RosActionServer,
) -> Result[(Bytes, @core.SampleIdentity)?, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let request = match self.get_result_server.take_request() {
    Ok(Some(value)) => value
    Ok(None) => return Ok(None)
    Err(message) => return Err(message)
  }
  let (payload, identity, _) = request
  let goal_id = match ros_action_goal_id_from_request(payload) {
    Ok(value) => value
    Err(message) => {
      self.get_result_server.discard_pending_payload_header(identity)
      return Err(message)
    }
  }
  Ok(Some((goal_id, identity)))
}

///|
/// Answer a GetResult request with a status byte and a typed result value.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] RosActionServer::respond_get_result(
  self : RosActionServer,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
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
  let identity = match sample_identity_from_request_token(request_token) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.get_result_server.respond(identity, payload)
}

///|
/// Answer a GetResult request with a status byte and raw generated result
/// bytes.
///
/// This is a low-level escape hatch; prefer `respond_get_result` with a
/// `RosActionType`.
pub async fn RosActionServer::respond_get_result_payload(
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
  let identity = match sample_identity_from_request_token(request_token) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.get_result_server.respond(identity, payload)
}

///|
/// Take one retained standard CancelGoal request, if available.
///
/// CancelGoal already uses the typed `action_msgs` request/response messages.
pub fn RosActionServer::take_cancel_goal_request(
  self : RosActionServer,
) -> Result[
  (@ros_types.RosCancelGoalRequest, @rmw.RequestToken)?,
  @errors.RosError,
] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let request = match self.cancel_goal_server.take_request() {
    Ok(Some(value)) => value
    Ok(None) => return Ok(None)
    Err(message) => return Err(message)
  }
  let (payload, identity, _) = request
  let cancel_request = match
    @ros_types.RosCancelGoalRequest::from_cdr_bytes(payload) {
    Ok(value) => value
    Err(message) => {
      self.cancel_goal_server.discard_pending_payload_header(identity)
      return Err(message)
    }
  }
  Ok(Some((cancel_request, request_token_from_sample_identity(identity))))
}

///|
/// Answer a CancelGoal request with the standard typed response message.
pub async fn RosActionServer::respond_cancel_goal(
  self : RosActionServer,
  request_token : @rmw.RequestToken,
  response : @ros_types.RosCancelGoalResponse,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let payload = match response.to_cdr_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let identity = match sample_identity_from_request_token(request_token) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.cancel_goal_server.respond(identity, payload)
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
  Ok(writer.to_bytes())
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
  Ok(writer.to_bytes())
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
    writer.to_bytes(),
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
  let payload = ros_action_feedback_payload(goal_id, feedback_writer.to_bytes()).unwrap()
  let reader = @cdr.Reader::from_bytes(payload).unwrap()
  assert_eq(reader.read_byte_array(16), Ok(goal_id))
  assert_eq(reader.read_u32(), Ok(2U))
  assert_true(
    ros_action_feedback_payload(
      Bytes::from_array([1]),
      feedback_writer.to_bytes(),
    )
    is Err(_),
  )
}

///|
/// The matching remote endpoints for one ROS 2 action server.
///
/// These are the client's endpoints seen from the server side: request
/// publications, response subscriptions, and the feedback/status
/// subscriptions.
priv struct RosActionServerEndpoints {
  send_goal_request_publication : @rtps_discovery.SedpEndpointData
  send_goal_response_subscription : @rtps_discovery.SedpEndpointData
  get_result_request_publication : @rtps_discovery.SedpEndpointData
  get_result_response_subscription : @rtps_discovery.SedpEndpointData
  cancel_goal_request_publication : @rtps_discovery.SedpEndpointData
  cancel_goal_response_subscription : @rtps_discovery.SedpEndpointData
  feedback_subscription : @rtps_discovery.SedpEndpointData
  status_subscription : @rtps_discovery.SedpEndpointData
}

///|
fn RosActionServerEndpoints::from_graph(
  graph : @rmw_dds.RosDiscoveryGraph,
  action : @ros_types.RosAction,
) -> RosActionServerEndpoints? {
  let endpoints = match
    find_action_endpoints(
      graph,
      action,
      Publication,
      Subscription,
      Subscription,
    ) {
    Some(value) => value
    None => return None
  }
  Some({
    send_goal_request_publication: endpoints.send_goal_request,
    send_goal_response_subscription: endpoints.send_goal_response,
    get_result_request_publication: endpoints.get_result_request,
    get_result_response_subscription: endpoints.get_result_response,
    cancel_goal_request_publication: endpoints.cancel_goal_request,
    cancel_goal_response_subscription: endpoints.cancel_goal_response,
    feedback_subscription: endpoints.feedback,
    status_subscription: endpoints.status,
  })
}

///|
/// Discover the service and topic endpoints for a ROS 2 action server within a bounded timeout.
async fn RosActionServerEndpoints::discover(
  participant : @rmw_dds.RosParticipant,
  action : @ros_types.RosAction,
  timeout_ms~ : Int32,
) -> Result[RosActionServerEndpoints, @errors.RosError] {
  let timeout_message = "timed out waiting for ROS action server endpoints after " +
    timeout_ms.to_string() +
    " ms"
  let graph = match
    participant.wait_for_discovery_until(
      fn(graph) {
        RosActionServerEndpoints::from_graph(graph, action) is Some(_)
      },
      timeout_ms,
      timeout_message,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match RosActionServerEndpoints::from_graph(graph, action) {
    Some(endpoints) => Ok(endpoints)
    None => Err(@errors.RosError::timeout(timeout_message))
  }
}

///|
/// Return the SendGoal request publication.
fn RosActionServerEndpoints::send_goal_request_publication(
  self : RosActionServerEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.send_goal_request_publication
}

///|
/// Return the SendGoal response subscription.
fn RosActionServerEndpoints::send_goal_response_subscription(
  self : RosActionServerEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.send_goal_response_subscription
}

///|
/// Return the GetResult request publication.
fn RosActionServerEndpoints::get_result_request_publication(
  self : RosActionServerEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.get_result_request_publication
}

///|
/// Return the GetResult response subscription.
fn RosActionServerEndpoints::get_result_response_subscription(
  self : RosActionServerEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.get_result_response_subscription
}

///|
/// Return the CancelGoal request publication.
fn RosActionServerEndpoints::cancel_goal_request_publication(
  self : RosActionServerEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.cancel_goal_request_publication
}

///|
/// Return the CancelGoal response subscription.
fn RosActionServerEndpoints::cancel_goal_response_subscription(
  self : RosActionServerEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.cancel_goal_response_subscription
}

///|
/// Return the feedback subscription.
fn RosActionServerEndpoints::feedback_subscription(
  self : RosActionServerEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.feedback_subscription
}

///|
/// Return the status subscription.
fn RosActionServerEndpoints::status_subscription(
  self : RosActionServerEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.status_subscription
}

///|
test "GetResult response aligns the result body after the status byte" {
  let result_writer = @cdr.Writer::new()
  result_writer.write_u32(3U)
  result_writer.write_i32(0)
  result_writer.write_i32(1)
  result_writer.write_i32(1)
  let payload = ros_action_get_result_response(4, result_writer.to_bytes()).unwrap()
  let reader = @cdr.Reader::from_bytes(payload).unwrap()
  assert_eq(reader.read_i8(), Ok(4))
  assert_eq(reader.read_u32(), Ok(3U))
  assert_eq(reader.read_i32(), Ok(0))
  assert_eq(reader.read_i32(), Ok(1))
  assert_eq(reader.read_i32(), Ok(1))
}
