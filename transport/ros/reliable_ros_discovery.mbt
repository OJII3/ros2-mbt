///|
/// Socket and RTPS identity settings for a graph-discovery publisher.
///
/// `socket` is borrowed; the caller retains ownership and closes it.
pub(all) struct ReliableRosDiscoveryPublisherConfig {
  socket : @wire.Udp
  guid_prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  writer_id : @rtps.EntityId
  subscription : @rtps.SedpEndpointData
  first_sequence_number : Int64
}

///|
/// A reliable publisher for `rmw_dds_common/msg/ParticipantEntitiesInfo`.
pub struct ReliableRosDiscoveryPublisher {
  priv writer : @wire.ReliableDataWriter
}

///|
/// Create a graph-discovery publisher for a matching discovered subscription.
pub fn ReliableRosDiscoveryPublisher::new_for_subscription(
  config : ReliableRosDiscoveryPublisherConfig,
) -> Result[ReliableRosDiscoveryPublisher, @errors.RosError] {
  match
    @ros_types.validate_ros_discovery_info_endpoint(
      config.subscription,
      Subscription,
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let writer = match
    @wire.ReliableDataWriter::new_for_subscription({
      socket: config.socket,
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      writer_id: config.writer_id,
      subscription: config.subscription,
      first_sequence_number: config.first_sequence_number,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ writer, })
}

///|
/// Return the next RTPS sequence number that will be published.
pub fn ReliableRosDiscoveryPublisher::next_sequence_number(
  self : ReliableRosDiscoveryPublisher,
) -> Int64 {
  self.writer.next_sequence_number()
}

///|
/// Return the number of graph samples retained for retransmission.
pub fn ReliableRosDiscoveryPublisher::history_length(
  self : ReliableRosDiscoveryPublisher,
) -> Int32 {
  self.writer.history_length()
}

///|
/// Publish one graph-discovery sample and retain it for retransmission.
pub async fn ReliableRosDiscoveryPublisher::publish(
  self : ReliableRosDiscoveryPublisher,
  info : @ros_types.ParticipantEntitiesInfo,
) -> Result[Unit, @errors.RosError] {
  match self.writer.write(info.to_cdr_bytes()) {
    Ok(_) => Ok(())
    Err(message) => Err(message)
  }
}

///|
/// Publish one graph-discovery sample and announce it with a HEARTBEAT.
pub async fn ReliableRosDiscoveryPublisher::announce_once(
  self : ReliableRosDiscoveryPublisher,
  info : @ros_types.ParticipantEntitiesInfo,
) -> Result[Unit, @errors.RosError] {
  match self.publish(info) {
    Ok(_) => self.writer.send_heartbeat()
    Err(message) => Err(message)
  }
}

///|
/// Receive a matching ACKNACK and retransmit requested graph samples.
pub async fn ReliableRosDiscoveryPublisher::receive_acknack(
  self : ReliableRosDiscoveryPublisher,
) -> Result[(@rtps.AckNackSubmessage, @socket.Addr), @errors.RosError] {
  self.writer.receive_acknack()
}

///|
/// Receive a matching NACK_FRAG and retransmit requested graph fragments.
pub async fn ReliableRosDiscoveryPublisher::receive_nackfrag(
  self : ReliableRosDiscoveryPublisher,
) -> Result[(@rtps.NackFragSubmessage, @socket.Addr), @errors.RosError] {
  self.writer.receive_nackfrag()
}

///|
/// Receive either ACKNACK or NACK_FRAG and retransmit requested graph data.
pub async fn ReliableRosDiscoveryPublisher::receive_control(
  self : ReliableRosDiscoveryPublisher,
) -> Result[Unit, @errors.RosError] {
  self.writer.receive_control()
}

///|
/// Apply an ACKNACK directly and retransmit requested graph samples.
pub async fn ReliableRosDiscoveryPublisher::handle_acknack(
  self : ReliableRosDiscoveryPublisher,
  acknack : @rtps.AckNackSubmessage,
) -> Result[Unit, @errors.RosError] {
  self.writer.handle_acknack(acknack)
}

///|
/// Process a received datagram for this reliable graph writer.
pub async fn ReliableRosDiscoveryPublisher::handle_message(
  self : ReliableRosDiscoveryPublisher,
  message : @rtps.Message,
) -> Result[Unit, @errors.RosError] {
  match self.writer.handle_control_message(message) {
    Ok(_) => Ok(())
    Err(message) => Err(message)
  }
}

///|
/// Socket and RTPS identity settings for a graph-discovery subscription.
///
/// `socket` is borrowed; the caller retains ownership and closes it.
pub(all) struct ReliableRosDiscoverySubscriptionConfig {
  socket : @wire.Udp
  guid_prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  reader_id : @rtps.EntityId
  publication : @rtps.SedpEndpointData
}

///|
/// A reliable subscription for `rmw_dds_common/msg/ParticipantEntitiesInfo`.
pub struct ReliableRosDiscoverySubscription {
  priv reader : @wire.ReliableDataReaderSession
}

///|
/// Create a graph-discovery subscription for a matching publication.
pub fn ReliableRosDiscoverySubscription::new_for_publication(
  config : ReliableRosDiscoverySubscriptionConfig,
) -> Result[ReliableRosDiscoverySubscription, @errors.RosError] {
  match
    @ros_types.validate_ros_discovery_info_endpoint(
      config.publication,
      Publication,
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let reader = match
    @wire.ReliableDataReaderSession::new_for_publication({
      socket: config.socket,
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      reader_id: config.reader_id,
      publication: config.publication,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ reader, })
}

///|
/// Receive and decode one graph-discovery sample.
pub async fn ReliableRosDiscoverySubscription::receive(
  self : ReliableRosDiscoverySubscription,
) -> Result[
  (@ros_types.ParticipantEntitiesInfo, @socket.Addr),
  @errors.RosError,
] {
  let (data, _, source) = match self.reader.receive_data() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let info = match
    @ros_types.ParticipantEntitiesInfo::from_cdr_bytes(
      data.serialized_payload(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((info, source))
}

///|
/// Process an already-received datagram and decode a graph sample if present.
pub async fn ReliableRosDiscoverySubscription::handle_message(
  self : ReliableRosDiscoverySubscription,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[Array[@ros_types.ParticipantEntitiesInfo], @errors.RosError] {
  let samples = match self.reader.handle_message(message, source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let infos : Array[@ros_types.ParticipantEntitiesInfo] = []
  for (data, _) in samples {
    match
      @ros_types.ParticipantEntitiesInfo::from_cdr_bytes(
        data.serialized_payload(),
      ) {
      Ok(info) => infos.push(info)
      Err(_) => ()
    }
  }
  Ok(infos)
}

///|
/// Receive a HEARTBEAT, acknowledge it, and return it to the caller.
pub async fn ReliableRosDiscoverySubscription::receive_heartbeat(
  self : ReliableRosDiscoverySubscription,
) -> Result[(@rtps.HeartbeatSubmessage, @socket.Addr), @errors.RosError] {
  self.reader.receive_heartbeat()
}

///|
/// Return the number of graph samples accepted by the subscription.
pub fn ReliableRosDiscoverySubscription::sample_count(
  self : ReliableRosDiscoverySubscription,
) -> Int32 {
  self.reader.sample_count()
}
