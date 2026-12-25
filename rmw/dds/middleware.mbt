///|
priv struct MiddlewareEndpointInfo {
  topic_name : String
  type_name : String
  ros_topic_name : String
  ros_type_name : String
  type_hash : String
  qos : MiddlewareQos
  ros_qos : @rmw.Qos
}

///|
/// DDS transport type used by the ROS layer: `MiddlewareQos`.
pub struct MiddlewareQos {
  priv backend : @rtps_discovery.SedpQos
  priv configured : @rmw.Qos?
}

///|
/// DDS transport type used by the ROS layer: `RosMiddleware`.
pub struct RosMiddleware {
  priv participant : RosParticipant
  priv dispatcher : RosEndpointDispatcher
  priv lock : @async.Mutex
  priv mut closed : Bool
}

///|
/// DDS transport type used by the ROS layer: `MiddlewareIncoming`.
pub struct MiddlewareIncoming {
  priv message : @core.Message
  priv source : @socket.Addr
}

///|
/// Create an incoming datagram wrapper.
pub fn MiddlewareIncoming::new(
  message : @core.Message,
  source : @socket.Addr,
) -> MiddlewareIncoming {
  { message, source, }
}

///|
/// Return the RTPS message carried by this incoming datagram.
pub fn MiddlewareIncoming::message(self : MiddlewareIncoming) -> @core.Message {
  self.message
}

///|
/// Return the UDP source address of this incoming datagram.
pub fn MiddlewareIncoming::source(self : MiddlewareIncoming) -> @socket.Addr {
  self.source
}

///|
/// DDS transport type used by the ROS layer: `MiddlewareDiscovery`.
pub struct MiddlewareDiscovery {
  priv event : @rtps_discovery.DiscoveryEvent
}

///|
/// Return the discovery event carried by this notification.
pub fn MiddlewareDiscovery::event(
  self : MiddlewareDiscovery,
) -> @rtps_discovery.DiscoveryEvent {
  self.event
}

///|
priv struct RosServiceResponseSample {
  data : @core.DataSubmessage
  source : @socket.Addr
}

///|
priv struct MiddlewareServiceClient {
  request_writer : @wire.ReliableDataWriter
  response_reader : @wire.ReliableDataReaderSession
  response_reader_guid : @core.Guid
  wire_format : RosServiceWireFormat
  payload_client_id : UInt64
  request_writer_id : @core.EntityId
  response_reader_id : @core.EntityId
  request_subscription_guid : @core.Guid
  response_publication_guid : @core.Guid
  dispatch : RosDispatchOwnership
  route_ids : Array[UInt64]
  responses : Array[RosServiceResponseSample]
  issued_requests : Array[@core.SampleIdentity]
  consumed_requests : Array[@core.SampleIdentity]
  participant : RosParticipant?
  mut control_pending : Int32
  signal : RosDispatchSignal
}

///|
/// DDS transport API used by the ROS layer: `new`.
pub fn RosMiddleware::new(
  participant : RosParticipant,
  dispatcher : RosEndpointDispatcher,
  lock : @async.Mutex,
) -> RosMiddleware {
  { participant, dispatcher, lock, closed: false, }
}

///|
/// Check that the middleware and its participant are still usable.
fn RosMiddleware::ensure_open(
  self : RosMiddleware,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the ROS middleware is closed"))
  }
  self.participant.ensure_usable()
}

///|
/// Track an endpoint signal so closing the middleware wakes and closes it.
fn RosMiddleware::track_signal(
  self : RosMiddleware,
  signal : RosDispatchSignal,
) -> Unit {
  self.dispatcher.track_signal(signal)
}

///|
/// Stop tracking an endpoint signal when the endpoint closes so long-lived
/// middleware does not retain closed endpoint signals.
fn RosMiddleware::untrack_signal(
  self : RosMiddleware,
  signal : RosDispatchSignal,
) -> Unit {
  self.dispatcher.untrack_signal(signal)
}

