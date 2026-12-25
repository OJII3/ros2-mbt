///|
/// A lightweight ROS node that groups topic entities and callbacks.
pub struct RosNode {
  priv middleware : @rmw_dds.RosMiddleware
  priv subscriptions : Array[RosNodeSubscriptionState]
  priv publishers : Array[RosNodePublisherEntry]
  priv timers : Array[RosNodeTimerState]
  priv service_clients : Array[@rmw_dds.DdsServiceClient]
  priv service_servers : Array[@rmw_dds.DdsServiceServer]
  priv action_clients : Array[RosActionClient]
  priv action_servers : Array[RosActionServer]
  priv parameter_clients : Array[RosParameterClient]
  priv pending_subscription_payloads : Array[RosNodeSubscriptionPayload]
  priv mut executor_attached : Bool
  priv mut dispatch_callback_state : RosDispatchCallbackState
  priv mut closed : Bool
  priv mut next_timer_id : UInt64
  priv timer_changes : @aqueue.Queue[Unit]
  priv lock : @async.Mutex
}

///|
priv enum RosSubscriptionQueueOverflowPolicy {
  DropOldest
  DropNewest
}

///|
priv struct RosNodeSubscriptionState {
  topic : @ros_types.RosTopic
  reader_id : @rmw_dds.EntityId
  qos : @rmw_dds.MiddlewareQos
  queue_capacity : Int32
  overflow_policy : RosSubscriptionQueueOverflowPolicy
  callback : async (Bytes) -> Result[Unit, @errors.RosError]
  mut readers : Array[RosNodeSubscriptionReader]
  take_queue : RosSubscriptionTakeQueue
  mut active : Bool
}

///|
/// Bounded payload queue shared between a subscription's route callback and
/// `RosSubscriptionHandle::take`.
priv struct RosSubscriptionTakeQueue {
  queued : Array[Bytes]
  capacity : Int32
  overflow_policy : RosSubscriptionQueueOverflowPolicy
  signal : @rmw_dds.RosDispatchSignal
  mut closed : Bool
}

///|
priv enum RosSubscriptionPumpEvent {
  PumpReceived(@rmw_dds.MiddlewareIncoming)
  PumpClosed
  PumpBusy
  PumpFailed(@errors.RosError)
}

///|
/// Bounded wait used while another receiver drives the user socket on behalf
/// of an on-demand `take`.
const ROS_TAKE_PUMP_WAIT_SLICE_MS : Int32 = 10

///|
fn RosSubscriptionTakeQueue::new(
  capacity : Int32,
  overflow_policy : RosSubscriptionQueueOverflowPolicy,
) -> RosSubscriptionTakeQueue {
  {
    queued: [],
    capacity,
    overflow_policy,
    signal: @rmw_dds.RosDispatchSignal::new(),
    closed: false,
  }
}

///|
fn RosSubscriptionTakeQueue::push(
  self : RosSubscriptionTakeQueue,
  payload : Bytes,
) -> Unit {
  if self.closed || self.capacity <= 0 {
    return
  }
  match self.overflow_policy {
    DropOldest =>
      while self.queued.length() >= self.capacity {
        ignore(self.queued.remove(0))
      }
    DropNewest => if self.queued.length() >= self.capacity { return }
  }
  self.queued.push(payload)
  self.signal.notify()
}

///|
fn RosSubscriptionTakeQueue::close(self : RosSubscriptionTakeQueue) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.queued.clear()
  self.signal.close()
}

