///|
async test "discovery accepts GUIDPREFIX_UNKNOWN as an all-participants destination" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let other_prefix = @core.GuidPrefix::from_array([
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  ]).unwrap()
  let participant_writer = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let participant_reader = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let local_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_writer),
    @core.VendorId::new(1, 15),
    0U,
    60,
    0U,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR |
    @participant_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_DETECTOR |
    @participant_discovery.BUILTIN_ENDPOINT_SUBSCRIPTIONS_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_SUBSCRIPTIONS_DETECTOR,
  )
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let session = @discovery.DiscoverySession::new({
    socket: receiver,
    participant: local_participant,
    reader_id: participant_reader,
    writer_id: participant_writer,
    destination: sender.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let endpoint_writer = @core.EntityId::new(b"pub", 0x03).unwrap()
  let publication = @participant_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(remote_prefix, endpoint_writer),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let kind = @participant_discovery.SedpEndpointKind::Publication
  let publication_message = publication
    .to_message(
      @core.VendorId::new(1, 15),
      kind.builtin_reader_id(),
      kind.builtin_writer_id(),
      1L,
    )
    .unwrap()
  send_message(
    sender,
    publication_message.with_destination_guid_prefix(other_prefix),
    session.local_addr(),
  ).unwrap()
  send_message(
    sender,
    publication_message.with_destination_guid_prefix(
      @core.GuidPrefix::from_array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]).unwrap(),
    ),
    session.local_addr(),
  ).unwrap()
  let (event, _) = test_receive(() => session.receive_once()).unwrap()
  match event {
    Publication(decoded) => {
      assert_eq(decoded.topic_name(), "rt/chatter")
      assert_eq(decoded.type_name(), "std_msgs::msg::dds_::String_")
    }
    _ => fail("expected the SEDP publication addressed to all participants")
  }
  session.close()
  sender.close()
}

