///|
/// A ROS topic subscription backed by a discovered best-effort RTPS publication.
///
/// Low-level direct-socket API used by the CLI. Prefer the managed
/// `RosNode`/`RosParticipant` subscription factories for library applications.
pub struct RosSubscription {
  priv topic : @ros_types.RosTopic
  priv reader : @wire.DataReader
  priv qos : @rmw.Qos
  priv type_hash : String
  priv signal : RosDispatchSignal
  priv mut closed : Bool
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
  match publication.qos() {
    Ok(value) =>
      if value.durability() != @rtps_discovery.DURABILITY_VOLATILE &&
        value.durability() != @rtps_discovery.DURABILITY_TRANSIENT_LOCAL {
        return Err(
          @errors.RosError::protocol(
            "the discovered publication has unsupported durability",
          ),
        )
      }
    Err(message) => return Err(message)
  }
  let qos = match publication.qos() {
    Ok(value) =>
      match @dds_core.rmw_qos_from_sedp(value) {
        Ok(value) => value
        Err(_) => @rmw.Qos::default()
      }
    Err(_) => @rmw.Qos::default()
  }
  let type_hash = match publication.type_hash() {
    Ok(Some(value)) => value
    _ => ""
  }
  Ok({
    topic,
    reader,
    qos,
    type_hash,
    signal: RosDispatchSignal::new(),
    closed: false,
  })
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
  while true {
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the ROS subscription is closed"),
      )
    }
    let received = ros_await_or_close(self.signal, async fn() {
      self.reader.receive()
    })
    match received {
      None =>
        return Err(
          @errors.RosError::invalid_state("the ROS subscription is closed"),
        )
      Some(Ok((data, source))) => {
        if self.closed {
          return Err(
            @errors.RosError::invalid_state("the ROS subscription is closed"),
          )
        }
        return Ok((data.serialized_payload(), source))
      }
      Some(Err(message)) => return Err(message)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("the ROS subscription stopped"))
  }
}

///|
/// Close the subscription so subsequent receives return `InvalidState` and
/// pending receives wake promptly.
pub fn RosSubscription::close(self : RosSubscription) -> Unit {
  self.closed = true
  self.signal.close()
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
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the ROS subscription is closed"),
    )
  }
  match self.reader.handle_message(message, source) {
    Ok(Some((data, _))) => Ok(Some(data.serialized_payload()))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}