///|
fn MiddlewareServiceClient::new_with_dispatch(
  config : RosServiceClientConfig,
  wire_format : RosServiceWireFormat,
  dispatch : RosDispatchOwnership,
) -> Result[MiddlewareServiceClient, @errors.RosError] {
  let service = config.service
  match
    validate_service_endpoint(
      config.request_subscription,
      Subscription,
      service.dds_request_name(),
      service.dds_request_type_name(),
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  match
    validate_service_endpoint(
      config.response_publication,
      Publication,
      service.dds_response_name(),
      service.dds_response_type_name(),
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  match
    validate_service_endpoint_pair(
      config.request_subscription,
      config.response_publication,
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let request_writer_config = match
    @discovery.wire_writer_config_for_subscription(
      config.request_socket,
      config.guid_prefix,
      config.vendor_id,
      config.request_writer_id,
      config.request_subscription,
      config.first_request_sequence_number,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let request_writer = match
    @wire.ReliableDataWriter::new(request_writer_config) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_reader_config = match
    @discovery.wire_reader_session_config_for_publication(
      config.response_socket,
      config.guid_prefix,
      config.vendor_id,
      config.response_reader_id,
      config.response_publication,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_reader = match
    @wire.ReliableDataReaderSession::new(response_reader_config) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let client = MiddlewareServiceClient::{
    request_writer,
    response_reader,
    response_reader_guid: @core.Guid::new(
      config.guid_prefix,
      config.response_reader_id,
    ),
    wire_format,
    payload_client_id: service_payload_client_id(
      @core.Guid::new(config.guid_prefix, config.request_writer_id),
    ),
    request_writer_id: config.request_writer_id,
    response_reader_id: config.response_reader_id,
    request_subscription_guid: config.request_subscription.endpoint_guid(),
    response_publication_guid: config.response_publication.endpoint_guid(),
    dispatch,
    route_ids: [],
    responses: [],
    issued_requests: [],
    consumed_requests: [],
    participant: dispatch.pump(),
    control_pending: 0,
    signal: RosDispatchSignal::new(),
  }
  client.register_routes()
  Ok(client)
}

///|
fn MiddlewareServiceClient::register_routes(
  self : MiddlewareServiceClient,
) -> Unit {
  match self.dispatch {
    DirectSocket => ()
    Dispatched(dispatcher, _) => {
      dispatcher.track_signal(self.signal)
      let wake = fn() { self.signal.notify() }
      let writer_route = dispatcher.register(
        Writer,
        self.request_writer_id,
        self.request_subscription_guid,
        async fn(message, source) { self.handle_message_inner(message, source) },
        wake,
      )
      self.route_ids.push(writer_route)
      let reader_route = dispatcher.register(
        Reader,
        self.response_reader_id,
        self.response_publication_guid,
        async fn(message, source) { self.handle_message_inner(message, source) },
        wake,
      )
      self.route_ids.push(reader_route)
    }
  }
}

///|
fn MiddlewareServiceClient::ensure_usable(
  self : MiddlewareServiceClient,
) -> Result[Unit, @errors.RosError] {
  if self.signal.closed {
    return Err(
      @errors.RosError::invalid_state("the ROS service client is closed"),
    )
  }
  match self.participant {
    Some(participant) => participant.ensure_usable()
    None => Ok(())
  }
}

///|
fn MiddlewareServiceClient::find_issued_request(
  self : MiddlewareServiceClient,
  request_identity : @core.SampleIdentity,
) -> Int32? {
  self.issued_requests.search_by(fn(entry) { entry == request_identity })
}

///|
/// Record an issued request token while keeping the outstanding token table
/// bounded. Oldest unresponded tokens are evicted first.
fn MiddlewareServiceClient::record_issued_request(
  self : MiddlewareServiceClient,
  request_identity : @core.SampleIdentity,
) -> Unit {
  if self.find_issued_request(request_identity) is Some(_) {
    return
  }
  while self.issued_requests.length() >= ROS_SERVICE_ISSUED_REQUEST_CAPACITY {
    ignore(self.issued_requests.remove(0))
  }
  self.issued_requests.push(request_identity)
}

///|
fn MiddlewareServiceClient::was_request_consumed(
  self : MiddlewareServiceClient,
  request_identity : @core.SampleIdentity,
) -> Bool {
  self.consumed_requests.any(fn(entry) { entry == request_identity })
}

///|
fn MiddlewareServiceClient::validate_request_token(
  self : MiddlewareServiceClient,
  request_identity : @core.SampleIdentity,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_usable() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.find_issued_request(request_identity) is Some(_) {
    return Ok(())
  }
  if self.was_request_consumed(request_identity) {
    return Err(
      @errors.RosError::invalid_state(
        "the service response token has already been consumed",
      ),
    )
  }
  Err(
    @errors.RosError::invalid_argument(
      "the service response token does not belong to this service client",
    ),
  )
}

///|
fn MiddlewareServiceClient::consume_request_token(
  self : MiddlewareServiceClient,
  request_identity : @core.SampleIdentity,
) -> Unit {
  match self.find_issued_request(request_identity) {
    Some(index) => ignore(self.issued_requests.remove(index))
    None => ()
  }
  if self.consumed_requests.length() >= ROS_SERVICE_ISSUED_REQUEST_CAPACITY {
    ignore(self.consumed_requests.remove(0))
  }
  self.consumed_requests.push(request_identity)
}

///|
async fn MiddlewareServiceClient::request(
  self : MiddlewareServiceClient,
  serialized_request : Bytes,
) -> Result[@core.SampleIdentity, @errors.RosError] {
  match self.ensure_usable() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  let identity = match self.wire_format {
    DdsRpcInline => {
      let related_identity = @core.SampleIdentity::unknown_sequence(
        self.response_reader_guid,
      )
      match
        self.request_writer.write(
          serialized_request,
          related_sample_identity=related_identity,
        ) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
    }
    CycloneDdsPayload => {
      let header = @ros_types.RosServicePayloadHeader::new(
        self.payload_client_id,
        self.request_writer.next_sequence_number(),
      )
      let payload = match header.to_cdr_payload(serialized_request) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      match self.request_writer.write(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
    }
  }
  match self.request_writer.send_heartbeat() {
    Ok(_) =>
      match
        @core.SampleIdentity::new(
          self.response_reader_guid,
          identity.sequence_number(),
        ) {
        Ok(value) =>
          match self.ensure_usable() {
            Err(message) => Err(message)
            Ok(_) => {
              self.record_issued_request(value)
              Ok(value)
            }
          }
        Err(message) => Err(message)
      }
    Err(message) => Err(message)
  }
}

///|
async fn MiddlewareServiceClient::send_request_heartbeat(
  self : MiddlewareServiceClient,
) -> Result[Unit, @errors.RosError] {
  self.request_writer.send_heartbeat()
}

///|
fn MiddlewareServiceClient::find_matching_response(
  self : MiddlewareServiceClient,
  request_identity : @core.SampleIdentity,
) -> Result[Int32?, @errors.RosError] {
  let mut index = 0
  while index < self.responses.length() {
    let sample = self.responses[index]
    match self.wire_format {
      DdsRpcInline =>
        match sample.data.related_sample_identity() {
          Ok(related) =>
            match related {
              Some(identity) if identity == request_identity =>
                return Ok(Some(index))
              _ => ()
            }
          Err(_) => {
            // A malformed related identity can never match any request token.
            // Drop the unusable sample and keep scanning so a valid response
            // queued behind it still resolves the wait.
            ignore(self.responses.remove(index))
            continue
          }
        }
      CycloneDdsPayload =>
        match
          @ros_types.ros_service_payload_from_cdr(
            sample.data.serialized_payload(),
          ) {
          Ok((header, _)) =>
            if header.client_id() == self.payload_client_id &&
              header.sequence_number() == request_identity.sequence_number() {
              return Ok(Some(index))
            }
          Err(_) => {
            ignore(self.responses.remove(index))
            continue
          }
        }
    }
    index += 1
  }
  Ok(None)
}

///|
fn MiddlewareServiceClient::take_queued_response(
  self : MiddlewareServiceClient,
  request_identity : @core.SampleIdentity,
) -> Result[(Bytes, @socket.Addr)?, @errors.RosError] {
  let index = match self.find_matching_response(request_identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match index {
    Some(index) => {
      let sample = self.responses.remove(index)
      match self.wire_format {
        DdsRpcInline =>
          Ok(Some((sample.data.serialized_payload(), sample.source)))
        CycloneDdsPayload => {
          let (_, payload) = match
            @ros_types.ros_service_payload_from_cdr(
              sample.data.serialized_payload(),
            ) {
            Ok(value) => value
            Err(message) => return Err(message)
          }
          Ok(Some((payload, sample.source)))
        }
      }
    }
    None => Ok(None)
  }
}

///|
async fn MiddlewareServiceClient::handle_message_inner(
  self : MiddlewareServiceClient,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  let incoming_samples = self.response_reader.incoming_sample_upper_bound(
    message,
  )
  if incoming_samples > 0 &&
    self.responses.length() + incoming_samples >
    ROS_SERVICE_RESPONSE_QUEUE_CAPACITY {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS service client response queue is full",
      ),
    )
  }
  if self.control_pending >= ROS_SERVICE_CONTROL_QUEUE_CAPACITY &&
    self.request_writer.has_incoming_control_message(message) {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS service client control queue is full",
      ),
    )
  }
  let control_handled = match
    self.request_writer.handle_control_message(message) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let samples = match self.response_reader.handle_message(message, source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut changed = false
  if control_handled {
    self.control_pending += 1
    changed = true
  }
  for (data, source) in samples {
    self.responses.push({ data, source, })
    changed = true
  }
  if changed {
    self.signal.notify()
  }
  Ok(())
}

///|
async fn MiddlewareServiceClient::handle_message(
  self : MiddlewareServiceClient,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  self.handle_message_inner(message, source)
}

///|
fn MiddlewareServiceClient::abort_dispatch(
  self : MiddlewareServiceClient,
) -> Unit {
  self.dispatch.unregister_routes(self.route_ids)
  self.dispatch.untrack_signal(self.signal)
  self.issued_requests.clear()
  self.consumed_requests.clear()
  self.signal.close()
}

///|
/// Replay datagrams that were buffered before this client's routes existed.
async fn MiddlewareServiceClient::flush_pending_incoming(
  self : MiddlewareServiceClient,
) -> Result[Unit, @errors.RosError] {
  let pending = self.dispatch.take_pending_unmatched()
  let errors : Array[@errors.RosError] = []
  for entry in pending {
    let (message, source) = entry
    match self.dispatch.dispatch_incoming(message, source) {
      Ok(_) => ()
      Err(error) => errors.push(error)
    }
  }
  if errors.length() > 0 {
    return Err(
      ros_aggregate_errors("flushing buffered ROS service responses", errors),
    )
  }
  Ok(())
}

///|
/// Synchronously replay datagrams buffered before this client's routes existed
/// that carry response DATA for this client, leaving other datagrams buffered.
fn MiddlewareServiceClient::flush_pending_incoming_sync(
  self : MiddlewareServiceClient,
) -> Result[Unit, @errors.RosError] {
  let pending = self.dispatch.take_pending_unmatched()
  let errors : Array[@errors.RosError] = []
  let retained : Array[(@core.Message, @socket.Addr)] = []
  for entry in pending {
    let (message, source) = entry
    if !ros_message_has_data_for_reader(message, self.response_reader_id) {
      retained.push((message, source))
      continue
    }
    let incoming_samples = self.response_reader.incoming_sample_upper_bound(
      message,
    )
    if incoming_samples > 0 &&
      self.responses.length() + incoming_samples >
      ROS_SERVICE_RESPONSE_QUEUE_CAPACITY {
      errors.push(
        @errors.RosError::capacity_exceeded(
          "the ROS service client response queue is full",
        ),
      )
      // Keep the datagram buffered so the asynchronous path can retry it once
      // queue capacity is available instead of silently dropping it.
      retained.push((message, source))
      continue
    }
    let samples = self.response_reader.handle_data_message_sync(message, source)
    let mut changed = false
    for (data, source) in samples {
      self.responses.push({ data, source, })
      changed = true
    }
    if changed {
      self.signal.notify()
    }
    if ros_message_needs_async_processing(message, self.response_reader_id) {
      retained.push((message, source))
    }
  }
  for entry in retained {
    self.dispatch.buffer_pending_unmatched(entry.0, entry.1)
  }
  if errors.length() > 0 {
    return Err(
      ros_aggregate_errors("flushing buffered ROS service responses", errors),
    )
  }
  Ok(())
}

///|
async fn MiddlewareServiceClient::wait_for_dispatch(
  self : MiddlewareServiceClient,
) -> Result[Unit, @errors.RosError] {
  self.dispatch.pump_user_message_once(self.signal)
}

///|
async fn MiddlewareServiceClient::receive_response_queued(
  self : MiddlewareServiceClient,
  request_identity : @core.SampleIdentity,
) -> Result[(Bytes, @socket.Addr), @errors.RosError] {
  while true {
    match self.validate_request_token(request_identity) {
      Err(message) => return Err(message)
      Ok(_) => ()
    }
    let version = self.signal.version
    match self.take_queued_response(request_identity) {
      Ok(Some(response)) => {
        self.consume_request_token(request_identity)
        return Ok(response)
      }
      Ok(None) => ()
      Err(message) => return Err(message)
    }
    if self.dispatch.pump() is Some(participant) &&
      !participant.has_external_user_pump() {
      match self.wait_for_dispatch() {
        Ok(_) => continue
        Err(message) => return Err(message)
      }
    } else {
      ignore(
        @async.with_timeout_opt(ROS_DISPATCH_PUMP_WAIT_SLICE_MS, async fn() {
          self.signal.wait_after(version)
        }),
      )
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("the service response reader stopped"))
  }
}

///|
async fn MiddlewareServiceClient::receive_response(
  self : MiddlewareServiceClient,
  request_identity : @core.SampleIdentity,
) -> Result[(Bytes, @socket.Addr), @errors.RosError] {
  match self.validate_request_token(request_identity) {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.dispatch.is_dispatched() {
    return self.receive_response_queued(request_identity)
  }
  while true {
    match self.validate_request_token(request_identity) {
      Err(message) => return Err(message)
      Ok(_) => ()
    }
    match self.take_queued_response(request_identity) {
      Ok(Some(response)) => {
        self.consume_request_token(request_identity)
        return Ok(response)
      }
      Ok(None) => ()
      Err(message) => return Err(message)
    }
    let received = ros_await_or_close(self.signal, async fn() {
      self.response_reader.receive_data(writer=self.request_writer)
    })
    match received {
      None =>
        return Err(
          @errors.RosError::invalid_state("the ROS service client is closed"),
        )
      Some(Ok((data, _, source))) => {
        if self.responses.length() >= ROS_SERVICE_RESPONSE_QUEUE_CAPACITY {
          return Err(
            @errors.RosError::capacity_exceeded(
              "the ROS service client response queue is full",
            ),
          )
        }
        // Enqueue every accepted sample, including ones whose related identity
        // cannot be parsed, so direct-socket and dispatched clients apply the
        // same response-matching policy.
        self.responses.push({ data, source, })
      }
      Some(Err(message)) => return Err(message)
    }
  } nobreak {
    Err(
      @errors.RosError::invalid_state(
        "reliable Cyclone DDS service response reader stopped",
      ),
    )
  }
}

///|
async fn MiddlewareServiceClient::receive_request_control(
  self : MiddlewareServiceClient,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_usable() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if !self.dispatch.is_dispatched() {
    while true {
      match self.ensure_usable() {
        Err(message) => return Err(message)
        Ok(_) => ()
      }
      if self.control_pending > 0 {
        self.control_pending -= 1
        return Ok(())
      }
      let received = ros_await_or_close(self.signal, async fn() {
        self.request_writer.receive_control()
      })
      match received {
        None =>
          return Err(
            @errors.RosError::invalid_state("the ROS service client is closed"),
          )
        Some(Ok(_)) => return Ok(())
        Some(Err(message)) => return Err(message)
      }
    } nobreak {
      return Err(
        @errors.RosError::invalid_state("the service control reader stopped"),
      )
    }
  }
  while true {
    match self.ensure_usable() {
      Err(message) => return Err(message)
      Ok(_) => ()
    }
    let version = self.signal.version
    if self.control_pending > 0 {
      self.control_pending -= 1
      return Ok(())
    }
    if self.dispatch.pump() is Some(participant) &&
      !participant.has_external_user_pump() {
      match self.wait_for_dispatch() {
        Ok(_) => continue
        Err(message) => return Err(message)
      }
    } else {
      ignore(
        @async.with_timeout_opt(ROS_DISPATCH_PUMP_WAIT_SLICE_MS, async fn() {
          self.signal.wait_after(version)
        }),
      )
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("the service control reader stopped"))
  }
}

///|
/// DDS transport API used by the ROS layer: `set_node_identity`.
pub async fn RosMiddleware::set_node_identity(
  self : RosMiddleware,
  node_namespace : String,
  name : String,
) -> Result[Unit, @errors.RosError] {
  self.participant.set_ros_node_identity(node_namespace, name)
}

///|
async fn RosMiddleware::register_topic(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  kind : @rtps_discovery.SedpEndpointKind,
  id : @core.EntityId,
  qos : MiddlewareQos,
  type_hash : String,
) -> Result[Unit, @errors.RosError] {
  let type_hash = if type_hash == "" { None } else { Some(type_hash) }
  self.participant.register_topic_endpoint(
    topic,
    kind,
    id,
    qos.backend,
    type_hash?,
  )
}

///|
/// Prepare a publisher for a user topic.
///
/// The DDS backend supports only XCDR1 data representation; a QoS profile
/// advertising any other data representation is rejected before an endpoint is
/// registered.
///
/// The publisher QoS history is applied to every reliable target writer:
/// KEEP_LAST(depth) retains at most `depth` samples and evicts the oldest on
/// overflow, while KEEP_ALL uses the bounded writer history limits
/// (`RELIABLE_WRITER_DEFAULT_MAX_HISTORY_SAMPLES`/`_BYTES`) and returns
/// `CapacityExceeded` from `publish` instead of silently dropping a sample.
fn RosMiddleware::prepare_publisher(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : MiddlewareQos,
  writer_id : @core.EntityId,
) -> Result[MiddlewarePublisher, @errors.RosError] {
  if qos.is_transient_local() {
    return Err(
      @errors.RosError::unsupported(
        "only volatile durability is supported for user topics",
      ),
    )
  }
  let ros_qos = match qos.configured_rmw_qos() {
    Some(value) => value
    None =>
      match @dds_core.rmw_qos_from_sedp(qos.backend) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
  }
  let writer = match
    ReliableRosPublisher::new_with_dispatch(
      {
        topic,
        socket: self.participant.user_socket(),
        guid_prefix: self.participant.local_participant_guid().prefix(),
        vendor_id: self.participant.local_vendor_id(),
        writer_id,
        first_sequence_number: 1L,
      },
      None,
      self.dispatcher,
      Some(self.lock),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match qos.history() {
    @rtps_discovery.HISTORY_KEEP_LAST => {
      if qos.depth() <= 0 {
        return Err(
          @errors.RosError::invalid_argument(
            "ROS topic history depth must be positive",
          ),
        )
      }
      match
        writer.set_keep_last_history_limits(
          qos.depth(),
          @core.RELIABLE_WRITER_DEFAULT_MAX_HISTORY_BYTES,
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
    @rtps_discovery.HISTORY_KEEP_ALL =>
      match
        writer.set_keep_all_history_limits(
          @core.RELIABLE_WRITER_DEFAULT_MAX_HISTORY_SAMPLES,
          @core.RELIABLE_WRITER_DEFAULT_MAX_HISTORY_BYTES,
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    _ =>
      return Err(
        @errors.RosError::invalid_argument("ROS topic history QoS is invalid"),
      )
  }
  Ok(
    MiddlewarePublisher::new(
      self, writer, topic, type_hash, qos, ros_qos, writer_id,
    ),
  )
}

///|
async fn RosMiddleware::register_publisher(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : MiddlewareQos,
  writer_id : @core.EntityId,
) -> Result[Unit, @errors.RosError] {
  self.register_topic(topic, Publication, writer_id, qos, type_hash)
}

///|
/// DDS transport type used by the ROS layer: `RosPublisherRegistration`.
pub(all) struct RosPublisherRegistration {
  publisher : MiddlewarePublisher
  endpoint_id : @core.EntityId
  endpoint_existed : Bool
  mut committed : Bool
}

///|
/// DDS transport API used by the ROS layer: `begin_publisher_registration`.
pub async fn RosMiddleware::begin_publisher_registration(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : MiddlewareQos,
  writer_id : @core.EntityId,
) -> Result[RosPublisherRegistration, @errors.RosError] {
  let publisher = match
    self.prepare_publisher(topic, type_hash, qos, writer_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint_existed = self.has_local_endpoint(writer_id)
  match self.register_publisher(topic, type_hash, qos, writer_id) {
    Ok(_) => ()
    Err(message) => {
      if !endpoint_existed {
        self.rollback_endpoint(writer_id)
      }
      return Err(message)
    }
  }
  Ok({ publisher, endpoint_id: writer_id, endpoint_existed, committed: false, })
}

///|
/// DDS transport API used by the ROS layer: `commit`.
pub fn RosPublisherRegistration::commit(
  self : RosPublisherRegistration,
) -> Unit {
  self.committed = true
}

///|
/// DDS transport API used by the ROS layer: `rollback`.
pub async fn RosPublisherRegistration::rollback(
  self : RosPublisherRegistration,
  middleware : RosMiddleware,
) -> Unit {
  if !self.committed && !self.endpoint_existed {
    middleware.rollback_endpoint(self.endpoint_id)
  }
}

///|
/// DDS transport API used by the ROS layer: `register_subscription`.
pub async fn RosMiddleware::register_subscription(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : MiddlewareQos,
  reader_id : @core.EntityId,
) -> Result[Unit, @errors.RosError] {
  self.register_topic(topic, Subscription, reader_id, qos, type_hash)
}

///|
/// DDS transport API used by the ROS layer: `unregister_endpoint`.
pub async fn RosMiddleware::unregister_endpoint(
  self : RosMiddleware,
  endpoint_id : @core.EntityId,
) -> Result[Unit, @errors.RosError] {
  self.participant.unregister_endpoint(
    @core.Guid::new(self.participant_guid().prefix(), endpoint_id),
  )
}

///|
/// DDS transport API used by the ROS layer: `has_local_endpoint`.
pub fn RosMiddleware::has_local_endpoint(
  self : RosMiddleware,
  endpoint_id : @core.EntityId,
) -> Bool {
  let guid = @core.Guid::new(
    self.participant.local_participant_guid().prefix(),
    endpoint_id,
  )
  self.participant.has_local_endpoint_registered(guid)
}

///|
/// DDS transport API used by the ROS layer: `rollback_endpoint`.
pub async fn RosMiddleware::rollback_endpoint(
  self : RosMiddleware,
  endpoint_id : @core.EntityId,
) -> Unit {
  self.participant.rollback_endpoint_registration(
    @core.Guid::new(self.participant_guid().prefix(), endpoint_id),
  )
}

///|
/// DDS transport API used by the ROS layer: `matches`.
pub fn MiddlewarePublisher::matches(
  self : MiddlewarePublisher,
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Bool {
  if endpoint.topic_name() != self.info.topic_name ||
    endpoint.type_name() != self.info.type_name {
    return false
  }
  match endpoint.type_hash() {
    Ok(Some(hash)) =>
      if self.info.type_hash != "" && hash != self.info.type_hash {
        return false
      }
    _ => ()
  }
  match endpoint.qos() {
    Ok(requested) => {
      let requested_qos = MiddlewareQos::from_backend(requested)
      requested_qos.has_supported_durability() &&
      requested_qos.compatible_with(self.info.qos) &&
      @dds_core.ros_endpoint_has_udp_v4_locator(endpoint)
    }
    Err(_) => false
  }
}

///|
/// DDS transport API used by the ROS layer: `create_reader`.
pub fn RosMiddleware::create_reader(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  reader_id : @core.EntityId,
  qos : MiddlewareQos,
  publication : @rtps_discovery.SedpEndpointData,
) -> Result[MiddlewareReader, @errors.RosError] {
  let offered = match publication.qos() {
    Ok(value) => MiddlewareQos::from_backend(value)
    Err(message) => return Err(message)
  }
  if publication.topic_name() != topic.dds_name() ||
    publication.type_name() != topic.dds_type_name() {
    return Err(
      @errors.RosError::protocol(
        "the discovered publication does not match the topic",
      ),
    )
  }
  if !offered.has_supported_durability() {
    return Err(
      @errors.RosError::protocol(
        "the discovered publication has unsupported durability",
      ),
    )
  }
  if !qos.compatible_with(offered) {
    return Err(
      @errors.RosError::protocol(
        "the discovered publication has incompatible QoS",
      ),
    )
  }
  MiddlewareReader::new(
    topic,
    self.participant.user_socket(),
    self.participant.local_participant_guid().prefix(),
    self.participant.local_vendor_id(),
    reader_id,
    publication,
    qos.is_reliable(),
  )
}

///|
/// DDS transport API used by the ROS layer: `middleware_matches_reader`.
pub fn middleware_matches_reader(
  topic : @ros_types.RosTopic,
  qos : MiddlewareQos,
  publication : @rtps_discovery.SedpEndpointData,
) -> Bool {
  if publication.topic_name() != topic.dds_name() ||
    publication.type_name() != topic.dds_type_name() ||
    !@dds_core.ros_endpoint_has_udp_v4_locator(publication) {
    return false
  }
  match publication.qos() {
    Ok(offered) => {
      let offered_qos = MiddlewareQos::from_backend(offered)
      offered_qos.has_supported_durability() && qos.compatible_with(offered_qos)
    }
    Err(_) => false
  }
}

///|
/// DDS transport API used by the ROS layer: `publications_for_topic`.
pub fn RosMiddleware::publications_for_topic(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
) -> Array[@rtps_discovery.SedpEndpointData] {
  self.participant.discovered_publications_for_topic(topic)
}

///|
/// DDS transport API used by the ROS layer: `subscriptions_for_topic`.
pub fn RosMiddleware::subscriptions_for_topic(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
) -> Array[@rtps_discovery.SedpEndpointData] {
  self.participant.discovered_subscriptions_for_topic(topic)
}

///|
/// Return the DDS participant backing this middleware.
pub fn RosMiddleware::participant(self : RosMiddleware) -> RosParticipant {
  self.participant
}

///|
/// Return the middleware endpoint dispatcher.
pub fn RosMiddleware::dispatcher(self : RosMiddleware) -> RosEndpointDispatcher {
  self.dispatcher
}

///|
/// Return the number of registered endpoint routes.
pub fn RosMiddleware::route_count(self : RosMiddleware) -> Int32 {
  self.dispatcher.route_count()
}

///|
/// Apply an RTPS ACKNACK to the publisher's matched reliable writers.
pub async fn MiddlewarePublisher::handle_acknack(
  self : MiddlewarePublisher,
  acknack : @core.AckNackSubmessage,
) -> Result[Unit, @errors.RosError] {
  self.writer.handle_acknack(acknack)
}

///|
/// Return the number of pending service request payload headers.
fn MiddlewareServiceServer::pending_payload_header_count(
  self : MiddlewareServiceServer,
) -> Int32 {
  self.pending_payload_headers.length()
}

///|
/// Return whether a pending service request payload header exists for an
/// identity.
fn MiddlewareServiceServer::has_pending_payload_header(
  self : MiddlewareServiceServer,
  request_identity : @core.SampleIdentity,
) -> Bool {
  self.find_pending_payload_header(request_identity) is Some(_)
}

///|
/// DDS transport API used by the ROS layer: `participant_guid`.
pub fn RosMiddleware::participant_guid(self : RosMiddleware) -> @core.Guid {
  self.participant.local_participant_guid()
}

///|

///|
/// DDS transport API used by the ROS layer: `close`.
///
/// Closes the middleware dispatcher and participant. The dispatcher stops
/// dispatching, clears its routes, and wakes and closes every tracked endpoint
/// signal so pending `take`, `receive_response`, and service waits return
/// `InvalidState`. Closing is idempotent.
///
/// Unlike `@rmw.Context::close` on the original `RosParticipant` handle, this
/// node handle is the owner returned by `create_node` and may always close the
/// participant, including after the original context handle was consumed.
/// Calling `@rmw.Context::close` on a consumed participant handle is
/// intentionally rejected with `InvalidState` so the node remains the single
/// owner; use this node's `close` to release the shared participant.
pub fn RosMiddleware::close(self : RosMiddleware) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.dispatcher.close()
  self.participant.close()
}

///|
/// DDS transport API used by the ROS layer: `dispose_and_close`.
///
/// Sends SEDP/SPDP disposal samples for the participant and then closes it.
/// Like `RosMiddleware::close`, this is allowed on a node whose original
/// participant context handle was consumed by `create_node`; it is the
/// disposal-capable counterpart of `@rmw.Context::close`, which rejects a
/// consumed participant handle with `InvalidState` instead of disposing it.
pub async fn RosMiddleware::dispose_and_close(
  self : RosMiddleware,
) -> Result[Unit, @errors.RosError] {
  if !self.closed {
    self.closed = true
  }
  self.dispatcher.close()
  self.participant.dispose_and_close()
}

///|
/// DDS transport API used by the ROS layer: `receive_discovery_once`.
pub async fn RosMiddleware::receive_discovery_once(
  self : RosMiddleware,
) -> Result[MiddlewareDiscovery, @errors.RosError] {
  let (_, event) = match self.participant.receive_discovery_once() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ event, })
}

///|
/// DDS transport API used by the ROS layer: `wait_datagram`.
pub async fn RosMiddleware::wait_datagram(
  self : RosMiddleware,
) -> Result[MiddlewareIncoming, @errors.RosError] {
  let (message, source) = match self.participant.receive_user_message() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ message, source, })
}

///|
/// DDS transport API used by the ROS layer: `send_discovery_heartbeats`.
pub async fn RosMiddleware::send_discovery_heartbeats(
  self : RosMiddleware,
) -> Result[Unit, @errors.RosError] {
  self.participant.send_ros_discovery_heartbeats()
}

///|
/// DDS transport API used by the ROS layer: `announce_spdp_forever`.
pub async fn RosMiddleware::announce_spdp_forever(
  self : RosMiddleware,
  period_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  self.participant.announce_spdp_forever(period_ms)
}

///|
/// DDS transport API used by the ROS layer: `from_rmw`.
pub fn MiddlewareQos::from_rmw(
  qos : @rmw.Qos,
) -> Result[MiddlewareQos, @errors.RosError] {
  match @dds_core.sedp_qos_from_rmw(qos) {
    Ok(value) => Ok({ backend: value, configured: Some(qos), })
    Err(message) => Err(message)
  }
}

///|
/// DDS transport API used by the ROS layer: `from_backend`.
pub fn MiddlewareQos::from_backend(
  qos : @rtps_discovery.SedpQos,
) -> MiddlewareQos {
  { backend: qos, configured: None, }
}

///|
/// Return the locally configured RMW profile carried by this QoS value, or
/// `None` when it was derived from a discovered SEDP endpoint.
fn MiddlewareQos::configured_rmw_qos(self : MiddlewareQos) -> @rmw.Qos? {
  self.configured
}

///|
/// Return the configured RMW profile when present, otherwise project the
/// backend QoS (falling back to the default profile on an unsupported value).
fn MiddlewareQos::rmw_qos(self : MiddlewareQos) -> @rmw.Qos {
  match self.configured {
    Some(value) => value
    None =>
      match @dds_core.rmw_qos_from_sedp(self.backend) {
        Ok(value) => value
        Err(_) => @rmw.Qos::default()
      }
  }
}

///|
/// Whether this endpoint durability can be represented by the RMW model.
///
/// The RMW graph only exposes VOLATILE and TRANSIENT_LOCAL durability; remote
/// TRANSIENT and PERSISTENT endpoints are hidden from the graph and must not
/// match local endpoints either.
fn MiddlewareQos::has_supported_durability(self : MiddlewareQos) -> Bool {
  self.backend.durability() == @rtps_discovery.DURABILITY_VOLATILE ||
  self.backend.durability() == @rtps_discovery.DURABILITY_TRANSIENT_LOCAL
}

///|
/// DDS transport API used by the ROS layer: `is_reliable`.
pub fn MiddlewareQos::is_reliable(self : MiddlewareQos) -> Bool {
  self.backend.reliability() == @rtps_discovery.RELIABILITY_RELIABLE
}

///|
/// DDS transport API used by the ROS layer: `is_transient_local`.
pub fn MiddlewareQos::is_transient_local(self : MiddlewareQos) -> Bool {
  self.backend.durability() != @rtps_discovery.DURABILITY_VOLATILE
}

///|
/// DDS transport API used by the ROS layer: `history`.
pub fn MiddlewareQos::history(self : MiddlewareQos) -> UInt32 {
  self.backend.history()
}

///|
/// DDS transport API used by the ROS layer: `depth`.
pub fn MiddlewareQos::depth(self : MiddlewareQos) -> Int32 {
  self.backend.depth()
}

///|
/// DDS transport API used by the ROS layer: `compatible_with`.
pub fn MiddlewareQos::compatible_with(
  self : MiddlewareQos,
  offered : MiddlewareQos,
) -> Bool {
  offered.backend.compatible_with(self.backend)
}

///|
/// DDS transport type used by the ROS layer: `MiddlewarePublisher`.
pub struct MiddlewarePublisher {
  priv middleware : RosMiddleware
  priv topic : @ros_types.RosTopic
  priv writer : ReliableRosPublisher
  priv info : MiddlewareEndpointInfo
  priv endpoint_id : @core.EntityId
  priv mut closed : Bool
  priv mut known_subscriptions : Array[@core.Guid]
}

///|
/// DDS transport type used by the ROS layer: `MiddlewareReader`.
pub struct MiddlewareReader {
  priv endpoint_guid : @core.Guid
  priv reader : MiddlewareReaderKind
}

///|
/// Return the discovered publication endpoint GUID read by this reader.
pub fn MiddlewareReader::endpoint_guid(self : MiddlewareReader) -> @core.Guid {
  self.endpoint_guid
}

///|
priv enum MiddlewareReaderKind {
  BestEffort(RosSubscription)
  Reliable(ReliableRosSubscription)
}

///|
fn MiddlewareReader::new(
  topic : @ros_types.RosTopic,
  socket : @wire.Udp,
  participant_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  reader_id : @core.EntityId,
  publication : @rtps_discovery.SedpEndpointData,
  reliable : Bool,
) -> Result[MiddlewareReader, @errors.RosError] {
  let endpoint_guid = publication.endpoint_guid()
  let reader = if reliable {
    let sub = match
      ReliableRosSubscription::new_for_publication({
        topic,
        socket,
        guid_prefix: participant_prefix,
        vendor_id,
        reader_id,
        publication,
      }) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    Reliable(sub)
  } else {
    let sub = match
      RosSubscription::new_for_publication(
        topic,
        socket,
        reader_id,
        publication,
        participant_prefix~,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    BestEffort(sub)
  }
  Ok({ endpoint_guid, reader, })
}

///|
async fn MiddlewareReader::take(
  self : MiddlewareReader,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Array[Bytes], @errors.RosError] {
  match self.reader {
    BestEffort(reader) => {
      let payload = match reader.handle_message(message, source) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      match payload {
        Some(value) => Ok([value])
        None => Ok([])
      }
    }
    Reliable(reader) => reader.handle_message(message, source)
  }
}

///|
/// DDS transport API used by the ROS layer: `incoming_sample_upper_bound`.
pub fn MiddlewareReader::incoming_sample_upper_bound(
  self : MiddlewareReader,
  message : @core.Message,
) -> Int32 {
  match self.reader {
    BestEffort(reader) => reader.incoming_sample_upper_bound(message)
    Reliable(reader) => reader.incoming_sample_upper_bound(message)
  }
}

///|
/// DDS transport API used by the ROS layer: `take_incoming`.
pub async fn MiddlewareReader::take_incoming(
  self : MiddlewareReader,
  incoming : MiddlewareIncoming,
) -> Result[Array[Bytes], @errors.RosError] {
  self.take(incoming.message, incoming.source)
}

///|
fn MiddlewarePublisher::new(
  middleware : RosMiddleware,
  writer : ReliableRosPublisher,
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : MiddlewareQos,
  ros_qos : @rmw.Qos,
  endpoint_id : @core.EntityId,
) -> MiddlewarePublisher {
  {
    middleware,
    topic,
    writer,
    info: {
      topic_name: topic.dds_name(),
      type_name: topic.dds_type_name(),
      ros_topic_name: topic.ros_name(),
      ros_type_name: topic.type_identity().to_type_path(),
      type_hash,
      qos,
      ros_qos,
    },
    endpoint_id,
    closed: false,
    known_subscriptions: [],
  }
}

///|
/// Reconcile attached targets with the subscriptions currently discovered for
/// this topic: stale targets are removed and new matching subscriptions are
/// attached.
fn MiddlewarePublisher::reconcile_subscriptions(
  self : MiddlewarePublisher,
) -> Result[Unit, @errors.RosError] {
  let discovered = self.middleware.subscriptions_for_topic(self.topic)
  let matching : Array[@rtps_discovery.SedpEndpointData] = []
  let known : Array[@core.Guid] = []
  for subscription in discovered {
    known.push(subscription.endpoint_guid())
    if self.matches(subscription) {
      matching.push(subscription)
    }
  }
  for endpoint_guid in self.writer.subscription_guids() {
    let mut present = false
    for subscription in matching {
      if subscription.endpoint_guid() == endpoint_guid {
        present = true
        break
      }
    }
    if !present {
      let mut was_discovered = false
      for known_guid in self.known_subscriptions {
        if known_guid == endpoint_guid {
          was_discovered = true
          break
        }
      }
      if was_discovered {
        self.remove_subscription(endpoint_guid)
      }
    }
  }
  self.known_subscriptions = known
  for subscription in matching {
    match self.add_subscription(subscription) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  Ok(())
}

///|
/// DDS transport API used by the ROS layer: `publish`.
pub async fn MiddlewarePublisher::publish(
  self : MiddlewarePublisher,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the ROS publisher is closed"))
  }
  match self.middleware.ensure_open() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  match self.reconcile_subscriptions() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  match self.middleware.ensure_open() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  self.writer.publish(payload)
}

///|
/// DDS transport API used by the ROS layer: `send_heartbeat`.
pub async fn MiddlewarePublisher::send_heartbeat(
  self : MiddlewarePublisher,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the ROS publisher is closed"))
  }
  match self.middleware.ensure_open() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  self.writer.send_heartbeat()
}

///|
/// DDS transport API used by the ROS layer: `subscriber_count`.
pub fn MiddlewarePublisher::subscriber_count(
  self : MiddlewarePublisher,
) -> Int32 {
  self.writer.subscriber_count()
}

///|
/// DDS transport API used by the ROS layer: `history_length`.
pub fn MiddlewarePublisher::history_length(self : MiddlewarePublisher) -> Int32 {
  self.writer.history_length()
}

///|
/// DDS transport API used by the ROS layer: `add_subscription`.
pub fn MiddlewarePublisher::add_subscription(
  self : MiddlewarePublisher,
  subscription : @rtps_discovery.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  if subscription.topic_name() != self.info.topic_name ||
    subscription.type_name() != self.info.type_name {
    return Err(
      @errors.RosError::protocol(
        "the discovered subscription does not match the topic",
      ),
    )
  }
  let requested = match subscription.qos() {
    Ok(value) => MiddlewareQos::from_backend(value)
    Err(message) => return Err(message)
  }
  if !requested.has_supported_durability() {
    return Err(
      @errors.RosError::protocol(
        "the discovered subscription has unsupported durability",
      ),
    )
  }
  if !requested.compatible_with(self.info.qos) {
    return Err(
      @errors.RosError::protocol(
        "the discovered subscription has incompatible QoS",
      ),
    )
  }
  self.writer.add_subscription(subscription)
}

///|
/// DDS transport API used by the ROS layer: `remove_subscription`.
pub fn MiddlewarePublisher::remove_subscription(
  self : MiddlewarePublisher,
  endpoint_guid : @core.Guid,
) -> Unit {
  self.writer.remove_subscription(endpoint_guid)
}

///|
/// DDS transport API used by the ROS layer: `remove_subscriptions_from_participant`.
pub fn MiddlewarePublisher::remove_subscriptions_from_participant(
  self : MiddlewarePublisher,
  prefix : @core.GuidPrefix,
) -> Unit {
  self.writer.remove_subscriptions_from_participant(prefix)
}

///|
/// DDS transport API used by the ROS layer: `stop_dispatch`.
pub fn MiddlewarePublisher::stop_dispatch(self : MiddlewarePublisher) -> Unit {
  self.writer.stop_dispatch()
}

///|
/// Stop dispatch and unregister the local SEDP endpoint owned by this
/// publisher.
///
/// Closing is idempotent. Failed unregister attempts remain owned and are
/// retried by a later `close`.
pub async fn MiddlewarePublisher::close(
  self : MiddlewarePublisher,
) -> Result[Unit, @errors.RosError] {
  self.closed = true
  self.stop_dispatch()
  if !self.middleware.has_local_endpoint(self.endpoint_id) {
    return Ok(())
  }
  match self.middleware.unregister_endpoint(self.endpoint_id) {
    Ok(_) => Ok(())
    Err(message) =>
      if !self.middleware.has_local_endpoint(self.endpoint_id) {
        Ok(())
      } else {
        Err(message)
      }
  }
}

///|

///|
priv struct RosServicePendingPayloadHeader {
  request_identity : @core.SampleIdentity
  header : @ros_types.RosServicePayloadHeader
}

///|
priv struct MiddlewareServiceServer {
  request_reader : @wire.ReliableDataReaderSession
  response_writer : @wire.ReliableDataWriter
  wire_format : RosServiceWireFormat
  request_reader_id : @core.EntityId
  response_writer_id : @core.EntityId
  request_publication_guid : @core.Guid
  response_subscription_guid : @core.Guid
  dispatch : RosDispatchOwnership
  route_ids : Array[UInt64]
  pending_payload_headers : Array[RosServicePendingPayloadHeader]
  pending_requests : Array[
    (@core.DataSubmessage, @core.SampleIdentity, @socket.Addr),
  ]
  issued_requests : Array[@core.SampleIdentity]
  responded_requests : Array[@core.SampleIdentity]
  participant : RosParticipant?
  mut control_pending : Int32
  signal : RosDispatchSignal
}

///|
fn MiddlewareServiceServer::new_with_dispatch(
  config : RosServiceServerConfig,
  wire_format : RosServiceWireFormat,
  dispatch : RosDispatchOwnership,
) -> Result[MiddlewareServiceServer, @errors.RosError] {
  let service = config.service
  match
    validate_service_endpoint(
      config.request_publication,
      Publication,
      service.dds_request_name(),
      service.dds_request_type_name(),
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  match
    validate_service_endpoint(
      config.response_subscription,
      Subscription,
      service.dds_response_name(),
      service.dds_response_type_name(),
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  match
    validate_service_endpoint_pair(
      config.request_publication,
      config.response_subscription,
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let request_reader_config = match
    @discovery.wire_reader_session_config_for_publication(
      config.request_socket,
      config.guid_prefix,
      config.vendor_id,
      config.request_reader_id,
      config.request_publication,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let request_reader = match
    @wire.ReliableDataReaderSession::new(request_reader_config) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_writer_config = match
    @discovery.wire_writer_config_for_subscription(
      config.response_socket,
      config.guid_prefix,
      config.vendor_id,
      config.response_writer_id,
      config.response_subscription,
      config.first_response_sequence_number,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_writer = match
    @wire.ReliableDataWriter::new(response_writer_config) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let server = MiddlewareServiceServer::{
    request_reader,
    response_writer,
    wire_format,
    request_reader_id: config.request_reader_id,
    response_writer_id: config.response_writer_id,
    request_publication_guid: config.request_publication.endpoint_guid(),
    response_subscription_guid: config.response_subscription.endpoint_guid(),
    dispatch,
    route_ids: [],
    pending_payload_headers: [],
    pending_requests: [],
    issued_requests: [],
    responded_requests: [],
    participant: dispatch.pump(),
    control_pending: 0,
    signal: RosDispatchSignal::new(),
  }
  server.register_routes()
  Ok(server)
}

///|
fn MiddlewareServiceServer::register_routes(
  self : MiddlewareServiceServer,
) -> Unit {
  match self.dispatch {
    DirectSocket => ()
    Dispatched(dispatcher, _) => {
      dispatcher.track_signal(self.signal)
      let wake = fn() { self.signal.notify() }
      let reader_route = dispatcher.register(
        Reader,
        self.request_reader_id,
        self.request_publication_guid,
        async fn(message, source) { self.handle_message_inner(message, source) },
        wake,
      )
      self.route_ids.push(reader_route)
      let writer_route = dispatcher.register(
        Writer,
        self.response_writer_id,
        self.response_subscription_guid,
        async fn(message, source) { self.handle_message_inner(message, source) },
        wake,
      )
      self.route_ids.push(writer_route)
    }
  }
}

///|
fn MiddlewareServiceServer::ensure_usable(
  self : MiddlewareServiceServer,
) -> Result[Unit, @errors.RosError] {
  if self.signal.closed {
    return Err(
      @errors.RosError::invalid_state("the ROS service server is closed"),
    )
  }
  match self.participant {
    Some(participant) => participant.ensure_usable()
    None => Ok(())
  }
}

///|
fn MiddlewareServiceServer::find_issued_request(
  self : MiddlewareServiceServer,
  request_identity : @core.SampleIdentity,
) -> Int32? {
  self.issued_requests.search_by(fn(entry) { entry == request_identity })
}

///|
fn MiddlewareServiceServer::was_request_responded(
  self : MiddlewareServiceServer,
  request_identity : @core.SampleIdentity,
) -> Bool {
  self.responded_requests.any(fn(entry) { entry == request_identity })
}

///|
fn MiddlewareServiceServer::issue_request(
  self : MiddlewareServiceServer,
  request_identity : @core.SampleIdentity,
) -> Unit {
  if self.find_issued_request(request_identity) is None {
    while self.issued_requests.length() >= ROS_SERVICE_ISSUED_REQUEST_CAPACITY {
      ignore(self.issued_requests.remove(0))
    }
    self.issued_requests.push(request_identity)
  }
}

///|
fn MiddlewareServiceServer::complete_request(
  self : MiddlewareServiceServer,
  request_identity : @core.SampleIdentity,
) -> Unit {
  match self.find_issued_request(request_identity) {
    Some(index) => ignore(self.issued_requests.remove(index))
    None => ()
  }
  if self.responded_requests.length() >= ROS_SERVICE_ISSUED_REQUEST_CAPACITY {
    ignore(self.responded_requests.remove(0))
  }
  self.responded_requests.push(request_identity)
}

///|
async fn MiddlewareServiceServer::receive_request(
  self : MiddlewareServiceServer,
) -> Result[(Bytes, @core.SampleIdentity, @socket.Addr), @errors.RosError] {
  if self.dispatch.is_dispatched() {
    while true {
      match self.ensure_usable() {
        Err(message) => return Err(message)
        Ok(_) => ()
      }
      let version = self.signal.version
      match self.take_request() {
        Ok(Some(request)) => return Ok(request)
        Ok(None) => ()
        Err(message) => return Err(message)
      }
      if self.dispatch.pump() is Some(participant) &&
        !participant.has_external_user_pump() {
        match self.dispatch.pump_user_message_once(self.signal) {
          Ok(_) => continue
          Err(message) => return Err(message)
        }
      } else {
        ignore(
          @async.with_timeout_opt(ROS_DISPATCH_PUMP_WAIT_SLICE_MS, async fn() {
            self.signal.wait_after(version)
          }),
        )
      }
    } nobreak {
      return Err(
        @errors.RosError::invalid_state("the service request reader stopped"),
      )
    }
  }
  match self.ensure_usable() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  while true {
    match self.ensure_usable() {
      Err(message) => return Err(message)
      Ok(_) => ()
    }
    match self.take_request() {
      Ok(Some(request)) => return Ok(request)
      Ok(None) => ()
      Err(message) => return Err(message)
    }
    let received = ros_await_or_close(self.signal, async fn() {
      self.request_reader.receive_data(writer=self.response_writer)
    })
    match received {
      None =>
        return Err(
          @errors.RosError::invalid_state("the ROS service server is closed"),
        )
      Some(Err(message)) => return Err(message)
      Some(Ok((data, identity, source))) => {
        let (payload, response_identity, source) = match
          self.decode_request(data, identity, source) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        self.issue_request(response_identity)
        return Ok((payload, response_identity, source))
      }
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("the service request reader stopped"))
  }
}

///|
fn MiddlewareServiceServer::decode_request(
  self : MiddlewareServiceServer,
  data : @core.DataSubmessage,
  identity : @core.SampleIdentity,
  source : @socket.Addr,
) -> Result[(Bytes, @core.SampleIdentity, @socket.Addr), @errors.RosError] {
  let response_identity = match data.related_sample_identity() {
    Ok(Some(related)) =>
      match
        @core.SampleIdentity::new(
          related.writer_guid(),
          identity.sequence_number(),
        ) {
        Ok(value) => value
        Err(_) => identity
      }
    Ok(None) =>
      match self.wire_format {
        DdsRpcInline => identity
        CycloneDdsPayload => {
          let (header, payload) = match
            @ros_types.ros_service_payload_from_cdr(data.serialized_payload()) {
            Ok(value) => value
            Err(message) => return Err(message)
          }
          if self.pending_payload_headers.length() >=
            ROS_SERVICE_REQUEST_QUEUE_CAPACITY {
            let evicted = self.pending_payload_headers.remove(0)
            // The evicted header can no longer be responded to; drop its
            // outstanding request token as well so issued tokens stay bounded.
            match self.find_issued_request(evicted.request_identity) {
              Some(index) => ignore(self.issued_requests.remove(index))
              None => ()
            }
          }
          self.pending_payload_headers.push({
            request_identity: identity,
            header,
          })
          return Ok((payload, identity, source))
        }
      }
    Err(_) => identity
  }
  Ok((data.serialized_payload(), response_identity, source))
}

///|
fn MiddlewareServiceServer::find_pending_payload_header(
  self : MiddlewareServiceServer,
  request_identity : @core.SampleIdentity,
) -> Int32? {
  self.pending_payload_headers.search_by(fn(entry) {
    entry.request_identity == request_identity
  })
}

///|
fn MiddlewareServiceServer::pending_payload_header(
  self : MiddlewareServiceServer,
  request_identity : @core.SampleIdentity,
) -> @ros_types.RosServicePayloadHeader? {
  match self.find_pending_payload_header(request_identity) {
    Some(index) => Some(self.pending_payload_headers[index].header)
    None => None
  }
}

///|
fn MiddlewareServiceServer::remove_pending_payload_header(
  self : MiddlewareServiceServer,
  request_identity : @core.SampleIdentity,
) -> Unit {
  match self.find_pending_payload_header(request_identity) {
    Some(index) => ignore(self.pending_payload_headers.remove(index))
    None => ()
  }
}

///|
fn MiddlewareServiceServer::discard_pending_payload_header(
  self : MiddlewareServiceServer,
  request_identity : @core.SampleIdentity,
) -> Unit {
  self.remove_pending_payload_header(request_identity)
  match self.find_issued_request(request_identity) {
    Some(index) => ignore(self.issued_requests.remove(index))
    None => ()
  }
}

///|
async fn MiddlewareServiceServer::respond(
  self : MiddlewareServiceServer,
  request_identity : @core.SampleIdentity,
  serialized_response : Bytes,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_usable() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.find_issued_request(request_identity) is None {
    if self.was_request_responded(request_identity) {
      return Err(
        @errors.RosError::invalid_state(
          "the service request token has already been responded to",
        ),
      )
    }
    return Err(
      @errors.RosError::invalid_argument("the service request token is unknown"),
    )
  }
  match self.wire_format {
    CycloneDdsPayload => {
      let header = match self.pending_payload_header(request_identity) {
        Some(header) => header
        None =>
          return Err(
            @errors.RosError::invalid_state(
              "the Cyclone DDS service request payload header is no longer available",
            ),
          )
      }
      let payload = match header.to_cdr_payload(serialized_response) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      match self.response_writer.write(payload) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
      self.remove_pending_payload_header(request_identity)
    }
    DdsRpcInline =>
      match
        self.response_writer.write(
          serialized_response,
          related_sample_identity=request_identity,
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
  }
  // The write above can suspend; re-check before retiring the token so a
  // concurrent close cannot complete a request on a closed middleware.
  match self.ensure_usable() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  self.complete_request(request_identity)
  self.response_writer.send_heartbeat()
}

///|
async fn MiddlewareServiceServer::receive_response_control(
  self : MiddlewareServiceServer,
) -> Result[Unit, @errors.RosError] {
  match self.ensure_usable() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if !self.dispatch.is_dispatched() {
    while true {
      match self.ensure_usable() {
        Err(message) => return Err(message)
        Ok(_) => ()
      }
      if self.control_pending > 0 {
        self.control_pending -= 1
        return Ok(())
      }
      let received = ros_await_or_close(self.signal, async fn() {
        self.response_writer.receive_control()
      })
      match received {
        None =>
          return Err(
            @errors.RosError::invalid_state("the ROS service server is closed"),
          )
        Some(Ok(_)) => return Ok(())
        Some(Err(message)) => return Err(message)
      }
    } nobreak {
      return Err(
        @errors.RosError::invalid_state("the service control reader stopped"),
      )
    }
  }
  while true {
    match self.ensure_usable() {
      Err(message) => return Err(message)
      Ok(_) => ()
    }
    let version = self.signal.version
    if self.control_pending > 0 {
      self.control_pending -= 1
      return Ok(())
    }
    if self.dispatch.pump() is Some(participant) &&
      !participant.has_external_user_pump() {
      match self.dispatch.pump_user_message_once(self.signal) {
        Ok(_) => continue
        Err(message) => return Err(message)
      }
    } else {
      ignore(
        @async.with_timeout_opt(ROS_DISPATCH_PUMP_WAIT_SLICE_MS, async fn() {
          self.signal.wait_after(version)
        }),
      )
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("the service control reader stopped"))
  }
}

///|
async fn MiddlewareServiceServer::handle_message_inner(
  self : MiddlewareServiceServer,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  let incoming_samples = self.request_reader.incoming_sample_upper_bound(
    message,
  )
  if incoming_samples > 0 &&
    self.pending_requests.length() + incoming_samples >
    ROS_SERVICE_REQUEST_QUEUE_CAPACITY {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS service server request queue is full",
      ),
    )
  }
  if self.control_pending >= ROS_SERVICE_CONTROL_QUEUE_CAPACITY &&
    self.response_writer.has_incoming_control_message(message) {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS service server control queue is full",
      ),
    )
  }
  let control_handled = match
    self.response_writer.handle_control_message(message) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let samples = match self.request_reader.handle_message(message, source) {
    Ok(samples) => samples
    Err(message) => return Err(message)
  }
  let mut changed = false
  if control_handled {
    self.control_pending += 1
    changed = true
  }
  for (data, source) in samples {
    let identity = match data.sample_identity(message.header().guid_prefix()) {
      Ok(identity) => identity
      Err(message) => return Err(message)
    }
    self.pending_requests.push((data, identity, source))
    changed = true
  }
  if changed {
    self.signal.notify()
  }
  Ok(())
}

///|
async fn MiddlewareServiceServer::handle_message(
  self : MiddlewareServiceServer,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  self.handle_message_inner(message, source)
}

///|
fn MiddlewareServiceServer::abort_dispatch(
  self : MiddlewareServiceServer,
) -> Unit {
  self.dispatch.unregister_routes(self.route_ids)
  self.dispatch.untrack_signal(self.signal)
  self.pending_payload_headers.clear()
  self.pending_requests.clear()
  self.issued_requests.clear()
  self.responded_requests.clear()
  self.signal.close()
}

///|
/// Replay datagrams that were buffered before this server's routes existed.
async fn MiddlewareServiceServer::flush_pending_incoming(
  self : MiddlewareServiceServer,
) -> Result[Unit, @errors.RosError] {
  let pending = self.dispatch.take_pending_unmatched()
  let errors : Array[@errors.RosError] = []
  for entry in pending {
    let (message, source) = entry
    match self.dispatch.dispatch_incoming(message, source) {
      Ok(_) => ()
      Err(error) => errors.push(error)
    }
  }
  if errors.length() > 0 {
    return Err(
      ros_aggregate_errors("flushing buffered ROS service requests", errors),
    )
  }
  Ok(())
}

///|
/// Synchronously replay datagrams buffered before this server's routes existed
/// that carry request DATA for this server, leaving other datagrams buffered.
fn MiddlewareServiceServer::flush_pending_incoming_sync(
  self : MiddlewareServiceServer,
) -> Result[Unit, @errors.RosError] {
  let pending = self.dispatch.take_pending_unmatched()
  let errors : Array[@errors.RosError] = []
  let retained : Array[(@core.Message, @socket.Addr)] = []
  for entry in pending {
    let (message, source) = entry
    if !ros_message_has_data_for_reader(message, self.request_reader_id) {
      retained.push((message, source))
      continue
    }
    let incoming_samples = self.request_reader.incoming_sample_upper_bound(
      message,
    )
    if incoming_samples > 0 &&
      self.pending_requests.length() + incoming_samples >
      ROS_SERVICE_REQUEST_QUEUE_CAPACITY {
      errors.push(
        @errors.RosError::capacity_exceeded(
          "the ROS service server request queue is full",
        ),
      )
      // Keep the datagram buffered so the asynchronous path can retry it once
      // queue capacity is available instead of silently dropping it.
      retained.push((message, source))
      continue
    }
    let samples = self.request_reader.handle_data_message_sync(message, source)
    let mut changed = false
    for (data, source) in samples {
      let identity = match
        data.sample_identity(message.header().guid_prefix()) {
        Ok(identity) => identity
        Err(error) => {
          errors.push(error)
          continue
        }
      }
      self.pending_requests.push((data, identity, source))
      changed = true
    }
    if changed {
      self.signal.notify()
    }
    if ros_message_needs_async_processing(message, self.request_reader_id) {
      retained.push((message, source))
    }
  }
  for entry in retained {
    self.dispatch.buffer_pending_unmatched(entry.0, entry.1)
  }
  if errors.length() > 0 {
    return Err(
      ros_aggregate_errors("flushing buffered ROS service requests", errors),
    )
  }
  Ok(())
}

///|
async fn MiddlewareServiceServer::send_heartbeats(
  self : MiddlewareServiceServer,
) -> Result[Unit, @errors.RosError] {
  self.response_writer.send_heartbeat()
}

///|
fn MiddlewareServiceServer::take_request(
  self : MiddlewareServiceServer,
) -> Result[(Bytes, @core.SampleIdentity, @socket.Addr)?, @errors.RosError] {
  match self.ensure_usable() {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
  if self.pending_requests.length() == 0 {
    return Ok(None)
  }
  let (data, identity, source) = self.pending_requests.remove(0)
  match self.decode_request(data, identity, source) {
    Ok((payload, response_identity, source)) => {
      self.issue_request(response_identity)
      Ok(Some((payload, response_identity, source)))
    }
    Err(message) => Err(message)
  }
}

///|
/// DDS transport API used by the ROS layer: `dispatch_ownership`.
pub fn RosMiddleware::dispatch_ownership(
  self : RosMiddleware,
) -> RosDispatchOwnership {
  Dispatched(self.dispatcher, Some(self.participant))
}

///|
/// DDS transport API used by the ROS layer: `allocate_endpoint_id`.
pub fn RosMiddleware::allocate_endpoint_id(
  self : RosMiddleware,
  kind : Byte,
) -> Result[@core.EntityId, @errors.RosError] {
  self.participant.allocate_endpoint_id(kind)
}

///|
/// DDS transport API used by the ROS layer: `trigger_default_ros_discovery_info`.
pub async fn RosMiddleware::trigger_default_ros_discovery_info(
  self : RosMiddleware,
) -> Result[Unit, @errors.RosError] {
  self.participant.register_default_ros_discovery_info()
}

///|
/// DDS transport API used by the ROS layer: `register_route`.
pub fn RosMiddleware::register_route(
  self : RosMiddleware,
  direction : RosRouteDirection,
  local_id : @core.EntityId,
  remote_guid : @core.Guid,
  handler : async (@core.Message, @socket.Addr) -> Result[
    Unit,
    @errors.RosError,
  ],
  wake : () -> Unit,
) -> UInt64 {
  self.dispatcher.register(direction, local_id, remote_guid, handler, wake)
}

///|
/// DDS transport API used by the ROS layer: `unregister_route`.
pub fn RosMiddleware::unregister_route(
  self : RosMiddleware,
  route_id : UInt64,
) -> Unit {
  self.dispatcher.unregister(route_id)
}

///|
/// DDS transport API used by the ROS layer: `clear_routes`.
pub fn RosMiddleware::clear_routes(self : RosMiddleware) -> Unit {
  self.dispatcher.clear()
}

///|
/// DDS transport API used by the ROS layer: `dispatch_incoming`.
pub async fn RosMiddleware::dispatch_incoming(
  self : RosMiddleware,
  incoming : MiddlewareIncoming,
) -> Result[Unit, @errors.RosError] {
  self.dispatcher.dispatch(incoming.message, incoming.source)
}

///|
/// DDS transport API used by the ROS layer: `take_pending_incoming`.
pub fn RosMiddleware::take_pending_incoming(
  self : RosMiddleware,
) -> Array[MiddlewareIncoming] {
  self.dispatcher
  .take_pending_unmatched()
  .map(fn(entry) { { message: entry.0, source: entry.1, } })
}

///|
/// Re-buffer one unmatched datagram so a later reconciliation can route it.
fn RosMiddleware::buffer_pending_incoming(
  self : RosMiddleware,
  incoming : MiddlewareIncoming,
) -> Unit {
  self.dispatcher.buffer_pending_unmatched(incoming.message, incoming.source)
}

///|
/// Return the participant discovery version used to detect graph changes.
fn RosMiddleware::discovery_version(self : RosMiddleware) -> UInt64 {
  self.participant.discovery_version
}

///|
/// DDS transport API used by the ROS layer: `create_service_client`.
pub async fn RosMiddleware::create_service_client(
  self : RosMiddleware,
  service : @ros_types.RosService,
  request_type_hash : String?,
  response_type_hash : String?,
  wire_format : RosServiceWireFormat?,
  timeout_ms : Int32,
) -> Result[DdsServiceClient, @errors.RosError] {
  self.participant.create_service_client_with_dispatch(
    service,
    request_type_hash,
    response_type_hash,
    wire_format,
    timeout_ms,
    self.dispatch_ownership(),
  )
}

///|
/// DDS transport API used by the ROS layer: `create_service_server`.
pub async fn RosMiddleware::create_service_server(
  self : RosMiddleware,
  service : @ros_types.RosService,
  request_type_hash : String?,
  response_type_hash : String?,
  wire_format : RosServiceWireFormat?,
  timeout_ms : Int32,
) -> Result[DdsServiceServer, @errors.RosError] {
  self.participant.create_service_server_with_dispatch(
    service,
    request_type_hash,
    response_type_hash,
    wire_format,
    timeout_ms,
    self.dispatch_ownership(),
  )
}

///|
/// DDS transport API used by the ROS layer: `begin_external_user_pump`.
pub fn RosMiddleware::begin_external_user_pump(self : RosMiddleware) -> Unit {
  self.participant.begin_external_user_pump()
}

///|
/// DDS transport API used by the ROS layer: `end_external_user_pump`.
pub fn RosMiddleware::end_external_user_pump(self : RosMiddleware) -> Unit {
  self.participant.end_external_user_pump()
}

///|
/// DDS transport API used by the ROS layer: `begin_external_discovery_pump`.
pub fn RosMiddleware::begin_external_discovery_pump(
  self : RosMiddleware,
) -> Unit {
  self.participant.begin_external_discovery_pump()
}

///|
/// DDS transport API used by the ROS layer: `end_external_discovery_pump`.
pub fn RosMiddleware::end_external_discovery_pump(self : RosMiddleware) -> Unit {
  self.participant.end_external_discovery_pump()
}
