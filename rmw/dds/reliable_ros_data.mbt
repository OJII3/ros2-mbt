///|
priv struct ReliableRosTarget {
  endpoint_guid : @core.Guid
  reliable_writer : @wire.ReliableDataWriter?
  best_effort_writer : @wire.DataWriter?
  mut route_id : UInt64?
}

///|
priv enum ReliableRosPreparedTarget {
  PreparedReliable(@wire.ReliableWriterPreparedWrite)
  PreparedBestEffort(Array[@core.Message])
}

///|
priv struct ReliableRosPreparedEntry {
  target : ReliableRosTarget
  prepared : ReliableRosPreparedTarget
}

///|
fn ReliableRosTarget::commit_prepared(
  self : ReliableRosTarget,
  sequence_number : Int64,
  prepared : ReliableRosPreparedTarget,
) -> Result[Unit, @errors.RosError] {
  match (self.reliable_writer, prepared) {
    (Some(writer), PreparedReliable(value)) =>
      writer.commit_prepared_write(value)
    (None, PreparedBestEffort(_)) =>
      match self.best_effort_writer {
        Some(writer) => writer.commit_prepared_write(sequence_number)
        None => Ok(())
      }
    _ => Ok(())
  }
}

///|
async fn ReliableRosTarget::send_prepared(
  self : ReliableRosTarget,
  prepared : ReliableRosPreparedTarget,
) -> Result[Unit, @errors.RosError] {
  match prepared {
    PreparedReliable(value) =>
      match self.reliable_writer {
        Some(writer) => writer.send_prepared_write(value)
        None => Ok(())
      }
    PreparedBestEffort(messages) =>
      match self.best_effort_writer {
        Some(writer) => writer.send_prepared_write(messages)
        None => Ok(())
      }
  }
}

