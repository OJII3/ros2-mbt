///|
/// A local publisher handle. Core updates are synchronous; outgoing datagrams
/// are queued in the runtime FIFO outbox and sent by the participant driver.
pub struct PublisherHandle {
  priv participant : DdsParticipant
  priv id : UInt64
  priv gid : @rtps_core.Guid
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : @rmw.Qos
  priv mut closed : Bool
}

///|
fn PublisherHandle::ensure_active(
  self : PublisherHandle,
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
  Ok(())
}

///|
fn publisher_publish_impl(
  self : PublisherHandle,
  payload : BytesView,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = shared.core.publish_view(self.id, payload, @async.now())
    match result {
      Ok(_) => shared.drain_core_locked()
      Err(_) => shared.drain_core_after_error()
    }
    result
  })
}

///|
/// Publish one serialized payload. The core advances immediately and its
/// effects are sent by the driver in FIFO order.
pub fn PublisherHandle::publish(
  self : PublisherHandle,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  publisher_publish_impl(self, payload.exact_view())
}

///|
/// Publish one serialized payload view. The core advances immediately and its
/// effects are sent by the driver in FIFO order. The payload is not copied and
/// its backing bytes are retained by writer state or history, so pass an exact
/// view; a subview may keep the entire backing buffer alive.
pub fn PublisherHandle::publish_view(
  self : PublisherHandle,
  payload : BytesView,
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
  self.closed = true
  if self.participant.is_closed() {
    return Ok(())
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = shared.core.close_publisher(self.id, @async.now())
    shared.drain_core_locked()
    shared.notify()
    result
  })
}

///|
/// Close the publisher and dispose its SEDP endpoint. Idempotent.
pub fn PublisherHandle::close(
  self : PublisherHandle,
) -> Result[Unit, @errors.RosError] {
  publisher_close_impl(self)
}

///|
pub fn PublisherHandle::topic_name(self : PublisherHandle) -> String {
  self.topic_name
}

///|
pub fn PublisherHandle::type_name(self : PublisherHandle) -> String {
  self.type_name
}

///|
pub fn PublisherHandle::type_hash(self : PublisherHandle) -> String {
  self.type_hash
}

///|
/// Return the publisher endpoint GUID. `Guid::to_bytes` is the 16-byte GID
/// reported for this publisher in the ROS graph and by
/// `rmw_get_gid_for_publisher`.
pub fn PublisherHandle::gid(self : PublisherHandle) -> @rtps_core.Guid {
  self.gid
}

///|
pub fn PublisherHandle::qos(self : PublisherHandle) -> @rmw.Qos {
  self.qos
}

///|
/// Return the number of matched remote subscriptions. Returns `InvalidState`
/// when the handle or its participant is closed, and `NotFound` when the core
/// does not know the publisher.
pub fn PublisherHandle::subscriber_count(
  self : PublisherHandle,
) -> Result[Int32, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    shared.core.publisher_matched_subscription_count(self.id)
  })
}

///|
/// Return the maximum retained reliable history length across matched
/// remote subscriptions. Returns `InvalidState` when the handle or its
/// participant is closed.
pub fn PublisherHandle::history_length(
  self : PublisherHandle,
) -> Result[Int32, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() { shared.core.publisher_history_length(self.id) })
}

///|
pub fn PublisherHandle::is_active(self : PublisherHandle) -> Bool {
  !self.closed && !self.participant.is_closed()
}

///|
pub struct SubscriptionHandle {
  priv participant : DdsParticipant
  priv id : UInt64
  priv gid : @rtps_core.Guid
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : @rmw.Qos
  priv mut closed : Bool
}

///|
fn SubscriptionHandle::ensure_active(
  self : SubscriptionHandle,
) -> Result[Unit, @errors.RosError] {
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
  Ok(())
}

///|
/// Take one buffered sample without blocking. Returns `Ok(None)` when the
/// queue is empty.
pub fn SubscriptionHandle::try_take(
  self : SubscriptionHandle,
) -> Result[Bytes?, @errors.RosError] {
  match self.try_take_with_info() {
    Ok(Some(sample)) => Ok(Some(sample.payload()))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Errors match `try_take`.
pub fn SubscriptionHandle::try_take_with_info(
  self : SubscriptionHandle,
) -> Result[@dds_core.SubscriptionSample?, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = shared.core.take_now_with_info(self.id, @async.now())
    shared.drain_core_locked()
    result
  })
}

