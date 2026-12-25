///|
/// `socket` is borrowed; the caller retains ownership and closes it.
pub struct ReliableRosDiscoveryPublisherConfig {
  priv socket : @wire.Udp
  priv guid_prefix : @core.GuidPrefix
  priv vendor_id : @core.VendorId
  priv writer_id : @core.EntityId
  priv subscription : @rtps_discovery.SedpEndpointData
  priv first_sequence_number : Int64
}

///|
/// Create a reliable ROS graph-discovery publisher configuration.
pub fn ReliableRosDiscoveryPublisherConfig::new(
  socket~ : @wire.Udp,
  guid_prefix~ : @core.GuidPrefix,
  vendor_id~ : @core.VendorId,
  writer_id~ : @core.EntityId,
  subscription~ : @rtps_discovery.SedpEndpointData,
  first_sequence_number~ : Int64,
) -> ReliableRosDiscoveryPublisherConfig {
  {
    socket,
    guid_prefix,
    vendor_id,
    writer_id,
    subscription,
    first_sequence_number,
  }
}

///|
/// A reliable publisher for `rmw_dds_common/msg/ParticipantEntitiesInfo`.
pub struct ReliableRosDiscoveryPublisher {
  writer : @wire.ReliableDataWriter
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
  let writer_config = match
    @discovery.wire_writer_config_for_subscription(
      config.socket,
      config.guid_prefix,
      config.vendor_id,
      config.writer_id,
      config.subscription,
      config.first_sequence_number,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer = match @wire.ReliableDataWriter::new(writer_config) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ writer, })
}

///|
/// Return the next RTPS sequence number that will be published.
#warnings("-unused_value")
fn ReliableRosDiscoveryPublisher::next_sequence_number(
  self : ReliableRosDiscoveryPublisher,
) -> Int64 {
  self.writer.next_sequence_number()
}

///|
/// Return the number of graph samples retained for retransmission.
#warnings("-unused_value")
pub fn ReliableRosDiscoveryPublisher::history_length(
  self : ReliableRosDiscoveryPublisher,
) -> Int32 {
  self.writer.history_length()
}

///|
/// Publish one graph-discovery sample and retain it for retransmission.
async fn ReliableRosDiscoveryPublisher::publish(
  self : ReliableRosDiscoveryPublisher,
  info : @ros_types.ParticipantEntitiesInfo,
) -> Result[Unit, @errors.RosError] {
  let payload = match info.to_cdr_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.writer.write(payload).map(fn(_) { () })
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
#warnings("-unused_value")
async fn ReliableRosDiscoveryPublisher::receive_acknack(
  self : ReliableRosDiscoveryPublisher,
) -> Result[(@core.AckNackSubmessage, @socket.Addr), @errors.RosError] {
  self.writer.receive_acknack()
}

///|
/// Receive a matching NACK_FRAG and retransmit requested graph fragments.
#warnings("-unused_value")
async fn ReliableRosDiscoveryPublisher::receive_nackfrag(
  self : ReliableRosDiscoveryPublisher,
) -> Result[(@core.NackFragSubmessage, @socket.Addr), @errors.RosError] {
  self.writer.receive_nackfrag()
}

///|
/// Receive either ACKNACK or NACK_FRAG and retransmit requested graph data.
#warnings("-unused_value")
async fn ReliableRosDiscoveryPublisher::receive_control(
  self : ReliableRosDiscoveryPublisher,
) -> Result[Unit, @errors.RosError] {
  self.writer.receive_control()
}

///|
/// Apply an ACKNACK directly and retransmit requested graph samples.
#warnings("-unused_value")
async fn ReliableRosDiscoveryPublisher::handle_acknack(
  self : ReliableRosDiscoveryPublisher,
  acknack : @core.AckNackSubmessage,
) -> Result[Unit, @errors.RosError] {
  self.writer.handle_acknack(acknack)
}

///|
/// Process a received datagram for this reliable graph writer.
async fn ReliableRosDiscoveryPublisher::handle_message(
  self : ReliableRosDiscoveryPublisher,
  message : @core.Message,
) -> Result[Unit, @errors.RosError] {
  match self.writer.handle_control_message(message) {
    Ok(_) => Ok(())
    Err(message) => Err(message)
  }
}

///|
/// `socket` is borrowed; the caller retains ownership and closes it.
pub struct ReliableRosDiscoverySubscriptionConfig {
  priv socket : @wire.Udp
  priv guid_prefix : @core.GuidPrefix
  priv vendor_id : @core.VendorId
  priv reader_id : @core.EntityId
  priv publication : @rtps_discovery.SedpEndpointData
}

///|
/// Create a reliable ROS graph-discovery subscription configuration.
pub fn ReliableRosDiscoverySubscriptionConfig::new(
  socket~ : @wire.Udp,
  guid_prefix~ : @core.GuidPrefix,
  vendor_id~ : @core.VendorId,
  reader_id~ : @core.EntityId,
  publication~ : @rtps_discovery.SedpEndpointData,
) -> ReliableRosDiscoverySubscriptionConfig {
  { socket, guid_prefix, vendor_id, reader_id, publication, }
}

///|
/// A reliable subscription for `rmw_dds_common/msg/ParticipantEntitiesInfo`.
pub struct ReliableRosDiscoverySubscription {
  reader : @wire.ReliableDataReaderSession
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
  let reader_config = match
    @discovery.wire_reader_session_config_for_publication(
      config.socket,
      config.guid_prefix,
      config.vendor_id,
      config.reader_id,
      config.publication,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = match @wire.ReliableDataReaderSession::new(reader_config) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ reader, })
}

///|
/// Receive and decode one graph-discovery sample.
#warnings("-unused_value")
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
async fn ReliableRosDiscoverySubscription::handle_message(
  self : ReliableRosDiscoverySubscription,
  message : @core.Message,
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
#warnings("-unused_value")
pub async fn ReliableRosDiscoverySubscription::receive_heartbeat(
  self : ReliableRosDiscoverySubscription,
) -> Result[(@core.HeartbeatSubmessage, @socket.Addr), @errors.RosError] {
  self.reader.receive_heartbeat()
}

///|
/// Return the number of graph samples accepted by the subscription.
#warnings("-unused_value")
pub fn ReliableRosDiscoverySubscription::sample_count(
  self : ReliableRosDiscoverySubscription,
) -> Int32 {
  self.reader.sample_count()
}
