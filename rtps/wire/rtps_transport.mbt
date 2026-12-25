///|
/// Serialize one RTPS message and send it as a complete UDP datagram.
pub async fn send_rtps_message(
  socket : Udp,
  message : @core.Message,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  let payload = match message.to_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  socket.send_to(payload, destination)
}

///|
/// Outcome of receiving one RTPS datagram from a socket.
pub(all) enum RtpsDatagram {
  Decoded(@core.Message)
  Malformed(@errors.RosError)
}

///|
/// Receive one datagram and classify malformed RTPS separately from socket
/// failures, so callers can discard malformed input deliberately.
pub async fn receive_rtps_datagram(
  socket : Udp,
) -> Result[(RtpsDatagram, @socket.Addr), @errors.RosError] {
  let (payload, source) = socket.receive() catch {
    err => return Err(wire_io_error("could not receive an RTPS datagram", err))
  }
  match @core.Message::from_bytes(payload) {
    Ok(message) => Ok((Decoded(message), source))
    Err(message) => Ok((Malformed(message), source))
  }
}

///|
/// Receive one RTPS message and its source address from a UDP datagram.
pub async fn receive_rtps_message(
  socket : Udp,
) -> Result[(@core.Message, @socket.Addr), @errors.RosError] {
  let (datagram, source) = match receive_rtps_datagram(socket) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match datagram {
    Decoded(message) => Ok((message, source))
    Malformed(message) => Err(message)
  }
}

///|
/// Receive the next decodable RTPS message, discarding malformed datagrams
/// while still propagating fatal socket/I/O failures.
pub async fn receive_rtps_message_skipping_malformed(
  socket : Udp,
) -> Result[(@core.Message, @socket.Addr), @errors.RosError] {
  while true {
    let (datagram, source) = match receive_rtps_datagram(socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match datagram {
      Decoded(message) => return Ok((message, source))
      Malformed(_) => continue
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("RTPS receive loop stopped"))
  }
}
