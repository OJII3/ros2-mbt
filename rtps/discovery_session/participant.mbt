///|
/// Local DDSI-RTPS participant identity and IPv4 port settings.
pub(all) struct DdsiParticipantConfig {
  guid_prefix : @core.GuidPrefix
  vendor_id : @core.VendorId
  domain_id : UInt32
  participant_id : UInt32
  ip : UInt32
  lease_seconds : Int32
}

///|
/// The returned participant advertises both unicast and domain multicast
/// metatraffic/user-data locators and all six standard builtin endpoint bits.
pub fn new_ddsi_participant(
  config : DdsiParticipantConfig,
) -> Result[@participant_discovery.SpdpParticipantData, @errors.RosError] {
  let participant_entity_id = match @core.EntityId::new(b"\x00\x00\x01", 0xC1) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(config.guid_prefix, participant_entity_id),
    config.vendor_id,
    config.domain_id,
    config.lease_seconds,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR |
    @participant_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_DETECTOR |
    @participant_discovery.BUILTIN_ENDPOINT_SUBSCRIPTIONS_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_SUBSCRIPTIONS_DETECTOR,
  )
  let metatraffic_unicast = match
    @wire.ddsi_default_spdp_unicast_addr(
      config.domain_id,
      config.participant_id,
      config.ip,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let user_unicast = match
    @wire.ddsi_default_user_unicast_addr(
      config.domain_id,
      config.participant_id,
      config.ip,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let metatraffic_multicast = match
    @wire.ddsi_default_spdp_multicast_addr(config.domain_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let user_multicast = match
    @wire.ddsi_default_user_multicast_addr(config.domain_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  participant.add_metatraffic_unicast(
    match @wire.ddsi_udp_locator(metatraffic_unicast) {
      Ok(value) => value
      Err(message) => return Err(message)
    },
  )
  participant.add_default_unicast(
    match @wire.ddsi_udp_locator(user_unicast) {
      Ok(value) => value
      Err(message) => return Err(message)
    },
  )
  participant.add_metatraffic_multicast(
    match @wire.ddsi_udp_locator(metatraffic_multicast) {
      Ok(value) => value
      Err(message) => return Err(message)
    },
  )
  participant.add_default_multicast(
    match @wire.ddsi_udp_locator(user_multicast) {
      Ok(value) => value
      Err(message) => return Err(message)
    },
  )
  Ok(participant)
}
