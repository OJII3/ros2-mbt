///|
/// A local publisher handle. Core updates are synchronous; outgoing datagrams
/// are queued in the runtime FIFO outbox and sent by the participant driver.
pub struct PublisherHandle {
  priv participant : DdsParticipant
  priv id : UInt64
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : @rmw.Qos
  priv mut closed : Bool
}

///|
/// Publish one serialized payload. The core advances immediately and its
/// effects are sent by the driver in FIFO order.
pub fn PublisherHandle::publish(
  self : PublisherHandle,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the publisher handle is closed"),
    )
  }
  if self.participant.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let result = self.participant.shared.core.publish(
    self.id,
    payload,
    @async.now(),
  )
  match result {
    Ok(_) => self.participant.shared.drain_core_locked()
    Err(_) => self.participant.shared.drain_core_always()
  }
  result
}

///|
/// Close the publisher and dispose its SEDP endpoint. Idempotent.
pub fn PublisherHandle::close(
  self : PublisherHandle,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  if self.participant.is_closed() {
    return Ok(())
  }
  let result = self.participant.shared.core.close_publisher(self.id)
  self.participant.shared.drain_core_locked()
  self.participant.shared.notify()
  result
}

///|
/// Return `topic_name` metadata or state for this PublisherHandle.
pub fn PublisherHandle::topic_name(self : PublisherHandle) -> String {
  self.topic_name
}

///|
/// Return `type_name` metadata or state for this PublisherHandle.
pub fn PublisherHandle::type_name(self : PublisherHandle) -> String {
  self.type_name
}

///|
/// Return `type_hash` metadata or state for this PublisherHandle.
pub fn PublisherHandle::type_hash(self : PublisherHandle) -> String {
  self.type_hash
}

///|
/// Return `qos` metadata or state for this PublisherHandle.
pub fn PublisherHandle::qos(self : PublisherHandle) -> @rmw.Qos {
  self.qos
}

///|
/// Return the number of matched remote subscriptions.
pub fn PublisherHandle::subscriber_count(
  self : PublisherHandle,
) -> Result[Int32, @errors.RosError] {
  self.participant.shared.core.publisher_matched_subscription_count(self.id)
}

///|
/// Return the maximum retained reliable history length across matched
/// remote subscriptions.
pub fn PublisherHandle::history_length(
  self : PublisherHandle,
) -> Result[Int32, @errors.RosError] {
  self.participant.shared.core.publisher_history_length(self.id)
}

///|
/// Return whether this handle is still usable.
pub fn PublisherHandle::is_active(self : PublisherHandle) -> Bool {
  !self.closed && !self.participant.is_closed()
}

///|
/// A local subscription handle.
pub struct SubscriptionHandle {
  priv participant : DdsParticipant
  priv id : UInt64
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : @rmw.Qos
  priv mut closed : Bool
}

///|
/// Take one buffered sample without blocking. Returns `Ok(None)` when the
/// queue is empty.
pub fn SubscriptionHandle::try_take(
  self : SubscriptionHandle,
) -> Result[Bytes?, @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the subscription handle is closed"),
    )
  }
  if self.participant.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let result = self.participant.shared.core.take_now(self.id)
  self.participant.shared.drain_core_locked()
  result
}

///|
/// Wait for the next sample. Returns an error when the handle or participant
/// closes while waiting (and wakes blocked waiters on close).
pub async fn SubscriptionHandle::take(
  self : SubscriptionHandle,
) -> Result[Bytes?, @errors.RosError] {
  while true {
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the subscription handle is closed"),
      )
    }
    if self.participant.is_closed() {
      return Err(
        @errors.RosError::invalid_state("the DDS runtime participant is closed"),
      )
    }
    let version = self.participant.change_version()
    match self.try_take() {
      Ok(Some(sample)) => return Ok(Some(sample))
      Ok(None) => ()
      Err(message) => return Err(message)
    }
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the subscription handle is closed"),
      )
    }
    if self.participant.is_closed() {
      return Err(
        @errors.RosError::invalid_state("the DDS runtime participant is closed"),
      )
    }
    match self.participant.shared.ensure_driver_for_wait() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    self.participant.wait_for_change(version)
  } nobreak {
    Err(@errors.RosError::invalid_state("the subscription take stopped"))
  }
}

///|
/// Close the subscription, discard queued samples, and dispose its SEDP
/// endpoint. Idempotent; wakes blocked `take` waiters.
pub fn SubscriptionHandle::close(
  self : SubscriptionHandle,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  if self.participant.is_closed() {
    return Ok(())
  }
  let result = self.participant.shared.core.close_subscription(self.id)
  self.participant.shared.drain_core_locked()
  self.participant.shared.notify()
  result
}

///|
/// Return `topic_name` metadata or state for this SubscriptionHandle.
pub fn SubscriptionHandle::topic_name(self : SubscriptionHandle) -> String {
  self.topic_name
}

