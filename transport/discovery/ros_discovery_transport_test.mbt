///|
async test "ROS graph-discovery info round-trips over UDP" {
  let gid = match @rmw_dds_common.Gid::new(b"0123456789abcdef") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let info = @rmw_dds_common.ParticipantEntitiesInfo::new(gid)
  let node = match @rmw_dds_common.NodeEntitiesInfo::new("/demo", "talker") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  info.add_node(node)
  let prefix = match
    @rtps.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader_id = match @rtps.EntityId::new(b"rdr", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @rtps.EntityId::new(b"wrt", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  match
    @discovery.send_ros_discovery_info(
      sender,
      info,
      prefix,
      @rtps.VendorId::new(1, 15),
      reader_id,
      writer_id,
      1L,
      receiver.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (decoded, source) = match
    test_receive(() => @discovery.receive_ros_discovery_info(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.to_cdr_bytes(), info.to_cdr_bytes())
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  sender.close()
  receiver.close()
}
