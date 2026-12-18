///|
/// A ROS topic subscription backed by a discovered best-effort RTPS publication.
pub struct RosSubscription {
  priv topic : @ros_types.RosTopic
  priv reader : @wire.DataReader
}

///|
/// Create a subscription for a discovered publication with a matching topic.
///
/// When `participant_prefix` is supplied, INFO_DST submessages addressed to
/// another participant are filtered out.
pub fn RosSubscription::new_for_publication(
  topic : @ros_types.RosTopic,
  socket : @wire.Udp,
  reader_id : @rtps.EntityId,
  publication : @rtps.SedpEndpointData,
  participant_prefix? : @rtps.GuidPrefix,
) -> Result[RosSubscription, @errors.RosError] {
  if publication.topic_name() != topic.dds_name() ||
    publication.type_name() != topic.dds_type_name() {
    return Err(
      @errors.RosError::protocol(
        "the discovered publication does not match the ROS topic",
      ),
    )
  }
  let reader = match
    @wire.DataReader::new_for_publication(
      socket,
      reader_id,
      publication,
      participant_prefix?,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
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
/// Process one already-received RTPS message for this subscription.
fn RosSubscription::handle_message(
  self : RosSubscription,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[Bytes?, @errors.RosError] {
  match self.reader.handle_message(message, source) {
    Ok(Some((data, _))) => Ok(Some(data.serialized_payload()))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}
