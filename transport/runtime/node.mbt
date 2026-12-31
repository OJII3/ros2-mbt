///|
/// The participant driver is not started here; `Executor::spin` starts it, or
/// `spawn_node_driver` can start it directly without an executor.
pub struct RosNode {
  priv participant : @dds_runtime.DdsParticipant
  priv publishers : Array[RosNodePublisherState]
  priv subscriptions : Array[RosNodeSubscriptionState]
  priv timers : Array[RosNodeTimerState]
  priv service_clients : Array[RosServiceClient]
  priv service_servers : Array[RosServiceServer]
  priv action_clients : Array[RosActionClient]
  priv action_servers : Array[RosActionServer]
  priv parameter_clients : Array[RosParameterClient]
  priv mut executor_attached : Bool
  priv mut closed : Bool
  priv timer_changes : @dds_runtime.ChangeSignal
}

///|
priv struct RosNodePublisherState {
  handle : @dds_runtime.PublisherHandle
}

///|
priv struct RosNodeSubscriptionState {
  handle : @dds_runtime.SubscriptionHandle
  callback : async (Bytes) -> Result[Unit, @errors.RosError]
  mut active : Bool
  mut direct_take : Bool
}

///|
priv struct RosNodeTimerState {
  period_ms : Int32
  mut next_deadline_ms : Int64
  callback : async () -> Result[Unit, @errors.RosError]
  mut active : Bool
}

///|
pub struct RosNodePublisher[T] {
  priv node : RosNode
  priv state : RosNodePublisherState
  priv encoder : (T) -> Result[Bytes, @errors.RosError]
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : @rmw.Qos
}

///|
/// Subscription callbacks are invoked sequentially by `Executor::spin` from
/// the runtime subscription queue. Once `take` is used on a handle, the
/// executor stops draining that handle through its callback so direct takes
/// are not stolen.
pub struct RosSubscriptionHandle {
  priv node : RosNode
  priv state : RosNodeSubscriptionState
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : @rmw.Qos
}

///|
/// Timer deadlines are managed by `Executor::spin`; cancelling a timer wakes
/// the executor loop.
pub struct RosTimerHandle {
  priv node : RosNode
  priv state : RosNodeTimerState
}

///|
fn RosNode::from_participant(
  participant : @dds_runtime.DdsParticipant,
) -> RosNode {
  {
    participant,
    publishers: [],
    subscriptions: [],
    timers: [],
    service_clients: [],
    service_servers: [],
    action_clients: [],
    action_servers: [],
    parameter_clients: [],
    executor_attached: false,
    closed: false,
    timer_changes: @dds_runtime.ChangeSignal::new(),
  }
}

///|
fn RosNode::ensure_open(self : RosNode) -> Result[Unit, @errors.RosError] {
  if self.closed {
    Err(@errors.RosError::invalid_state("the ROS node is closed"))
  } else {
    Ok(())
  }
}

///|
pub fn RosNode::graph(self : RosNode) -> @rmw.Graph {
  self.participant.graph()
}

///|
/// This drives endpoint discovery, outgoing datagrams, and incoming samples
/// without attaching the node to an `Executor`. It is a no-op when the node is
/// closed or its participant driver is already spawned or running; a stopped
/// driver can be spawned again.
pub fn spawn_node_driver(node : RosNode, group : @async.TaskGroup) -> Unit {
  if node.closed {
    return
  }
  node.participant.spawn_driver(group)
}

///|
/// Take buffered endpoint and participant errors from the node's runtime
/// participant, oldest first. Errors that name an endpoint carry its core
/// entity id; an id of 0 denotes a participant-level failure.
pub fn take_node_endpoint_errors(
  node : RosNode,
) -> Array[@dds_runtime.EndpointErrorInfo] {
  node.participant.take_endpoint_errors()
}

///|
pub fn[T] RosNode::create_publisher(
  self : RosNode,
  topic : @ros_endpoints.RosTopic,
  type_hash : String,
  encoder : (T) -> Result[Bytes, @errors.RosError],
  qos~ : @rmw.Qos = @rmw.Qos::reliable(),
) -> Result[RosNodePublisher[T], @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let options = @rmw.PublisherOptions::new(
    topic.ros_name(),
    topic.type_identity().to_type_path(),
    type_hash,
    qos,
  )
  let handle = match self.participant.create_publisher(options) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let state = RosNodePublisherState::{ handle, }
  self.publishers.push(state)
  Ok({
    node: self,
    state,
    encoder,
    topic_name: topic.ros_name(),
    type_name: topic.type_identity().to_type_path(),
    type_hash,
    qos,
  })
}

