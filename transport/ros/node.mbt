///|
/// A lightweight ROS node that groups topic entities and callbacks.
pub struct RosNode {
  priv middleware : RosMiddleware
  priv subscriptions : Array[RosNodeSubscriptionState]
  priv publishers : Array[RosNodePublisherEntry]
  priv timers : Array[RosNodeTimerState]
  priv service_clients : Array[RosServiceClient]
  priv service_servers : Array[RosServiceServer]
  priv action_clients : Array[RosActionClient]
  priv action_servers : Array[RosActionServer]
  priv parameter_clients : Array[RosParameterClient]
  priv pending_subscription_payloads : Array[RosNodeSubscriptionPayload]
  priv mut executor_attached : Bool
  priv mut closed : Bool
  priv mut next_timer_id : UInt64
  priv timer_changes : @aqueue.Queue[Unit]
  priv lock : @async.Mutex
}

///|
priv struct RosNodeSubscriptionState {
  topic : @ros_types.RosTopic
  reader_id : @rtps.EntityId
  qos : MiddlewareQos
  callback : async (Bytes) -> Result[Unit, @errors.RosError]
  mut readers : Array[RosNodeSubscriptionReader]
  mut active : Bool
}

///|
priv struct RosNodeSubscriptionReader {
  reader : MiddlewareReader
  route_id : UInt64
}

///|
priv struct RosNodeSubscriptionPayload {
  reader_id : @rtps.EntityId
  payload : Bytes
}

///|
priv struct RosNodePublisherEntry {
  writer_id : @rtps.EntityId
  publisher : MiddlewarePublisher
  mut active : Bool
}

///|
priv struct RosNodeTimerState {
  id : UInt64
  timer : @async.Timer
  callback : async () -> Result[Unit, @errors.RosError]
  mut active : Bool
  processed : @aqueue.Queue[Unit]
}

///|
/// A publisher returned by `RosNode::create_publisher`.
///
/// Use `cancel` to stop publishing and unregister the participant endpoint.
pub struct RosNodePublisher[T] {
  priv node : RosNode
  priv writer_id : @rtps.EntityId
  priv publisher : MiddlewarePublisher
  priv encoder : (T) -> Result[Bytes, @errors.RosError]
}

///|
/// A subscription returned by `RosNode::create_subscription`.
///
/// Use `cancel` to stop callbacks and unregister the participant endpoint.
pub struct RosSubscriptionHandle {
  priv node : RosNode
  priv reader_id : @rtps.EntityId
}

///|
/// A timer returned by `RosNode::create_timer`.
///
/// Use `cancel` to stop firing and remove the timer from the node.
pub struct RosTimerHandle {
  priv node : RosNode
  priv timer_id : UInt64
}

///|
/// This configures the ROS node identity and builtin ROS graph endpoints.
pub async fn RosNode::new(
  participant : RosParticipant,
  node_namespace : String,
  node_name : String,
) -> Result[RosNode, @errors.RosError] {
  let lock = @async.Mutex()
  let middleware = RosMiddleware::new(
    participant,
    RosEndpointDispatcher::new(),
    lock,
  )
  match middleware.set_node_identity(node_namespace, node_name) {
    Ok(_) => ()
    Err(message) => {
      middleware.close()
      return Err(message)
    }
  }
  match middleware.trigger_default_ros_discovery_info() {
    Ok(_) => ()
    Err(message) => {
      middleware.close()
      return Err(message)
    }
  }
  Ok({
    middleware,
    subscriptions: [],
    publishers: [],
    timers: [],
    service_clients: [],
    service_servers: [],
    action_clients: [],
    action_servers: [],
    parameter_clients: [],
    pending_subscription_payloads: [],
    executor_attached: false,
    closed: false,
    next_timer_id: 1UL,
    timer_changes: Queue(kind=DiscardLatest(1)),
    lock,
  })
}

///|
fn RosNode::next_entity_id(
  self : RosNode,
  kind : Byte,
) -> Result[@rtps.EntityId, @errors.RosError] {
  self.middleware.allocate_endpoint_id(kind)
}

