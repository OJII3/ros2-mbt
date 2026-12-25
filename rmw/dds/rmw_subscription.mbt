///|
priv struct RmwSubscriptionReader {
  reader : MiddlewareReader
  route_id : UInt64
}

///|
/// Maximum wait slice used while a subscription is blocked.
///
/// The wait is bounded so close and discovery changes are observed even when
/// no executor pump is active.
const RMW_SUBSCRIPTION_WAIT_SLICE_MS : Int32 = 10

///|
/// A pull-based DDS subscription owned by the RMW node factory.
///
/// The wrapper registers routes for matching discovered publications, queues
/// accepted payloads, and drives the participant user socket on demand while
/// no external user pump is active. Call `close` to unregister its routes and
/// local SEDP endpoint.
pub struct RmwSubscription {
  priv middleware : RosMiddleware
  priv topic : @ros_types.RosTopic
  priv reader_id : @core.EntityId
  priv type_hash : String
  priv qos : MiddlewareQos
  priv ros_qos : @rmw.Qos
  priv readers : Array[RmwSubscriptionReader]
  priv queued : Array[Bytes]
  priv queue_capacity : Int32
  priv drop_oldest : Bool
  priv signal : RosDispatchSignal
  priv mut closed : Bool
  priv mut flush_pending : Bool
}

///|
fn rmw_subscription_queue_policy(
  qos : MiddlewareQos,
) -> Result[(Int32, Bool), @errors.RosError] {
  let history = qos.history()
  if history == @rtps_discovery.HISTORY_KEEP_LAST {
    let depth = qos.depth()
    if depth <= 0 {
      return Err(
        @errors.RosError::invalid_argument(
          "ROS topic history depth must be positive",
        ),
      )
    }
    Ok((depth, true))
  } else if history == @rtps_discovery.HISTORY_KEEP_ALL {
    Ok((ROS_KEEP_ALL_SUBSCRIPTION_QUEUE_CAPACITY, false))
  } else {
    Err(@errors.RosError::invalid_argument("ROS topic history QoS is invalid"))
  }
}

///|
fn RmwSubscription::new(
  middleware : RosMiddleware,
  topic : @ros_types.RosTopic,
  reader_id : @core.EntityId,
  type_hash : String,
  qos : MiddlewareQos,
) -> Result[RmwSubscription, @errors.RosError] {
  let (queue_capacity, drop_oldest) = match rmw_subscription_queue_policy(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let subscription = RmwSubscription::{
    middleware,
    topic,
    reader_id,
    type_hash,
    qos,
    ros_qos: qos.rmw_qos(),
    readers: [],
    queued: [],
    queue_capacity,
    drop_oldest,
    signal: RosDispatchSignal::new(),
    closed: false,
    flush_pending: false,
  }
  middleware.track_signal(subscription.signal)
  Ok(subscription)
}

///|
fn RmwSubscription::enqueue(
  self : RmwSubscription,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  if self.drop_oldest {
    while self.queued.length() >= self.queue_capacity {
      ignore(self.queued.remove(0))
    }
  } else if self.queued.length() >= self.queue_capacity {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS subscription KEEP_ALL queue is full",
      ),
    )
  }
  self.queued.push(payload)
  Ok(())
}

