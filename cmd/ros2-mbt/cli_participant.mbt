///|
const CLI_PARTICIPANT_ID : UInt32 = 90U

///|
const CLI_DISCOVERY_INTERVAL_MS : Int32 = 1000

///|
const CLI_DISCOVERY_POLL_MS : Int32 = 100

///|
const CLI_GRAPH_SAMPLE_POLL_MS : Int32 = 5

///|
const CLI_SUBSCRIPTION_ENTITY_KIND : Byte = 0x04

///|
struct CliParticipant {
  participant : @transport.RosParticipant
  prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  mut closed : Bool
}

///|
fn CliParticipant::close(self : CliParticipant) -> Unit {
  if !self.closed {
    self.closed = true
    self.participant.close()
  }
}

///|
async fn new_cli_participant(
  register_graph : Bool,
) -> Result[CliParticipant, @errors.RosError] {
  let config = match @config.load() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let prefix_bytes = match @env.rand(12) {
    Some(value) => value.to_array()
    None =>
      return Err(
        @errors.RosError::io(
          "secure randomness is unavailable for a DDS GUID prefix",
        ),
      )
  }
  let prefix = match @rtps.GuidPrefix::from_array(prefix_bytes) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let vendor_id = @rtps.VendorId::new(1, 15)
  let multicast_interface = match config.multicast_interface {
    Some(ip) => ip
    None => config.ip
  }
  let participant = match
    @transport.RosParticipant::new_ddsi(
      {
        guid_prefix: prefix,
        vendor_id,
        domain_id: config.domain_id,
        participant_id: CLI_PARTICIPANT_ID,
        ip: config.ip,
        lease_seconds: 60,
        first_sequence_number: 1L,
      },
      multicast_interface~,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let cli = CliParticipant::{ participant, prefix, vendor_id, closed: false, }
  if register_graph {
    match participant.register_default_ros_discovery_info() {
      Ok(_) => ()
      Err(message) => {
        cli.close()
        return Err(message)
      }
    }
  }
  Ok(cli)
}

///|
async fn[T] with_cli_participant(
  register_graph : Bool,
  operation : async (CliParticipant) -> Result[T, @errors.RosError],
) -> Result[T, @errors.RosError] {
  let cli = match new_cli_participant(register_graph) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  defer cli.close()
  let mut result : Result[T, @errors.RosError] = Err(
    @errors.RosError::invalid_state("CLI session operation did not run"),
  )
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      match cli.participant.announce_spdp_forever(CLI_DISCOVERY_INTERVAL_MS) {
        Ok(_) => ()
        Err(message) =>
          println(
            "error: discovery announcement failed: " + message.to_string(),
          )
      }
    }
    result = operation(cli)
  }
  result
}

///|
async fn receive_graph_samples(
  participant : @transport.RosParticipant,
) -> Result[Unit, @errors.RosError] {
  if participant.ros_discovery_subscription_count() == 0 {
    return Ok(())
  }
  match
    participant.receive_ros_discovery_info(timeout_ms=CLI_GRAPH_SAMPLE_POLL_MS) {
    Ok(_) => Ok(())
    Err(message) => Err(message)
  }
}

///|
async fn spin_discovery(
  participant : @transport.RosParticipant,
  duration_ms : Int32,
  collect_graph : Bool,
) -> Result[Unit, @errors.RosError] {
  if duration_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery spin time must be positive",
      ),
    )
  }
  let deadline = @async.now() + duration_ms.to_int64()
  while true {
    let remaining_ms = (deadline - @async.now()).to_int()
    if remaining_ms <= 0 {
      return Ok(())
    }
    let timeout_ms = remaining_ms.min(CLI_DISCOVERY_POLL_MS)
    match
      @async.with_timeout_opt(timeout_ms, async fn() {
        participant.receive_discovery_once()
      }) {
      None => ()
      Some(Ok(_)) => ()
      Some(Err(message)) => return Err(message)
    }
    if collect_graph {
      if receive_graph_samples(participant) is Err(message) {
        return Err(message)
      }
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("discovery loop stopped"))
  }
}

///|
async fn[T] with_cli_session(
  register_graph : Bool,
  spin_time_ms : Int32,
  collect_graph : Bool,
  operation : async (CliParticipant) -> Result[T, @errors.RosError],
) -> Result[T, @errors.RosError] {
  with_cli_participant(register_graph, async fn(cli) {
    match spin_discovery(cli.participant, spin_time_ms, collect_graph) {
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
  participant : @transport.RosParticipant,
  ros_name : String,
) -> Result[@rtps.SedpEndpointData, @errors.RosError] {
  let dds_name = match @ros.ros_topic_to_dds(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut first_publication : @rtps.SedpEndpointData? = None
  for publication in participant.graph().publications() {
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
enum CliTopicSubscription {
  Reliable(@transport.ReliableRosSubscription)
  BestEffort(@transport.RosSubscription)
}

///|
async fn CliTopicSubscription::receive(
  self : CliTopicSubscription,
) -> Result[Bytes, @errors.RosError] {
  match self {
    Reliable(subscription) => subscription.receive().map(fn(pair) { pair.0 })
    BestEffort(subscription) => subscription.receive().map(fn(pair) { pair.0 })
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
  let requested_qos = @rtps.SedpQos::new(
    publisher_qos.reliability(),
    publisher_qos.durability(),
    publisher_qos.history(),
    publisher_qos.depth(),
  )
  let reader_id = match
    cli.participant.allocate_endpoint_id(CLI_SUBSCRIPTION_ENTITY_KIND) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match
    cli.participant.register_topic_endpoint(
      topic,
      Subscription,
      reader_id,
      requested_qos,
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let (discovery, user_socket) = match cli.participant.into_parts() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  defer {
    user_socket.close()
    discovery.close()
  }
  let is_reliable = publisher_qos.reliability() == @rtps.RELIABILITY_RELIABLE
  let subscription = if is_reliable {
    let reliable = match
      @transport.ReliableRosSubscription::new_for_publication({
        topic,
        socket: user_socket,
        guid_prefix: cli.prefix,
        vendor_id: cli.vendor_id,
        reader_id,
        publication,
      }) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    Reliable(reliable)
  } else {
    let best_effort = match
      @transport.RosSubscription::new_for_publication(
        topic,
        user_socket,
        reader_id,
        publication,
        participant_prefix=cli.prefix,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    BestEffort(best_effort)
  }
  operation(subscription)
}
