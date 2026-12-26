///|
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
pub(all) enum RtpsDatagram {
  Decoded(@core.Message)
  Malformed(@errors.RosError)
}

///|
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