///|
/// Return `type_name` metadata or state for this SubscriptionHandle.
pub fn SubscriptionHandle::type_name(self : SubscriptionHandle) -> String {
  self.type_name
}

///|
/// Return `type_hash` metadata or state for this SubscriptionHandle.
pub fn SubscriptionHandle::type_hash(self : SubscriptionHandle) -> String {
  self.type_hash
}

///|
/// Return `qos` metadata or state for this SubscriptionHandle.
pub fn SubscriptionHandle::qos(self : SubscriptionHandle) -> @rmw.Qos {
  self.qos
}

///|
/// Return the number of matched remote publications.
pub fn SubscriptionHandle::matched_publication_count(
  self : SubscriptionHandle,
) -> Result[Int32, @errors.RosError] {
  self.participant.shared.core.subscription_matched_publication_count(self.id)
}

///|
/// Return the number of buffered samples.
pub fn SubscriptionHandle::queue_length(
  self : SubscriptionHandle,
) -> Result[Int32, @errors.RosError] {
  self.participant.shared.core.subscription_queue_length(self.id)
}

///|
/// Return whether this handle is still usable.
pub fn SubscriptionHandle::is_active(self : SubscriptionHandle) -> Bool {
  !self.closed && !self.participant.is_closed()
}

///|
/// A local service client handle.
pub struct ClientHandle {
  priv participant : DdsParticipant
  priv id : UInt64
  priv service_name : String
  priv type_name : String
  priv request_type_hash : String
  priv response_type_hash : String
  priv qos : @rmw.Qos
  priv mut closed : Bool
}

///|
/// Send one serialized request and return its opaque correlation token.
pub fn ClientHandle::request(
  self : ClientHandle,
  payload : Bytes,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the service client handle is closed"),
    )
  }
  if self.participant.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let result = self.participant.shared.core.request(
    self.id,
    payload,
    @async.now(),
  )
  match result {
    Ok(_) => self.participant.shared.drain_core_locked()
    Err(_) => self.participant.shared.drain_core_always()
  }
  result
}

///|
/// Take a matching response without blocking. Returns `Ok(None)` when the
/// token is still outstanding.
pub fn ClientHandle::try_receive_response(
  self : ClientHandle,
  token : @rmw.RequestToken,
) -> Result[Bytes?, @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the service client handle is closed"),
    )
  }
  if self.participant.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let result = self.participant.shared.core.take_response_now(self.id, token)
  self.participant.shared.drain_core_locked()
  result
}

///|
/// Wait for the response matching `token`. Returns an error when the handle or
/// participant closes while waiting.
pub async fn ClientHandle::receive_response(
  self : ClientHandle,
  token : @rmw.RequestToken,
) -> Result[Bytes, @errors.RosError] {
  while true {
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the service client handle is closed"),
      )
    }
    if self.participant.is_closed() {
      return Err(
        @errors.RosError::invalid_state("the DDS runtime participant is closed"),
      )
    }
    let version = self.participant.change_version()
    match self.try_receive_response(token) {
      Ok(Some(response)) => return Ok(response)
      Ok(None) => ()
      Err(message) => return Err(message)
    }
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the service client handle is closed"),
      )
    }
    if self.participant.is_closed() {
      return Err(
        @errors.RosError::invalid_state("the DDS runtime participant is closed"),
      )
    }
    match self.participant.shared.ensure_driver_for_wait() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    self.participant.wait_for_change(version)
  } nobreak {
    Err(@errors.RosError::invalid_state("the service response wait stopped"))
  }
}

///|
/// Send one request and wait for its response.
pub async fn ClientHandle::call(
  self : ClientHandle,
  payload : Bytes,
) -> Result[Bytes, @errors.RosError] {
  let token = match self.request(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.receive_response(token)
}

///|
/// Close the service client and dispose its request/response endpoints.
/// Idempotent; wakes blocked response waiters.
pub fn ClientHandle::close(
  self : ClientHandle,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  if self.participant.is_closed() {
    return Ok(())
  }
  let result = self.participant.shared.core.close_client(self.id)
  self.participant.shared.drain_core_locked()
  self.participant.shared.notify()
  result
}

///|
/// Return `service_name` metadata or state for this ClientHandle.
pub fn ClientHandle::service_name(self : ClientHandle) -> String {
  self.service_name
}

///|
/// Return `type_name` metadata or state for this ClientHandle.
pub fn ClientHandle::type_name(self : ClientHandle) -> String {
  self.type_name
}

///|
/// Return `qos` metadata or state for this ClientHandle.
pub fn ClientHandle::qos(self : ClientHandle) -> @rmw.Qos {
  self.qos
}

///|
/// Return `request_type_hash` metadata or state for this ClientHandle.
pub fn ClientHandle::request_type_hash(self : ClientHandle) -> String {
  self.request_type_hash
}

///|
/// Return `response_type_hash` metadata or state for this ClientHandle.
pub fn ClientHandle::response_type_hash(self : ClientHandle) -> String {
  self.response_type_hash
}

///|
/// Return the number of matched remote service servers.
pub fn ClientHandle::matched_server_count(
  self : ClientHandle,
) -> Result[Int32, @errors.RosError] {
  self.participant.shared.core.client_matched_server_count(self.id)
}

///|
/// Return the number of buffered responses for this client.
pub fn ClientHandle::pending_response_count(
  self : ClientHandle,
) -> Result[Int32, @errors.RosError] {
  self.participant.shared.core.client_pending_response_count(self.id)
}

///|
/// Return whether this handle is still usable.
pub fn ClientHandle::is_active(self : ClientHandle) -> Bool {
  !self.closed && !self.participant.is_closed()
}

///|
/// A local service server handle.
pub struct ServiceHandle {
  priv participant : DdsParticipant
  priv id : UInt64
  priv service_name : String
  priv type_name : String
  priv request_type_hash : String
  priv response_type_hash : String
  priv qos : @rmw.Qos
  priv mut closed : Bool
}

///|
/// Take one pending request without blocking. Returns `Ok(None)` when no
/// request is buffered.
pub fn ServiceHandle::try_take_request(
  self : ServiceHandle,
) -> Result[@rmw.ServiceRequest?, @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the service server handle is closed"),
    )
  }
  if self.participant.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let result = self.participant.shared.core.take_request_now(self.id)
  self.participant.shared.drain_core_locked()
  result
}

