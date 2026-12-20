///|
const TEST_RECEIVE_TIMEOUT_MS : Int32 = 5_000

///|
async fn[T] test_receive(receive : async () -> T) -> T {
  @async.with_timeout(TEST_RECEIVE_TIMEOUT_MS, receive)
}

///|
async fn send_message(
  socket : @wire.Udp,
  message : @core.Message,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  @wire.send_rtps_message(socket, message, destination)
}

///|
async fn receive_message(
  socket : @wire.Udp,
) -> Result[(@core.Message, @socket.Addr), @errors.RosError] {
  @wire.receive_rtps_message(socket)
}

///|
async fn send_data(
  socket : @wire.Udp,
  data : @core.DataSubmessage,
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  send_message(socket, data.to_message(guid_prefix, vendor_id), destination)
}

///|
async fn send_heartbeat(
  socket : @wire.Udp,
  heartbeat : @core.HeartbeatSubmessage,
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  send_message(
    socket,
    heartbeat.to_message(guid_prefix, vendor_id),
    destination,
  )
}

///|
async fn send_acknack(
  socket : @wire.Udp,
  acknack : @core.AckNackSubmessage,
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  send_message(socket, acknack.to_message(guid_prefix, vendor_id), destination)
}

///|
async fn send_spdp(
  socket : @wire.Udp,
  participant : @participant_discovery.SpdpParticipantData,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  writer_sequence_number : Int64,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  send_message(
    socket,
    participant.to_message(reader_id, writer_id, writer_sequence_number),
    destination,
  )
}

///|
async fn send_sedp(
  socket : @wire.Udp,
  endpoint : @participant_discovery.SedpEndpointData,
  vendor_id : @core.VendorId,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  writer_sequence_number : Int64,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  let message = match
    endpoint.to_message(vendor_id, reader_id, writer_id, writer_sequence_number) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  send_message(socket, message, destination)
}

///|
async fn[T] receive_submessage(
  socket : @wire.Udp,
  id : @core.SubmessageId,
  parse : (@core.Submessage) -> Result[T, @errors.RosError],
  missing : String,
) -> Result[(T, @socket.Addr), @errors.RosError] {
  let (message, source) = match receive_message(socket) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for submessage in message.submessages() {
    if submessage.id() != id {
      continue
    }
    let value = match parse(submessage) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    return Ok((value, source))
  }
  Err(@errors.RosError::not_found(missing))
}

///|
async fn receive_data(
  socket : @wire.Udp,
) -> Result[(@core.DataSubmessage, @socket.Addr), @errors.RosError] {
  receive_submessage(
    socket,
    Data,
    @core.DataSubmessage::from_submessage,
    "RTPS datagram does not contain a DATA submessage",
  )
}

///|
async fn receive_heartbeat(
  socket : @wire.Udp,
) -> Result[(@core.HeartbeatSubmessage, @socket.Addr), @errors.RosError] {
  receive_submessage(
    socket,
    Heartbeat,
    @core.HeartbeatSubmessage::from_submessage,
    "RTPS datagram does not contain a HEARTBEAT submessage",
  )
}

///|
async fn receive_acknack(
  socket : @wire.Udp,
) -> Result[(@core.AckNackSubmessage, @socket.Addr), @errors.RosError] {
  receive_submessage(
    socket,
    AckNack,
    @core.AckNackSubmessage::from_submessage,
    "RTPS datagram does not contain an ACKNACK submessage",
  )
}

///|
async fn receive_nack_frag(
  socket : @wire.Udp,
) -> Result[(@core.NackFragSubmessage, @socket.Addr), @errors.RosError] {
  receive_submessage(
    socket,
    NackFrag,
    @core.NackFragSubmessage::from_submessage,
    "RTPS datagram does not contain a NACK_FRAG submessage",
  )
}

///|
async fn receive_sedp(
  socket : @wire.Udp,
  kind : @participant_discovery.SedpEndpointKind,
) -> Result[
  (@participant_discovery.SedpEndpointData, @socket.Addr),
  @errors.RosError,
] {
  while true {
    let (message, source) = match receive_message(socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for submessage in message.submessages() {
      if submessage.id() != Data {
        continue
      }
      let data = match @core.DataSubmessage::from_submessage(submessage) {
        Ok(value) => value
        Err(_) => continue
      }
      let endpoint = match
        @participant_discovery.SedpEndpointData::from_data_submessage(
          kind, data,
        ) {
        Ok(value) => value
        Err(_) => continue
      }
      return Ok((endpoint, source))
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("SEDP receive loop stopped"))
  }
}

///|
async fn receive_discovery(
  socket : @wire.Udp,
) -> Result[
  (@participant_discovery.DiscoveryEvent, @socket.Addr),
  @errors.RosError,
] {
  while true {
    let (message, source) = match receive_message(socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for submessage in message.submessages() {
      if submessage.id() != Data {
        continue
      }
      let data = match @core.DataSubmessage::from_submessage(submessage) {
        Ok(value) => value
        Err(_) => continue
      }
      match
        @participant_discovery.SedpEndpointKind::from_builtin_writer_id(
          data.writer_id(),
        ) {
        Ok(kind) => {
          let status = match data.status_info() {
            Ok(value) => value
            Err(_) => continue
          }
          match status {
            Some(value) if (
                value &
                (@core.STATUS_INFO_DISPOSED | @core.STATUS_INFO_UNREGISTERED)
              ) !=
              0U => {
              if (data.flags() & @core.DATA_FLAG_KEY) == 0 {
                continue
              }
              let endpoint_guid = match
                @participant_discovery.SedpEndpointData::endpoint_guid_from_key_data(
                  data,
                ) {
                Ok(value) => value
                Err(_) => continue
              }
              return Ok((EndpointRemoved(kind, endpoint_guid), source))
            }
            _ => ()
          }
          let endpoint = match
            @participant_discovery.SedpEndpointData::from_data_submessage(
              kind, data,
            ) {
            Ok(value) => value
            Err(_) => continue
          }
          match kind {
            Publication => return Ok((Publication(endpoint), source))
            Subscription => return Ok((Subscription(endpoint), source))
          }
        }
        Err(_) => {
          let status = match data.status_info() {
            Ok(value) => value
            Err(_) => continue
          }
          match status {
            Some(value) if (
                value &
                (@core.STATUS_INFO_DISPOSED | @core.STATUS_INFO_UNREGISTERED)
              ) !=
              0U => {
              if (data.flags() & @core.DATA_FLAG_KEY) == 0 {
                continue
              }
              let participant_guid = match
                @participant_discovery.SpdpParticipantData::participant_guid_from_key_data(
                  data,
                ) {
                Ok(value) => value
                Err(_) => continue
              }
              return Ok((ParticipantRemoved(participant_guid), source))
            }
            _ => ()
          }
        }
      }
      match
        @participant_discovery.SpdpParticipantData::from_data_submessage(data) {
        Ok(participant) => return Ok((Participant(participant), source))
        Err(_) => continue
      }
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("discovery receive loop stopped"))
  }
}
