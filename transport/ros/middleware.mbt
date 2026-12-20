///|
priv struct MiddlewareEndpointInfo {
  topic_name : String
  type_name : String
  type_hash : String
  qos : MiddlewareQos
}

///|
priv struct MiddlewareQos {
  backend : @rtps.SedpQos
}

///|
priv struct RosMiddleware {
  backend : RosParticipant
}

///|
priv struct MiddlewareIncoming {
  message : @rtps.Message
  source : @socket.Addr
}

///|
priv struct MiddlewareDiscovery {
  event : @rtps.DiscoveryEvent
}

///|
priv struct RosServiceResponseSample {
  data : @rtps.DataSubmessage
  source : @socket.Addr
}

///|
priv struct MiddlewareServiceClient {
  service : @ros_types.RosService
  request_writer : @wire.ReliableDataWriter
  response_reader : @wire.ReliableDataReaderSession
  response_reader_guid : @rtps.Guid
  wire_format : RosServiceWireFormat
  payload_client_id : UInt64
  mut attached : Bool
  responses : Array[RosServiceResponseSample]
  mut control_pending : Int32
  signal : RosDispatchSignal
}

///|
fn RosMiddleware::new(backend : RosParticipant) -> RosMiddleware {
  { backend, }
}

///|
fn MiddlewareServiceClient::new(
  config : RosServiceClientConfig,
  wire_format : RosServiceWireFormat,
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
  let request_writer = match
    @wire.ReliableDataWriter::new_for_subscription({
      socket: config.request_socket,
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      writer_id: config.request_writer_id,
      subscription: config.request_subscription,
      first_sequence_number: config.first_request_sequence_number,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_reader = match
    @wire.ReliableDataReaderSession::new_for_publication({
      socket: config.response_socket,
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      reader_id: config.response_reader_id,
      publication: config.response_publication,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    service,
    request_writer,
    response_reader,
    response_reader_guid: @rtps.Guid::new(
      config.guid_prefix,
      config.response_reader_id,
    ),
    wire_format,
    payload_client_id: service_payload_client_id(
      @rtps.Guid::new(config.guid_prefix, config.request_writer_id),
    ),
    attached: false,
    responses: [],
    control_pending: 0,
    signal: RosDispatchSignal::new(),
  })
}

///|
fn MiddlewareServiceClient::service(
  self : MiddlewareServiceClient,
) -> @ros_types.RosService {
  self.service
}

///|
async fn MiddlewareServiceClient::request(
  self : MiddlewareServiceClient,
  serialized_request : Bytes,
) -> Result[@rtps.SampleIdentity, @errors.RosError] {
  let identity = match self.wire_format {
    DdsRpcInline => {
      let related_identity = @rtps.SampleIdentity::unknown_sequence(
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
      @rtps.SampleIdentity::new(
        self.response_reader_guid,
        identity.sequence_number(),
      )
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
  request_identity : @rtps.SampleIdentity,
) -> Result[Int32?, @errors.RosError] {
  let mut index = 0
  while index < self.responses.length() {
    let sample = self.responses[index]
    match self.wire_format {
      DdsRpcInline => {
        let related = match sample.data.related_sample_identity() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        match related {
          Some(identity) if identity == request_identity =>
            return Ok(Some(index))
          _ => ()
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
  request_identity : @rtps.SampleIdentity,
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
async fn MiddlewareServiceClient::handle_message(
  self : MiddlewareServiceClient,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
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
fn MiddlewareServiceClient::attach_dispatch(
  self : MiddlewareServiceClient,
) -> Unit {
  self.attached = true
}

///|
fn MiddlewareServiceClient::abort_dispatch(
  self : MiddlewareServiceClient,
) -> Unit {
  self.signal.close()
}

///|
async fn MiddlewareServiceClient::receive_response_queued(
  self : MiddlewareServiceClient,
  request_identity : @rtps.SampleIdentity,
) -> Result[(Bytes, @socket.Addr), @errors.RosError] {
  while true {
    if self.signal.closed {
      return Err(
        @errors.RosError::invalid_state("the ROS service client is closed"),
      )
    }
    let version = self.signal.version
    match self.take_queued_response(request_identity) {
      Ok(Some(response)) => return Ok(response)
      Ok(None) => ()
      Err(message) => return Err(message)
    }
    self.signal.wait_after(version)
  } nobreak {
    Err(@errors.RosError::invalid_state("the service response reader stopped"))
  }
}

///|
async fn MiddlewareServiceClient::receive_response(
  self : MiddlewareServiceClient,
  request_identity : @rtps.SampleIdentity,
) -> Result[(Bytes, @socket.Addr), @errors.RosError] {
  if self.attached {
    return self.receive_response_queued(request_identity)
  }
  match self.wire_format {
    DdsRpcInline => {
      let received = self.response_reader.receive_related_data(
        request_identity,
        writer=self.request_writer,
      )
      let (data, source) = match received {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      Ok((data.serialized_payload(), source))
    }
    CycloneDdsPayload =>
      while true {
        let received = self.response_reader.receive_data(
          writer=self.request_writer,
        )
        let (data, _, source) = match received {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        let (header, payload) = match
          @ros_types.ros_service_payload_from_cdr(data.serialized_payload()) {
          Ok(value) => value
          Err(_) => continue
        }
        if header.client_id() == self.payload_client_id &&
          header.sequence_number() == request_identity.sequence_number() {
          return Ok((payload, source))
        }
      } nobreak {
        Err(
          @errors.RosError::invalid_state(
            "reliable Cyclone DDS service response reader stopped",
          ),
        )
      }
  }
}

///|
async fn MiddlewareServiceClient::receive_request_control(
  self : MiddlewareServiceClient,
) -> Result[Unit, @errors.RosError] {
  if !self.attached {
    return self.request_writer.receive_control()
  }
  while true {
    let version = self.signal.version
    if self.control_pending > 0 {
      self.control_pending -= 1
      return Ok(())
    }
    if self.signal.closed {
      return Err(
        @errors.RosError::invalid_state("the ROS service client is closed"),
      )
    }
    self.signal.wait_after(version)
  } nobreak {
    Err(@errors.RosError::invalid_state("the service control reader stopped"))
  }
}

///|
async fn RosMiddleware::set_node_identity(
  self : RosMiddleware,
  node_namespace : String,
  name : String,
) -> Result[Unit, @errors.RosError] {
  self.backend.set_ros_node_identity(node_namespace, name)
}

///|
async fn RosMiddleware::register_topic(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  kind : @rtps.SedpEndpointKind,
  id : @rtps.EntityId,
  qos : MiddlewareQos,
  type_hash : String,
) -> Result[Unit, @errors.RosError] {
  self.backend.register_topic_endpoint(topic, kind, id, qos.backend, type_hash~)
}

///|
fn RosMiddleware::prepare_publisher(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : MiddlewareQos,
  writer_id : @rtps.EntityId,
) -> Result[MiddlewarePublisher, @errors.RosError] {
  if qos.is_transient_local() {
    return Err(
      @errors.RosError::unsupported(
        "only volatile durability is supported for user topics",
      ),
    )
  }
  let writer = match
    ReliableRosPublisher::new({
      topic,
      socket: self.backend.user_socket(),
      guid_prefix: self.backend.local_participant_guid().prefix(),
      vendor_id: self.backend.local_vendor_id(),
      writer_id,
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(MiddlewarePublisher::new(writer, topic, type_hash, qos))
}

///|
async fn RosMiddleware::register_publisher(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : MiddlewareQos,
  writer_id : @rtps.EntityId,
) -> Result[Unit, @errors.RosError] {
  self.register_topic(topic, Publication, writer_id, qos, type_hash)
}

///|
priv struct RosPublisherRegistration {
  publisher : MiddlewarePublisher
  endpoint_id : @rtps.EntityId
  endpoint_existed : Bool
  mut committed : Bool
}

///|
async fn RosMiddleware::begin_publisher_registration(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : MiddlewareQos,
  writer_id : @rtps.EntityId,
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
fn RosPublisherRegistration::commit(self : RosPublisherRegistration) -> Unit {
  self.committed = true
}

///|
async fn RosPublisherRegistration::rollback(
  self : RosPublisherRegistration,
  middleware : RosMiddleware,
) -> Unit {
  if !self.committed && !self.endpoint_existed {
    middleware.rollback_endpoint(self.endpoint_id)
  }
}

///|
async fn RosMiddleware::register_subscription(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : MiddlewareQos,
  reader_id : @rtps.EntityId,
) -> Result[Unit, @errors.RosError] {
  self.register_topic(topic, Subscription, reader_id, qos, type_hash)
}

///|
async fn RosMiddleware::unregister_endpoint(
  self : RosMiddleware,
  endpoint_id : @rtps.EntityId,
) -> Result[Unit, @errors.RosError] {
  self.backend.unregister_endpoint(
    @rtps.Guid::new(self.participant_guid().prefix(), endpoint_id),
  )
}

///|
fn RosMiddleware::has_local_endpoint(
  self : RosMiddleware,
  endpoint_id : @rtps.EntityId,
) -> Bool {
  let guid = @rtps.Guid::new(
    self.backend.local_participant_guid().prefix(),
    endpoint_id,
  )
  self.backend.has_local_endpoint_registered(guid)
}

///|
async fn RosMiddleware::rollback_endpoint(
  self : RosMiddleware,
  endpoint_id : @rtps.EntityId,
) -> Unit {
  self.backend.rollback_endpoint_registration(
    @rtps.Guid::new(self.participant_guid().prefix(), endpoint_id),
  )
}

///|
fn MiddlewarePublisher::matches(
  self : MiddlewarePublisher,
  endpoint : @rtps.SedpEndpointData,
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
    Ok(requested) =>
      MiddlewareQos::from_backend(requested).compatible_with(self.info.qos) &&
      ros_endpoint_has_udp_v4_locator(endpoint)
    Err(_) => false
  }
}

///|
fn RosMiddleware::create_reader(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
  reader_id : @rtps.EntityId,
  qos : MiddlewareQos,
  publication : @rtps.SedpEndpointData,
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
  if !qos.compatible_with(offered) {
    return Err(
      @errors.RosError::protocol(
        "the discovered publication has incompatible QoS",
      ),
    )
  }
  MiddlewareReader::new(
    topic,
    self.backend.user_socket(),
    self.backend.local_participant_guid().prefix(),
    self.backend.local_vendor_id(),
    reader_id,
    publication,
    qos.is_reliable(),
  )
}

///|
fn middleware_matches_reader(
  topic : @ros_types.RosTopic,
  qos : MiddlewareQos,
  publication : @rtps.SedpEndpointData,
) -> Bool {
  if publication.topic_name() != topic.dds_name() ||
    publication.type_name() != topic.dds_type_name() ||
    !ros_endpoint_has_udp_v4_locator(publication) {
    return false
  }
  match publication.qos() {
    Ok(offered) => qos.compatible_with(MiddlewareQos::from_backend(offered))
    Err(_) => false
  }
}

///|
fn RosMiddleware::publications_for_topic(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
) -> Array[@rtps.SedpEndpointData] {
  self.backend.discovered_publications_for_topic(topic)
}

///|
fn RosMiddleware::subscriptions_for_topic(
  self : RosMiddleware,
  topic : @ros_types.RosTopic,
) -> Array[@rtps.SedpEndpointData] {
  self.backend.discovered_subscriptions_for_topic(topic)
}

///|
fn RosMiddleware::participant_guid(self : RosMiddleware) -> @rtps.Guid {
  self.backend.local_participant_guid()
}

///|

///|
fn RosMiddleware::close(self : RosMiddleware) -> Unit {
  self.backend.close()
}

///|
async fn RosMiddleware::dispose_and_close(
  self : RosMiddleware,
) -> Result[Unit, @errors.RosError] {
  self.backend.dispose_and_close()
}

///|
async fn RosMiddleware::receive_discovery_once(
  self : RosMiddleware,
) -> Result[MiddlewareDiscovery, @errors.RosError] {
  let (_, event) = match self.backend.receive_discovery_once() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ event, })
}

///|
async fn RosMiddleware::wait_datagram(
  self : RosMiddleware,
) -> Result[MiddlewareIncoming, @errors.RosError] {
  let (message, source) = match self.backend.receive_user_message() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ message, source, })
}

///|
async fn RosMiddleware::send_discovery_heartbeats(
  self : RosMiddleware,
) -> Result[Unit, @errors.RosError] {
  self.backend.send_ros_discovery_heartbeats()
}

///|
async fn RosMiddleware::announce_spdp_forever(
  self : RosMiddleware,
  period_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  self.backend.announce_spdp_forever(period_ms)
}

///|
fn MiddlewareQos::from_backend(qos : @rtps.SedpQos) -> MiddlewareQos {
  { backend: qos, }
}

///|
fn MiddlewareQos::is_reliable(self : MiddlewareQos) -> Bool {
  self.backend.reliability() == @rtps.RELIABILITY_RELIABLE
}

///|
fn MiddlewareQos::is_transient_local(self : MiddlewareQos) -> Bool {
  self.backend.durability() != @rtps.DURABILITY_VOLATILE
}

///|
fn MiddlewareQos::compatible_with(
  self : MiddlewareQos,
  offered : MiddlewareQos,
) -> Bool {
  offered.backend.compatible_with(self.backend)
}

///|
priv struct MiddlewarePublisher {
  writer : ReliableRosPublisher
  info : MiddlewareEndpointInfo
}

///|
priv struct MiddlewareReader {
  endpoint_guid : @rtps.Guid
  reader : MiddlewareReaderKind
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
  participant_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  reader_id : @rtps.EntityId,
  publication : @rtps.SedpEndpointData,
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
  message : @rtps.Message,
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
async fn MiddlewareReader::take_incoming(
  self : MiddlewareReader,
  incoming : MiddlewareIncoming,
) -> Result[Array[Bytes], @errors.RosError] {
  self.take(incoming.message, incoming.source)
}

///|
fn MiddlewarePublisher::new(
  writer : ReliableRosPublisher,
  topic : @ros_types.RosTopic,
  type_hash : String,
  qos : MiddlewareQos,
) -> MiddlewarePublisher {
  {
    writer,
    info: {
      topic_name: topic.dds_name(),
      type_name: topic.dds_type_name(),
      type_hash,
      qos,
    },
  }
}

///|

///|
async fn MiddlewarePublisher::publish(
  self : MiddlewarePublisher,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  self.writer.publish(payload)
}

///|
async fn MiddlewarePublisher::send_heartbeat(
  self : MiddlewarePublisher,
) -> Result[Unit, @errors.RosError] {
  self.writer.send_heartbeat()
}

///|
fn MiddlewarePublisher::subscriber_count(self : MiddlewarePublisher) -> Int32 {
  self.writer.subscriber_count()
}

///|
fn MiddlewarePublisher::history_length(self : MiddlewarePublisher) -> Int32 {
  self.writer.history_length()
}

///|
fn MiddlewarePublisher::add_subscription(
  self : MiddlewarePublisher,
  subscription : @rtps.SedpEndpointData,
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
fn MiddlewarePublisher::remove_subscription(
  self : MiddlewarePublisher,
  endpoint_guid : @rtps.Guid,
) -> Unit {
  self.writer.remove_subscription(endpoint_guid)
}

///|
fn MiddlewarePublisher::remove_subscriptions_from_participant(
  self : MiddlewarePublisher,
  prefix : @rtps.GuidPrefix,
) -> Unit {
  self.writer.remove_subscriptions_from_participant(prefix)
}

///|
async fn MiddlewarePublisher::handle_incoming(
  self : MiddlewarePublisher,
  incoming : MiddlewareIncoming,
) -> Result[Unit, @errors.RosError] {
  self.writer.handle_message(incoming.message)
}

///|

///|
priv struct MiddlewareServiceServer {
  service : @ros_types.RosService
  request_reader : @wire.ReliableDataReaderSession
  response_writer : @wire.ReliableDataWriter
  wire_format : RosServiceWireFormat
  mut pending_payload_header : @ros_types.RosServicePayloadHeader?
  pending_requests : Array[
    (@rtps.DataSubmessage, @rtps.SampleIdentity, @socket.Addr),
  ]
  mut pending_request_index : Int32
  mut attached : Bool
  mut control_pending : Int32
  signal : RosDispatchSignal
}

///|
fn MiddlewareServiceServer::new(
  config : RosServiceServerConfig,
  wire_format : RosServiceWireFormat,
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
  let request_reader = match
    @wire.ReliableDataReaderSession::new_for_publication({
      socket: config.request_socket,
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      reader_id: config.request_reader_id,
      publication: config.request_publication,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_writer = match
    @wire.ReliableDataWriter::new_for_subscription({
      socket: config.response_socket,
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      writer_id: config.response_writer_id,
      subscription: config.response_subscription,
      first_sequence_number: config.first_response_sequence_number,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    service,
    request_reader,
    response_writer,
    wire_format,
    pending_payload_header: None,
    pending_requests: [],
    pending_request_index: 0,
    attached: false,
    control_pending: 0,
    signal: RosDispatchSignal::new(),
  })
}

///|
fn MiddlewareServiceServer::service(
  self : MiddlewareServiceServer,
) -> @ros_types.RosService {
  self.service
}

///|
async fn MiddlewareServiceServer::receive_request(
  self : MiddlewareServiceServer,
) -> Result[(Bytes, @rtps.SampleIdentity, @socket.Addr), @errors.RosError] {
  if self.attached {
    while true {
      if self.signal.closed {
        return Err(
          @errors.RosError::invalid_state("the ROS service server is closed"),
        )
      }
      let version = self.signal.version
      match self.take_request() {
        Ok(Some(request)) => return Ok(request)
        Ok(None) => ()
        Err(message) => return Err(message)
      }
      self.signal.wait_after(version)
    } nobreak {
      return Err(
        @errors.RosError::invalid_state("the service request reader stopped"),
      )
    }
  }
  match self.take_request() {
    Ok(Some(request)) => return Ok(request)
    Ok(None) => ()
    Err(message) => return Err(message)
  }
  let (data, identity, source) = match
    self.request_reader.receive_data(writer=self.response_writer) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.decode_request(data, identity, source)
}

///|
fn MiddlewareServiceServer::decode_request(
  self : MiddlewareServiceServer,
  data : @rtps.DataSubmessage,
  identity : @rtps.SampleIdentity,
  source : @socket.Addr,
) -> Result[(Bytes, @rtps.SampleIdentity, @socket.Addr), @errors.RosError] {
  let response_identity = match data.related_sample_identity() {
    Ok(Some(related)) =>
      match
        @rtps.SampleIdentity::new(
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
          self.pending_payload_header = Some(header)
          return Ok((payload, identity, source))
        }
      }
    Err(_) => identity
  }
  Ok((data.serialized_payload(), response_identity, source))
}

///|
async fn MiddlewareServiceServer::respond(
  self : MiddlewareServiceServer,
  request_identity : @rtps.SampleIdentity,
  serialized_response : Bytes,
) -> Result[Unit, @errors.RosError] {
  match self.pending_payload_header {
    Some(header) => {
      let payload = match header.to_cdr_payload(serialized_response) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if self.response_writer.write(payload) is Err(message) {
        return Err(message)
      }
      self.pending_payload_header = None
    }
    None =>
      match
        self.response_writer.write(
          serialized_response,
          related_sample_identity=request_identity,
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
  }
  self.response_writer.send_heartbeat()
}

///|
async fn MiddlewareServiceServer::receive_response_control(
  self : MiddlewareServiceServer,
) -> Result[Unit, @errors.RosError] {
  if !self.attached {
    return self.response_writer.receive_control()
  }
  while true {
    let version = self.signal.version
    if self.control_pending > 0 {
      self.control_pending -= 1
      return Ok(())
    }
    if self.signal.closed {
      return Err(
        @errors.RosError::invalid_state("the ROS service server is closed"),
      )
    }
    self.signal.wait_after(version)
  } nobreak {
    Err(@errors.RosError::invalid_state("the service control reader stopped"))
  }
}

///|
async fn MiddlewareServiceServer::handle_message(
  self : MiddlewareServiceServer,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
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
fn MiddlewareServiceServer::attach_dispatch(
  self : MiddlewareServiceServer,
) -> Unit {
  self.attached = true
}

///|
fn MiddlewareServiceServer::abort_dispatch(
  self : MiddlewareServiceServer,
) -> Unit {
  self.signal.close()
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
) -> Result[(Bytes, @rtps.SampleIdentity, @socket.Addr)?, @errors.RosError] {
  if self.pending_request_index >= self.pending_requests.length() {
    self.pending_requests.clear()
    self.pending_request_index = 0
    return Ok(None)
  }
  let (data, identity, source) = self.pending_requests[self.pending_request_index]
  self.pending_request_index += 1
  match self.decode_request(data, identity, source) {
    Ok(request) => Ok(Some(request))
    Err(message) => Err(message)
  }
}
