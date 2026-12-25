///|
/// Create a node backed by a DDSI participant using vendor ID 0x010F and a
/// 60-second participant lease.
///
/// When `participant_id` is omitted, an unused participant ID is selected
/// automatically for `domain_id` and `ip`, retrying candidates whose DDSI
/// unicast ports are already bound. Pass `participant_id` explicitly to
/// require a specific ID; a conflicting ID on the same host and domain then
/// returns an error.
pub async fn RosNode::new_ddsi(
  node_namespace : String,
  node_name : String,
  domain_id~ : UInt32 = 0U,
  participant_id? : UInt32,
  ip~ : UInt32 = 0x7F000001U,
  multicast_interface? : UInt32,
) -> Result[RosNode, @errors.RosError] {
  let vendor_id = @rmw_dds.VendorId::new(1, 15)
  guard @env.rand(12) is Some(random) else {
    return Err(
      @errors.RosError::io(
        "secure randomness is unavailable for a DDS GUID prefix",
      ),
    )
  }
  let prefix_bytes = random.to_array()
  prefix_bytes[0] = 1
  prefix_bytes[1] = 15
  let guid_prefix = match @rmw_dds.GuidPrefix::from_array(prefix_bytes) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let multicast_interface = multicast_interface.unwrap_or(ip)
  let participant = match participant_id {
    Some(participant_id) =>
      @rmw_dds.RosParticipant::new_ddsi(
        @rmw_dds.RosParticipantDdsiConfig::new(
          guid_prefix~,
          vendor_id~,
          domain_id~,
          participant_id~,
          ip~,
          lease_seconds=60,
          first_sequence_number=1L,
        ),
        multicast_interface~,
      )
    None =>
      @rmw_dds.RosParticipant::new_ddsi_auto(
        guid_prefix~,
        vendor_id~,
        domain_id~,
        ip~,
        lease_seconds=60,
        first_sequence_number=1L,
        multicast_interface~,
      )
  }
  match participant {
    Ok(value) => RosNode::new(value, node_namespace, node_name)
    Err(message) => Err(message)
  }
}