///|
/// Wait for the next sample. Returns an error when the handle or participant
/// closes while waiting (and wakes blocked waiters on close).
pub async fn SubscriptionHandle::take(
  self : SubscriptionHandle,
) -> Result[Bytes?, @errors.RosError] {
  while true {
    match self.ensure_active() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    let version = self.participant.change_version()
    match self.try_take() {
      Ok(Some(sample)) => return Ok(Some(sample))
      Ok(None) => ()
      Err(message) => return Err(message)
    }
    match self.ensure_active() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    match self.participant.ensure_driver_ready() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    self.participant.wait_for_change(version)
  } nobreak {
    Err(@errors.RosError::invalid_state("the subscription take stopped"))
  }
}

///|
/// Returns an error when the handle or participant closes while waiting.
pub async fn SubscriptionHandle::take_with_info(
  self : SubscriptionHandle,
) -> Result[@dds_core.SubscriptionSample?, @errors.RosError] {
  while true {
    match self.ensure_active() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    let version = self.participant.change_version()
    match self.try_take_with_info() {
      Ok(Some(sample)) => return Ok(Some(sample))
      Ok(None) => ()
      Err(message) => return Err(message)
    }
    match self.ensure_active() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    match self.participant.ensure_driver_ready() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    self.participant.wait_for_change(version)
  } nobreak {
    Err(
      @errors.RosError::invalid_state("the subscription take with info stopped"),
    )
  }
}

///|
fn subscription_close_impl(
  self : SubscriptionHandle,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  if self.participant.is_closed() {
    return Ok(())
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = shared.core.close_subscription(self.id, @async.now())
    shared.drain_core_locked()
    shared.notify()
    result
  })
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
pub fn SubscriptionHandle::topic_name(self : SubscriptionHandle) -> String {
  self.topic_name
}

///|
pub fn SubscriptionHandle::type_name(self : SubscriptionHandle) -> String {
  self.type_name
}

///|
pub fn SubscriptionHandle::type_hash(self : SubscriptionHandle) -> String {
  self.type_hash
}

///|
pub fn SubscriptionHandle::gid(self : SubscriptionHandle) -> @rtps_core.Guid {
  self.gid
}

///|
pub fn SubscriptionHandle::qos(self : SubscriptionHandle) -> @rmw.Qos {
  self.qos
}

///|
/// Return the number of matched remote publications. Returns `InvalidState`
/// when the handle or its participant is closed, and `NotFound` when the core
/// does not know the subscription.
pub fn SubscriptionHandle::matched_publication_count(
  self : SubscriptionHandle,
) -> Result[Int32, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    shared.core.subscription_matched_publication_count(self.id)
  })
}

///|
/// Return the number of unexpired buffered samples. Returns `InvalidState`
/// when the handle or its participant is closed.
pub fn SubscriptionHandle::queue_length(
  self : SubscriptionHandle,
) -> Result[Int32, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    shared.core.subscription_queue_length(self.id, @async.now())
  })
}

///|
pub fn SubscriptionHandle::is_active(self : SubscriptionHandle) -> Bool {
  !self.closed && !self.participant.is_closed()
}

///|
pub struct ClientHandle {
  priv participant : DdsParticipant
  priv id : UInt64
  priv request_writer_gid : @rtps_core.Guid
  priv response_reader_gid : @rtps_core.Guid
  priv service_name : String
  priv type_name : String
  priv request_type_hash : String
  priv response_type_hash : String
  priv qos : @rmw.Qos
  priv mut closed : Bool
}

///|
/// Return `InvalidState` when the service client handle or its participant is
/// closed.
fn ClientHandle::ensure_active(
  self : ClientHandle,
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
  Ok(())
}

///|
fn client_request_impl(
  self : ClientHandle,
  payload : Bytes,
  deadline_ms? : Int64,
  relaxed~ : Bool = false,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let now = @async.now()
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = if relaxed {
      shared.core.request_relaxed(self.id, payload, now, deadline_ms?)
    } else {
      shared.core.request(self.id, payload, now, deadline_ms?)
    }
    match result {
      Ok(_) => shared.drain_core_locked()
      Err(_) => shared.drain_core_after_error()
    }
    result
  })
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
/// Succeeds without a matched server.
pub fn ClientHandle::request_relaxed(
  self : ClientHandle,
  payload : Bytes,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  client_request_impl(self, payload, relaxed=true)
}

