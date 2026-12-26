///|
/// The participant binds the DDSI sockets, announces itself, and records the
/// ROS node identity. The participant driver is not started until the node is
/// added to an `Executor` and `Executor::spin` runs.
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
    @runtime.DdsParticipant::new_ddsi(
      node_namespace,
      node_name,
      domain_id~,
      participant_id?,
      ip~,
      multicast_interface=interface,
      lease_seconds=60,
      first_sequence_number=1L,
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