///|
pub fn[T] RosNodePublisher::is_active(self : RosNodePublisher[T]) -> Bool {
  !self.node.closed && self.state.handle.is_active()
}

///|
fn[T] RosNodePublisher::ensure_active(
  self : RosNodePublisher[T],
) -> Result[Unit, @errors.RosError] {
  if self.node.closed {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  if !self.state.handle.is_active() {
    return Err(
      @errors.RosError::invalid_state("the ROS publisher is not active"),
    )
  }
  Ok(())
}

///|
pub fn[T] RosNodePublisher::topic_name(self : RosNodePublisher[T]) -> String {
  self.topic_name
}

///|
pub fn[T] RosNodePublisher::type_name(self : RosNodePublisher[T]) -> String {
  self.type_name
}

///|
pub fn[T] RosNodePublisher::type_hash(self : RosNodePublisher[T]) -> String {
  self.type_hash
}

///|
pub fn[T] RosNodePublisher::qos(self : RosNodePublisher[T]) -> @rmw.Qos {
  self.qos
}

///|
/// Cancel this publisher and unregister its endpoint. Idempotent.
pub fn[T] RosNodePublisher::cancel(
  self : RosNodePublisher[T],
) -> Result[Unit, @errors.RosError] {
  self.node.remove_publisher_state(self.state)
  self.state.handle.close()
}

///|
/// Return the matched subscriber count, or zero when the publisher is
/// inactive.
pub fn[T] RosNodePublisher::subscriber_count(
  self : RosNodePublisher[T],
) -> Result[Int32, @errors.RosError] {
  if !self.is_active() {
    return Ok(0)
  }
  match self.state.handle.subscriber_count() {
    Ok(count) => Ok(count)
    Err(message) => Err(message)
  }
}

///|
/// Return the retained reliable history length, or zero when the publisher is
/// inactive.
pub fn[T] RosNodePublisher::pending_sample_count(
  self : RosNodePublisher[T],
) -> Result[Int32, @errors.RosError] {
  if !self.is_active() {
    return Ok(0)
  }
  match self.state.handle.history_length() {
    Ok(count) => Ok(count)
    Err(message) => Err(message)
  }
}

///|
pub fn[T] RosNodePublisher::publish(
  self : RosNodePublisher[T],
  message : T,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_active() is Err(message) {
    return Err(message)
  }
  let payload = match (self.encoder)(message) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if self.ensure_active() is Err(message) {
    return Err(message)
  }
  self.state.handle.publish(payload.exact_view())
}

///|
/// Publish a serialized payload view directly, bypassing the message encoder.
/// The view is not copied and its backing bytes may be retained by the
/// publisher, so pass an exact view; a subview may keep the entire backing
/// buffer alive.
pub fn[T] RosNodePublisher::publish_view(
  self : RosNodePublisher[T],
  payload : BytesView,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_active() is Err(message) {
    return Err(message)
  }
  self.state.handle.publish(payload)
}

///|
/// Create a subscription whose callback is driven by `Executor::spin`.
pub fn[T] RosNode::create_subscription(
  self : RosNode,
  topic : @ros_endpoints.RosTopic,
  type_hash : String,
  decoder : (Bytes) -> Result[T, @errors.RosError],
  callback : async (T) -> Result[Unit, @errors.RosError],
  qos~ : @rmw.Qos = @rmw.Qos::reliable(),
) -> Result[RosSubscriptionHandle, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let options = @rmw.SubscriptionOptions::new(
    topic.ros_name(),
    topic.type_identity().to_type_path(),
    type_hash,
    qos,
  )
  let handle = match self.participant.create_subscription(options) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message_callback : async (Bytes) -> Result[Unit, @errors.RosError] = async fn(
    payload,
  ) {
    let message = match decoder(payload) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    callback(message)
  }
  let state = RosNodeSubscriptionState::{
    handle,
    callback: message_callback,
    active: true,
    direct_take: false,
  }
  self.subscriptions.push(state)
  Ok({
    node: self,
    state,
    topic_name: topic.ros_name(),
    type_name: topic.type_identity().to_type_path(),
    type_hash,
    qos,
  })
}

///|
pub fn RosSubscriptionHandle::is_active(self : RosSubscriptionHandle) -> Bool {
  !self.node.closed && self.state.active && self.state.handle.is_active()
}

///|
pub fn RosSubscriptionHandle::topic_name(
  self : RosSubscriptionHandle,
) -> String {
  self.topic_name
}

///|
pub fn RosSubscriptionHandle::type_name(self : RosSubscriptionHandle) -> String {
  self.type_name
}

///|
pub fn RosSubscriptionHandle::type_hash(self : RosSubscriptionHandle) -> String {
  self.type_hash
}

///|
pub fn RosSubscriptionHandle::qos(self : RosSubscriptionHandle) -> @rmw.Qos {
  self.qos
}

///|
/// Cancel this subscription, stop further callbacks, and unregister its
/// endpoint. Idempotent; wakes a blocked `take`. The handle keeps its state, so
/// `is_active` reports false and `take` fails with `InvalidState` after
/// cancellation.
pub fn RosSubscriptionHandle::cancel(
  self : RosSubscriptionHandle,
) -> Result[Unit, @errors.RosError] {
  if !self.state.active {
    return Ok(())
  }
  self.state.active = false
  self.node.remove_subscription_state(self.state)
  self.node.timer_changes.notify()
  self.state.handle.close()
}

///|
pub async fn RosSubscriptionHandle::take(
  self : RosSubscriptionHandle,
) -> Result[Bytes?, @errors.RosError] {
  self.state.direct_take = true
  self.node.timer_changes.notify()
  self.state.handle.take()
}

///|
/// Create a user timer whose callback is driven by `Executor::spin`.
pub fn RosNode::create_timer(
  self : RosNode,
  period_ms : Int32,
  callback : async () -> Result[Unit, @errors.RosError],
) -> Result[RosTimerHandle, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if period_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument("a ROS timer period must be positive"),
    )
  }
  let state = RosNodeTimerState::{
    period_ms,
    next_deadline_ms: @async.now() + period_ms.to_int64(),
    callback,
    active: true,
  }
  self.timers.push(state)
  self.timer_changes.notify()
  Ok({ node: self, state, })
}

