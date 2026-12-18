///|
/// Serialize and send one ROS graph-discovery sample as RTPS DATA.
pub async fn send_ros_discovery_info(
  socket : @wire.Udp,
  info : @rmw_dds_common.ParticipantEntitiesInfo,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  reader_id : @rtps.EntityId,
  writer_id : @rtps.EntityId,
  writer_sequence_number : Int64,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  let data = @rtps.DataSubmessage::new(
    reader_id,
    writer_id,
    writer_sequence_number,
    info.to_cdr_bytes(),
  )
  @wire.send_rtps_message(
    socket,
    data.to_message(guid_prefix, vendor_id),
    destination,
  )
}

///|
/// Receive and decode one ROS graph-discovery DATA sample.
pub async fn receive_ros_discovery_info(
  socket : @wire.Udp,
) -> Result[
  (@rmw_dds_common.ParticipantEntitiesInfo, @socket.Addr),
  @errors.RosError,
] {
  let (message, source) = match @wire.receive_rtps_message(socket) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for submessage in message.submessages() {
    if submessage.id() != Data {
      continue
    }
    let data = match @rtps.DataSubmessage::from_submessage(submessage) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let info = match
      @rmw_dds_common.ParticipantEntitiesInfo::from_cdr_bytes(
        data.serialized_payload(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    return Ok((info, source))
  }
  Err(
    @errors.RosError::not_found(
      "RTPS datagram does not contain a DATA submessage",
    ),
  )
}
