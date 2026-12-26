///|
/// A lightweight ROS node backed by one async DDS runtime participant.
///
/// The participant owns the DDSI sockets and core state; the node owns the
/// subscription callbacks, user timers, and the service, action, and
/// parameter client/server wrappers created through it. The participant
/// driver is not started here; `Executor::spin` starts it, or
/// `spawn_node_driver` can start it directly without an executor.
pub struct RosNode {
  priv participant : @runtime.DdsParticipant
  priv subscriptions : Array[RosNodeSubscriptionState]
  priv timers : Array[RosNodeTimerState]
  priv service_clients : Array[RosServiceClient]
  priv service_servers : Array[RosServiceServer]
  priv action_clients : Array[RosActionClient]
  priv action_servers : Array[RosActionServer]
  priv parameter_clients : Array[RosParameterClient]
  priv mut executor_attached : Bool
  priv mut closed : Bool
  priv timer_changes : RosWakeSignal
}

///|
priv struct RosNodeSubscriptionState {
  handle : @runtime.SubscriptionHandle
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
/// A publisher returned by `RosNode::create_publisher`.
pub struct RosNodePublisher[T] {
  priv node : RosNode
  priv handle : @runtime.PublisherHandle
  priv encoder : (T) -> Result[Bytes, @errors.RosError]
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : @rmw.Qos
}

///|
/// A subscription returned by `RosNode::create_subscription`.
///
/// Subscription callbacks are invoked sequentially by `Executor::spin` from
/// the runtime subscription queue. `take` delegates to the runtime async
/// `take`; once `take` is used on a handle, the executor stops draining that
/// handle through its callback so direct takes are not stolen.
pub struct RosSubscriptionHandle {
  priv node : RosNode
  priv state : RosNodeSubscriptionState
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : @rmw.Qos
}

///|
/// A timer returned by `RosNode::create_timer`.
///
/// Timer deadlines are managed by `Executor::spin`; cancelling a timer wakes
/// the executor loop.
pub struct RosTimerHandle {
  priv node : RosNode
  priv state : RosNodeTimerState
}

///|
/// Build a node around an existing runtime participant.
fn RosNode::from_participant(participant : @runtime.DdsParticipant) -> RosNode {
  {
    participant,
    subscriptions: [],
    timers: [],
    service_clients: [],
    service_servers: [],
    action_clients: [],
    action_servers: [],
    parameter_clients: [],
    executor_attached: false,
    closed: false,
    timer_changes: RosWakeSignal::new(),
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
/// Return the RMW graph snapshot from the underlying runtime participant.
pub fn RosNode::graph(self : RosNode) -> @rmw.Graph {
  self.participant.graph()
}

///|
/// Spawn the node's runtime participant driver into `group`.
///
/// This drives endpoint discovery, outgoing datagrams, and incoming samples
/// without attaching the node to an `Executor`. It is a no-op when the node is
/// closed or its participant driver is already spawned or running; a stopped
/// driver can be spawned again.
///
/// This is a DDS-specific helper in `transport/ros`; the `transport` facade
/// does not re-export it. Use `Executor::spin` or attach the node to an
/// executor for the backend-neutral API.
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
///
/// This is a DDS-specific helper in `transport/ros`; the returned runtime
/// `EndpointErrorInfo` type is not part of the `transport` facade.
pub fn take_node_endpoint_errors(
  node : RosNode,
) -> Array[@runtime.EndpointErrorInfo] {
  node.participant.take_endpoint_errors()
}

///|
/// The encoder converts a message value to its serialized CDR payload.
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
  Ok({
    node: self,
    handle,
    encoder,
    topic_name: topic.ros_name(),
    type_name: topic.type_identity().to_type_path(),
    type_hash,
    qos,
  })
}

///|
/// Return whether this publisher is still usable.
pub fn[T] RosNodePublisher::is_active(self : RosNodePublisher[T]) -> Bool {
  !self.node.closed && self.handle.is_active()
}

///|
fn[T] RosNodePublisher::ensure_active(
  self : RosNodePublisher[T],
) -> Result[Unit, @errors.RosError] {
  if self.node.closed {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  if !self.handle.is_active() {
    return Err(
      @errors.RosError::invalid_state("the ROS publisher is not active"),
    )
  }
  Ok(())
}

///|
/// Return the publisher topic name.
pub fn[T] RosNodePublisher::topic_name(self : RosNodePublisher[T]) -> String {
  self.topic_name
}

///|
/// Return the publisher type name.
pub fn[T] RosNodePublisher::type_name(self : RosNodePublisher[T]) -> String {
  self.type_name
}

///|
/// Return the publisher type hash.
pub fn[T] RosNodePublisher::type_hash(self : RosNodePublisher[T]) -> String {
  self.type_hash
}

///|
/// Return the publisher QoS profile.
pub fn[T] RosNodePublisher::qos(self : RosNodePublisher[T]) -> @rmw.Qos {
  self.qos
}

///|
/// Cancel this publisher and unregister its endpoint. Idempotent.
pub fn[T] RosNodePublisher::cancel(
  self : RosNodePublisher[T],
) -> Result[Unit, @errors.RosError] {
  self.handle.close()
}

///|
/// Return the matched subscriber count, or zero when the publisher is
/// inactive.
pub fn[T] RosNodePublisher::subscriber_count(
  self : RosNodePublisher[T],
) -> Int32 {
  if !self.is_active() {
    return 0
  }
  match self.handle.subscriber_count() {
    Ok(count) => count
    Err(_) => 0
  }
}

///|
/// Return the retained reliable history length, or zero when the publisher is
/// inactive.
pub fn[T] RosNodePublisher::pending_sample_count(
  self : RosNodePublisher[T],
) -> Int32 {
  if !self.is_active() {
    return 0
  }
  match self.handle.history_length() {
    Ok(count) => count
    Err(_) => 0
  }
}

///|
/// Serialize and publish one message.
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
  self.handle.publish(payload)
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
/// Return whether this subscription is still usable.
pub fn RosSubscriptionHandle::is_active(self : RosSubscriptionHandle) -> Bool {
  !self.node.closed && self.state.active && self.state.handle.is_active()
}

///|
/// Return the subscription topic name.
pub fn RosSubscriptionHandle::topic_name(
  self : RosSubscriptionHandle,
) -> String {
  self.topic_name
}

///|
/// Return the subscription type name.
pub fn RosSubscriptionHandle::type_name(self : RosSubscriptionHandle) -> String {
  self.type_name
}

///|
/// Return the subscription type hash.
pub fn RosSubscriptionHandle::type_hash(self : RosSubscriptionHandle) -> String {
  self.type_hash
}

///|
/// Return the subscription QoS profile.
pub fn RosSubscriptionHandle::qos(self : RosSubscriptionHandle) -> @rmw.Qos {
  self.qos
}

///|
/// Cancel this subscription, stop further callbacks, and unregister its
/// endpoint. Idempotent; wakes a blocked `take`.
pub fn RosSubscriptionHandle::cancel(
  self : RosSubscriptionHandle,
) -> Result[Unit, @errors.RosError] {
  if !self.state.active {
    return Ok(())
  }
  self.state.active = false
  self.node.timer_changes.notify()
  self.state.handle.close()
}

///|
/// Wait for the next sample directly from the runtime subscription queue.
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
/// Return whether this timer is still active on its node.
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
    self.node.timer_changes.notify()
  }
  Ok(())
}

///|
/// Close the node and its runtime participant. Idempotent.
///
/// Closing marks all node-owned handles closed, cancels timers, and wakes
/// blocked `take`, service, and executor waits before delegating to the
/// runtime participant.
pub async fn RosNode::close(self : RosNode) -> Result[Unit, @errors.RosError] {
  self.mark_closed()
  self.participant.close()
}

///|
fn RosNode::mark_closed(self : RosNode) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.timer_changes.close()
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