///|
/// Wait for one queued payload. Closing the subscription closes the signal, so
/// the wait wakes immediately instead of blocking forever.
///
/// `pump` is called whenever the queue is empty. It returns `Ok(true)` when it
/// owns wakeups (an on-demand participant pump that already waited for a
/// datagram), so the loop rechecks the queue instead of sleeping on the signal;
/// `Ok(false)` means an external pump owns dispatch and the loop waits for a
/// signal notification.
async fn RosSubscriptionTakeQueue::take(
  self : RosSubscriptionTakeQueue,
  is_active : () -> Bool,
  pump : async () -> Result[Bool, @errors.RosError],
) -> Result[Bytes, @errors.RosError] {
  while true {
    let version = self.signal.version
    if self.closed || !is_active() {
      return Err(
        @errors.RosError::invalid_state("the ROS subscription is closed"),
      )
    }
    if self.queued.length() > 0 {
      return Ok(self.queued.remove(0))
    }
    match pump() {
      Err(message) => return Err(message)
      Ok(true) => continue
      Ok(false) => ()
    }
    ignore(
      @async.with_timeout_opt(10, async fn() { self.signal.wait_after(version) }),
    )
  } nobreak {
    Err(@errors.RosError::invalid_state("the ROS subscription stopped"))
  }
}

///|
priv struct RosNodeSubscriptionReader {
  reader : @rmw_dds.MiddlewareReader
  route_id : UInt64
}

///|
priv struct RosNodeSubscriptionPayload {
  reader_id : @rmw_dds.EntityId
  payload : Bytes
}

///|
priv struct RosNodePublisherEntry {
  writer_id : @rmw_dds.EntityId
  publisher : @rmw_dds.MiddlewarePublisher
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
  priv writer_id : @rmw_dds.EntityId
  priv publisher : @rmw_dds.MiddlewarePublisher
  priv encoder : (T) -> Result[Bytes, @errors.RosError]
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : @rmw.Qos
}

