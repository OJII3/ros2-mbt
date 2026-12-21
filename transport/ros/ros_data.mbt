///|
/// A ROS topic subscription backed by a discovered best-effort RTPS publication.
///
/// Low-level direct-socket API used by the CLI. Prefer the managed
/// `RosNode`/`RosParticipant` subscription factories for library applications.
pub struct RosSubscription {
  priv topic : @ros_types.RosTopic
  priv reader : @wire.DataReader
}

///|
/// When `participant_prefix` is supplied, INFO_DST submessages addressed to
/// another participant are filtered out.
pub fn RosSubscription::new_for_publication(
  topic : @ros_types.RosTopic,
  socket : @wire.Udp,
  reader_id : @core.EntityId,
  publication : @rtps_discovery.SedpEndpointData,
  participant_prefix? : @core.GuidPrefix,
) -> Result[RosSubscription, @errors.RosError] {
  if publication.topic_name() != topic.dds_name() ||
    publication.type_name() != topic.dds_type_name() {
    return Err(
      @errors.RosError::protocol(
        "the discovered publication does not match the ROS topic",
      ),
    )
  }
  let config = match
    @discovery.wire_reader_config_for_publication(
      socket,
      reader_id,
      publication,
      participant_prefix?,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = @wire.DataReader::new(config)
  Ok({ topic, reader, })
}

///|
/// Return the ROS topic represented by this subscription.
pub fn RosSubscription::topic(self : RosSubscription) -> @ros_types.RosTopic {
  self.topic
}

///|
/// Receive one CDR-serialized ROS message and its source address.
pub async fn RosSubscription::receive(
  self : RosSubscription,
) -> Result[(Bytes, @socket.Addr), @errors.RosError] {
  let (data, source) = match self.reader.receive() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((data.serialized_payload(), source))
}

///|
fn RosSubscription::incoming_sample_upper_bound(
  self : RosSubscription,
  message : @core.Message,
) -> Int32 {
  self.reader.incoming_sample_upper_bound(message)
}

///|
fn RosSubscription::handle_message(
  self : RosSubscription,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Bytes?, @errors.RosError] {
  match self.reader.handle_message(message, source) {
    Ok(Some((data, _))) => Ok(Some(data.serialized_payload()))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}
