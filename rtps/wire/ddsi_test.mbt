///|
test "DDSI-RTPS default SPDP multicast address" {
  let address = match @wire.ddsi_default_spdp_multicast_addr(0) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(address.ip, @socket.IpAddr::v4(0xEFFF0001U))
  assert_eq(address.port, 7400)
}

///|
test "DDSI-RTPS default IPv4 addresses" {
  let spdp = match @wire.ddsi_default_spdp_unicast_addr(0, 0, 0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let user = match @wire.ddsi_default_user_unicast_addr(0, 0, 0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let multicast = match @wire.ddsi_default_user_multicast_addr(0) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(spdp.ip, @socket.IpAddr::v4(0x7F000001U))
  assert_eq(spdp.port, 7410)
  assert_eq(user.ip, @socket.IpAddr::v4(0x7F000001U))
  assert_eq(user.port, 7411)
  assert_eq(multicast.ip, @socket.IpAddr::v4(0xEFFF0001U))
  assert_eq(multicast.port, 7401)
}