///|
async fn RmwSubscription::handle_reader_message(
  self : RmwSubscription,
  reader : MiddlewareReader,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  let payloads = match reader.take_incoming({ message, source, }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if payloads.length() > 0 {
    for payload in payloads {
      match self.enqueue(payload) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
    self.signal.notify()
  }
  Ok(())
}

///|
fn RmwSubscription::attach_reader(
  self : RmwSubscription,
  publication : @rtps_discovery.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  let publication_guid = publication.endpoint_guid()
  if self.readers.any(fn(entry) {
      entry.reader.endpoint_guid == publication_guid
    }) {
    return Ok(())
  }
  let reader = match
    self.middleware.create_reader(
      self.topic,
      self.reader_id,
      self.qos,
      publication,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let route_id = self.middleware.register_route(
    Reader,
    self.reader_id,
    publication_guid,
    async fn(message, source) {
      self.handle_reader_message(reader, message, source)
    },
    fn() { self.signal.notify() },
  )
  self.readers.push({ reader, route_id, })
  self.flush_pending = true
  Ok(())
}

///|
/// Attach routes for matching publications discovered since the last call.
///
/// Routes for publications that are no longer discovered are removed.
fn RmwSubscription::reconcile(
  self : RmwSubscription,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  let publications = self.middleware.publications_for_topic(self.topic)
  let retained : Array[RmwSubscriptionReader] = []
  for entry in self.readers {
    let mut still_matching = false
    for publication in publications {
      if publication.endpoint_guid() == entry.reader.endpoint_guid &&
        middleware_matches_reader(self.topic, self.qos, publication) {
        still_matching = true
        break
      }
    }
    if still_matching {
      retained.push(entry)
    } else {
      self.middleware.unregister_route(entry.route_id)
    }
  }
  self.readers.clear()
  for entry in retained {
    self.readers.push(entry)
  }
  for publication in publications {
    if !middleware_matches_reader(self.topic, self.qos, publication) {
      continue
    }
    match self.attach_reader(publication) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  Ok(())
}

///|
/// Retry datagrams buffered before a matching publication route existed.
async fn RmwSubscription::flush_pending_incoming(
  self : RmwSubscription,
) -> Result[Unit, @errors.RosError] {
  if !self.flush_pending {
    return Ok(())
  }
  self.flush_pending = false
  let pending = self.middleware.take_pending_incoming()
  let errors : Array[@errors.RosError] = []
  let mut index = 0
  while index < pending.length() {
    if self.closed {
      // Keep the remaining datagrams available to other endpoints.
      for remaining in index..<pending.length() {
        self.middleware.buffer_pending_incoming(pending[remaining])
      }
      break
    }
    match self.middleware.dispatch_incoming(pending[index]) {
      Ok(_) => ()
      Err(message) => errors.push(message)
    }
    index += 1
  }
  if errors.length() > 0 {
    return Err(
      ros_aggregate_errors("flushing buffered ROS topic datagrams", errors),
    )
  }
  Ok(())
}

///|
async fn RmwSubscription::take_payload(
  self : RmwSubscription,
) -> Result[Bytes?, @errors.RosError] {
  let mut reconciled_version : UInt64? = None
  while true {
    // Read the notification version before inspecting the queue so a payload
    // enqueued between the queue check and the wait cannot be missed.
    let version = self.signal.version
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the RMW subscription is closed"),
      )
    }
    match self.middleware.ensure_open() {
      Err(message) => return Err(message)
      Ok(_) => ()
    }
    let discovery_version = self.middleware.discovery_version()
    let needs_reconcile = match reconciled_version {
      Some(previous) => previous != discovery_version
      None => true
    }
    if needs_reconcile {
      match self.reconcile() {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
      reconciled_version = Some(discovery_version)
    }
    match self.flush_pending_incoming() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the RMW subscription is closed"),
      )
    }
    if self.queued.length() > 0 {
      return Ok(Some(self.queued.remove(0)))
    }
    let participant = self.middleware.participant()
    if !participant.has_external_user_pump() {
      match
        self.middleware.dispatch_ownership().pump_user_message_once(self.signal) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    } else {
      ignore(
        @async.with_timeout_opt(RMW_SUBSCRIPTION_WAIT_SLICE_MS, async fn() {
          self.signal.wait_after(version)
        }),
      )
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("the RMW subscription stopped"))
  }
}

///|
fn RmwSubscription::abort_local(self : RmwSubscription) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  for entry in self.readers {
    self.middleware.unregister_route(entry.route_id)
  }
  self.readers.clear()
  self.queued.clear()
  self.flush_pending = false
  self.middleware.untrack_signal(self.signal)
  self.signal.close()
}

///|
/// Stop dispatch, release local routes, and unregister the local SEDP
/// endpoint. Closing is idempotent.
///
/// Failed unregister attempts remain owned and are retried by a later
/// `close`; queued payloads are discarded when the subscription closes.
pub async fn RmwSubscription::close(
  self : RmwSubscription,
) -> Result[Unit, @errors.RosError] {
  self.abort_local()
  if !self.middleware.has_local_endpoint(self.reader_id) {
    return Ok(())
  }
  match self.middleware.unregister_endpoint(self.reader_id) {
    Ok(_) => Ok(())
    Err(message) =>
      if !self.middleware.has_local_endpoint(self.reader_id) {
        Ok(())
      } else {
        Err(message)
      }
  }
}

///|
/// Return the ROS topic name.
pub fn RmwSubscription::topic_name(self : RmwSubscription) -> String {
  self.topic.ros_name()
}

///|
/// Return the full ROS type path.
pub fn RmwSubscription::type_name(self : RmwSubscription) -> String {
  self.topic.type_identity().to_type_path()
}
