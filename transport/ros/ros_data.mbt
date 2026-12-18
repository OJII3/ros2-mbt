///|
/// A ROS topic subscription backed by a discovered best-effort RTPS publication.
pub struct RosSubscription {
  priv topic : @ros_types.RosTopic
  priv reader : @wire.DataReader
}

///|
/// Create a subscription for a discovered publication with a matching topic.
pub fn RosSubscription::new_for_publication(
  topic : @ros_types.RosTopic,
  socket : @wire.Udp,
  reader_id : @rtps.EntityId,
  publication : @rtps.SedpEndpointData,
) -> Result[RosSubscription, String] {
  ros_subscription_for_publication(topic, socket, None, reader_id, publication)
}

///|
/// Create a best-effort subscription that filters INFO_DST for its participant.
pub fn RosSubscription::new_for_publication_with_prefix(
  topic : @ros_types.RosTopic,
  socket : @wire.Udp,
  participant_prefix : @rtps.GuidPrefix,
  reader_id : @rtps.EntityId,
  publication : @rtps.SedpEndpointData,
) -> Result[RosSubscription, String] {
  ros_subscription_for_publication(
    topic,
    socket,
    Some(participant_prefix),
    reader_id,
    publication,
  )
}

///|
fn ros_subscription_for_publication(
  topic : @ros_types.RosTopic,
  socket : @wire.Udp,
  participant_prefix : @rtps.GuidPrefix?,
  reader_id : @rtps.EntityId,
  publication : @rtps.SedpEndpointData,
) -> Result[RosSubscription, String] {
  if publication.topic_name() != topic.dds_name() ||
    publication.type_name() != topic.dds_type_name() {
    return Err("the discovered publication does not match the ROS topic")
  }
  let reader = match
    (match participant_prefix {
      Some(prefix) =>
        @wire.DataReader::new_for_publication_with_prefix(
          socket, prefix, reader_id, publication,
        )
      None =>
        @wire.DataReader::new_for_publication(socket, reader_id, publication)
    }) {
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
) -> Result[(Bytes, @socket.Addr), String] {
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
) -> Result[Bytes?, String] {
  match self.reader.handle_message(message, source) {
    Ok(Some((data, _))) => Ok(Some(data.serialized_payload()))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Close the subscription's underlying UDP socket.
pub fn RosSubscription::close(self : RosSubscription) -> Unit {
  self.reader.close()
}