///|
/// Wait for the next service request. Returns an error when the handle or
/// participant closes while waiting.
pub async fn ServiceHandle::take_request(
  self : ServiceHandle,
) -> Result[@rmw.ServiceRequest?, @errors.RosError] {
  while true {
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the service server handle is closed"),
      )
    }
    if self.participant.is_closed() {
      return Err(
        @errors.RosError::invalid_state("the DDS runtime participant is closed"),
      )
    }
    let version = self.participant.change_version()
    match self.try_take_request() {
      Ok(Some(request)) => return Ok(Some(request))
      Ok(None) => ()
      Err(message) => return Err(message)
    }
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the service server handle is closed"),
      )
    }
    if self.participant.is_closed() {
      return Err(
        @errors.RosError::invalid_state("the DDS runtime participant is closed"),
      )
    }
    match self.participant.shared.ensure_driver_for_wait() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    self.participant.wait_for_change(version)
  } nobreak {
    Err(@errors.RosError::invalid_state("the service request wait stopped"))
  }
}

///|
/// Send a response for a previously taken request. Core updates are
/// synchronous; the driver sends the resulting datagrams.
pub fn ServiceHandle::respond(
  self : ServiceHandle,
  request : @rmw.ServiceRequest,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the service server handle is closed"),
    )
  }
  if self.participant.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let result = self.participant.shared.core.respond(
    self.id,
    request,
    payload,
    @async.now(),
  )
  match result {
    Ok(_) => self.participant.shared.drain_core_locked()
    Err(_) => self.participant.shared.drain_core_always()
  }
  result
}

///|
/// Close the service server and dispose its request/response endpoints.
/// Idempotent; wakes blocked request waiters.
pub fn ServiceHandle::close(
  self : ServiceHandle,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  if self.participant.is_closed() {
    return Ok(())
  }
  let result = self.participant.shared.core.close_service(self.id)
  self.participant.shared.drain_core_locked()
  self.participant.shared.notify()
  result
}

///|
/// Return `service_name` metadata or state for this ServiceHandle.
pub fn ServiceHandle::service_name(self : ServiceHandle) -> String {
  self.service_name
}

///|
/// Return `type_name` metadata or state for this ServiceHandle.
pub fn ServiceHandle::type_name(self : ServiceHandle) -> String {
  self.type_name
}

///|
/// Return `qos` metadata or state for this ServiceHandle.
pub fn ServiceHandle::qos(self : ServiceHandle) -> @rmw.Qos {
  self.qos
}

///|
/// Return `request_type_hash` metadata or state for this ServiceHandle.
pub fn ServiceHandle::request_type_hash(self : ServiceHandle) -> String {
  self.request_type_hash
}

///|
/// Return `response_type_hash` metadata or state for this ServiceHandle.
pub fn ServiceHandle::response_type_hash(self : ServiceHandle) -> String {
  self.response_type_hash
}

///|
/// Return the number of matched remote service clients.
pub fn ServiceHandle::matched_client_count(
  self : ServiceHandle,
) -> Result[Int32, @errors.RosError] {
  self.participant.shared.core.service_matched_client_count(self.id)
}

///|
/// Return the number of buffered requests for this server.
pub fn ServiceHandle::pending_request_count(
  self : ServiceHandle,
) -> Result[Int32, @errors.RosError] {
  self.participant.shared.core.service_pending_request_count(self.id)
}

///|
/// Return whether this handle is still usable.
pub fn ServiceHandle::is_active(self : ServiceHandle) -> Bool {
  !self.closed && !self.participant.is_closed()
}
