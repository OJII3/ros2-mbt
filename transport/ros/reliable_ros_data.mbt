///|
struct ReliableRosTarget {
  endpoint_guid : @rtps.Guid
  reliable_writer : @wire.ReliableDataWriter?
  best_effort_writer : @wire.DataWriter?
}

///|
priv enum ReliableRosPreparedTarget {
  PreparedReliable(@wire.ReliableWriterPreparedWrite)
  PreparedBestEffort(Array[@rtps.Message])
}

///|
fn reliable_ros_target_new(
  socket : @wire.Udp,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  writer_id : @rtps.EntityId,
  subscription : @rtps.SedpEndpointData,
  first_sequence_number : Int64,
) -> Result[ReliableRosTarget, @errors.RosError] {
  let qos = match subscription.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if qos.durability() != @rtps.DURABILITY_VOLATILE &&
    qos.durability() != @rtps.DURABILITY_TRANSIENT_LOCAL {
    return Err(
      @errors.RosError::protocol(
        "the discovered subscription has incompatible durability",
      ),
    )
  }
  if qos.reliability() == @rtps.RELIABILITY_RELIABLE {
    let writer = match
      @wire.ReliableDataWriter::new_for_subscription({
        socket,
        guid_prefix,
        vendor_id,
        writer_id,
        subscription,
        first_sequence_number,
      }) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    Ok({
      endpoint_guid: subscription.endpoint_guid(),
      reliable_writer: Some(writer),
      best_effort_writer: None,
    })
  } else {
    let writer = match
      @wire.DataWriter::new_for_subscription({
        socket,
        guid_prefix,
        vendor_id,
        writer_id,
        subscription,
        first_sequence_number,
      }) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    Ok({
      endpoint_guid: subscription.endpoint_guid(),
      reliable_writer: None,
      best_effort_writer: Some(writer),
    })
  }
}

///|
/// `socket` is borrowed; the caller retains ownership and closes it.
pub(all) struct ReliableRosPublisherConfig {
  topic : @ros_types.RosTopic
  socket : @wire.Udp
  guid_prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  writer_id : @rtps.EntityId
  first_sequence_number : Int64
}

///|
/// A reliable ROS topic publisher that can add discovered subscriptions.
pub struct ReliableRosPublisher {
  priv topic : @ros_types.RosTopic
  priv socket : @wire.Udp
  priv guid_prefix : @rtps.GuidPrefix
  priv vendor_id : @rtps.VendorId
  priv writer_id : @rtps.EntityId
  priv mut writers : Array[ReliableRosTarget]
  priv mut next_sequence_number : Int64
}