///|
fn reliable_ros_target_new(
  socket : @wire.Udp,
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  writer_id : @core.EntityId,
  subscription : @rtps_discovery.SedpEndpointData,
  first_sequence_number : Int64,
) -> Result[ReliableRosTarget, @errors.RosError] {
  let qos = match subscription.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if qos.durability() != @rtps_discovery.DURABILITY_VOLATILE &&
    qos.durability() != @rtps_discovery.DURABILITY_TRANSIENT_LOCAL {
    return Err(
      @errors.RosError::protocol(
        "the discovered subscription has incompatible durability",
      ),
    )
  }
  let config = match
    @discovery.wire_writer_config_for_subscription(
      socket, guid_prefix, vendor_id, writer_id, subscription, first_sequence_number,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if qos.reliability() == @rtps_discovery.RELIABILITY_RELIABLE {
    let writer = match @wire.ReliableDataWriter::new(config) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    Ok({
      endpoint_guid: subscription.endpoint_guid(),
      reliable_writer: Some(writer),
      best_effort_writer: None,
      route_id: None,
    })
  } else {
    let writer = match @wire.DataWriter::new(config) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    Ok({
      endpoint_guid: subscription.endpoint_guid(),
      reliable_writer: None,
      best_effort_writer: Some(writer),
      route_id: None,
    })
  }
}

///|
/// `socket` is borrowed; the caller retains ownership and closes it.
pub struct ReliableRosPublisherConfig {
  priv topic : @ros_types.RosTopic
  priv socket : @wire.Udp
  priv guid_prefix : @core.GuidPrefix
  priv vendor_id : @core.VendorId
  priv writer_id : @core.EntityId
  priv first_sequence_number : Int64
}

///|
/// Create a reliable ROS publisher configuration.
pub fn ReliableRosPublisherConfig::new(
  topic~ : @ros_types.RosTopic,
  socket~ : @wire.Udp,
  guid_prefix~ : @core.GuidPrefix,
  vendor_id~ : @core.VendorId,
  writer_id~ : @core.EntityId,
  first_sequence_number~ : Int64,
) -> ReliableRosPublisherConfig {
  { topic, socket, guid_prefix, vendor_id, writer_id, first_sequence_number, }
}

///|
/// A reliable ROS topic publisher that can add discovered subscriptions.
pub struct ReliableRosPublisher {
  priv topic : @ros_types.RosTopic
  priv socket : @wire.Udp
  priv guid_prefix : @core.GuidPrefix
  priv vendor_id : @core.VendorId
  priv writer_id : @core.EntityId
  priv mut writers : Array[ReliableRosTarget]
  priv mut next_sequence_number : Int64
  priv mut dispatcher : RosEndpointDispatcher?
  priv route_lock : @async.Mutex?
  priv mut history_policy : @core.ReliableWriterHistoryPolicy
  priv mut history_max_samples : Int32
  priv mut history_max_bytes : Int32
}

///|
fn ReliableRosPublisher::build(
  config : ReliableRosPublisherConfig,
  dispatcher : RosEndpointDispatcher?,
  route_lock : @async.Mutex?,
) -> Result[ReliableRosPublisher, @errors.RosError] {
  if config.first_sequence_number < 1L {
    return Err(
      @errors.RosError::invalid_argument(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  Ok({
    topic: config.topic,
    socket: config.socket,
    guid_prefix: config.guid_prefix,
    vendor_id: config.vendor_id,
    writer_id: config.writer_id,
    writers: [],
    next_sequence_number: config.first_sequence_number,
    dispatcher,
    route_lock,
    history_policy: KeepAll,
    history_max_samples: @core.RELIABLE_WRITER_DEFAULT_MAX_HISTORY_SAMPLES,
    history_max_bytes: @core.RELIABLE_WRITER_DEFAULT_MAX_HISTORY_BYTES,
  })
}

///|
/// When `subscription` is supplied, it must match the topic and is added as
/// the initial discovered subscription; it defaults to no subscription.
#warnings("-unused_value-unused_default_value")
pub fn ReliableRosPublisher::new(
  config : ReliableRosPublisherConfig,
  subscription? : @rtps_discovery.SedpEndpointData,
) -> Result[ReliableRosPublisher, @errors.RosError] {
  match subscription {
    Some(sub) =>
      if sub.topic_name() != config.topic.dds_name() ||
        sub.type_name() != config.topic.dds_type_name() {
        return Err(
          @errors.RosError::protocol(
            "the discovered subscription does not match the ROS topic",
          ),
        )
      }
    None => ()
  }
  let publisher = match ReliableRosPublisher::build(config, None, None) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match subscription {
    Some(sub) =>
      match publisher.add_subscription(sub) {
        Ok(_) => Ok(publisher)
        Err(message) => Err(message)
      }
    None => Ok(publisher)
  }
}

///|
/// DDS transport API used by the ROS layer: `new_with_dispatch`.
pub fn ReliableRosPublisher::new_with_dispatch(
  config : ReliableRosPublisherConfig,
  subscription : @rtps_discovery.SedpEndpointData?,
  dispatcher : RosEndpointDispatcher,
  route_lock : @async.Mutex?,
) -> Result[ReliableRosPublisher, @errors.RosError] {
  match subscription {
    Some(sub) =>
      if sub.topic_name() != config.topic.dds_name() ||
        sub.type_name() != config.topic.dds_type_name() {
        return Err(
          @errors.RosError::protocol(
            "the discovered subscription does not match the ROS topic",
          ),
        )
      }
    None => ()
  }
  let publisher = match
    ReliableRosPublisher::build(config, Some(dispatcher), route_lock) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match subscription {
    Some(sub) =>
      match publisher.add_subscription(sub) {
        Ok(_) => Ok(publisher)
        Err(message) => Err(message)
      }
    None => Ok(publisher)
  }
}

///|
/// DDS transport API used by the ROS layer: `is_dispatched`.
pub fn ReliableRosPublisher::is_dispatched(self : ReliableRosPublisher) -> Bool {
  self.dispatcher is Some(_)
}

///|
fn ReliableRosPublisher::unregister_target_route(
  self : ReliableRosPublisher,
  target : ReliableRosTarget,
) -> Unit {
  match (self.dispatcher, target.route_id) {
    (Some(dispatcher), Some(route_id)) => dispatcher.unregister(route_id)
    _ => ()
  }
  target.route_id = None
}

///|
/// DDS transport API used by the ROS layer: `stop_dispatch`.
///
/// Unregisters every target route and drops all attached subscription
/// targets. After this call the publisher no longer dispatches control
/// traffic or writes to previously discovered subscriptions.
pub fn ReliableRosPublisher::stop_dispatch(self : ReliableRosPublisher) -> Unit {
  for target in self.writers {
    self.unregister_target_route(target)
  }
  self.writers.clear()
  self.dispatcher = None
}

///|
/// Add a matching discovered subscription to this topic publisher.
pub fn ReliableRosPublisher::add_subscription(
  self : ReliableRosPublisher,
  subscription : @rtps_discovery.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  if subscription.topic_name() != self.topic.dds_name() ||
    subscription.type_name() != self.topic.dds_type_name() {
    return Err(
      @errors.RosError::protocol(
        "the discovered subscription does not match the ROS topic",
      ),
    )
  }
  for target in self.writers {
    if target.endpoint_guid == subscription.endpoint_guid() {
      return Ok(())
    }
  }
  let target = match
    reliable_ros_target_new(
      self.socket,
      self.guid_prefix,
      self.vendor_id,
      self.writer_id,
      subscription,
      self.next_sequence_number,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match target.reliable_writer {
    Some(writer) =>
      match self.apply_history_limits_to_writer(writer) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    None => ()
  }
  self.writers.push(target)
  let index = self.writers.length() - 1
  match self.dispatcher {
    Some(dispatcher) => {
      let route_id = dispatcher.register(
        Writer,
        self.writer_id,
        subscription.endpoint_guid(),
        async fn(message, _source) {
          match self.route_lock {
            Some(lock) => {
              lock.acquire()
              defer lock.release()
              self.handle_message(message)
            }
            None => self.handle_message(message)
          }
        },
        fn() {  },
      )
      self.writers[index].route_id = Some(route_id)
    }
    None => ()
  }
  Ok(())
}

///|
/// Remove a subscription that left the topic.
pub fn ReliableRosPublisher::remove_subscription(
  self : ReliableRosPublisher,
  endpoint_guid : @core.Guid,
) -> Unit {
  let retained : Array[ReliableRosTarget] = []
  for target in self.writers {
    if target.endpoint_guid == endpoint_guid {
      self.unregister_target_route(target)
    } else {
      retained.push(target)
    }
  }
  self.writers = retained
}

///|
/// Remove all subscriptions owned by a participant that left the domain.
pub fn ReliableRosPublisher::remove_subscriptions_from_participant(
  self : ReliableRosPublisher,
  participant_prefix : @core.GuidPrefix,
) -> Unit {
  let retained : Array[ReliableRosTarget] = []
  for target in self.writers {
    if target.endpoint_guid.prefix() == participant_prefix {
      self.unregister_target_route(target)
    } else {
      retained.push(target)
    }
  }
  self.writers = retained
}

///|
/// Return the ROS topic represented by this publisher.
pub fn ReliableRosPublisher::topic(
  self : ReliableRosPublisher,
) -> @ros_types.RosTopic {
  self.topic
}

///|
/// Return the number of matching remote subscriptions currently attached.
pub fn ReliableRosPublisher::subscriber_count(
  self : ReliableRosPublisher,
) -> Int32 {
  self.writers.length()
}

///|
/// Return the endpoint GUIDs of the subscriptions currently attached to this
/// publisher.
pub fn ReliableRosPublisher::subscription_guids(
  self : ReliableRosPublisher,
) -> Array[@core.Guid] {
  self.writers.map(fn(target) { target.endpoint_guid })
}

///|
/// Return the next RTPS sequence number that will be published.
#warnings("-unused_value")
fn ReliableRosPublisher::next_sequence_number(
  self : ReliableRosPublisher,
) -> Int64 {
  self.next_sequence_number
}

///|
/// Return the number of samples retained for retransmission.
pub fn ReliableRosPublisher::history_length(
  self : ReliableRosPublisher,
) -> Int32 {
  self.writers.fold(init=0, fn(length, target) {
    match target.reliable_writer {
      Some(writer) => length.max(writer.history_length())
      None => length
    }
  })
}

///|
/// Apply the publisher's configured history policy and limits to one writer.
fn ReliableRosPublisher::apply_history_limits_to_writer(
  self : ReliableRosPublisher,
  writer : @wire.ReliableDataWriter,
) -> Result[Unit, @errors.RosError] {
  match self.history_policy {
    KeepAll =>
      writer.set_keep_all_history_limits(
        self.history_max_samples,
        self.history_max_bytes,
      )
    KeepLast =>
      writer.set_keep_last_history_limits(
        self.history_max_samples,
        self.history_max_bytes,
      )
  }
}

///|
/// Configure and bind every attached reliable target to a bounded KEEP_ALL
/// history. The limits also apply to targets attached later.
///
/// KEEP_ALL has no finite depth in DDS. This backend retains at most the
/// configured sample and byte limits and rejects overflow writes with
/// `CapacityExceeded` instead of silently dropping samples.
fn ReliableRosPublisher::set_keep_all_history_limits(
  self : ReliableRosPublisher,
  max_samples : Int32,
  max_bytes : Int32,
) -> Result[Unit, @errors.RosError] {
  self.history_policy = KeepAll
  self.history_max_samples = max_samples
  self.history_max_bytes = max_bytes
  for target in self.writers {
    match target.reliable_writer {
      Some(writer) =>
        match writer.set_keep_all_history_limits(max_samples, max_bytes) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
      None => ()
    }
  }
  Ok(())
}

///|
/// Configure and bind every attached reliable target to a bounded KEEP_LAST
/// history. The limits also apply to targets attached later.
fn ReliableRosPublisher::set_keep_last_history_limits(
  self : ReliableRosPublisher,
  max_samples : Int32,
  max_bytes : Int32,
) -> Result[Unit, @errors.RosError] {
  self.history_policy = KeepLast
  self.history_max_samples = max_samples
  self.history_max_bytes = max_bytes
  for target in self.writers {
    match target.reliable_writer {
      Some(writer) =>
        match writer.set_keep_last_history_limits(max_samples, max_bytes) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
      None => ()
    }
  }
  Ok(())
}

///|
/// If no matching subscriptions have been added, this advances the writer
/// sequence number without sending the sample. Later subscriptions receive
/// only subsequent samples.
///
/// The publisher owns the shared sequence number for all attached targets.
/// Preparation of every target completes before any target is committed or
/// sent, so a preparation failure (such as a history limit) returns the error
/// without advancing the publisher or any target sequence number. Once every
/// target is prepared, every attached target is committed and attempted even
/// if an earlier send fails; the shared sequence number advances exactly once
/// per call. A send failure returns the first error; partial delivery may have
/// happened, reliable targets retain the sample for retransmission, and the
/// next publish (and subscriptions added later) use a fresh sequence number.
/// Retrying the payload publishes a new sample rather than reusing the failed
/// sequence number.
pub async fn ReliableRosPublisher::publish(
  self : ReliableRosPublisher,
  serialized_payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  let sequence_number = self.next_sequence_number
  let writer_count = self.writers.length()
  if writer_count == 0 {
    if sequence_number == 0x7FFFFFFFFFFFFFFFL {
      return Err(
        @errors.RosError::capacity_exceeded(
          "the reliable publisher sequence number space is exhausted",
        ),
      )
    }
    self.next_sequence_number = sequence_number + 1L
    return Ok(())
  }
  if writer_count == 1 {
    let target = self.writers[0]
    let prepared : ReliableRosPreparedTarget? = match target.reliable_writer {
      Some(writer) =>
        match writer.prepare_write_at(sequence_number, serialized_payload) {
          Ok(value) => Some(PreparedReliable(value))
          Err(message) => return Err(message)
        }
      None =>
        match target.best_effort_writer {
          Some(writer) =>
            match writer.prepare_write_at(sequence_number, serialized_payload) {
              Ok(value) => Some(PreparedBestEffort(value))
              Err(message) => return Err(message)
            }
          None => None
        }
    }
    match prepared {
      Some(value) =>
        match target.commit_prepared(sequence_number, value) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
      None => ()
    }
    if sequence_number == 0x7FFFFFFFFFFFFFFFL {
      self.next_sequence_number = sequence_number
    } else {
      self.next_sequence_number = sequence_number + 1L
    }
    match prepared {
      Some(value) => target.send_prepared(value)
      None => Ok(())
    }
  } else {
    let prepared : Array[ReliableRosPreparedEntry] = []
    prepared.reserve_capacity(writer_count)
    for target in self.writers {
      let prepared_target = match target.reliable_writer {
        Some(writer) =>
          match writer.prepare_write_at(sequence_number, serialized_payload) {
            Ok(value) => PreparedReliable(value)
            Err(message) => return Err(message)
          }
        None =>
          match target.best_effort_writer {
            Some(writer) =>
              match
                writer.prepare_write_at(sequence_number, serialized_payload) {
                Ok(value) => PreparedBestEffort(value)
                Err(message) => return Err(message)
              }
            None => continue
          }
      }
      prepared.push({ target, prepared: prepared_target, })
    }
    for entry in prepared {
      match entry.target.commit_prepared(sequence_number, entry.prepared) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
    if sequence_number == 0x7FFFFFFFFFFFFFFFL {
      self.next_sequence_number = sequence_number
    } else {
      self.next_sequence_number = sequence_number + 1L
    }
    let mut first_error : @errors.RosError? = None
    for entry in prepared {
      let error = match entry.target.send_prepared(entry.prepared) {
        Ok(_) => None
        Err(message) => Some(message)
      }
      match (first_error, error) {
        (None, Some(message)) => first_error = Some(message)
        _ => ()
      }
    }
    match first_error {
      Some(message) => Err(message)
      None => Ok(())
    }
  }
}

///|
/// Announce the retained samples to the remote reliable reader.
pub async fn ReliableRosPublisher::send_heartbeat(
  self : ReliableRosPublisher,
) -> Result[Unit, @errors.RosError] {
  let writer_count = self.writers.length()
  if writer_count == 0 {
    return Ok(())
  }
  if writer_count == 1 {
    return match self.writers[0].reliable_writer {
      Some(writer) => writer.send_heartbeat()
      None => Ok(())
    }
  }
  let writers = self.writers.copy()
  for target in writers {
    match target.reliable_writer {
      Some(writer) =>
        if writer.send_heartbeat() is Err(message) {
          return Err(message)
        }
      None => ()
    }
  }
  Ok(())
}

///|
async fn[T] ReliableRosPublisher::receive_control_submessage(
  self : ReliableRosPublisher,
  id : @core.SubmessageId,
  parse : (@core.Submessage) -> Result[T, @errors.RosError],
) -> Result[(T, @socket.Addr), @errors.RosError] {
  while true {
    let (message, source) = match
      @wire.receive_rtps_message_skipping_malformed(self.socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for target in self.writers {
      if target.reliable_writer is Some(writer) {
        match writer.handle_control_message(message) {
          Ok(true) =>
            for submessage in message.submessages() {
              if submessage.id() == id {
                let value = match parse(submessage) {
                  Ok(value) => value
                  Err(message) => return Err(message)
                }
                return Ok((value, source))
              }
            }
          Ok(false) => ()
          Err(message) => return Err(message)
        }
      }
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("reliable publisher stopped"))
  }
}

///|
/// Receive a matching ACKNACK and retransmit requested samples.
#warnings("-unused_value")
async fn ReliableRosPublisher::receive_acknack(
  self : ReliableRosPublisher,
) -> Result[(@core.AckNackSubmessage, @socket.Addr), @errors.RosError] {
  self.receive_control_submessage(
    AckNack,
    @core.AckNackSubmessage::from_submessage,
  )
}

///|
/// Apply an ACKNACK directly and retransmit requested samples.
#warnings("-unused_value")
pub async fn ReliableRosPublisher::handle_acknack(
  self : ReliableRosPublisher,
  acknack : @core.AckNackSubmessage,
) -> Result[Unit, @errors.RosError] {
  for target in self.writers {
    if acknack.writer_id() != self.writer_id ||
      acknack.reader_id() != target.endpoint_guid.entity_id() {
      continue
    }
    match target.reliable_writer {
      Some(writer) => return writer.handle_acknack(acknack)
      None => ()
    }
  }
  Err(
    @errors.RosError::protocol(
      "the ACKNACK does not match a discovered subscription",
    ),
  )
}

///|
/// Receive a matching NACK_FRAG and retransmit requested fragments.
#warnings("-unused_value")
async fn ReliableRosPublisher::receive_nackfrag(
  self : ReliableRosPublisher,
) -> Result[(@core.NackFragSubmessage, @socket.Addr), @errors.RosError] {
  self.receive_control_submessage(
    NackFrag,
    @core.NackFragSubmessage::from_submessage,
  )
}

///|
/// Receive either ACKNACK or NACK_FRAG and retransmit the requested samples.
#warnings("-unused_value")
async fn ReliableRosPublisher::receive_control(
  self : ReliableRosPublisher,
) -> Result[Unit, @errors.RosError] {
  while true {
    let (message, _) = match
      @wire.receive_rtps_message_skipping_malformed(self.socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let mut handled = false
    for target in self.writers {
      match target.reliable_writer {
        Some(writer) =>
          match writer.handle_control_message(message) {
            Ok(true) => {
              handled = true
              break
            }
            Ok(false) => ()
            Err(message) => return Err(message)
          }
        None => ()
      }
    }
    if handled {
      return Ok(())
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("reliable publisher stopped"))
  }
}

///|
/// Apply a NACK_FRAG directly and retransmit requested fragments.
#warnings("-unused_value")
async fn ReliableRosPublisher::handle_nackfrag(
  self : ReliableRosPublisher,
  nackfrag : @core.NackFragSubmessage,
) -> Result[Unit, @errors.RosError] {
  for target in self.writers {
    if nackfrag.writer_id() != self.writer_id ||
      nackfrag.reader_id() != target.endpoint_guid.entity_id() {
      continue
    }
    match target.reliable_writer {
      Some(writer) => return writer.handle_nackfrag(nackfrag)
      None => ()
    }
  }
  Err(
    @errors.RosError::protocol(
      "the NACK_FRAG does not match a discovered subscription",
    ),
  )
}

///|
/// Process an RTPS control message for all reliable writers.
pub async fn ReliableRosPublisher::handle_message(
  self : ReliableRosPublisher,
  message : @core.Message,
) -> Result[Unit, @errors.RosError] {
  let writer_count = self.writers.length()
  if writer_count == 0 {
    return Ok(())
  }
  if writer_count == 1 {
    return match self.writers[0].reliable_writer {
      Some(writer) =>
        match writer.handle_control_message(message) {
          Ok(_) => Ok(())
          Err(message) => Err(message)
        }
      None => Ok(())
    }
  }
  let writers = self.writers.copy()
  for target in writers {
    match target.reliable_writer {
      Some(writer) =>
        if writer.handle_control_message(message) is Err(message) {
          return Err(message)
        }
      None => ()
    }
  }
  Ok(())
}

///|
/// Low-level direct-socket configuration for a `ReliableRosSubscription`.
///
/// `socket` is borrowed; the caller retains ownership and closes it. A
/// subscription created from this raw config reads the socket directly and
/// must be the only direct reader of that socket. Prefer the managed
/// `RosNode`/`RosParticipant` subscription factories for library applications.
pub struct ReliableRosSubscriptionConfig {
  priv topic : @ros_types.RosTopic
  priv socket : @wire.Udp
  priv guid_prefix : @core.GuidPrefix
  priv vendor_id : @core.VendorId
  priv reader_id : @core.EntityId
  priv publication : @rtps_discovery.SedpEndpointData
}

///|
/// Create a reliable ROS subscription configuration.
pub fn ReliableRosSubscriptionConfig::new(
  topic~ : @ros_types.RosTopic,
  socket~ : @wire.Udp,
  guid_prefix~ : @core.GuidPrefix,
  vendor_id~ : @core.VendorId,
  reader_id~ : @core.EntityId,
  publication~ : @rtps_discovery.SedpEndpointData,
) -> ReliableRosSubscriptionConfig {
  { topic, socket, guid_prefix, vendor_id, reader_id, publication, }
}

///|
/// Return the local reader entity identifier.
pub fn ReliableRosSubscriptionConfig::reader_id(
  self : ReliableRosSubscriptionConfig,
) -> @core.EntityId {
  self.reader_id
}

///|
/// Return the discovered publication endpoint.
pub fn ReliableRosSubscriptionConfig::publication(
  self : ReliableRosSubscriptionConfig,
) -> @rtps_discovery.SedpEndpointData {
  self.publication
}

///|
/// A reliable ROS topic subscription backed by a discovered publication.
///
/// Low-level direct-socket API used by the CLI. Prefer the managed
/// `RosNode`/`RosParticipant` subscription factories for library applications.
pub struct ReliableRosSubscription {
  priv topic : @ros_types.RosTopic
  priv reader : @wire.ReliableDataReaderSession
  priv reader_id : @core.EntityId
  priv publication_guid : @core.Guid
  priv qos : @rmw.Qos
  priv type_hash : String
  priv dispatch : RosDispatchOwnership
  priv route_ids : Array[UInt64]
  priv queued : Array[(Bytes, @socket.Addr)]
  priv mut queued_mode : Bool
  priv signal : RosDispatchSignal
  priv mut closed : Bool
}

///|
/// Create a reliable subscription for a matching discovered publication.
pub fn ReliableRosSubscription::new_for_publication(
  config : ReliableRosSubscriptionConfig,
) -> Result[ReliableRosSubscription, @errors.RosError] {
  ReliableRosSubscription::new_with_dispatch(config, DirectSocket)
}

///|
/// DDS transport API used by the ROS layer: `new_with_dispatch`.
pub fn ReliableRosSubscription::new_with_dispatch(
  config : ReliableRosSubscriptionConfig,
  dispatch : RosDispatchOwnership,
) -> Result[ReliableRosSubscription, @errors.RosError] {
  let topic = config.topic
  let publication = config.publication
  if publication.topic_name() != topic.dds_name() ||
    publication.type_name() != topic.dds_type_name() {
    return Err(
      @errors.RosError::protocol(
        "the discovered publication does not match the ROS topic",
      ),
    )
  }
  let qos = match publication.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if qos.reliability() != @rtps_discovery.RELIABILITY_RELIABLE {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovered publication is not reliable",
      ),
    )
  }
  if qos.durability() != @rtps_discovery.DURABILITY_VOLATILE &&
    qos.durability() != @rtps_discovery.DURABILITY_TRANSIENT_LOCAL {
    return Err(
      @errors.RosError::protocol(
        "the discovered publication has unsupported durability",
      ),
    )
  }
  let ros_qos = match @dds_core.rmw_qos_from_sedp(qos) {
    Ok(value) => value
    Err(_) => @rmw.Qos::default()
  }
  let type_hash = match publication.type_hash() {
    Ok(Some(value)) => value
    _ => ""
  }
  let reader_config = match
    @discovery.wire_reader_session_config_for_publication(
      config.socket,
      config.guid_prefix,
      config.vendor_id,
      config.reader_id,
      publication,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = match @wire.ReliableDataReaderSession::new(reader_config) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let subscription = ReliableRosSubscription::{
    topic,
    reader,
    reader_id: config.reader_id,
    publication_guid: publication.endpoint_guid(),
    qos: ros_qos,
    type_hash,
    dispatch,
    route_ids: [],
    queued: [],
    queued_mode: false,
    signal: RosDispatchSignal::new(),
    closed: false,
  }
  subscription.register_routes()
  Ok(subscription)
}

///|
fn ReliableRosSubscription::register_routes(
  self : ReliableRosSubscription,
) -> Unit {
  match self.dispatch {
    DirectSocket => ()
    Dispatched(dispatcher, _) => {
      dispatcher.track_signal(self.signal)
      let route_id = dispatcher.register(
        Reader,
        self.reader_id,
        self.publication_guid,
        async fn(message, source) {
          self.dispatch_queued_message(message, source)
        },
        fn() { self.signal.notify() },
      )
      self.route_ids.push(route_id)
    }
  }
}

///|
/// DDS transport API used by the ROS layer: `is_dispatched`.
pub fn ReliableRosSubscription::is_dispatched(
  self : ReliableRosSubscription,
) -> Bool {
  self.dispatch.is_dispatched()
}

///|
/// Return the ROS topic represented by this subscription.
pub fn ReliableRosSubscription::topic(
  self : ReliableRosSubscription,
) -> @ros_types.RosTopic {
  self.topic
}

///|
/// Receive one CDR-serialized ROS message and its source address.
pub async fn ReliableRosSubscription::receive(
  self : ReliableRosSubscription,
) -> Result[(Bytes, @socket.Addr), @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the reliable ROS subscription is closed"),
    )
  }
  if self.dispatch.is_dispatched() || self.queued_mode {
    return self.receive_queued()
  }
  if self.queued.length() > 0 {
    return Ok(self.queued.remove(0))
  }
  while true {
    if self.closed {
      return Err(
        @errors.RosError::invalid_state(
          "the reliable ROS subscription is closed",
        ),
      )
    }
    let received = ros_await_or_close(self.signal, async fn() {
      self.reader.receive_data()
    })
    match received {
      None =>
        return Err(
          @errors.RosError::invalid_state(
            "the reliable ROS subscription is closed",
          ),
        )
      Some(Ok((data, _, source))) => {
        if self.closed {
          return Err(
            @errors.RosError::invalid_state(
              "the reliable ROS subscription is closed",
            ),
          )
        }
        return Ok((data.serialized_payload(), source))
      }
      Some(Err(message)) => return Err(message)
    }
  } nobreak {
    Err(
      @errors.RosError::invalid_state("the reliable ROS subscription stopped"),
    )
  }
}

///|
async fn ReliableRosSubscription::receive_queued(
  self : ReliableRosSubscription,
) -> Result[(Bytes, @socket.Addr), @errors.RosError] {
  while true {
    if self.closed || self.signal.closed {
      return Err(
        @errors.RosError::invalid_state(
          "the reliable ROS subscription dispatch is closed",
        ),
      )
    }
    match self.dispatch.pump() {
      Some(participant) =>
        match participant.ensure_usable() {
          Err(message) => return Err(message)
          Ok(_) => ()
        }
      None => ()
    }
    let version = self.signal.version
    if self.queued.length() > 0 {
      return Ok(self.queued.remove(0))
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
    Err(
      @errors.RosError::invalid_state("the reliable ROS subscription stopped"),
    )
  }
}

///|
/// DDS transport API used by the ROS layer: `abort_dispatch`.
pub fn ReliableRosSubscription::abort_dispatch(
  self : ReliableRosSubscription,
) -> Unit {
  self.closed = true
  self.dispatch.unregister_routes(self.route_ids)
  self.dispatch.untrack_signal(self.signal)
  self.signal.close()
}

///|
/// Close the subscription: stop dispatch, unregister local routes, discard
/// queued payloads, and wake pending receives with `InvalidState`.
pub fn ReliableRosSubscription::close(
  self : ReliableRosSubscription,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.abort_dispatch()
  self.queued.clear()
  Ok(())
}

///|
/// Process a datagram dispatched by the node executor and retain any accepted
/// payloads for `receive`.
pub async fn ReliableRosSubscription::dispatch_queued_message(
  self : ReliableRosSubscription,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the reliable ROS subscription is closed"),
    )
  }
  self.queued_mode = true
  let incoming = self.reader.incoming_sample_upper_bound(message)
  if incoming > 0 &&
    self.queued.length() + incoming > ROS_SUBSCRIPTION_QUEUE_CAPACITY {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the reliable ROS subscription queue is full",
      ),
    )
  }
  let payloads = match self.handle_message(message, source) {
    Ok(values) => values
    Err(message) => return Err(message)
  }
  if payloads.length() == 0 {
    return Ok(())
  }
  for payload in payloads {
    self.queued.push((payload, source))
  }
  self.signal.notify()
  Ok(())
}

///|
/// DDS transport API used by the ROS layer: `incoming_sample_upper_bound`.
pub fn ReliableRosSubscription::incoming_sample_upper_bound(
  self : ReliableRosSubscription,
  message : @core.Message,
) -> Int32 {
  self.reader.incoming_sample_upper_bound(message)
}

///|
/// DDS transport API used by the ROS layer: `requeue_consumed_sample_front`.
pub fn ReliableRosSubscription::requeue_consumed_sample_front(
  self : ReliableRosSubscription,
  payload : Bytes,
  source : @socket.Addr,
) -> Unit {
  self.queued_mode = true
  let previous = self.queued.copy()
  self.queued.clear()
  self.queued.push((payload, source))
  for entry in previous {
    self.queued.push(entry)
  }
  self.signal.notify()
}

///|
/// Receive a HEARTBEAT, acknowledge it, and return it to the caller.
#warnings("-unused_value")
async fn ReliableRosSubscription::receive_heartbeat(
  self : ReliableRosSubscription,
) -> Result[(@core.HeartbeatSubmessage, @socket.Addr), @errors.RosError] {
  self.reader.receive_heartbeat()
}

///|
/// Return the number of samples accepted by the subscription.
#warnings("-unused_value")
fn ReliableRosSubscription::sample_count(
  self : ReliableRosSubscription,
) -> Int32 {
  self.reader.sample_count()
}

///|
/// Process an RTPS message and return payloads of accepted DATA samples.
pub async fn ReliableRosSubscription::handle_message(
  self : ReliableRosSubscription,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Array[Bytes], @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the reliable ROS subscription is closed"),
    )
  }
  let samples = match self.reader.handle_message(message, source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let payloads : Array[Bytes] = []
  for (data, _) in samples {
    payloads.push(data.serialized_payload())
  }
  Ok(payloads)
}
