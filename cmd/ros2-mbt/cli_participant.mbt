///|
const CLI_DISCOVERY_POLL_MS : Int32 = 100

///|
const CLI_NODE_NAMESPACE : String = "/"

///|
const CLI_NODE_NAME : String = "ros2-mbt"

///|
struct CliParticipant {
  participant : @runtime.DdsParticipant
}

///|
async fn CliParticipant::close(
  self : CliParticipant,
) -> Result[Unit, @errors.RosError] {
  self.participant.close()
}

///|
async fn new_cli_participant() -> Result[CliParticipant, @errors.RosError] {
  let config = match @config.load() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let multicast_interface = match config.multicast_interface {
    Some(ip) => ip
    None => config.ip
  }
  let participant = match
    @runtime.DdsParticipant::new_ddsi(
      CLI_NODE_NAMESPACE,
      CLI_NODE_NAME,
      domain_id=config.domain_id,
      ip=config.ip,
      multicast_interface~,
      lease_seconds=60,
      first_sequence_number=1L,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ participant, })
}

///|
async fn[T] with_cli_participant(
  operation : async (CliParticipant) -> Result[T, @errors.RosError],
) -> Result[T, @errors.RosError] {
  let cli = match new_cli_participant() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut result : Result[T, @errors.RosError] = Err(
    @errors.RosError::invalid_state("CLI session operation did not run"),
  )
  @async.with_task_group() <| group => {
    cli.participant.spawn_driver(group)
    result = operation(cli)
    match cli.close() {
      Ok(_) => ()
      Err(message) =>
        match result {
          Ok(_) => result = Err(message)
          Err(_) => ()
        }
    }
  }
  result
}

///|
async fn spin_discovery(duration_ms : Int32) -> Result[Unit, @errors.RosError] {
  if duration_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery spin time must be positive",
      ),
    )
  }
  @async.sleep(duration_ms.to_int())
  Ok(())
}

///|
async fn[T] with_cli_session(
  spin_time_ms : Int32,
  operation : async (CliParticipant) -> Result[T, @errors.RosError],
) -> Result[T, @errors.RosError] {
  with_cli_participant(async fn(cli) {
    match spin_discovery(spin_time_ms) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    operation(cli)
  })
}

///|
fn normalize_ros_topic_name(name : String) -> Result[String, @errors.RosError] {
  if name.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument("topic name must not be empty"),
    )
  }
  let normalized = if name.has_prefix("/") { name } else { "/" + name }
  let _ = match @ros.ros_topic_to_dds(normalized) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(normalized)
}

///|
fn find_topic_publication(
  participant : @runtime.DdsParticipant,
  ros_name : String,
) -> Result[@rtps.SedpEndpointData, @errors.RosError] {
  let dds_name = match @ros.ros_topic_to_dds(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut first_publication : @rtps.SedpEndpointData? = None
  for publication in participant.ros_discovery_graph().publications() {
    if publication.topic_name() != dds_name {
      continue
    }
    match first_publication {
      None => first_publication = Some(publication)
      Some(first) if first.type_name() != publication.type_name() =>
        return Err(
          @errors.RosError::protocol(
            "topic has publishers with different message types",
          ),
        )
      Some(_) => ()
    }
  }
  match first_publication {
    Some(value) => Ok(value)
    None =>
      Err(
        @errors.RosError::not_found(
          "no publication was discovered for " + ros_name,
        ),
      )
  }
}

///|
struct CliTopicSubscription {
  handle : @runtime.SubscriptionHandle
}

///|
async fn CliTopicSubscription::receive(
  self : CliTopicSubscription,
) -> Result[Bytes, @errors.RosError] {
  match self.handle.take() {
    Ok(Some(payload)) => Ok(payload)
    Ok(None) =>
      Err(
        @errors.RosError::invalid_state(
          "the subscription did not produce a sample",
        ),
      )
    Err(message) => Err(message)
  }
}

///|
async fn[T] with_topic_subscription(
  cli : CliParticipant,
  publication : @rtps.SedpEndpointData,
  ros_name : String,
  operation : async (CliTopicSubscription) -> Result[T, @errors.RosError],
) -> Result[T, @errors.RosError] {
  let topic = match
    @ros.RosTopic::from_dds(
      ros_name,
      publication.topic_name(),
      publication.type_name(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let publisher_qos = match publication.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let type_hash = match publication.type_hash() {
    Ok(Some(value)) => value
    Ok(None) => ""
    Err(message) => return Err(message)
  }
  let qos = if publisher_qos.reliability() == @rtps.RELIABILITY_RELIABLE {
    @rmw.Qos::reliable(depth=10)
  } else {
    @rmw.Qos::best_effort(depth=10)
  }
  let options = @rmw.SubscriptionOptions::new(
    topic.ros_name(),
    topic.type_identity().to_type_path(),
    type_hash,
    qos,
  )
  let handle = match cli.participant.create_subscription(options) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let subscription = CliTopicSubscription::{ handle, }
  let result = operation(subscription)
  match handle.close() {
    Ok(_) => result
    Err(message) =>
      match result {
        Ok(_) => Err(message)
        Err(existing) => Err(existing)
      }
  }
}
