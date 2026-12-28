///|
const ROS_DEFAULT_DISCOVERY_TIMEOUT_MS : Int32 = 10_000

///|
const ROS_ACTION_FEEDBACK_QUEUE_CAPACITY : Int32 = 256

///|
const ROS_ACTION_STATUS_QUEUE_CAPACITY : Int32 = 512

///|
const ROS_PENDING_SERVICE_REQUEST_CAPACITY : Int32 = 64

///|
fn ros_service_options(
  service : @ros_endpoints.RosService,
  request_type_hash : String,
  response_type_hash : String,
  service_type_hash~ : String = "",
) -> @rmw.ServiceOptions {
  @rmw.ServiceOptions::new(
    service.ros_name(),
    service.service_identity().to_type_path(),
    request_type_hash,
    response_type_hash,
    @rmw.Qos::services_default(),
    service_type_hash~,
  )
}

///|
fn ros_topic_publisher_options(
  topic : @ros_endpoints.RosTopic,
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
fn ros_topic_subscription_options(
  topic : @ros_endpoints.RosTopic,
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
      ros_client_has_bidirectional_match(client)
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
fn ros_remaining_timeout_ms(deadline : Int64) -> Int32? {
  let remaining = deadline - @async.now()
  if remaining <= 0L {
    None
  } else if remaining > 2147483647L {
    Some(2147483647)
  } else {
    Some(remaining.to_int())
  }
}

///|
fn ros_operation_timeout_error(
  label : String,
  timeout_ms : Int32,
) -> @errors.RosError {
  @errors.RosError::timeout(
    label + " timed out after " + timeout_ms.to_string() + " ms",
  )
}

///|
async fn ros_wait_for_graph_condition_until(
  participant : @runtime.DdsParticipant,
  predicate : () -> Bool,
  deadline : Int64,
  timeout_ms : Int32,
  label : String,
) -> Result[Unit, @errors.RosError] {
  match ros_remaining_timeout_ms(deadline) {
    Some(remaining) =>
      ros_wait_for_graph_condition(participant, predicate, remaining)
    None => Err(ros_operation_timeout_error(label, timeout_ms))
  }
}

///|
async fn ros_wait_for_client_ready_until(
  participant : @runtime.DdsParticipant,
  client : @runtime.ClientHandle,
  deadline : Int64,
  timeout_ms : Int32,
  label : String,
) -> Result[Unit, @errors.RosError] {
  match ros_remaining_timeout_ms(deadline) {
    Some(remaining) => ros_wait_for_client_ready(participant, client, remaining)
    None => Err(ros_operation_timeout_error(label, timeout_ms))
  }
}

///|
async fn ros_receive_response_until(
  client : @runtime.ClientHandle,
  token : @rmw.RequestToken,
  deadline : Int64,
  timeout_ms : Int32,
  label : String,
) -> Result[Bytes, @errors.RosError] {
  match ros_remaining_timeout_ms(deadline) {
    Some(remaining) => client.receive_response(token, timeout_ms=remaining)
    None => Err(ros_operation_timeout_error(label, timeout_ms))
  }
}

///|
fn ros_client_has_bidirectional_match(client : @runtime.ClientHandle) -> Bool {
  match client.matched_server_count() {
    Ok(count) => count > 0
    Err(_) => false
  }
}

///|
fn ros_service_server_has_bidirectional_match(
  server : @runtime.ServiceHandle,
) -> Bool {
  match server.matched_client_count() {
    Ok(count) => count > 0
    Err(_) => false
  }
}

///|
fn ros_subscription_matched(subscription : @runtime.SubscriptionHandle) -> Bool {
  match subscription.matched_publication_count() {
    Ok(count) => count > 0
    Err(_) => false
  }
}

///|
async fn ros_wait_for_service_server_ready(
  participant : @runtime.DdsParticipant,
  server : @runtime.ServiceHandle,
) -> Result[Unit, @errors.RosError] {
  while true {
    if !server.is_active() {
      return Err(
        @errors.RosError::invalid_state("the ROS service server is closed"),
      )
    }
    match server.matched_client_count() {
      Ok(count) => if count > 0 { return Ok(()) }
      Err(_) =>
        return Err(
          @errors.RosError::invalid_state("the ROS service server is closed"),
        )
    }
    if participant.is_closed() {
      return Err(
        @errors.RosError::invalid_state("the DDS runtime participant is closed"),
      )
    }
    match participant.ensure_driver_ready() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    let version = participant.change_version()
    if !server.is_active() {
      return Err(
        @errors.RosError::invalid_state("the ROS service server is closed"),
      )
    }
    match server.matched_client_count() {
      Ok(count) => if count > 0 { return Ok(()) }
      Err(_) =>
        return Err(
          @errors.RosError::invalid_state("the ROS service server is closed"),
        )
    }
    participant.wait_for_change(version)
  } nobreak {
    Err(
      @errors.RosError::invalid_state(
        "the ROS service server match wait stopped",
      ),
    )
  }
}

///|
priv struct RosPendingServiceRequests {
  requests : Array[@rmw.ServiceRequest]
}

///|
fn RosPendingServiceRequests::new() -> RosPendingServiceRequests {
  { requests: [], }
}

///|
fn RosPendingServiceRequests::is_full(self : RosPendingServiceRequests) -> Bool {
  self.requests.length() >= ROS_PENDING_SERVICE_REQUEST_CAPACITY
}

///|
fn RosPendingServiceRequests::record(
  self : RosPendingServiceRequests,
  request : @rmw.ServiceRequest,
) -> Result[Unit, @errors.RosError] {
  if self.is_full() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the pending service request queue is full",
      ),
    )
  }
  self.requests.push(request)
  Ok(())
}

///|
fn RosPendingServiceRequests::find(
  self : RosPendingServiceRequests,
  token : @rmw.RequestToken,
) -> @rmw.ServiceRequest? {
  for request in self.requests {
    if request.token() == token {
      return Some(request)
    }
  }
  None
}

///|
fn RosPendingServiceRequests::remove(
  self : RosPendingServiceRequests,
  token : @rmw.RequestToken,
) -> Unit {
  let mut index = 0
  while index < self.requests.length() {
    if self.requests[index].token() == token {
      ignore(self.requests.remove(index))
      return
    }
    index += 1
  }
}

///|
fn RosPendingServiceRequests::clear(self : RosPendingServiceRequests) -> Unit {
  self.requests.clear()
}

///|
fn ros_respond_pending_service_request(
  handle : @runtime.ServiceHandle,
  pending : RosPendingServiceRequests,
  token : @rmw.RequestToken,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  match pending.find(token) {
    Some(request) =>
      match handle.respond(request, payload) {
        Ok(_) => {
          pending.remove(token)
          Ok(())
        }
        Err(message) => Err(message)
      }
    None =>
      Err(
        @errors.RosError::invalid_argument(
          "the request token does not belong to this service server",
        ),
      )
  }
}
