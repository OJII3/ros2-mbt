///|
fn raw_reader_config(
  socket : @wire.Udp,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  writer_prefix? : @core.GuidPrefix,
  participant_prefix? : @core.GuidPrefix,
) -> @wire.RtpsReaderConfig {
  { socket, reader_id, writer_id, writer_prefix, participant_prefix, }
}

///|
fn raw_reader_session_config(
  socket : @wire.Udp,
  guid_prefix : @core.GuidPrefix,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  destinations : Array[@socket.Addr],
) -> @wire.RtpsReaderSessionConfig {
  {
    socket,
    guid_prefix,
    vendor_id: @core.VendorId::new(1, 15),
    reader_id,
    writer_id,
    writer_prefix: guid_prefix,
    destinations,
  }
}

///|
fn raw_writer_config(
  socket : @wire.Udp,
  guid_prefix : @core.GuidPrefix,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  destinations : Array[@socket.Addr],
  first_sequence_number : Int64,
  reader_prefix : @core.GuidPrefix?,
) -> @wire.RtpsWriterConfig {
  {
    socket,
    guid_prefix,
    vendor_id: @core.VendorId::new(1, 15),
    reader_id,
    writer_id,
    destinations,
    reader_prefix,
    first_sequence_number,
  }
}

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
async fn send_heartbeat_frag(
  socket : @wire.Udp,
  heartbeat : @core.HeartbeatFragSubmessage,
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
async fn send_nack_frag(
  socket : @wire.Udp,
  nackfrag : @core.NackFragSubmessage,
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  send_message(socket, nackfrag.to_message(guid_prefix, vendor_id), destination)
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
