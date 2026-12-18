///|
fn transport_reliability_ids() -> Result[
  (@rtps.EntityId, @rtps.EntityId),
  @errors.RosError,
] {
  let reader_id = match @rtps.EntityId::new(b"rdr", 0xC7) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer_id = match @rtps.EntityId::new(b"wrt", 0xC2) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((reader_id, writer_id))
}

///|
async test "UDP sends and receives HEARTBEAT and ACKNACK" {
  let prefix = match
    @rtps.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (reader_id, writer_id) = match transport_reliability_ids() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let heartbeat = match
    @rtps.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 2L, 1U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let acknack = match
    @rtps.AckNackSubmessage::new(
      reader_id,
      writer_id,
      1L,
      2U,
      [0x00000002U],
      1U,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  match
    send_heartbeat(
      sender,
      heartbeat,
      prefix,
      @rtps.VendorId::new(1, 15),
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match
    send_acknack(
      sender,
      acknack,
      prefix,
      @rtps.VendorId::new(1, 15),
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (received_heartbeat, source) = match
    test_receive(() => receive_heartbeat(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (received_acknack, _) = match
    test_receive(() => receive_acknack(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(received_heartbeat.last_sequence_number(), 2L)
  assert_eq(received_acknack.bitmap(), [0x00000002U])
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  sender.close()
  receiver.close()
}
