///|
test "DDSI-RTPS default discovery ports" {
  assert_eq(@core.ddsi_spdp_multicast_port(0), Ok(7400))
  assert_eq(@core.ddsi_spdp_multicast_port(1), Ok(7650))
  assert_eq(@core.ddsi_spdp_unicast_port(0, 3), Ok(7416))
  assert_eq(@core.ddsi_spdp_unicast_port(2, 4), Ok(7918))
  assert_eq(@core.ddsi_user_multicast_port(0), Ok(7401))
  assert_eq(@core.ddsi_user_unicast_port(0, 0), Ok(7411))
  assert_eq(@core.ddsi_user_unicast_port(3, 2), Ok(8165))
  assert_true(@core.ddsi_spdp_multicast_port(1000) is Err(_))
  assert_true(@core.ddsi_spdp_multicast_port(0xFFFFFFFFU) is Err(_))
  assert_true(@core.ddsi_spdp_unicast_port(0, 0xFFFFFFFFU) is Err(_))
}

///|
test "DDSI-RTPS default SPDP multicast locator" {
  let locator = match @core.ddsi_default_spdp_multicast_locator(0) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(locator.kind(), @core.LOCATOR_KIND_UDP_V4)
  assert_eq(locator.port(), 7400)
  assert_eq(
    locator.address(),
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xEF\xFF\x00\x01",
  )
}

///|
test "DDSI-RTPS default IPv4 locators" {
  let spdp = match @core.ddsi_default_spdp_unicast_locator(0, 0, 0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let user = match @core.ddsi_default_user_unicast_locator(0, 0, 0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let multicast = match @core.ddsi_default_user_multicast_locator(0) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(spdp.port(), 7410)
  assert_eq(
    spdp.address(),
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x7F\x00\x00\x01",
  )
  assert_eq(user.port(), 7411)
  assert_eq(
    user.address(),
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x7F\x00\x00\x01",
  )
  assert_eq(multicast.port(), 7401)
  assert_eq(
    multicast.address(),
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xEF\xFF\x00\x01",
  )
}

///|
test "DDSI-RTPS IPv4 UDP locator conversion" {
  let locator = match @core.ddsi_udp_locator_v4(0xC0A80102U, 7400) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(locator.kind(), @core.LOCATOR_KIND_UDP_V4)
  assert_eq(locator.port(), 7400)
  assert_eq(
    locator.address(),
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xC0\xA8\x01\x02",
  )
}