///|
/// A subscription returned by `RosNode::create_subscription`.
///
/// Use `cancel` to stop callbacks and unregister the participant endpoint.
pub struct RosSubscriptionHandle {
  priv node : RosNode
  priv reader_id : @rmw_dds.EntityId
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : @rmw.Qos
  priv take_queue : RosSubscriptionTakeQueue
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
async fn RosNode::new(
  participant : @rmw_dds.RosParticipant,
  node_namespace : String,
  node_name : String,
) -> Result[RosNode, @errors.RosError] {
  let lock = @async.Mutex()
  let middleware = @rmw_dds.RosMiddleware::new(
    participant,
    @rmw_dds.RosEndpointDispatcher::new_buffering_unmatched(),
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
    dispatch_callback_state: RosDispatchCallbackState::new(),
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
) -> Result[@rmw_dds.EntityId, @errors.RosError] {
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
  qos~ : @rmw.Qos = @rmw.Qos::reliable(),
) -> Result[RosNodePublisher[T], @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  let middleware_qos = match @rmw_dds.validate_user_topic_qos(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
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
  Ok({
    node: self,
    writer_id,
    publisher,
    encoder,
    topic_name: topic.ros_name(),
    type_name: topic.type_identity().to_type_path(),
    type_hash,
    qos,
  })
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
/// down. A failed endpoint release remains owned and is retried by a later
/// `cancel` (or `@rmw.Publisher::close`) while the local endpoint is still
/// registered.
pub async fn[T] RosNodePublisher::cancel(
  self : RosNodePublisher[T],
) -> Result[Unit, @errors.RosError] {
  self.node.lock.acquire()
  ignore(self.node.deactivate_publisher(self.writer_id))
  self.node.lock.release()
  if self.node.closed {
    return Ok(())
  }
  release_endpoint_if_registered(self.node.middleware, self.writer_id)
}

///|
/// Unregister a local endpoint when it is still registered.
///
/// A failed release leaves the endpoint registered so a later close can retry;
/// an endpoint that another concurrent close already released is treated as
/// successfully closed.
async fn release_endpoint_if_registered(
  middleware : @rmw_dds.RosMiddleware,
  endpoint_id : @rmw_dds.EntityId,
) -> Result[Unit, @errors.RosError] {
  if !middleware.has_local_endpoint(endpoint_id) {
    return Ok(())
  }
  match middleware.unregister_endpoint(endpoint_id) {
    Ok(_) => Ok(())
    Err(message) =>
      if !middleware.has_local_endpoint(endpoint_id) {
        Ok(())
      } else {
        Err(message)
      }
  }
}

///|
/// Return the local entity ID used by this publisher as opaque bytes.
pub fn[T] RosNodePublisher::writer_id(self : RosNodePublisher[T]) -> Bytes {
  self.writer_id.to_bytes()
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
  match publish_bytes(self.publisher, payload) {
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
  publish_bytes(self.publisher, payload)
}

///|
/// Publish a serialized payload through the RMW-neutral `Publisher` contract.
async fn[P : @rmw.Publisher] publish_bytes(
  publisher : P,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  @rmw.Publisher::publish(publisher, payload)
}

///|
fn RosNode::pending_subscription_count(
  self : RosNode,
  reader_id : @rmw_dds.EntityId,
) -> Int32 {
  let mut count = 0
  for item in self.pending_subscription_payloads {
    if item.reader_id == reader_id {
      count += 1
    }
  }
  count
}

///|
fn RosNode::enqueue_pending_subscription_payload(
  self : RosNode,
  reader_id : @rmw_dds.EntityId,
  payload : Bytes,
  capacity : Int32,
  overflow_policy : RosSubscriptionQueueOverflowPolicy,
) -> Unit {
  if capacity <= 0 {
    return
  }
  match overflow_policy {
    DropOldest =>
      while self.pending_subscription_count(reader_id) >= capacity {
        let mut removed = false
        for index in 0..<self.pending_subscription_payloads.length() {
          if self.pending_subscription_payloads[index].reader_id == reader_id {
            ignore(self.pending_subscription_payloads.remove(index))
            removed = true
            break
          }
        }
        if !removed {
          break
        }
      }
    DropNewest =>
      if self.pending_subscription_count(reader_id) >= capacity {
        return
      }
  }
  self.pending_subscription_payloads.push({ reader_id, payload, })
}

///|
fn RosNode::register_subscription_reader_route(
  self : RosNode,
  reader_id : @rmw_dds.EntityId,
  reader : @rmw_dds.MiddlewareReader,
  queue_capacity : Int32,
  overflow_policy : RosSubscriptionQueueOverflowPolicy,
) -> UInt64 {
  let endpoint_guid = reader.endpoint_guid()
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
      let subscription = match self.find_active_subscription(reader_id) {
        Some(value) => value
        None => return Ok(())
      }
      let incoming = reader.incoming_sample_upper_bound(message)
      let payloads = match
        reader.take_incoming(@rmw_dds.MiddlewareIncoming::new(message, source)) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if incoming > 0 {
        for payload in payloads {
          self.enqueue_pending_subscription_payload(
            reader_id, payload, queue_capacity, overflow_policy,
          )
          subscription.take_queue.push(payload)
        }
      }
      Ok(())
    },
    fn() {  },
  )
}

///|
fn subscription_queue_policy(
  qos : @rmw.Qos,
) -> Result[(Int32, RosSubscriptionQueueOverflowPolicy), @errors.RosError] {
  if qos.history() == KeepLast {
    let depth = qos.depth()
    if depth <= 0 {
      return Err(
        @errors.RosError::invalid_argument(
          "ROS topic history depth must be positive",
        ),
      )
    }
    Ok((depth, DropOldest))
  } else if qos.history() == KeepAll {
    Ok((@rmw_dds.ROS_KEEP_ALL_SUBSCRIPTION_QUEUE_CAPACITY, DropNewest))
  } else {
    Err(@errors.RosError::invalid_argument("ROS topic history QoS is invalid"))
  }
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
  qos~ : @rmw.Qos = @rmw.Qos::reliable(),
) -> Result[RosSubscriptionHandle, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  let middleware_qos = match @rmw_dds.validate_user_topic_qos(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (queue_capacity, overflow_policy) = match subscription_queue_policy(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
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
    if !@rmw_dds.middleware_matches_reader(topic, middleware_qos, publication) {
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
    let route_id = self.register_subscription_reader_route(
      reader_id, reader, queue_capacity, overflow_policy,
    )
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
  let take_queue = RosSubscriptionTakeQueue::new(
    queue_capacity, overflow_policy,
  )
  self.subscriptions.push({
    topic,
    reader_id,
    qos: middleware_qos,
    queue_capacity,
    overflow_policy,
    callback: message_callback,
    readers,
    take_queue,
    active: true,
  })
  self.lock.release()
  Ok({
    node: self,
    reader_id,
    topic_name: topic.ros_name(),
    type_name: topic.type_identity().to_type_path(),
    type_hash,
    qos,
    take_queue,
  })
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
/// down. A failed endpoint release remains owned and is retried by a later
/// `cancel` (or `@rmw.Subscription::close`) while the local endpoint is still
/// registered.
pub async fn RosSubscriptionHandle::cancel(
  self : RosSubscriptionHandle,
) -> Result[Unit, @errors.RosError] {
  self.node.lock.acquire()
  ignore(self.node.deactivate_subscription(self.reader_id))
  self.node.lock.release()
  if self.node.closed {
    return Ok(())
  }
  release_endpoint_if_registered(self.node.middleware, self.reader_id)
}

///|
/// Drop callback payloads staged for this subscription because its payloads are
/// being delivered through the take queue instead.
async fn RosSubscriptionHandle::discard_pending_callbacks(
  self : RosSubscriptionHandle,
) -> Unit {
  self.node.lock.acquire()
  let mut index = 0
  while index < self.node.pending_subscription_payloads.length() {
    if self.node.pending_subscription_payloads[index].reader_id ==
      self.reader_id {
      ignore(self.node.pending_subscription_payloads.remove(index))
    } else {
      index += 1
    }
  }
  self.node.lock.release()
}

///|
/// Drive the participant user socket once for an on-demand `take` when no
/// Executor owns this node's dispatch.
///
/// Returns `Ok(true)` after a pump attempt (including a bounded wait that
/// timed out), so the take loop polls the queue again instead of waiting on the
/// signal. Returns `Ok(false)` when an Executor is attached and owns dispatch.
/// When an executor callback is running on this node the executor loop is
/// blocked, so `take` pumps on demand instead of waiting for that loop.
async fn RosSubscriptionHandle::pump_for_take(
  self : RosSubscriptionHandle,
) -> Result[Bool, @errors.RosError] {
  if self.node.executor_attached && self.node.dispatch_callback_state.depth == 0 {
    return Ok(false)
  }
  if self.node.closed {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  let participant = self.node.middleware.participant()
  let queue = self.take_queue
  while true {
    if queue.closed {
      return Ok(false)
    }
    if queue.queued.length() > 0 {
      // Another receiver delivered a payload into our take queue. Drop the
      // callback copy staged for this subscription so it is not delivered
      // twice; other subscriptions keep their staged callbacks.
      self.discard_pending_callbacks()
      return Ok(true)
    }
    let waits : Array[async () -> RosSubscriptionPumpEvent] = []
    waits.push(async fn() {
      match participant.try_receive_user_message() {
        Ok(Some((message, source))) =>
          PumpReceived(@rmw_dds.MiddlewareIncoming::new(message, source))
        Ok(None) => PumpBusy
        Err(message) => PumpFailed(message)
      }
    })
    waits.push(async fn() {
      while !queue.closed {
        let version = queue.signal.version
        queue.signal.wait_after(version)
      }
      PumpClosed
    })
    match @async.any(waits) {
      PumpReceived(incoming) => {
        let result = @async.protect_from_cancel(async fn() {
          self.node.middleware.dispatch_incoming(incoming)
        })
        // On-demand take delivers the pumped datagram through the take queues.
        // Drop only the callback payloads staged for the subscription being
        // taken so the executor does not deliver them a second time; callbacks
        // staged for other subscriptions in the same bundled datagram remain
        // queued for the executor to run.
        self.discard_pending_callbacks()
        match result {
          Ok(_) => return Ok(true)
          Err(message) => return Err(message)
        }
      }
      PumpBusy => {
        // Another receiver (for example the executor pump of another node)
        // owns the user socket. Wait briefly for it to deliver into this take
        // queue or become idle, then retry without cancelling its receive.
        let version = queue.signal.version
        ignore(
          @async.with_timeout_opt(ROS_TAKE_PUMP_WAIT_SLICE_MS, async fn() {
            queue.signal.wait_after(version)
          }),
        )
      }
      PumpClosed => return Ok(false)
      PumpFailed(message) => return Err(message)
    }
  } nobreak {
    Ok(false)
  }
}

///|
fn RosNode::add_publication(
  self : RosNode,
  publication : @rmw_dds.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  for index in 0..<self.subscriptions.length() {
    let subscription = self.subscriptions[index]
    if !subscription.active {
      continue
    }
    if !@rmw_dds.middleware_matches_reader(
        subscription.topic,
        subscription.qos,
        publication,
      ) {
      continue
    }
    let endpoint_guid = publication.endpoint_guid()
    if subscription.readers.any(fn(entry) {
        entry.reader.endpoint_guid() == endpoint_guid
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
      subscription.queue_capacity,
      subscription.overflow_policy,
    )
    self.subscriptions[index].readers.push({ reader, route_id, })
  }
  Ok(())
}

///|
/// Return the RMW graph snapshot including local and remote entities.
pub fn RosNode::graph(self : RosNode) -> @rmw.Graph {
  self.middleware.participant().to_rmw_graph()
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
///
/// This inherent `close` always closes the shared participant and is
/// idempotent. It differs from `@rmw.Context::close` on the original
/// `RosParticipant` context handle, which rejects a context consumed by
/// `@rmw.ContextFactory::create_node` with `InvalidState` without closing the
/// node's participant. The low-level inherent `RosParticipant::close` and
/// `RosParticipant::dispose_and_close` operate directly on the participant
/// lifecycle instead: `close` is an idempotent no-op after `into_parts`, while
/// `dispose_and_close` returns `InvalidState` after `into_parts`.
pub fn RosNode::close(self : RosNode) -> Unit {
  self.mark_closed_locked()
  self.middleware.close()
}

///|
/// Dispose the node's endpoints and close its participant.
///
/// Unlike the inherent `RosNode::close`, this sends SEDP endpoint dispose
/// samples before closing and reports disposal failures. It marks the node
/// closed first, so handles stay safe to close afterwards. See
/// `RosNode::close` for how node close semantics differ from
/// `@rmw.Context::close` on a consumed participant context handle.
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
    subscription.take_queue.close()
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
  reader_id : @rmw_dds.EntityId,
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
  reader_id : @rmw_dds.EntityId,
) -> Bool {
  match
    self.subscriptions.search_by(fn(subscription) {
      subscription.active && subscription.reader_id == reader_id
    }) {
    Some(index) => {
      let subscription = self.subscriptions[index]
      subscription.active = false
      subscription.take_queue.close()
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
  writer_id : @rmw_dds.EntityId,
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
  writer_id : @rmw_dds.EntityId,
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
fn RosNode::handle_discovery_event(
  self : RosNode,
  event : @rmw_dds.DiscoveryEvent,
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
              if entry.reader.endpoint_guid() != endpoint_guid {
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
          if entry.reader.endpoint_guid().prefix() != prefix {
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
/// Shared state recording whether a callback of the node's executor is
/// currently running. All nodes attached to one executor share the same state
/// so `take` on one node pumps on demand while a callback on another node
/// blocks the executor loop.
priv struct RosDispatchCallbackState {
  mut depth : Int32
}

///|
fn RosDispatchCallbackState::new() -> RosDispatchCallbackState {
  { depth: 0, }
}

///|
/// Replace this node's callback-depth state with the executor-owned shared
/// state. Called when the node is attached to an executor.
fn RosNode::share_dispatch_callback_state(
  self : RosNode,
  state : RosDispatchCallbackState,
) -> Unit {
  self.dispatch_callback_state = state
}

///|
/// Run subscription callbacks for payloads staged by route handlers since the
/// last flush.
async fn RosNode::flush_pending_subscription_callbacks(
  self : RosNode,
) -> Result[Unit, @errors.RosError] {
  while true {
    self.lock.acquire()
    if self.closed || self.pending_subscription_payloads.length() == 0 {
      self.lock.release()
      return Ok(())
    }
    // Pop one payload at a time under the lock so a callback that takes from
    // another subscription can still discard that subscription's not-yet-run
    // callback payload.
    let item = self.pending_subscription_payloads.remove(0)
    self.lock.release()
    if self.closed {
      return Ok(())
    }
    let callback = match self.find_active_subscription(item.reader_id) {
      Some(subscription) => subscription.callback
      None => continue
    }
    self.dispatch_callback_state.depth += 1
    let result = callback(item.payload)
    self.dispatch_callback_state.depth -= 1
    match result {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  } nobreak {
    Ok(())
  }
}

///|
/// Dispatch one received datagram through the node's route registry, staging
/// subscription callbacks for a later flush.
async fn RosNode::dispatch_incoming_message(
  self : RosNode,
  incoming : @rmw_dds.MiddlewareIncoming,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.lock.acquire()
  if self.closed {
    self.lock.release()
    return Ok(())
  }
  self.lock.release()
  match self.middleware.dispatch_incoming(incoming) {
    Ok(_) => Ok(())
    Err(message) => {
      self.lock.acquire()
      self.pending_subscription_payloads.clear()
      self.lock.release()
      Err(message)
    }
  }
}

///|
/// Dispatch one received datagram through the node's route registry, then run
/// queued subscription callbacks sequentially on the executor loop.
async fn RosNode::handle_message(
  self : RosNode,
  incoming : @rmw_dds.MiddlewareIncoming,
) -> Result[Unit, @errors.RosError] {
  match self.dispatch_incoming_message(incoming) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  self.flush_pending_subscription_callbacks()
}

///|
/// RMW publisher contract implemented for the node publisher wrapper.
///
/// The contract publishes a raw serialized CDR payload. The typed `publish`
/// method on this wrapper encodes `T` before delegating to the same path.
pub impl[T] @rmw.Publisher for RosNodePublisher[T] with fn publish(
  self,
  payload,
) {
  if self.ensure_active() is Err(message) {
    return Err(message)
  }
  self.node.lock.acquire()
  defer self.node.lock.release()
  if self.ensure_active() is Err(message) {
    return Err(message)
  }
  match publish_bytes(self.publisher, payload) {
    Ok(_) => self.publisher.send_heartbeat()
    Err(message) => Err(message)
  }
}

///|
pub impl[T] @rmw.Publisher for RosNodePublisher[T] with fn topic_name(self) {
  self.topic_name
}

///|
pub impl[T] @rmw.Publisher for RosNodePublisher[T] with fn type_name(self) {
  self.type_name
}

///|
pub impl[T] @rmw.Publisher for RosNodePublisher[T] with fn type_hash(self) {
  self.type_hash
}

///|
pub impl[T] @rmw.Publisher for RosNodePublisher[T] with fn qos(self) {
  self.qos
}

///|
pub impl[T] @rmw.Publisher for RosNodePublisher[T] with fn close(self) {
  RosNodePublisher::cancel(self)
}

///|
/// RMW subscription contract implemented for the node subscription wrapper.
///
/// The contract returns raw serialized CDR payloads from the subscription's
/// take queue and wakes with `InvalidState` when the subscription is cancelled
/// or the node closes. When no Executor is attached, `take` drives the
/// participant user socket on demand so a generic `@rmw.NodeFactory` consumer
/// can receive samples without running an Executor task. When an Executor is
/// attached it owns dispatch, so `take` waits for queued samples; if `take` is
/// called from inside an executor callback (where the executor loop is blocked)
/// it pumps the participant on demand instead of waiting for that loop.
pub impl @rmw.Subscription for RosSubscriptionHandle with fn take(self) {
  let handle = self
  match
    self.take_queue.take(fn() { handle.is_active() }, async fn() {
      handle.pump_for_take()
    }) {
    Ok(payload) => {
      // The payload is delivered through take, so suppress the duplicate
      // callback copy staged for this subscription.
      handle.discard_pending_callbacks()
      Ok(Some(payload))
    }
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Subscription for RosSubscriptionHandle with fn topic_name(self) {
  self.topic_name
}

///|
pub impl @rmw.Subscription for RosSubscriptionHandle with fn type_name(self) {
  self.type_name
}

///|
pub impl @rmw.Subscription for RosSubscriptionHandle with fn type_hash(self) {
  self.type_hash
}

///|
pub impl @rmw.Subscription for RosSubscriptionHandle with fn qos(self) {
  self.qos
}

///|
pub impl @rmw.Subscription for RosSubscriptionHandle with fn close(self) {
  RosSubscriptionHandle::cancel(self)
}

///|
/// RMW node factory contract implemented for the high-level ROS node.
///
/// Publisher and subscription endpoints operate on raw serialized CDR
/// payloads. Service endpoints are the high-level `RosServiceClient` and
/// `RosServiceServer` wrappers, which implement the RMW client and service
/// contracts.
pub impl @rmw.NodeFactory for RosNode with fn create_publisher(self, options) {
  let (topic, type_hash, _) = match
    @rmw_dds.resolve_topic_endpoint_options(
      options.topic_name(),
      options.type_name(),
      options.type_hash(),
      options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let publisher = match
    self.create_publisher(
      topic,
      type_hash,
      fn(payload : Bytes) { Ok(payload) },
      qos=options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result : &@rmw.Publisher = publisher
  Ok(result)
}

///|
pub impl @rmw.NodeFactory for RosNode with fn create_subscription(self, options) {
  let (topic, type_hash, _) = match
    @rmw_dds.resolve_topic_endpoint_options(
      options.topic_name(),
      options.type_name(),
      options.type_hash(),
      options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let subscription = match
    self.create_subscription(
      topic,
      type_hash,
      fn(payload : Bytes) { Ok(payload) },
      fn(_payload : Bytes) { Ok(()) },
      qos=options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result : &@rmw.Subscription = subscription
  Ok(result)
}

///|
pub impl @rmw.NodeFactory for RosNode with fn create_client(self, options) {
  let (service, request_type_hash, response_type_hash) = match
    @rmw_dds.resolve_service_endpoint_options(
      options.service_name(),
      options.type_name(),
      options.request_type_hash(),
      options.response_type_hash(),
      options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let client = match
    self.create_service_client(service, request_type_hash?, response_type_hash?) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result : &@rmw.Client = client
  Ok(result)
}

///|
pub impl @rmw.NodeFactory for RosNode with fn create_service(self, options) {
  let (service, request_type_hash, response_type_hash) = match
    @rmw_dds.resolve_service_endpoint_options(
      options.service_name(),
      options.type_name(),
      options.request_type_hash(),
      options.response_type_hash(),
      options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let server = match
    self.create_service_server(service, request_type_hash?, response_type_hash?) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result : &@rmw.Service = server
  Ok(result)
}

///|
/// RMW node contract implemented for the high-level ROS node.
pub impl @rmw.Node for RosNode with fn set_node_identity(
  self,
  node_name,
  node_namespace,
) {
  self.middleware.set_node_identity(node_namespace, node_name)
}

///|
pub impl @rmw.Node for RosNode with fn graph(self) {
  RosNode::graph(self)
}

///|
pub impl @rmw.Node for RosNode with fn close(self) {
  RosNode::close(self)
  Ok(())
}
