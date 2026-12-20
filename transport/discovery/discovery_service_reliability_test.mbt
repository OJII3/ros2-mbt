///|
async test "discovery service retransmits SEDP samples requested by ACKNACK" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let participant_id = @core.EntityId::new(b"prt", 0xC1).unwrap()
  let spdp_reader = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let spdp_writer = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let local_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  let remote_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_DETECTOR,
  )
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let receiver_locator = @core.Locator::udp_v4(
    b"\x7F\x00\x00\x01",
    receiver.local_addr().port.to_uint(),
  ).unwrap()
  remote_participant.add_metatraffic_unicast(receiver_locator)
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let service = @discovery.DiscoveryService::new(
    @discovery.DiscoverySession::new({
      socket: sender,
      participant: local_participant,
      reader_id: spdp_reader,
      writer_id: spdp_writer,
      destination: receiver.local_addr(),
      first_sequence_number: 1L,
    }).unwrap(),
  )
  let endpoint = @participant_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(local_prefix, @core.EntityId::new(b"pub", 0xC2).unwrap()),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  service.announce_sedp_once(endpoint, remote_participant).unwrap()
  let (initial_data, _) = test_receive(() => receive_sedp(receiver, Publication)).unwrap()
  assert_eq(initial_data.topic_name(), "rt/chatter")
  ignore(test_receive(() => receive_heartbeat(receiver)).unwrap())
  let acknack = @core.AckNackSubmessage::new(
    @participant_discovery.SedpEndpointKind::Publication.builtin_reader_id(),
    @participant_discovery.SedpEndpointKind::Publication.builtin_writer_id(),
    1L,
    1U,
    [0x80000000U],
    1U,
  ).unwrap()
  send_acknack(
    receiver,
    acknack,
    remote_prefix,
    @core.VendorId::new(1, 15),
    service.local_addr(),
  ).unwrap()
  send_spdp(
    receiver,
    remote_participant,
    spdp_reader,
    spdp_writer,
    1L,
    service.local_addr(),
  ).unwrap()
  match test_receive(() => service.receive_once()).unwrap().1 {
    Participant(participant) =>
      assert_eq(participant.participant_guid().prefix(), remote_prefix)
    Publication(_) => fail("expected the follow-up SPDP event")
    Subscription(_) => fail("expected the follow-up SPDP event")
    EndpointRemoved(_, _) => fail("expected the follow-up SPDP event")
    ParticipantRemoved(_) => fail("expected the follow-up SPDP event")
  }
  let (retransmitted_message, _) = test_receive(() => receive_message(receiver)).unwrap()
  assert_eq(
    retransmitted_message.destination_contexts().unwrap()[0],
    Some(remote_prefix),
  )
  let retransmitted = @core.DataSubmessage::from_submessage(
    retransmitted_message.submessages()[1],
  ).unwrap()
  assert_eq(retransmitted.writer_sequence_number(), 1L)
  let decoded = @participant_discovery.SedpEndpointData::from_data_submessage(
    Publication,
    retransmitted,
  ).unwrap()
  assert_eq(decoded.topic_name(), "rt/chatter")
  service.close()
  receiver.close()
}