///|
/// Deadline validation and errors match `request_until`; the match requirement
/// is relaxed as in `request_relaxed`.
pub fn ClientHandle::request_relaxed_until(
  self : ClientHandle,
  payload : Bytes,
  deadline_ms : Int64,
) -> Result[@rmw.RequestToken, @errors.RosError] {
  client_request_impl(self, payload, deadline_ms~, relaxed=true)
}

///|
/// Cancel an outstanding request and discard any buffered response for it.
/// Cancelling is idempotent.
pub fn ClientHandle::cancel_request(
  self : ClientHandle,
  token : @rmw.RequestToken,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = shared.core.cancel_request(self.id, token)
    shared.drain_core_locked()
    shared.notify()
    result
  })
}

///|
pub fn ClientHandle::try_receive_response(
  self : ClientHandle,
  token : @rmw.RequestToken,
) -> Result[Bytes?, @errors.RosError] {
  match self.try_receive_response_with_info(token) {
    Ok(Some(response)) => Ok(Some(response.payload()))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Errors match `try_receive_response`.
pub fn ClientHandle::try_receive_response_with_info(
  self : ClientHandle,
  token : @rmw.RequestToken,
) -> Result[@dds_core.ServiceResponse?, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = shared.core.take_response_now_with_info(
      self.id,
      token,
      @async.now(),
    )
    shared.drain_core_locked()
    result
  })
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
    match self.ensure_active() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    let version = self.participant.change_version()
    match self.try_receive_response(token) {
      Ok(Some(response)) => return Ok(response)
      Ok(None) => ()
      Err(message) => return Err(message)
    }
    match self.ensure_active() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    match self.participant.ensure_driver_ready() {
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
  self.closed = true
  if self.participant.is_closed() {
    return Ok(())
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = shared.core.close_client(self.id, @async.now())
    shared.drain_core_locked()
    shared.notify()
    result
  })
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
pub fn ClientHandle::service_name(self : ClientHandle) -> String {
  self.service_name
}

///|
pub fn ClientHandle::type_name(self : ClientHandle) -> String {
  self.type_name
}

///|
pub fn ClientHandle::qos(self : ClientHandle) -> @rmw.Qos {
  self.qos
}

///|
pub fn ClientHandle::request_type_hash(self : ClientHandle) -> String {
  self.request_type_hash
}

///|
pub fn ClientHandle::response_type_hash(self : ClientHandle) -> String {
  self.response_type_hash
}

///|
/// Return the request writer GUID of the client. `Guid::to_bytes` is the
/// 16-byte GID reported for the client in the ROS graph and by
/// `rmw_get_gid_for_client`.
pub fn ClientHandle::gid(self : ClientHandle) -> @rtps_core.Guid {
  self.request_writer_gid
}

///|
pub fn ClientHandle::request_writer_gid(self : ClientHandle) -> @rtps_core.Guid {
  self.request_writer_gid
}

///|
pub fn ClientHandle::response_reader_gid(
  self : ClientHandle,
) -> @rtps_core.Guid {
  self.response_reader_gid
}

///|
/// Return the number of matched remote service servers. Returns `InvalidState`
/// when the handle or its participant is closed, and `NotFound` when the core
/// does not know the client.
pub fn ClientHandle::matched_server_count(
  self : ClientHandle,
) -> Result[Int32, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    shared.core.client_matched_server_count(self.id)
  })
}

///|
/// Return the number of unexpired pending responses. Returns `InvalidState`
/// when the handle or its participant is closed.
pub fn ClientHandle::pending_response_count(
  self : ClientHandle,
) -> Result[Int32, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    shared.core.client_pending_response_count(self.id, @async.now())
  })
}

///|
pub fn ClientHandle::is_active(self : ClientHandle) -> Bool {
  !self.closed && !self.participant.is_closed()
}

///|
pub fn request_token_sequence_number(token : @rmw.RequestToken) -> Int64? {
  @dds_core.request_token_sequence_number(token)
}

