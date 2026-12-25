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
fn publisher_publish_impl(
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
/// Publish one serialized payload. The core advances immediately and its
/// effects are sent by the driver in FIFO order.
pub fn PublisherHandle::publish(
  self : PublisherHandle,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  publisher_publish_impl(self, payload)
}

///|
fn publisher_close_impl(
  self : PublisherHandle,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  // Mark the handle closed before touching the core. The core removes the
  // local endpoint and detaches targets even when disposing the SEDP endpoint
  // reports an error, so the handle must never become retryable and leave a
  // ghost endpoint behind. The first close still reports that error.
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
/// Close the publisher and dispose its SEDP endpoint. Idempotent.
pub fn PublisherHandle::close(
  self : PublisherHandle,
) -> Result[Unit, @errors.RosError] {
  publisher_close_impl(self)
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
fn subscription_close_impl(
  self : SubscriptionHandle,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  // See `publisher_close_impl`: the core cleans up the endpoint on failure, so
  // the handle stays closed and only the first close returns an error.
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
/// Close the subscription, discard queued samples, and dispose its SEDP
/// endpoint. Idempotent; wakes blocked `take` waiters.
pub fn SubscriptionHandle::close(
  self : SubscriptionHandle,
) -> Result[Unit, @errors.RosError] {
  subscription_close_impl(self)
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
fn client_request_impl(
  self : ClientHandle,
  payload : Bytes,
  deadline_ms? : Int64,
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
    deadline_ms?,
  )
  match result {
    Ok(_) => self.participant.shared.drain_core_locked()
    Err(_) => self.participant.shared.drain_core_always()
  }
  result
}

///|
/// Send one serialized request and return its opaque correlation token.
///
/// The request requires a bidirectionally matched server: both the request
/// and response endpoints must have a matched remote target. When unmatched it
/// returns `InvalidState` immediately without sending, advancing the request
/// sequence number, or issuing a token. Waiting for a match is the caller's
/// responsibility; the transport `RosServiceClient::call` performs that wait,
/// while raw runtime callers must wait explicitly. The token never expires and
/// stays valid until its response is consumed, `cancel_request` is called, or
/// the client closes.
pub fn ClientHandle::request(
  self : ClientHandle,
  payload : Bytes,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  client_request_impl(self, payload)
}

///|
/// Send one serialized request with an absolute deadline and return its
/// opaque correlation token. Once the deadline passes, the request expires and
/// late responses are dropped. `deadline_ms` must be strictly after the current
/// time; a past or current deadline returns `InvalidArgument` without sending,
/// advancing the request sequence number, or issuing a token. Match
/// requirements are the same as `request`.
pub fn ClientHandle::request_until(
  self : ClientHandle,
  payload : Bytes,
  deadline_ms : Int64,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  client_request_impl(self, payload, deadline_ms~)
}

///|
/// Cancel an outstanding request and discard any buffered response for it.
/// Cancelling is idempotent.
pub fn ClientHandle::cancel_request(
  self : ClientHandle,
  token : @rmw.RequestToken,
) -> Result[Unit, @errors.RosError] {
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
  let result = self.participant.shared.core.cancel_request(self.id, token)
  self.participant.shared.drain_core_locked()
  self.participant.shared.notify()
  result
}

///|
fn client_try_receive_response_impl(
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
  let result = self.participant.shared.core.take_response_now(
    self.id,
    token,
    @async.now(),
  )
  self.participant.shared.drain_core_locked()
  result
}

///|
/// Take a matching response without blocking. Returns `Ok(None)` when the
/// token is still outstanding.
pub fn ClientHandle::try_receive_response(
  self : ClientHandle,
  token : @rmw.RequestToken,
) -> Result[Bytes?, @errors.RosError] {
  client_try_receive_response_impl(self, token)
}

///|
/// Wait for the response matching `token`. Returns an error when the handle or
/// participant closes while waiting. When `timeout_ms` is supplied, the wait
/// is bounded and a `Timeout` error is returned if no response arrives in
/// time; omitting it waits until a response arrives or the handle/participant
/// closes.
///
/// A wait timeout only bounds waiting: it does not cancel the request or
/// remove its token. Use `cancel_request` to release a token that will no
/// longer be waited on. A token issued by `request_until` can also expire and
/// then reports `Timeout` on the next check.
pub async fn ClientHandle::receive_response(
  self : ClientHandle,
  token : @rmw.RequestToken,
  timeout_ms? : Int32,
) -> Result[Bytes, @errors.RosError] {
  let timeout_message = match timeout_ms {
    Some(timeout) =>
      if timeout <= 0 {
        return Err(
          @errors.RosError::invalid_argument(
            "the service response timeout must be positive",
          ),
        )
      } else {
        "the service response wait timed out after " +
        timeout.to_string() +
        " ms"
      }
    None => ""
  }
  let deadline : Int64? = match timeout_ms {
    Some(timeout) => Some(@async.now() + timeout.to_int64())
    None => None
  }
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
    match deadline {
      Some(deadline) => {
        let remaining = deadline - @async.now()
        if remaining <= 0L {
          return Err(@errors.RosError::timeout(timeout_message))
        }
        let wait_ms = if remaining > RUNTIME_MAX_TIMEOUT_MS {
          RUNTIME_MAX_TIMEOUT_MS.to_int()
        } else {
          remaining.to_int()
        }
        match
          @async.with_timeout_opt(wait_ms, async fn() {
            self.participant.wait_for_change(version)
          }) {
          None => continue
          Some(_) => ()
        }
      }
      None => self.participant.wait_for_change(version)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("the service response wait stopped"))
  }
}

///|
/// Send one request and wait for its response.
///
/// When `timeout_ms` is supplied it bounds the whole call: the request is
/// issued with an absolute deadline and the response wait uses the remaining
/// time. On timeout or any other failure the request token is cancelled so a
/// late response is not delivered. Omitting `timeout_ms` issues a request
/// without a deadline; a failure still cancels the token.
///
/// A call does not wait for a server match. Because a request requires a
/// bidirectionally matched server, an unmatched call fails immediately with
/// `InvalidState` instead of waiting until `timeout_ms`; only the transport
/// `RosServiceClient::call` waits for a match within its deadline.
pub async fn ClientHandle::call(
  self : ClientHandle,
  payload : Bytes,
  timeout_ms? : Int32,
) -> Result[Bytes, @errors.RosError] {
  let deadline : Int64? = match timeout_ms {
    Some(timeout) =>
      if timeout <= 0 {
        return Err(
          @errors.RosError::invalid_argument(
            "the service response timeout must be positive",
          ),
        )
      } else {
        Some(@async.now() + timeout.to_int64())
      }
    None => None
  }
  let token = match deadline {
    Some(value) => self.request_until(payload, value)
    None => self.request(payload)
  }
  let token = match token {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response = match deadline {
    Some(value) => {
      let remaining = value - @async.now()
      if remaining <= 0L {
        let message = match timeout_ms {
          Some(timeout) =>
            "the service call timed out after " + timeout.to_string() + " ms"
          None => "the service call timed out"
        }
        Err(@errors.RosError::timeout(message))
      } else {
        let wait_ms = if remaining > RUNTIME_MAX_TIMEOUT_MS {
          RUNTIME_MAX_TIMEOUT_MS.to_int()
        } else {
          remaining.to_int()
        }
        self.receive_response(token, timeout_ms=wait_ms)
      }
    }
    None => self.receive_response(token)
  }
  match response {
    Ok(value) => Ok(value)
    Err(message) => {
      ignore(self.cancel_request(token))
      Err(message)
    }
  }
}

///|
fn client_close_impl(self : ClientHandle) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  // See `publisher_close_impl`: both request/response endpoints are cleaned up
  // by the core even when closing reports an error.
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
/// Close the service client and dispose its request/response endpoints.
/// Idempotent; wakes blocked response waiters.
pub fn ClientHandle::close(
  self : ClientHandle,
) -> Result[Unit, @errors.RosError] {
  client_close_impl(self)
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
fn service_respond_impl(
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
/// Send a response for a previously taken request. Core updates are
/// synchronous; the driver sends the resulting datagrams.
pub fn ServiceHandle::respond(
  self : ServiceHandle,
  request : @rmw.ServiceRequest,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  service_respond_impl(self, request, payload)
}

///|
/// Release a taken request that will not be answered without sending a
/// response. Discarding is idempotent.
pub fn ServiceHandle::discard_request(
  self : ServiceHandle,
  request : @rmw.ServiceRequest,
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
  let result = self.participant.shared.core.discard_request(self.id, request)
  self.participant.shared.drain_core_locked()
  result
}

///|
fn service_close_impl(self : ServiceHandle) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  // See `publisher_close_impl`: both request/response endpoints are cleaned up
  // by the core even when closing reports an error.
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
/// Close the service server and dispose its request/response endpoints.
/// Idempotent; wakes blocked request waiters.
pub fn ServiceHandle::close(
  self : ServiceHandle,
) -> Result[Unit, @errors.RosError] {
  service_close_impl(self)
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

///|
pub impl @rmw.Publisher for PublisherHandle with fn publish(self, payload) {
  publisher_publish_impl(self, payload)
}

///|
pub impl @rmw.Publisher for PublisherHandle with fn topic_name(self) {
  self.topic_name
}

///|
pub impl @rmw.Publisher for PublisherHandle with fn type_name(self) {
  self.type_name
}

///|
pub impl @rmw.Publisher for PublisherHandle with fn type_hash(self) {
  self.type_hash
}

///|
pub impl @rmw.Publisher for PublisherHandle with fn qos(self) {
  self.qos
}

///|
pub impl @rmw.Publisher for PublisherHandle with fn close(self) {
  publisher_close_impl(self)
}

///|
pub impl @rmw.Subscription for SubscriptionHandle with fn take_now(self) {
  self.try_take()
}

///|
pub impl @rmw.Subscription for SubscriptionHandle with fn topic_name(self) {
  self.topic_name
}

///|
pub impl @rmw.Subscription for SubscriptionHandle with fn type_name(self) {
  self.type_name
}

///|
pub impl @rmw.Subscription for SubscriptionHandle with fn type_hash(self) {
  self.type_hash
}

///|
pub impl @rmw.Subscription for SubscriptionHandle with fn qos(self) {
  self.qos
}

///|
pub impl @rmw.Subscription for SubscriptionHandle with fn close(self) {
  subscription_close_impl(self)
}

///|
pub impl @rmw.Client for ClientHandle with fn request(self, payload) {
  client_request_impl(self, payload)
}

///|
pub impl @rmw.Client for ClientHandle with fn request_until(
  self,
  payload,
  deadline_ms,
) {
  client_request_impl(self, payload, deadline_ms~)
}

///|
pub impl @rmw.Client for ClientHandle with fn cancel_request(self, token) {
  self.cancel_request(token)
}

///|
pub impl @rmw.Client for ClientHandle with fn try_receive_response(self, token) {
  client_try_receive_response_impl(self, token)
}

///|
pub impl @rmw.Client for ClientHandle with fn service_name(self) {
  self.service_name
}

///|
pub impl @rmw.Client for ClientHandle with fn type_name(self) {
  self.type_name
}

///|
pub impl @rmw.Client for ClientHandle with fn qos(self) {
  self.qos
}

///|
pub impl @rmw.Client for ClientHandle with fn close(self) {
  client_close_impl(self)
}

///|
pub impl @rmw.Service for ServiceHandle with fn take_request_now(self) {
  self.try_take_request()
}

///|
pub impl @rmw.Service for ServiceHandle with fn respond(self, request, payload) {
  service_respond_impl(self, request, payload)
}

///|
pub impl @rmw.Service for ServiceHandle with fn discard_request(self, request) {
  self.discard_request(request)
}

///|
pub impl @rmw.Service for ServiceHandle with fn service_name(self) {
  self.service_name
}

///|
pub impl @rmw.Service for ServiceHandle with fn type_name(self) {
  self.type_name
}

///|
pub impl @rmw.Service for ServiceHandle with fn qos(self) {
  self.qos
}

///|
pub impl @rmw.Service for ServiceHandle with fn close(self) {
  service_close_impl(self)
}