///|
async test "discovery session writes a new sample for each SPDP refresh" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant_id = match
    @core.EntityId::new(
      b"abc",
      @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant_guid = @core.Guid::new(prefix, participant_id)
  let participant = @participant_discovery.SpdpParticipantData::new(
    participant_guid,
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let reader_id = match
    @core.EntityId::new(
      b"\x00\x01\x00",
      @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match
    @core.EntityId::new(
      b"\x00\x01\x00",
      @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let session = match
    @discovery.DiscoverySession::new({
      socket: sender,
      participant,
      reader_id,
      writer_id,
      destination: receiver.local_addr(),
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match session.announce_n(1, 2) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_eq(session.next_sequence_number(), 3L)
  let (first, source) = match test_receive(() => receive_discovery(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (second, _) = match test_receive(() => receive_discovery(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match first {
    Participant(decoded) =>
      assert_eq(decoded.to_cdr_bytes(), participant.to_cdr_bytes())
    Publication(_) => fail("expected an SPDP participant event")
    Subscription(_) => fail("expected an SPDP participant event")
    EndpointRemoved(_, _) => fail("expected an SPDP participant event")
    ParticipantRemoved(_) => fail("expected an SPDP participant event")
  }
  match second {
    Participant(decoded) =>
      assert_eq(decoded.to_cdr_bytes(), participant.to_cdr_bytes())
    Publication(_) => fail("expected an SPDP participant event")
    Subscription(_) => fail("expected an SPDP participant event")
    EndpointRemoved(_, _) => fail("expected an SPDP participant event")
    ParticipantRemoved(_) => fail("expected an SPDP participant event")
  }
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  send_data(
    receiver,
    @core.DataSubmessage::new(reader_id, writer_id, 3L, b"")
    .with_key(participant_guid.to_bytes())
    .with_status_info(@core.STATUS_INFO_DISPOSED),
    prefix,
    @core.VendorId::new(1, 15),
    session.local_addr(),
  ).unwrap()
  let (removed, _) = test_receive(() => session.receive_once()).unwrap()
  match removed {
    ParticipantRemoved(removed_guid) =>
      assert_eq(removed_guid, participant_guid)
    Participant(_) => fail("expected an SPDP removal event")
    Publication(_) => fail("expected an SPDP removal event")
    Subscription(_) => fail("expected an SPDP removal event")
    EndpointRemoved(_, _) => fail("expected an SPDP removal event")
  }
  match session.dispose_once() {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (outgoing_removed, _) = test_receive(() => receive_discovery(receiver)).unwrap()
  match outgoing_removed {
    ParticipantRemoved(removed_guid) =>
      assert_eq(removed_guid, participant_guid)
    Participant(_) => fail("expected an outgoing SPDP removal")
    Publication(_) => fail("expected an outgoing SPDP removal")
    Subscription(_) => fail("expected an outgoing SPDP removal")
    EndpointRemoved(_, _) => fail("expected an outgoing SPDP removal")
  }
  session.close()
  receiver.close()
}

///|
async test "discovery session ignores DATA without payload or key" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let writer_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let local_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, writer_id),
    @core.VendorId::new(1, 15),
    0U,
    60,
    0U,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let remote_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, writer_id),
    @core.VendorId::new(1, 15),
    0U,
    60,
    0U,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let session = @discovery.DiscoverySession::new({
    socket: receiver,
    participant: local_participant,
    reader_id,
    writer_id,
    destination: sender.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let message = @core.Message::new(
    @core.Header::new(remote_prefix, @core.VendorId::new(1, 15)),
  )
  message.add(
    @core.Submessage::new(
      Data,
      @core.DATA_FLAG_LITTLE_ENDIAN | @core.DATA_FLAG_INLINE_QOS,
      @core.DataSubmessage::new(reader_id, writer_id, 1L, b"").to_payload(),
    ),
  )
  message.add(
    remote_participant
    .to_data_submessage(reader_id, writer_id, 1L)
    .to_submessage(),
  )
  send_message(sender, message, session.local_addr()).unwrap()
  let (event, _) = test_receive(() => session.receive_once()).unwrap()
  match event {
    Participant(decoded) =>
      assert_eq(decoded.to_cdr_bytes(), remote_participant.to_cdr_bytes())
    Publication(_) => fail("expected the SPDP participant")
    Subscription(_) => fail("expected the SPDP participant")
    EndpointRemoved(_, _) => fail("expected the SPDP participant")
    ParticipantRemoved(_) => fail("expected the SPDP participant")
  }
  session.close()
  sender.close()
}

///|
async test "discovery session ignores SPDP from another domain" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let participant_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let writer_id = participant_id
  let local_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0U,
    60,
    0U,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let other_domain = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, participant_id),
    @core.VendorId::new(1, 15),
    1U,
    60,
    0U,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let session = @discovery.DiscoverySession::new({
    socket: receiver,
    participant: local_participant,
    reader_id,
    writer_id,
    destination: @wire.udp_ipv4_addr(0x7F000001U, 0),
    first_sequence_number: 1L,
  }).unwrap()
  send_spdp(
    sender,
    other_domain,
    reader_id,
    writer_id,
    1L,
    session.local_addr(),
  ).unwrap()
  send_spdp(
    sender,
    local_participant,
    reader_id,
    writer_id,
    2L,
    session.local_addr(),
  ).unwrap()
  let (event, _) = test_receive(() => session.receive_once()).unwrap()
  match event {
    Participant(participant) => assert_eq(participant.domain_id(), 0U)
    Publication(_) => fail("expected a participant event")
    Subscription(_) => fail("expected a participant event")
    EndpointRemoved(_, _) => fail("expected a participant event")
    ParticipantRemoved(_) => fail("expected a participant event")
  }
  sender.close()
  session.close()
}

///|
async test "discovery session uses its domain when SPDP omits PID_DOMAIN_ID" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let writer_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let local_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, writer_id),
    @core.VendorId::new(1, 15),
    49U,
    60,
    0U,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let remote_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, writer_id),
    @core.VendorId::new(1, 15),
    0U,
    60,
    0U,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let parameters = @core.ParameterList::new()
  for parameter in remote_participant.to_parameter_list().values() {
    if parameter.id() != @core.PID_DOMAIN_ID {
      parameters.add(parameter)
    }
  }
  let cdr_payload = parameters.to_cdr_bytes()
  let data = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    1L,
    cdr_payload[4:].to_owned(),
  )
  let message = @core.Message::new(
    @core.Header::new(remote_prefix, @core.VendorId::new(1, 15)),
  )
  message.add(data.to_submessage())
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let session = @discovery.DiscoverySession::new({
    socket: receiver,
    participant: local_participant,
    reader_id,
    writer_id,
    destination: sender.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  send_message(sender, message, session.local_addr()).unwrap()
  let (event, _) = test_receive(() => session.receive_once()).unwrap()
  match event {
    Participant(participant) => assert_eq(participant.domain_id(), 49U)
    Publication(_) => fail("expected an SPDP participant")
    Subscription(_) => fail("expected an SPDP participant")
    EndpointRemoved(_, _) => fail("expected an SPDP participant")
    ParticipantRemoved(_) => fail("expected an SPDP participant")
  }
  session.close()
  sender.close()
}

///|
async test "discovery session receives from an additional metatraffic socket" {
  let prefix = match
    @core.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant_id = match
    @core.EntityId::new(
      b"abc",
      @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let reader_id = match
    @core.EntityId::new(
      b"\x00\x01\x00",
      @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match
    @core.EntityId::new(
      b"\x00\x01\x00",
      @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let primary = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer primary.close()
  let metatraffic = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer metatraffic.close()
  let session = match
    @discovery.DiscoverySession::new(
      {
        socket: primary,
        participant,
        reader_id,
        writer_id,
        destination: sender.local_addr(),
        first_sequence_number: 1L,
      },
      receive_sockets=[metatraffic],
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match
    send_spdp(
      sender,
      participant,
      reader_id,
      writer_id,
      1L,
      metatraffic.local_addr(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (event, source) = match test_receive(() => session.receive_once()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match event {
    Participant(decoded) =>
      assert_eq(decoded.to_cdr_bytes(), participant.to_cdr_bytes())
    Publication(_) => fail("expected an SPDP participant event")
    Subscription(_) => fail("expected an SPDP participant event")
    EndpointRemoved(_, _) => fail("expected an SPDP participant event")
    ParticipantRemoved(_) => fail("expected an SPDP participant event")
  }
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  session.close()
  sender.close()
}

///|
