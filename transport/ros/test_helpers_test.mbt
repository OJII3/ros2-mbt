///|
/// Test receive operations must fail instead of waiting forever.
const TEST_RECEIVE_TIMEOUT_MS : Int32 = 5_000

///|
async fn[T] test_receive(receive : async () -> T) -> T {
  @async.with_timeout(TEST_RECEIVE_TIMEOUT_MS, receive)
}

///|
async fn send_message(
  socket : @wire.Udp,
  message : @rtps.Message,
  destination : @socket.Addr,
) -> Result[Unit, String] {
  @wire.send_rtps_message(socket, message, destination)
}

///|
async fn receive_message(
  socket : @wire.Udp,
) -> Result[(@rtps.Message, @socket.Addr), String] {
  @wire.receive_rtps_message(socket)
}

///|
async fn send_data(
  socket : @wire.Udp,
  data : @rtps.DataSubmessage,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, String] {
  send_message(socket, data.to_message(guid_prefix, vendor_id), destination)
}

///|
async fn send_acknack(
  socket : @wire.Udp,
  acknack : @rtps.AckNackSubmessage,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, String] {
  send_message(socket, acknack.to_message(guid_prefix, vendor_id), destination)
}

///|
async fn receive_heartbeat(
  socket : @wire.Udp,
) -> Result[(@rtps.HeartbeatSubmessage, @socket.Addr), String] {
  let (message, source) = match receive_message(socket) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for submessage in message.submessages() {
    if submessage.id() != Heartbeat {
      continue
    }
    let heartbeat = match
      @rtps.HeartbeatSubmessage::from_submessage(submessage) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    return Ok((heartbeat, source))
  }
  Err("RTPS datagram does not contain a HEARTBEAT submessage")
}

///|
/// Receive and classify the first recognized SPDP or SEDP sample in a datagram.
async fn receive_discovery(
  socket : @wire.Udp,
) -> Result[(@rtps.DiscoveryEvent, @socket.Addr), String] {
  while true {
    let (message, source) = match receive_message(socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for submessage in message.submessages() {
      if submessage.id() != Data {
        continue
      }
      let data = match @rtps.DataSubmessage::from_submessage(submessage) {
        Ok(value) => value
        Err(_) => continue
      }
      match @rtps.SedpEndpointKind::from_builtin_writer_id(data.writer_id()) {
        Ok(kind) => {
          let status = match data.status_info() {
            Ok(value) => value
            Err(_) => continue
          }
          match status {
            Some(value) if (
                value &
                (@rtps.STATUS_INFO_DISPOSED | @rtps.STATUS_INFO_UNREGISTERED)
              ) !=
              0U => {
              if (data.flags() & @rtps.DATA_FLAG_KEY) == 0 {
                continue
              }
              let endpoint_guid = match
                @rtps.SedpEndpointData::endpoint_guid_from_key_data(data) {
                Ok(value) => value
                Err(_) => continue
              }
              return Ok((EndpointRemoved(kind, endpoint_guid), source))
            }
            _ => ()
          }
          let endpoint = match
            @rtps.SedpEndpointData::from_data_submessage(kind, data) {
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
                (@rtps.STATUS_INFO_DISPOSED | @rtps.STATUS_INFO_UNREGISTERED)
              ) !=
              0U => {
              if (data.flags() & @rtps.DATA_FLAG_KEY) == 0 {
                continue
              }
              let participant_guid = match
                @rtps.SpdpParticipantData::participant_guid_from_key_data(data) {
                Ok(value) => value
                Err(_) => continue
              }
              return Ok((ParticipantRemoved(participant_guid), source))
            }
            _ => ()
          }
        }
      }
      match @rtps.SpdpParticipantData::from_data_submessage(data) {
        Ok(participant) => return Ok((Participant(participant), source))
        Err(_) => continue
      }
    }
  } nobreak {
    Err("discovery receive loop stopped")
  }
}