///|
pub struct ServiceHandle {
  priv participant : DdsParticipant
  priv id : UInt64
  priv request_reader_gid : @rtps_core.Guid
  priv response_writer_gid : @rtps_core.Guid
  priv service_name : String
  priv type_name : String
  priv request_type_hash : String
  priv response_type_hash : String
  priv qos : @rmw.Qos
  priv mut closed : Bool
}

///|
/// Return `InvalidState` when the service server handle or its participant is
/// closed.
fn ServiceHandle::ensure_active(
  self : ServiceHandle,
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
  Ok(())
}

///|
/// Take one pending request without blocking. Returns `Ok(None)` when no
/// request is buffered.
pub fn ServiceHandle::try_take_request(
  self : ServiceHandle,
) -> Result[@rmw.ServiceRequest?, @errors.RosError] {
  match self.try_take_request_with_info() {
    Ok(Some(sample)) => Ok(Some(sample.request()))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Errors match `try_take_request`.
pub fn ServiceHandle::try_take_request_with_info(
  self : ServiceHandle,
) -> Result[@dds_core.ServiceRequestSample?, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = shared.core.take_request_now_with_info(self.id, @async.now())
    shared.drain_core_locked()
    result
  })
}

///|
/// Wait for the next service request. Returns an error when the handle or
/// participant closes while waiting.
pub async fn ServiceHandle::take_request(
  self : ServiceHandle,
) -> Result[@rmw.ServiceRequest?, @errors.RosError] {
  while true {
    match self.ensure_active() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    let version = self.participant.change_version()
    match self.try_take_request() {
      Ok(Some(request)) => return Ok(Some(request))
      Ok(None) => ()
      Err(message) => return Err(message)
    }
    match self.ensure_active() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    match self.participant.ensure_driver_ready() {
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
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = shared.core.respond(self.id, request, payload, @async.now())
    match result {
      Ok(_) => shared.drain_core_locked()
      Err(_) => shared.drain_core_after_error()
    }
    result
  })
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
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = shared.core.discard_request(self.id, request)
    shared.drain_core_locked()
    result
  })
}

///|
fn service_close_impl(self : ServiceHandle) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  if self.participant.is_closed() {
    return Ok(())
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    let result = shared.core.close_service(self.id, @async.now())
    shared.drain_core_locked()
    shared.notify()
    result
  })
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
pub fn ServiceHandle::service_name(self : ServiceHandle) -> String {
  self.service_name
}

///|
pub fn ServiceHandle::type_name(self : ServiceHandle) -> String {
  self.type_name
}

///|
pub fn ServiceHandle::gid(self : ServiceHandle) -> @rtps_core.Guid {
  self.response_writer_gid
}

///|
pub fn ServiceHandle::response_writer_gid(
  self : ServiceHandle,
) -> @rtps_core.Guid {
  self.response_writer_gid
}

///|
pub fn ServiceHandle::request_reader_gid(
  self : ServiceHandle,
) -> @rtps_core.Guid {
  self.request_reader_gid
}

///|
pub fn ServiceHandle::qos(self : ServiceHandle) -> @rmw.Qos {
  self.qos
}

///|
pub fn ServiceHandle::request_type_hash(self : ServiceHandle) -> String {
  self.request_type_hash
}

///|
pub fn ServiceHandle::response_type_hash(self : ServiceHandle) -> String {
  self.response_type_hash
}

///|
/// Return the number of matched remote service clients. Returns `InvalidState`
/// when the handle or its participant is closed, and `NotFound` when the core
/// does not know the service server.
pub fn ServiceHandle::matched_client_count(
  self : ServiceHandle,
) -> Result[Int32, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    shared.core.service_matched_client_count(self.id)
  })
}

///|
/// Return the number of unexpired pending requests. Returns `InvalidState`
/// when the handle or its participant is closed.
pub fn ServiceHandle::pending_request_count(
  self : ServiceHandle,
) -> Result[Int32, @errors.RosError] {
  match self.ensure_active() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let shared = self.participant.shared
  shared.with_core_locked(fn() {
    shared.core.service_pending_request_count(self.id, @async.now())
  })
}

///|
pub fn ServiceHandle::is_active(self : ServiceHandle) -> Bool {
  !self.closed && !self.participant.is_closed()
}

///|
pub impl @rmw.Publisher for PublisherHandle with fn publish(self, payload) {
  publisher_publish_impl(self, payload.exact_view())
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
  self.try_receive_response(token)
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
