///|
test "DDSI-RTPS default discovery ports" {
  assert_eq(@wire.ddsi_spdp_multicast_port(0), Ok(7400))
  assert_eq(@wire.ddsi_spdp_multicast_port(1), Ok(7650))
  assert_eq(@wire.ddsi_spdp_unicast_port(0, 3), Ok(7416))
  assert_eq(@wire.ddsi_spdp_unicast_port(2, 4), Ok(7918))
  assert_eq(@wire.ddsi_user_multicast_port(0), Ok(7401))
  assert_eq(@wire.ddsi_user_unicast_port(0, 0), Ok(7411))
  assert_eq(@wire.ddsi_user_unicast_port(3, 2), Ok(8165))
  assert_true(@wire.ddsi_spdp_multicast_port(1000) is Err(_))
  assert_true(@wire.ddsi_spdp_multicast_port(0xFFFFFFFFU) is Err(_))
  assert_true(@wire.ddsi_spdp_unicast_port(0, 0xFFFFFFFFU) is Err(_))
}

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

///|
test "DDSI participant helper advertises standard locators" {
  let prefix = match
    @rtps.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant = match
    @wire.new_ddsi_participant({
      guid_prefix: prefix,
      vendor_id: @rtps.VendorId::new(1, 15),
      domain_id: 0,
      participant_id: 3,
      ip: 0x7F000001U,
      lease_seconds: 60,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(participant.domain_id(), 0U)
  assert_eq(
    participant.participant_guid().entity_id().to_bytes(),
    b"\x00\x00\x01\xC1",
  )
  assert_eq(participant.lease_seconds(), 60)
  assert_eq(participant.builtin_endpoint_set(), 0x0000003FU)
  assert_eq(participant.metatraffic_unicast_locators().length(), 1)
  assert_eq(participant.metatraffic_multicast_locators().length(), 1)
  assert_eq(participant.default_unicast_locators().length(), 1)
  assert_eq(participant.default_multicast_locators().length(), 1)
  assert_eq(participant.metatraffic_unicast_locators()[0].port(), 7416)
  assert_eq(participant.default_unicast_locators()[0].port(), 7417)
  assert_eq(participant.metatraffic_multicast_locators()[0].port(), 7400)
  assert_eq(participant.default_multicast_locators()[0].port(), 7401)
}