///|
/// The encoder converts a message value to its serialized CDR payload.
/// Creation is transactional: any failure after participant registration
/// rolls back the local endpoint before returning the error.
pub async fn[T] RosNode::create_publisher(
  self : RosNode,
  topic : @ros_types.RosTopic,
  type_hash : String,
  encoder : (T) -> Result[Bytes, @errors.RosError],
  qos~ : @rtps.SedpQos = @rtps.SedpQos::reliable(),
) -> Result[RosNodePublisher[T], @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  let middleware_qos = MiddlewareQos::from_backend(qos)
  let writer_id = match self.next_entity_id(0x03) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let registration = match
    self.middleware.begin_publisher_registration(
      topic, type_hash, middleware_qos, writer_id,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for subscription in self.middleware.subscriptions_for_topic(topic) {
    if registration.publisher.matches(subscription) {
      match registration.publisher.add_subscription(subscription) {
        Ok(_) => ()
        Err(message) => {
          registration.publisher.stop_dispatch()
          registration.rollback(self.middleware)
          return Err(message)
        }
      }
    }
  }
  self.lock.acquire()
  if self.closed {
    self.lock.release()
    registration.publisher.stop_dispatch()
    registration.rollback(self.middleware)
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  registration.commit()
  let publisher = registration.publisher
  self.publishers.push({ writer_id, publisher, active: true, })
  self.lock.release()
  Ok({ node: self, writer_id, publisher, encoder, })
}

///|
/// Return whether this publisher is still active on its node.
pub fn[T] RosNodePublisher::is_active(self : RosNodePublisher[T]) -> Bool {
  !self.node.closed &&
  self.node.find_active_publisher(self.writer_id) is Some(_)
}

///|
fn[T] RosNodePublisher::ensure_active(
  self : RosNodePublisher[T],
) -> Result[Unit, @errors.RosError] {
  if self.node.closed {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  if self.node.find_active_publisher(self.writer_id) is None {
    return Err(
      @errors.RosError::invalid_state("the ROS publisher is not active"),
    )
  }
  Ok(())
}

///|
/// Cancel this publisher, stop further publishing, and unregister the
/// participant endpoint.
///
/// Cancellation is idempotent and safe after the node or executor has shut
/// down.
pub async fn[T] RosNodePublisher::cancel(
  self : RosNodePublisher[T],
) -> Result[Unit, @errors.RosError] {
  self.node.lock.acquire()
  let removed = self.node.deactivate_publisher(self.writer_id)
  self.node.lock.release()
  if !removed || self.node.closed {
    return Ok(())
  }
  match self.node.middleware.unregister_endpoint(self.writer_id) {
    Ok(_) => Ok(())
    Err(message) => {
      self.node.middleware.rollback_endpoint(self.writer_id)
      Err(message)
    }
  }
}

///|
/// Return the matched subscriber count, or zero when the publisher is inactive.
/// Discovery events are processed by the executor, so the count reaches its
/// final value only after the executor has delivered them.
pub fn[T] RosNodePublisher::subscriber_count(
  self : RosNodePublisher[T],
) -> Int32 {
  if !self.is_active() {
    return 0
  }
  self.publisher.subscriber_count()
}

///|
/// Reliable writers keep samples until a matching reader acknowledges them.
/// A zero count means the publisher is inactive or every sample is either
/// acknowledged or had no reliable reader to receive it.
pub fn[T] RosNodePublisher::pending_sample_count(
  self : RosNodePublisher[T],
) -> Int32 {
  if !self.is_active() {
    return 0
  }
  self.publisher.history_length()
}

///|
/// Serialize and publish one message. Inactive or closed publishers are
/// rejected with `InvalidState` before encoding or publishing.
pub async fn[T] RosNodePublisher::publish(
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
  self.node.lock.acquire()
  defer self.node.lock.release()
  if self.ensure_active() is Err(message) {
    return Err(message)
  }
  match self.publisher.publish(payload) {
    Ok(_) => self.publisher.send_heartbeat()
    Err(message) => Err(message)
  }
}

///|
/// Serialize and publish one message without sending an immediate heartbeat.
/// The executor's periodic heartbeat is sufficient for sustained streams.
/// Inactive or closed publishers are rejected with `InvalidState` before
/// encoding or publishing.
pub async fn[T] RosNodePublisher::publish_without_heartbeat(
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
  self.node.lock.acquire()
  defer self.node.lock.release()
  if self.ensure_active() is Err(message) {
    return Err(message)
  }
  self.publisher.publish(payload)
}

///|
fn RosNode::register_subscription_reader_route(
  self : RosNode,
  reader_id : @rtps.EntityId,
  reader : MiddlewareReader,
) -> UInt64 {
  let endpoint_guid = reader.endpoint_guid
  self.middleware.register_route(
    Reader,
    reader_id,
    endpoint_guid,
    async fn(message, source) {
      self.lock.acquire()
      defer self.lock.release()
      if self.closed {
        return Ok(())
      }
      if self.find_active_subscription(reader_id) is None {
        return Ok(())
      }
      let payloads = match reader.take_incoming({ message, source, }) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if self.pending_subscription_payloads.length() + payloads.length() >
        ROS_SUBSCRIPTION_QUEUE_CAPACITY {
        return Err(
          @errors.RosError::capacity_exceeded(
            "the ROS node subscription dispatch queue is full",
          ),
        )
      }
      for payload in payloads {
        self.pending_subscription_payloads.push({ reader_id, payload, })
      }
      Ok(())
    },
    fn() {  },
  )
}

///|
/// Decoder errors and callback errors propagate out of `Executor::spin`.
/// Creation is transactional: failures roll back the node subscription and
/// participant endpoint registration before returning the original error.
pub async fn[T] RosNode::create_subscription(
  self : RosNode,
  topic : @ros_types.RosTopic,
  type_hash : String,
  decoder : (Bytes) -> Result[T, @errors.RosError],
  callback : async (T) -> Result[Unit, @errors.RosError],
  qos~ : @rtps.SedpQos = @rtps.SedpQos::reliable(),
) -> Result[RosSubscriptionHandle, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  let middleware_qos = MiddlewareQos::from_backend(qos)
  if middleware_qos.is_transient_local() {
    return Err(
      @errors.RosError::unsupported(
        "only volatile durability is supported for user topics",
      ),
    )
  }
  let reader_id = match self.next_entity_id(0x04) {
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
  let endpoint_existed = self.middleware.has_local_endpoint(reader_id)
  match
    self.middleware.register_subscription(
      topic, type_hash, middleware_qos, reader_id,
    ) {
    Ok(_) => ()
    Err(message) => {
      if !endpoint_existed {
        self.middleware.rollback_endpoint(reader_id)
      }
      return Err(message)
    }
  }
  let readers : Array[RosNodeSubscriptionReader] = []
  for publication in self.middleware.publications_for_topic(topic) {
    if !middleware_matches_reader(topic, middleware_qos, publication) {
      continue
    }
    let reader = match
      self.middleware.create_reader(
        topic, reader_id, middleware_qos, publication,
      ) {
      Ok(value) => value
      Err(message) => {
        for entry in readers {
          self.middleware.unregister_route(entry.route_id)
        }
        if !endpoint_existed {
          self.middleware.rollback_endpoint(reader_id)
        }
        return Err(message)
      }
    }
    let route_id = self.register_subscription_reader_route(reader_id, reader)
    readers.push({ reader, route_id, })
  }
  self.lock.acquire()
  if self.closed {
    self.lock.release()
    for entry in readers {
      self.middleware.unregister_route(entry.route_id)
    }
    if !endpoint_existed {
      self.middleware.rollback_endpoint(reader_id)
    }
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  self.subscriptions.push({
    topic,
    reader_id,
    qos: middleware_qos,
    callback: message_callback,
    readers,
    active: true,
  })
  self.lock.release()
  Ok({ node: self, reader_id, })
}

///|
/// Return whether this subscription is still active on its node.
pub fn RosSubscriptionHandle::is_active(self : RosSubscriptionHandle) -> Bool {
  !self.node.closed &&
  self.node.find_active_subscription(self.reader_id) is Some(_)
}

///|
/// Cancel this subscription, stop further callbacks, and unregister the
/// participant endpoint.
///
/// Cancellation is idempotent and safe after the node or executor has shut
/// down.
pub async fn RosSubscriptionHandle::cancel(
  self : RosSubscriptionHandle,
) -> Result[Unit, @errors.RosError] {
  self.node.lock.acquire()
  let removed = self.node.deactivate_subscription(self.reader_id)
  self.node.lock.release()
  if !removed || self.node.closed {
    return Ok(())
  }
  match self.node.middleware.unregister_endpoint(self.reader_id) {
    Ok(_) => Ok(())
    Err(message) => {
      self.node.middleware.rollback_endpoint(self.reader_id)
      Err(message)
    }
  }
}

///|
fn RosNode::add_publication(
  self : RosNode,
  publication : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  for index in 0..<self.subscriptions.length() {
    let subscription = self.subscriptions[index]
    if !subscription.active {
      continue
    }
    if !middleware_matches_reader(
        subscription.topic,
        subscription.qos,
        publication,
      ) {
      continue
    }
    let endpoint_guid = publication.endpoint_guid()
    if subscription.readers.any(fn(entry) {
        entry.reader.endpoint_guid == endpoint_guid
      }) {
      continue
    }
    let reader = match
      self.middleware.create_reader(
        subscription.topic,
        subscription.reader_id,
        subscription.qos,
        publication,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let route_id = self.register_subscription_reader_route(
      subscription.reader_id,
      reader,
    )
    self.subscriptions[index].readers.push({ reader, route_id, })
  }
  Ok(())
}

///|
/// Timer callbacks return a `Result`; errors propagate out of `Executor::spin`.
pub fn RosNode::create_timer(
  self : RosNode,
  period_ms : Int32,
  callback : async () -> Result[Unit, @errors.RosError],
) -> Result[RosTimerHandle, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  if period_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument("a ROS timer period must be positive"),
    )
  }
  let timer_id = self.next_timer_id
  self.next_timer_id += 1UL
  self.timers.push({
    id: timer_id,
    timer: Timer(period_ms),
    callback,
    active: true,
    processed: Queue(kind=DiscardLatest(1)),
  })
  ignore(self.timer_changes.try_put(())) catch {
    _ => ()
  }
  Ok({ node: self, timer_id, })
}

///|
/// Return whether this timer is still active on its node.
pub fn RosTimerHandle::is_active(self : RosTimerHandle) -> Bool {
  !self.node.closed && self.node.has_active_timer(self.timer_id)
}

///|
/// Cancellation wakes any waiting executor task immediately, is idempotent,
/// and remains safe after the node or executor has shut down.
pub fn RosTimerHandle::cancel(
  self : RosTimerHandle,
) -> Result[Unit, @errors.RosError] {
  ignore(self.node.deactivate_timer(self.timer_id))
  Ok(())
}

///|
/// Send heartbeat announcements from all reliable publishers.
pub async fn RosNode::send_publisher_heartbeats(
  self : RosNode,
) -> Result[Unit, @errors.RosError] {
  self.lock.acquire()
  defer self.lock.release()
  if self.closed {
    return Ok(())
  }
  for entry in self.publishers {
    if self.closed {
      return Ok(())
    }
    if entry.publisher.send_heartbeat() is Err(message) {
      return Err(message)
    }
  }
  let service_servers = self.service_servers.copy()
  let action_servers = self.action_servers.copy()
  for server in service_servers {
    if self.closed {
      return Ok(())
    }
    if server.is_open() {
      if server.send_heartbeats() is Err(message) {
        return Err(message)
      }
    }
  }
  for server in action_servers {
    if self.closed {
      return Ok(())
    }
    if server.is_open() {
      if server.send_heartbeats() is Err(message) {
        return Err(message)
      }
    }
  }
  Ok(())
}

///|
/// Close the node and the participant owned by it.
///
/// Closing marks all node-owned handles closed and stops dispatch before the
/// participant sockets are closed. Caller-held handles remain safe to close
/// (idempotently returning `Ok`) and reject further operations with
/// `InvalidState`. The synchronous marking section contains no await points,
/// so it cannot interleave with the synchronous commit section of managed
/// factories; async factories recheck `closed` under the node lock.
pub fn RosNode::close(self : RosNode) -> Unit {
  self.mark_closed_locked()
  self.middleware.close()
}

///|
/// Dispose the node's endpoints and close its participant.
pub async fn RosNode::dispose_and_close(
  self : RosNode,
) -> Result[Unit, @errors.RosError] {
  self.mark_closed_locked()
  self.middleware.dispose_and_close()
}

///|
fn RosNode::mark_closed_locked(self : RosNode) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.cancel_all_timers()
  for subscription in self.subscriptions {
    subscription.active = false
    for entry in subscription.readers {
      self.middleware.unregister_route(entry.route_id)
    }
  }
  self.subscriptions.clear()
  for entry in self.publishers {
    entry.active = false
    entry.publisher.stop_dispatch()
  }
  self.publishers.clear()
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
  self.pending_subscription_payloads.clear()
  self.middleware.clear_routes()
}

///|
fn RosNode::find_active_subscription(
  self : RosNode,
  reader_id : @rtps.EntityId,
) -> RosNodeSubscriptionState? {
  match
    self.subscriptions.search_by(fn(subscription) {
      subscription.active && subscription.reader_id == reader_id
    }) {
    Some(index) => Some(self.subscriptions[index])
    None => None
  }
}

///|
fn RosNode::deactivate_subscription(
  self : RosNode,
  reader_id : @rtps.EntityId,
) -> Bool {
  match
    self.subscriptions.search_by(fn(subscription) {
      subscription.active && subscription.reader_id == reader_id
    }) {
    Some(index) => {
      let subscription = self.subscriptions[index]
      subscription.active = false
      for entry in subscription.readers {
        self.middleware.unregister_route(entry.route_id)
      }
      ignore(self.subscriptions.remove(index))
      true
    }
    None => false
  }
}

///|
fn RosNode::find_active_publisher(
  self : RosNode,
  writer_id : @rtps.EntityId,
) -> RosNodePublisherEntry? {
  match
    self.publishers.search_by(fn(entry) {
      entry.active && entry.writer_id == writer_id
    }) {
    Some(index) => Some(self.publishers[index])
    None => None
  }
}

///|
fn RosNode::deactivate_publisher(
  self : RosNode,
  writer_id : @rtps.EntityId,
) -> Bool {
  match
    self.publishers.search_by(fn(entry) {
      entry.active && entry.writer_id == writer_id
    }) {
    Some(index) => {
      let entry = self.publishers[index]
      entry.active = false
      entry.publisher.stop_dispatch()
      ignore(self.publishers.remove(index))
      true
    }
    None => false
  }
}

///|
fn RosNode::find_active_timer(
  self : RosNode,
  timer_id : UInt64,
) -> RosNodeTimerState? {
  match
    self.timers.search_by(fn(timer) { timer.active && timer.id == timer_id }) {
    Some(index) => Some(self.timers[index])
    None => None
  }
}

///|
fn RosNode::has_active_timer(self : RosNode, timer_id : UInt64) -> Bool {
  self.find_active_timer(timer_id) is Some(_)
}

///|
fn RosNode::deactivate_timer(self : RosNode, timer_id : UInt64) -> Bool {
  match
    self.timers.search_by(fn(timer) { timer.active && timer.id == timer_id }) {
    Some(index) => {
      let timer = self.timers[index]
      timer.active = false
      ignore(self.timers.remove(index))
      timer.timer.cancel()
      ignore(timer.processed.try_put(())) catch {
        _ => ()
      }
      ignore(self.timer_changes.try_put(())) catch {
        _ => ()
      }
      true
    }
    None => false
  }
}

///|
fn RosNode::cancel_all_timers(self : RosNode) -> Unit {
  let had_timers = self.timers.length() > 0
  for timer in self.timers {
    if timer.active {
      timer.active = false
      timer.timer.cancel()
      ignore(timer.processed.try_put(())) catch {
        _ => ()
      }
    }
  }
  self.timers.clear()
  if had_timers {
    ignore(self.timer_changes.try_put(())) catch {
      _ => ()
    }
  }
}

///|
priv enum RosExecutorPumpGateState {
  ReadyForNextRead
  AwaitingEventProcessing
}

///|
priv struct RosExecutorPumpGate {
  mut state : RosExecutorPumpGateState
  state_changed : @aqueue.Queue[RosExecutorPumpGateState]
}

///|
fn RosExecutorPumpGate::new() -> RosExecutorPumpGate {
  { state: ReadyForNextRead, state_changed: Queue(kind=DiscardLatest(1)), }
}

///|
async fn RosExecutorPumpGate::wait_for_read_turn(
  self : RosExecutorPumpGate,
) -> Unit {
  while self.state is AwaitingEventProcessing {
    ignore(self.state_changed.get())
  }
  self.state = AwaitingEventProcessing
}

///|
fn RosExecutorPumpGate::mark_event_processed(
  self : RosExecutorPumpGate,
) -> Unit {
  match self.state {
    AwaitingEventProcessing => {
      self.state = ReadyForNextRead
      ignore(self.state_changed.try_put(ReadyForNextRead)) catch {
        _ => ()
      }
    }
    ReadyForNextRead => ()
  }
}

///|
const ROS_EXECUTOR_EVENT_CAPACITY : Int32 = 1

///|
priv enum RosExecutorEvent {
  Discovery(Int32, MiddlewareDiscovery, RosExecutorPumpGate)
  Datagram(Int32, MiddlewareIncoming, RosExecutorPumpGate)
  Timer(Int32, UInt64)
  Failure(@errors.RosError)
  Shutdown
}

///|
priv enum RosTimerPumpSignal {
  Fired(UInt64)
  Removed
  TimersChanged
}

///|
async fn enqueue_executor_event(
  events : @aqueue.Queue[RosExecutorEvent],
  event : RosExecutorEvent,
) -> Unit {
  events.put(event)
}

///|
priv struct RosNodeExecutorInterface {
  node : RosNode
}

///|
fn RosNode::executor_interface(self : RosNode) -> RosNodeExecutorInterface {
  { node: self, }
}

///|
fn RosNodeExecutorInterface::participant_guid(
  self : RosNodeExecutorInterface,
) -> @rtps.Guid {
  self.node.middleware.participant_guid()
}

///|
fn RosNodeExecutorInterface::try_attach(
  self : RosNodeExecutorInterface,
) -> Bool {
  if self.node.executor_attached || self.node.closed {
    return false
  }
  self.node.executor_attached = true
  true
}

///|
fn RosNodeExecutorInterface::is_closed(self : RosNodeExecutorInterface) -> Bool {
  self.node.closed
}

///|
fn RosNodeExecutorInterface::detach(self : RosNodeExecutorInterface) -> Unit {
  self.node.executor_attached = false
}

///|
async fn RosNodeExecutorInterface::announce_spdp_forever(
  self : RosNodeExecutorInterface,
  period_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  self.node.middleware.announce_spdp_forever(period_ms)
}

///|
fn RosNodeExecutorInterface::begin_discovery_pump(
  self : RosNodeExecutorInterface,
) -> Unit {
  self.node.middleware.begin_external_discovery_pump()
  self.node.middleware.begin_external_user_pump()
}

///|
fn RosNodeExecutorInterface::end_discovery_pump(
  self : RosNodeExecutorInterface,
) -> Unit {
  self.node.middleware.end_external_user_pump()
  self.node.middleware.end_external_discovery_pump()
}

///|
async fn RosNodeExecutorInterface::send_heartbeats(
  self : RosNodeExecutorInterface,
) -> Result[Unit, @errors.RosError] {
  match self.node.middleware.send_discovery_heartbeats() {
    Ok(_) => self.node.send_publisher_heartbeats()
    Err(message) => Err(message)
  }
}

///|
async fn RosNodeExecutorInterface::receive_discovery(
  self : RosNodeExecutorInterface,
) -> Result[MiddlewareDiscovery, @errors.RosError] {
  self.node.middleware.receive_discovery_once()
}

///|
async fn RosNodeExecutorInterface::receive_datagram(
  self : RosNodeExecutorInterface,
) -> Result[MiddlewareIncoming, @errors.RosError] {
  self.node.middleware.wait_datagram()
}

///|
async fn RosNodeExecutorInterface::pump_discovery(
  self : RosNodeExecutorInterface,
  node_index : Int32,
  events : @aqueue.Queue[RosExecutorEvent],
) -> Unit {
  let gate = RosExecutorPumpGate::new()
  while true {
    gate.wait_for_read_turn()
    match self.receive_discovery() {
      Ok(event) =>
        enqueue_executor_event(events, Discovery(node_index, event, gate))
      Err(message) => {
        enqueue_executor_event(events, Failure(message))
        return
      }
    }
  }
}

///|
async fn RosNodeExecutorInterface::pump_datagrams(
  self : RosNodeExecutorInterface,
  node_index : Int32,
  events : @aqueue.Queue[RosExecutorEvent],
) -> Unit {
  let gate = RosExecutorPumpGate::new()
  while true {
    gate.wait_for_read_turn()
    match self.receive_datagram() {
      Ok(incoming) =>
        enqueue_executor_event(events, Datagram(node_index, incoming, gate))
      Err(message) => {
        enqueue_executor_event(events, Failure(message))
        return
      }
    }
  }
}

///|
async fn RosNodeExecutorInterface::run_timer_pump(
  self : RosNodeExecutorInterface,
  node_index : Int32,
  events : @aqueue.Queue[RosExecutorEvent],
) -> Unit {
  while true {
    let waits : Array[async () -> RosTimerPumpSignal] = []
    for index in 0..<self.node.timers.length() {
      let timer = self.node.timers[index]
      if timer.active {
        waits.push(async fn() {
          let active = try {
            timer.timer.wait()
            timer.active
          } catch {
            _ => false
          }
          if active {
            Fired(timer.id)
          } else {
            Removed
          }
        })
      }
    }
    let changes = self.node.timer_changes
    waits.push(async fn() {
      changes.get()
      TimersChanged
    })
    match @async.any(waits) {
      Fired(timer_id) => {
        let timer = match self.node.find_active_timer(timer_id) {
          Some(value) => value
          None => continue
        }
        enqueue_executor_event(events, Timer(node_index, timer_id))
        timer.processed.get()
      }
      Removed | TimersChanged => ()
    }
  }
}

///|
async fn RosNodeExecutorInterface::run_timer(
  self : RosNodeExecutorInterface,
  timer_id : UInt64,
) -> Result[Unit, @errors.RosError] {
  let timer = match self.node.find_active_timer(timer_id) {
    Some(value) => value
    None => return Ok(())
  }
  match (timer.callback)() {
    Ok(_) => {
      if timer.active && self.node.has_active_timer(timer_id) {
        timer.timer.refresh()
        ignore(timer.processed.try_put(())) catch {
          _ => ()
        }
      }
      Ok(())
    }
    Err(message) => Err(message)
  }
}

///|
async fn RosNodeExecutorInterface::handle_discovery_event(
  self : RosNodeExecutorInterface,
  event : MiddlewareDiscovery,
) -> Result[Unit, @errors.RosError] {
  self.node.lock.acquire()
  defer self.node.lock.release()
  self.node.handle_discovery_event(event.event)
}

///|
async fn RosNodeExecutorInterface::handle_message(
  self : RosNodeExecutorInterface,
  incoming : MiddlewareIncoming,
) -> Result[Unit, @errors.RosError] {
  self.node.handle_message(incoming)
}

///|
/// Drive ROS node discovery, best-effort topic traffic, timers, and callbacks.
pub struct Executor {
  priv nodes : Array[RosNodeExecutorInterface]
  priv shutdown_queue : @aqueue.Queue[Unit]
  priv mut running : Bool
  priv mut shutdown_requested : Bool
}

///|
/// Create an executor with no nodes attached.
pub fn Executor::new() -> Executor {
  {
    nodes: [],
    shutdown_queue: Queue(kind=Unbounded),
    running: false,
    shutdown_requested: false,
  }
}

///|
/// Add a node before spinning the executor.
pub fn Executor::add_node(
  self : Executor,
  node : RosNode,
) -> Result[Unit, @errors.RosError] {
  if self.running {
    return Err(
      @errors.RosError::invalid_state(
        "cannot add a ROS node while the executor is spinning",
      ),
    )
  }
  if self.shutdown_requested {
    return Err(
      @errors.RosError::invalid_state(
        "cannot add a ROS node after the executor was shut down",
      ),
    )
  }
  let node_interface = node.executor_interface()
  if node_interface.is_closed() {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  if self.nodes.any(fn(existing) {
      existing.participant_guid() == node_interface.participant_guid()
    }) {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS node is already attached to this executor",
      ),
    )
  }
  if !node_interface.try_attach() {
    return Err(
      @errors.RosError::invalid_state(
        "a ROS node can only belong to one executor",
      ),
    )
  }
  self.nodes.push(node_interface)
  Ok(())
}

///|
/// Return whether this executor is currently spinning.
pub fn Executor::is_running(self : Executor) -> Bool {
  self.running
}

///|
/// Request a running executor to stop.
pub fn Executor::shutdown(self : Executor) -> Unit {
  if self.shutdown_requested {
    return
  }
  self.shutdown_requested = true
  if !self.running {
    self.release_nodes()
  }
  ignore(self.shutdown_queue.try_put(())) catch {
    _ => ()
  }
}

///|
/// Release all nodes owned by this executor: detach each so it can be added to
/// another executor, and clear the membership list so a later spin cannot
/// double-pump nodes that moved elsewhere.
fn Executor::release_nodes(self : Executor) -> Unit {
  for node in self.nodes {
    node.detach()
  }
  self.nodes.clear()
}

///|
/// Wait for input and execute callbacks until shutdown is requested.
pub async fn Executor::spin(self : Executor) -> Result[Unit, @errors.RosError] {
  if self.running {
    return Err(
      @errors.RosError::invalid_state("the ROS executor is already spinning"),
    )
  }
  if self.shutdown_requested {
    return Ok(())
  }
  if self.nodes.length() == 0 {
    return Err(
      @errors.RosError::invalid_state(
        "cannot spin an executor with no ROS nodes",
      ),
    )
  }
  self.running = true
  for node in self.nodes {
    node.begin_discovery_pump()
  }
  defer {
    for node in self.nodes {
      node.end_discovery_pump()
    }
    self.running = false
    self.release_nodes()
  }
  let result = @async.handle_cancellation(async fn() {
    let mut result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      let events : @aqueue.Queue[RosExecutorEvent] = Queue(
        kind=Blocking(ROS_EXECUTOR_EVENT_CAPACITY),
      )
      group.spawn_bg(no_wait=true) <| () => {
        self.shutdown_queue.get()
        enqueue_executor_event(events, Shutdown)
      }
      for node_index in 0..<self.nodes.length() {
        let node = self.nodes[node_index]
        group.spawn_bg(no_wait=true) <| () => {
          match node.announce_spdp_forever(1000) {
            Ok(_) => ()
            Err(message) => enqueue_executor_event(events, Failure(message))
          }
        }
        group.spawn_bg(no_wait=true) <| () => {
          let heartbeat_timer = @async.Timer(1000)
          while !self.shutdown_requested {
            heartbeat_timer.wait()
            heartbeat_timer.refresh()
            match node.send_heartbeats() {
              Ok(_) => ()
              Err(message) => {
                enqueue_executor_event(events, Failure(message))
                return
              }
            }
          }
        }
        group.spawn_bg(no_wait=true) <| () => {
          node.pump_discovery(node_index, events)
        }
        group.spawn_bg(no_wait=true) <| () => {
          node.pump_datagrams(node_index, events)
        }
        group.spawn_bg(no_wait=true) <| () => {
          node.run_timer_pump(node_index, events)
        }
      }
      result = self.spin_loop(events)
    }
    result
  }) catch {
    Failure(message) =>
      return Err(
        @errors.RosError::invalid_state(
          "unexpected ROS executor failure: " + message,
        ),
      )
    error =>
      return Err(
        @errors.RosError::invalid_state(
          "unexpected ROS executor failure: " + @debug.to_string(error),
        ),
      )
  }
  match result {
    Some(value) => value
    None => Ok(())
  }
}

///|
async fn Executor::spin_loop(
  self : Executor,
  events : @aqueue.Queue[RosExecutorEvent],
) -> Result[Unit, @errors.RosError] {
  while !self.shutdown_requested {
    let event = events.get()
    match event {
      Shutdown => return Ok(())
      Failure(message) => return Err(message)
      Discovery(node_index, discovery, gate) =>
        match self.nodes[node_index].handle_discovery_event(discovery) {
          Ok(_) => gate.mark_event_processed()
          Err(message) => return Err(message)
        }
      Datagram(node_index, incoming, gate) =>
        match self.nodes[node_index].handle_message(incoming) {
          Ok(_) => gate.mark_event_processed()
          Err(message) => return Err(message)
        }
      Timer(node_index, timer_id) =>
        match self.nodes[node_index].run_timer(timer_id) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
    }
  }
  Ok(())
}

///|
fn RosNode::handle_discovery_event(
  self : RosNode,
  event : @rtps.DiscoveryEvent,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  match event {
    Publication(publication) => self.add_publication(publication)
    Subscription(subscription) => {
      for entry in self.publishers {
        if entry.publisher.matches(subscription) {
          if entry.publisher.add_subscription(subscription) is Err(message) {
            return Err(message)
          }
        }
      }
      Ok(())
    }
    EndpointRemoved(kind, endpoint_guid) => {
      match kind {
        Publication =>
          for index in 0..<self.subscriptions.length() {
            let retained : Array[RosNodeSubscriptionReader] = []
            for entry in self.subscriptions[index].readers {
              if entry.reader.endpoint_guid != endpoint_guid {
                retained.push(entry)
              } else {
                self.middleware.unregister_route(entry.route_id)
              }
            }
            self.subscriptions[index].readers = retained
          }
        Subscription =>
          for entry in self.publishers {
            entry.publisher.remove_subscription(endpoint_guid)
          }
      }
      Ok(())
    }
    ParticipantRemoved(participant_guid) => {
      let prefix = participant_guid.prefix()
      for index in 0..<self.subscriptions.length() {
        let retained : Array[RosNodeSubscriptionReader] = []
        for entry in self.subscriptions[index].readers {
          if entry.reader.endpoint_guid.prefix() != prefix {
            retained.push(entry)
          } else {
            self.middleware.unregister_route(entry.route_id)
          }
        }
        self.subscriptions[index].readers = retained
      }
      for entry in self.publishers {
        entry.publisher.remove_subscriptions_from_participant(prefix)
      }
      Ok(())
    }
    Participant(_) => Ok(())
  }
}

///|
/// Dispatch one received datagram through the node's route registry, then run
/// queued subscription callbacks sequentially on the executor loop.
async fn RosNode::handle_message(
  self : RosNode,
  incoming : MiddlewareIncoming,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.lock.acquire()
  if self.closed {
    self.lock.release()
    return Ok(())
  }
  self.pending_subscription_payloads.clear()
  self.lock.release()
  match self.middleware.dispatch_incoming(incoming) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  self.lock.acquire()
  let pending = self.pending_subscription_payloads.copy()
  self.pending_subscription_payloads.clear()
  self.lock.release()
  for item in pending {
    if self.closed {
      return Ok(())
    }
    let callback = match self.find_active_subscription(item.reader_id) {
      Some(subscription) => subscription.callback
      None => continue
    }
    match callback(item.payload) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  Ok(())
}
