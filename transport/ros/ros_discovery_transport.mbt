///|
/// Serialize and send one ROS graph-discovery sample as RTPS DATA.
#warnings("-unused_value")
async fn send_ros_discovery_info(
  socket : @wire.Udp,
  info : @ros_types.ParticipantEntitiesInfo,
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  writer_sequence_number : Int64,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  let payload = match info.to_cdr_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let data = @core.DataSubmessage::new(
    reader_id, writer_id, writer_sequence_number, payload,
  )
  @wire.send_rtps_message(
    socket,
    data.to_message(guid_prefix, vendor_id),
    destination,
  )
}

///|
/// Receive and decode one ROS graph-discovery DATA sample.
async fn receive_ros_discovery_info(
  socket : @wire.Udp,
) -> Result[
  (@ros_types.ParticipantEntitiesInfo, @socket.Addr),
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
    let data = match @core.DataSubmessage::from_submessage(submessage) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let info = match
      @ros_types.ParticipantEntitiesInfo::from_cdr_bytes(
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

///|
/// Receive and decode one reliable ROS graph-discovery sample.
async fn receive_ros_discovery_info_reliable(
  reader : @wire.ReliableDataReaderSession,
) -> Result[
  (@ros_types.ParticipantEntitiesInfo, @socket.Addr),
  @errors.RosError,
] {
  let (data, _, source) = match reader.receive_data() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let info = match
    @ros_types.ParticipantEntitiesInfo::from_cdr_bytes(
      data.serialized_payload(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((info, source))
}
