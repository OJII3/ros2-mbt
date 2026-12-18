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
async fn send_heartbeat(
  socket : @wire.Udp,
  heartbeat : @rtps.HeartbeatSubmessage,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, String] {
  send_message(
    socket,
    heartbeat.to_message(guid_prefix, vendor_id),
    destination,
  )
}

///|
async fn send_heartbeat_frag(
  socket : @wire.Udp,
  heartbeat : @rtps.HeartbeatFragSubmessage,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, String] {
  send_message(
    socket,
    heartbeat.to_message(guid_prefix, vendor_id),
    destination,
  )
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
async fn send_nack_frag(
  socket : @wire.Udp,
  nackfrag : @rtps.NackFragSubmessage,
  guid_prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, String] {
  send_message(socket, nackfrag.to_message(guid_prefix, vendor_id), destination)
}

///|
async fn[T] receive_submessage(
  socket : @wire.Udp,
  id : @rtps.SubmessageId,
  parse : (@rtps.Submessage) -> Result[T, String],
  missing : String,
) -> Result[(T, @socket.Addr), String] {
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
  Err(missing)
}

///|
async fn receive_data(
  socket : @wire.Udp,
) -> Result[(@rtps.DataSubmessage, @socket.Addr), String] {
  receive_submessage(
    socket,
    Data,
    @rtps.DataSubmessage::from_submessage,
    "RTPS datagram does not contain a DATA submessage",
  )
}

///|
async fn receive_heartbeat(
  socket : @wire.Udp,
) -> Result[(@rtps.HeartbeatSubmessage, @socket.Addr), String] {
  receive_submessage(
    socket,
    Heartbeat,
    @rtps.HeartbeatSubmessage::from_submessage,
    "RTPS datagram does not contain a HEARTBEAT submessage",
  )
}

///|
async fn receive_acknack(
  socket : @wire.Udp,
) -> Result[(@rtps.AckNackSubmessage, @socket.Addr), String] {
  receive_submessage(
    socket,
    AckNack,
    @rtps.AckNackSubmessage::from_submessage,
    "RTPS datagram does not contain an ACKNACK submessage",
  )
}

///|
async fn receive_nack_frag(
  socket : @wire.Udp,
) -> Result[(@rtps.NackFragSubmessage, @socket.Addr), String] {
  receive_submessage(
    socket,
    NackFrag,
    @rtps.NackFragSubmessage::from_submessage,
    "RTPS datagram does not contain a NACK_FRAG submessage",
  )
}
