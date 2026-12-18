///|
const CLI_PARTICIPANT_ID : UInt32 = 90U

///|
const CLI_DISCOVERY_INTERVAL_MS : Int32 = 1000

///|
const CLI_DISCOVERY_POLL_MS : Int32 = 100

///|
const CLI_GRAPH_SAMPLE_POLL_MS : Int32 = 5

///|
struct CliParticipant {
  participant : @transport.RosParticipant
  prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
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
  // Keep discovery multicast on the same interface as the advertised locators.
  let multicast_interface = match config.multicast_interface {
    Some(ip) => Some(ip)
    None => Some(config.ip)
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
      multicast_interface?,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if register_graph {
    match participant.register_default_ros_discovery_info() {
      Ok(_) => ()
      Err(message) => {
        participant.close()
        return Err(message)
      }
    }
  }
  Ok({ participant, prefix, vendor_id, })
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
/// Process discovery traffic for a bounded amount of time.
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
fn normalize_ros_topic_name(name : String) -> Result[String, @errors.RosError] {
  if name.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument("topic name must not be empty"),
    )
  }
  Ok(if name.has_prefix("/") { name } else { "/" + name })
}

///|
fn find_publication(
  participant : @transport.RosParticipant,
  ros_name : String,
) -> Result[@rtps.SedpEndpointData, @errors.RosError] {
  let dds_name = match @ros.ros_topic_to_dds(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for publication in participant.graph().publications() {
    if publication.topic_name() == dds_name {
      return Ok(publication)
    }
  }
  Err(
    @errors.RosError::not_found("no publication was discovered for " + ros_name),
  )
}
