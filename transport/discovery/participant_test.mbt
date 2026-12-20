///|
test "DDSI participant helper advertises standard locators" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant = match
    @discovery.new_ddsi_participant({
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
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