///|
/// When `subscription` is supplied, it must match the topic and is added as
/// the initial discovered subscription; it defaults to no subscription.
pub fn ReliableRosPublisher::new(
  config : ReliableRosPublisherConfig,
  subscription? : @rtps.SedpEndpointData,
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
  if config.first_sequence_number < 1L {
    return Err(
      @errors.RosError::invalid_argument(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  let publisher = ReliableRosPublisher::{
    topic: config.topic,
    socket: config.socket,
    guid_prefix: config.guid_prefix,
    vendor_id: config.vendor_id,
    writer_id: config.writer_id,
    writers: [],
    next_sequence_number: config.first_sequence_number,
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
/// Add a matching discovered subscription to this topic publisher.
pub fn ReliableRosPublisher::add_subscription(
  self : ReliableRosPublisher,
  subscription : @rtps.SedpEndpointData,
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
  self.writers.push(target)
  Ok(())
}

///|
/// Remove a subscription that left the topic.
pub fn ReliableRosPublisher::remove_subscription(
  self : ReliableRosPublisher,
  endpoint_guid : @rtps.Guid,
) -> Unit {
  let retained : Array[ReliableRosTarget] = []
  for target in self.writers {
    if target.endpoint_guid != endpoint_guid {
      retained.push(target)
    }
  }
  self.writers = retained
}

///|
/// Remove all subscriptions owned by a participant that left the domain.
pub fn ReliableRosPublisher::remove_subscriptions_from_participant(
  self : ReliableRosPublisher,
  participant_prefix : @rtps.GuidPrefix,
) -> Unit {
  let retained : Array[ReliableRosTarget] = []
  for target in self.writers {
    if target.endpoint_guid.prefix() != participant_prefix {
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
/// Return the next RTPS sequence number that will be published.
pub fn ReliableRosPublisher::next_sequence_number(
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
/// Bind every attached reliable target to a bounded KEEP_ALL history.
pub fn ReliableRosPublisher::set_keep_all_history_limits(
  self : ReliableRosPublisher,
  max_samples : Int32,
  max_bytes : Int32,
) -> Result[Unit, @errors.RosError] {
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
/// Bind every attached reliable target to a bounded KEEP_LAST history.
pub fn ReliableRosPublisher::set_keep_last_history_limits(
  self : ReliableRosPublisher,
  max_samples : Int32,
  max_bytes : Int32,
) -> Result[Unit, @errors.RosError] {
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
  let writers = self.writers.copy()
  if writers.length() == 0 {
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
  let prepared : Array[(Int32, ReliableRosPreparedTarget)] = []
  for index in 0..<writers.length() {
    let target = writers[index]
    let prepared_target = match target.reliable_writer {
      Some(writer) =>
        match writer.prepare_write_at(sequence_number, serialized_payload) {
          Ok(value) => PreparedReliable(value)
          Err(message) => return Err(message)
        }
      None =>
        match target.best_effort_writer {
          Some(writer) =>
            match writer.prepare_write_at(sequence_number, serialized_payload) {
              Ok(value) => PreparedBestEffort(value)
              Err(message) => return Err(message)
            }
          None => continue
        }
    }
    prepared.push((index, prepared_target))
  }
  for entry in prepared {
    let (index, prepared_target) = entry
    let target = writers[index]
    match (target.reliable_writer, prepared_target) {
      (Some(writer), PreparedReliable(value)) =>
        match writer.commit_prepared_write(value) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
      (None, PreparedBestEffort(_)) =>
        match target.best_effort_writer {
          Some(writer) =>
            match writer.commit_prepared_write(sequence_number) {
              Ok(_) => ()
              Err(message) => return Err(message)
            }
          None => ()
        }
      _ => ()
    }
  }
  if sequence_number == 0x7FFFFFFFFFFFFFFFL {
    self.next_sequence_number = sequence_number
  } else {
    self.next_sequence_number = sequence_number + 1L
  }
  let mut first_error : @errors.RosError? = None
  for entry in prepared {
    let (index, prepared_target) = entry
    let target = writers[index]
    let error = match prepared_target {
      PreparedReliable(value) =>
        match target.reliable_writer {
          Some(writer) =>
            match writer.send_prepared_write(value) {
              Ok(_) => None
              Err(message) => Some(message)
            }
          None => None
        }
      PreparedBestEffort(messages) =>
        match target.best_effort_writer {
          Some(writer) =>
            match writer.send_prepared_write(messages) {
              Ok(_) => None
              Err(message) => Some(message)
            }
          None => None
        }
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

///|
/// Announce the retained samples to the remote reliable reader.
pub async fn ReliableRosPublisher::send_heartbeat(
  self : ReliableRosPublisher,
) -> Result[Unit, @errors.RosError] {
  let writers : Array[ReliableRosTarget] = []
  for target in self.writers {
    writers.push(target)
  }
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
  id : @rtps.SubmessageId,
  parse : (@rtps.Submessage) -> Result[T, @errors.RosError],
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
pub async fn ReliableRosPublisher::receive_acknack(
  self : ReliableRosPublisher,
) -> Result[(@rtps.AckNackSubmessage, @socket.Addr), @errors.RosError] {
  self.receive_control_submessage(
    AckNack,
    @rtps.AckNackSubmessage::from_submessage,
  )
}

///|
/// Apply an ACKNACK directly and retransmit requested samples.
pub async fn ReliableRosPublisher::handle_acknack(
  self : ReliableRosPublisher,
  acknack : @rtps.AckNackSubmessage,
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
pub async fn ReliableRosPublisher::receive_nackfrag(
  self : ReliableRosPublisher,
) -> Result[(@rtps.NackFragSubmessage, @socket.Addr), @errors.RosError] {
  self.receive_control_submessage(
    NackFrag,
    @rtps.NackFragSubmessage::from_submessage,
  )
}

///|
/// Receive either ACKNACK or NACK_FRAG and retransmit the requested samples.
pub async fn ReliableRosPublisher::receive_control(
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
pub async fn ReliableRosPublisher::handle_nackfrag(
  self : ReliableRosPublisher,
  nackfrag : @rtps.NackFragSubmessage,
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
  message : @rtps.Message,
) -> Result[Unit, @errors.RosError] {
  let writers : Array[ReliableRosTarget] = []
  for target in self.writers {
    writers.push(target)
  }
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
/// `socket` is borrowed; the caller retains ownership and closes it.
pub(all) struct ReliableRosSubscriptionConfig {
  topic : @ros_types.RosTopic
  socket : @wire.Udp
  guid_prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  reader_id : @rtps.EntityId
  publication : @rtps.SedpEndpointData
}

///|
/// A reliable ROS topic subscription backed by a discovered publication.
pub struct ReliableRosSubscription {
  priv topic : @ros_types.RosTopic
  priv reader : @wire.ReliableDataReaderSession
  priv mut attached : Bool
  priv queued : Array[(Bytes, @socket.Addr)]
  priv signal : RosDispatchSignal
}

///|
/// Create a reliable subscription for a matching discovered publication.
pub fn ReliableRosSubscription::new_for_publication(
  config : ReliableRosSubscriptionConfig,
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
  if qos.reliability() != @rtps.RELIABILITY_RELIABLE {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovered publication is not reliable",
      ),
    )
  }
  let reader = match
    @wire.ReliableDataReaderSession::new_for_publication({
      socket: config.socket,
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      reader_id: config.reader_id,
      publication,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    topic,
    reader,
    attached: false,
    queued: [],
    signal: RosDispatchSignal::new(),
  })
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
  if self.attached {
    return self.receive_queued()
  }
  let (data, _, source) = match self.reader.receive_data() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((data.serialized_payload(), source))
}

///|
async fn ReliableRosSubscription::receive_queued(
  self : ReliableRosSubscription,
) -> Result[(Bytes, @socket.Addr), @errors.RosError] {
  while true {
    if self.signal.closed {
      return Err(
        @errors.RosError::invalid_state(
          "the reliable ROS subscription dispatch is closed",
        ),
      )
    }
    let version = self.signal.version
    if self.queued.length() > 0 {
      return Ok(self.queued.remove(0))
    }
    self.signal.wait_after(version)
  } nobreak {
    Err(
      @errors.RosError::invalid_state("the reliable ROS subscription stopped"),
    )
  }
}

///|
fn ReliableRosSubscription::attach_queued(
  self : ReliableRosSubscription,
) -> Unit {
  self.attached = true
}

///|
fn ReliableRosSubscription::abort_dispatch(
  self : ReliableRosSubscription,
) -> Unit {
  self.signal.close()
}

///|
/// Process a datagram dispatched by the node executor and retain any accepted
/// payloads for `receive`.
async fn ReliableRosSubscription::dispatch_queued_message(
  self : ReliableRosSubscription,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  let payloads = self.handle_message(message, source)
  match payloads {
    Ok(values) => {
      if values.length() > 0 {
        for payload in values {
          self.queued.push((payload, source))
        }
        self.signal.notify()
      }
      Ok(())
    }
    Err(message) => Err(message)
  }
}

///|
/// Receive a HEARTBEAT, acknowledge it, and return it to the caller.
pub async fn ReliableRosSubscription::receive_heartbeat(
  self : ReliableRosSubscription,
) -> Result[(@rtps.HeartbeatSubmessage, @socket.Addr), @errors.RosError] {
  self.reader.receive_heartbeat()
}

///|
/// Return the number of samples accepted by the subscription.
pub fn ReliableRosSubscription::sample_count(
  self : ReliableRosSubscription,
) -> Int32 {
  self.reader.sample_count()
}

///|
/// Process an RTPS message and return payloads of accepted DATA samples.
pub async fn ReliableRosSubscription::handle_message(
  self : ReliableRosSubscription,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[Array[Bytes], @errors.RosError] {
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
