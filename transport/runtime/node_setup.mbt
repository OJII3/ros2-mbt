///|
/// Match the RMW C ABI participant timers so SPDP announcements and reliable
/// HEARTBEAT/NACKFRAG recovery stay responsive for short-lived streams.
const ROS_NODE_SPDP_ANNOUNCE_INTERVAL_MS : Int64 = 200L

///|
const ROS_NODE_HEARTBEAT_INTERVAL_MS : Int64 = 100L

///|
/// The participant binds the DDSI sockets, announces itself, and records the
/// ROS node identity. The participant driver is not started until the node is
/// added to an `Executor` and `Executor::spin` runs. SPDP announcements use the
/// RMW C ABI's 200 ms interval and HEARTBEAT uses its 100 ms interval.
pub async fn create_ddsi_node(
  node_namespace : String,
  node_name : String,
  domain_id~ : UInt32 = 0U,
  participant_id? : UInt32,
  ip~ : UInt32 = 0x7F000001U,
  multicast_interface? : UInt32,
) -> Result[RosNode, @errors.RosError] {
  let interface = multicast_interface.unwrap_or(ip)
  let participant = match
    @dds_runtime.DdsParticipant::new_ddsi(
      node_namespace,
      node_name,
      domain_id~,
      participant_id?,
      ip~,
      multicast_interface=interface,
      lease_seconds=60,
      first_sequence_number=1L,
      spdp_announce_interval_ms=ROS_NODE_SPDP_ANNOUNCE_INTERVAL_MS,
      heartbeat_interval_ms=ROS_NODE_HEARTBEAT_INTERVAL_MS,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(RosNode::from_participant(participant))
}

///|
pub async fn RosNode::new(
  node_namespace : String,
  node_name : String,
) -> Result[RosNode, @errors.RosError] {
  create_ddsi_node(node_namespace, node_name)
}