///|
pub fn RosTimerHandle::is_active(self : RosTimerHandle) -> Bool {
  !self.node.closed && self.state.active
}

///|
/// Cancel this timer. Idempotent; wakes a waiting executor loop.
pub fn RosTimerHandle::cancel(
  self : RosTimerHandle,
) -> Result[Unit, @errors.RosError] {
  if self.state.active {
    self.state.active = false
    self.node.remove_timer_state(self.state)
    self.node.timer_changes.notify()
  }
  Ok(())
}

///|
/// Idempotent. Closing marks all node-owned handles closed, cancels timers, and
/// wakes blocked `take`, service, and executor waits.
pub async fn RosNode::close(self : RosNode) -> Result[Unit, @errors.RosError] {
  self.mark_closed()
  self.participant.close()
}

///|
fn RosNode::remove_publisher_state(
  self : RosNode,
  state : RosNodePublisherState,
) -> Unit {
  let mut index = 0
  while index < self.publishers.length() {
    if physical_equal(self.publishers[index], state) {
      ignore(self.publishers.remove(index))
      return
    }
    index += 1
  }
}

///|
fn RosNode::remove_subscription_state(
  self : RosNode,
  state : RosNodeSubscriptionState,
) -> Unit {
  let mut index = 0
  while index < self.subscriptions.length() {
    if physical_equal(self.subscriptions[index], state) {
      ignore(self.subscriptions.remove(index))
      return
    }
    index += 1
  }
}

///|
fn RosNode::remove_timer_state(
  self : RosNode,
  state : RosNodeTimerState,
) -> Unit {
  let mut index = 0
  while index < self.timers.length() {
    if physical_equal(self.timers[index], state) {
      ignore(self.timers.remove(index))
      return
    }
    index += 1
  }
}

///|
fn RosNode::mark_closed(self : RosNode) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.timer_changes.close()
  for publisher in self.publishers {
    ignore(publisher.handle.close())
  }
  self.publishers.clear()
  for timer in self.timers {
    timer.active = false
  }
  self.timers.clear()
  for subscription in self.subscriptions {
    if subscription.active {
      subscription.active = false
      ignore(subscription.handle.close())
    }
  }
  self.subscriptions.clear()
  for client in self.service_clients {
    client.shutdown_with_node()
  }
  self.service_clients.clear()
  for server in self.service_servers {
    server.shutdown_with_node()
  }
  self.service_servers.clear()
  for client in self.action_clients {
    client.shutdown_with_node()
  }
  self.action_clients.clear()
  for server in self.action_servers {
    server.shutdown_with_node()
  }
  self.action_servers.clear()
  for client in self.parameter_clients {
    client.shutdown_with_node()
  }
  self.parameter_clients.clear()
}
