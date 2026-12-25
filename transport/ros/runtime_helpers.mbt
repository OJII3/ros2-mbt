///|
/// Default bounded wait used by transport discovery and match waits.
const ROS_DEFAULT_DISCOVERY_TIMEOUT_MS : Int32 = 10_000

///|
/// Bounded pending queue capacity for action feedback samples belonging to
/// other goals.
const ROS_ACTION_FEEDBACK_QUEUE_CAPACITY : Int32 = 256

///|
/// Bounded pending queue capacity for action status entries belonging to
/// other goals.
const ROS_ACTION_STATUS_QUEUE_CAPACITY : Int32 = 512

///|
/// Build runtime service options from a ROS service descriptor and its
/// request/response type hashes.
fn ros_service_options(
  service : @ros_types.RosService,
  request_type_hash : String,
  response_type_hash : String,
) -> @rmw.ServiceOptions {
  @rmw.ServiceOptions::new(
    service.ros_name(),
    service.service_identity().to_type_path(),
    request_type_hash,
    response_type_hash,
    @rmw.Qos::services_default(),
  )
}

///|
/// Build runtime publisher options from a ROS topic descriptor.
fn ros_topic_publisher_options(
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : @rmw.Qos,
) -> @rmw.PublisherOptions {
  @rmw.PublisherOptions::new(
    topic.ros_name(),
    topic.type_identity().to_type_path(),
    type_hash,
    qos,
  )
}

///|
/// Build runtime subscription options from a ROS topic descriptor.
fn ros_topic_subscription_options(
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : @rmw.Qos,
) -> @rmw.SubscriptionOptions {
  @rmw.SubscriptionOptions::new(
    topic.ros_name(),
    topic.type_identity().to_type_path(),
    type_hash,
    qos,
  )
}

///|
/// A versioned condition variable used by the transport executor to wake up
/// without losing notifications.
priv struct RosWakeSignal {
  mut version : UInt64
  changed : @async.Cond
  mut closed : Bool
}

///|
fn RosWakeSignal::new() -> RosWakeSignal {
  { version: 0UL, changed: Cond(), closed: false, }
}

///|
fn RosWakeSignal::notify(self : RosWakeSignal) -> Unit {
  self.version += 1UL
  self.changed.broadcast()
}

///|
fn RosWakeSignal::close(self : RosWakeSignal) -> Unit {
  if !self.closed {
    self.closed = true
    self.notify()
  }
}

///|
async fn RosWakeSignal::wait_after(
  self : RosWakeSignal,
  version : UInt64,
) -> Unit {
  while self.version == version && !self.closed {
    self.changed.wait()
  }
}

///|
/// Wait until `predicate` accepts the participant graph snapshot or the
/// participant closes. The wait is bounded by `timeout_ms`.
async fn ros_wait_for_graph_condition(
  participant : @runtime.DdsParticipant,
  predicate : () -> Bool,
  timeout_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery wait timeout must be positive",
      ),
    )
  }
  match participant.wait_for_graph(fn(_graph) { predicate() }, timeout_ms~) {
    Ok(_) => Ok(())
    Err(message) => Err(message)
  }
}

///|
/// Wait until the service client matches at least one remote server, the
/// client closes, or `timeout_ms` elapses.
async fn ros_wait_for_client_ready(
  participant : @runtime.DdsParticipant,
  client : @runtime.ClientHandle,
  timeout_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  if !client.is_active() {
    return Err(
      @errors.RosError::invalid_state("the ROS service client is closed"),
    )
  }
  let result = ros_wait_for_graph_condition(
    participant,
    fn() {
      if !client.is_active() {
        return true
      }
      match client.matched_server_count() {
        Ok(count) => count > 0
        Err(_) => true
      }
    },
    timeout_ms,
  )
  match result {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  if !client.is_active() {
    return Err(
      @errors.RosError::invalid_state("the ROS service client is closed"),
    )
  }
  Ok(())
}

///|
/// Requests taken from a runtime service server handle and awaiting a
/// response. The runtime responds by full request value, while the transport
/// API exposes an opaque request token.
priv struct RosPendingServiceRequests {
  requests : Array[@rmw.ServiceRequest]
}

///|
fn RosPendingServiceRequests::new() -> RosPendingServiceRequests {
  { requests: [], }
}

///|
fn RosPendingServiceRequests::record(
  self : RosPendingServiceRequests,
  request : @rmw.ServiceRequest,
) -> Unit {
  self.requests.push(request)
}

///|
fn RosPendingServiceRequests::take(
  self : RosPendingServiceRequests,
  token : @rmw.RequestToken,
) -> @rmw.ServiceRequest? {
  let mut index = 0
  while index < self.requests.length() {
    if self.requests[index].token() == token {
      return Some(self.requests.remove(index))
    }
    index += 1
  }
  None
}

///|
fn RosPendingServiceRequests::clear(self : RosPendingServiceRequests) -> Unit {
  self.requests.clear()
}

///|
/// Respond to a previously taken service request. Unknown tokens are rejected
/// as invalid arguments.
fn ros_respond_pending_service_request(
  handle : @runtime.ServiceHandle,
  pending : RosPendingServiceRequests,
  token : @rmw.RequestToken,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  match pending.take(token) {
    Some(request) => handle.respond(request, payload)
    None =>
      Err(
        @errors.RosError::invalid_argument(
          "the request token does not belong to this service server",
        ),
      )
  }
}
