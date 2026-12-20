///|
async test "discovery session acknowledges reliable SEDP heartbeats from receive sockets" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let participant_id = @core.EntityId::new(
    b"prt",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let spdp_reader = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let spdp_writer = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let sedp_writer = @core.EntityId::new(b"\x00\x00\x03", 0xC2).unwrap()
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let metatraffic = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer metatraffic.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let ack_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer ack_receiver.close()
  let participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR |
    @participant_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_DETECTOR,
  )
  let session = @discovery.DiscoverySession::new(
    {
      socket: receiver,
      participant,
      reader_id: spdp_reader,
      writer_id: spdp_writer,
      destination: sender.local_addr(),
      first_sequence_number: 1L,
    },
    receive_sockets=[metatraffic],
  ).unwrap()
  let remote_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR |
    @participant_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_DETECTOR,
  )
  remote_participant.add_metatraffic_unicast(
    ack_receiver.local_unicast_locator().unwrap(),
  )
  send_data(
    sender,
    remote_participant.to_data_submessage(spdp_reader, spdp_writer, 1L),
    remote_prefix,
    @core.VendorId::new(1, 15),
    session.local_addr(),
  ).unwrap()
  let (participant_event, _) = test_receive(() => session.receive_once()).unwrap()
  match participant_event {
    Participant(discovered) =>
      assert_eq(discovered.participant_guid().prefix(), remote_prefix)
    _ => fail("expected an SPDP participant")
  }
  assert_true(sender.local_addr().port != ack_receiver.local_addr().port)
  send_heartbeat(
    sender,
    @core.HeartbeatSubmessage::new(
      @core.EntityId::unknown(),
      sedp_writer,
      1L,
      1L,
      1U,
    ).unwrap(),
    remote_prefix,
    @core.VendorId::new(1, 15),
    metatraffic.local_addr(),
  ).unwrap()
  let endpoint = @participant_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(remote_prefix, @core.EntityId::new(b"pub", 0xC2).unwrap()),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  send_data(
    sender,
    endpoint
    .to_data_submessage(@core.EntityId::unknown(), sedp_writer, 1L)
    .unwrap(),
    remote_prefix,
    @core.VendorId::new(1, 15),
    metatraffic.local_addr(),
  ).unwrap()
  let (event, _) = test_receive(() => session.receive_once()).unwrap()
  match event {
    Publication(publication) =>
      assert_eq(publication.topic_name(), "rt/chatter")
    Participant(_) => fail("expected an SEDP publication")
    Subscription(_) => fail("expected an SEDP publication")
    EndpointRemoved(_, _) => fail("expected an SEDP publication")
    ParticipantRemoved(_) => fail("expected an SEDP publication")
  }
  let (acknack, ack_source) = test_receive(() => receive_acknack(ack_receiver)).unwrap()
  assert_eq(
    acknack.reader_id(),
    @participant_discovery.SedpEndpointKind::Publication.builtin_reader_id(),
  )
  assert_eq(acknack.writer_id(), sedp_writer)
  assert_eq(acknack.bitmap_base(), 1L)
  assert_eq(acknack.num_bits(), 1U)
  assert_eq(acknack.bitmap(), [0x80000000U])
  assert_eq(ack_source.port, receiver.local_addr().port)
  assert_true((acknack.flags() & @core.ACKNACK_FLAG_FINAL) == 0)
  send_heartbeat(
    sender,
    @core.HeartbeatSubmessage::new(
      @core.EntityId::unknown(),
      sedp_writer,
      1L,
      1L,
      2U,
    ).unwrap(),
    remote_prefix,
    @core.VendorId::new(1, 15),
    metatraffic.local_addr(),
  ).unwrap()
  send_data(
    sender,
    endpoint
    .to_data_submessage(@core.EntityId::unknown(), sedp_writer, 2L)
    .unwrap(),
    remote_prefix,
    @core.VendorId::new(1, 15),
    metatraffic.local_addr(),
  ).unwrap()
  let (complete_event, _) = test_receive(() => session.receive_once()).unwrap()
  match complete_event {
    Publication(_) => ()
    Participant(_) => fail("expected a repeated publication")
    Subscription(_) => fail("expected a repeated publication")
    EndpointRemoved(_, _) => fail("expected a repeated publication")
    ParticipantRemoved(_) => fail("expected a repeated publication")
  }
  let (complete_acknack, _) = test_receive(() => receive_acknack(ack_receiver)).unwrap()
  assert_eq(complete_acknack.bitmap_base(), 2L)
  assert_eq(complete_acknack.num_bits(), 0U)
  assert_eq(complete_acknack.bitmap(), [])
  assert_true((complete_acknack.flags() & @core.ACKNACK_FLAG_FINAL) != 0)
  send_data(
    sender,
    @core.DataSubmessage::new(@core.EntityId::unknown(), sedp_writer, 3L, b"")
    .with_key(endpoint.endpoint_guid().to_bytes())
    .with_status_info(@core.STATUS_INFO_DISPOSED),
    remote_prefix,
    @core.VendorId::new(1, 15),
    metatraffic.local_addr(),
  ).unwrap()
  let (removed_event, _) = test_receive(() => session.receive_once()).unwrap()
  match removed_event {
    EndpointRemoved(kind, endpoint_guid) => {
      assert_eq(kind, Publication)
      assert_eq(endpoint_guid, endpoint.endpoint_guid())
    }
    Participant(_) => fail("expected an SEDP removal event")
    Publication(_) => fail("expected an SEDP removal event")
    Subscription(_) => fail("expected an SEDP removal event")
    ParticipantRemoved(_) => fail("expected an SEDP removal event")
  }
  session.close()
  sender.close()
  ack_receiver.close()
}

///|
async test "discovery session dispatches every SEDP endpoint in one RTPS message" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let vendor_id = @core.VendorId::new(1, 15)
  let participant_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let spdp_reader = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let session = @discovery.DiscoverySession::new({
    socket: receiver,
    participant,
    reader_id: spdp_reader,
    writer_id: participant_id,
    destination: sender.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let publication_writer = @participant_discovery.SedpEndpointKind::Publication.builtin_writer_id()
  let first = @participant_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(
      remote_prefix,
      @core.EntityId::new(
        b"one",
        @participant_discovery.ENTITYID_SEDP_PUBLICATIONS_WRITER,
      ).unwrap(),
    ),
    "rt/first",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let second = @participant_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(
      remote_prefix,
      @core.EntityId::new(
        b"two",
        @participant_discovery.ENTITYID_SEDP_PUBLICATIONS_WRITER,
      ).unwrap(),
    ),
    "rt/second",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let third = @participant_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(
      remote_prefix,
      @core.EntityId::new(
        b"tri",
        @participant_discovery.ENTITYID_SEDP_PUBLICATIONS_WRITER,
      ).unwrap(),
    ),
    "rt/third",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let message = @core.Message::new(@core.Header::new(remote_prefix, vendor_id))
  message.add(
    first
    .to_data_submessage(@core.EntityId::unknown(), publication_writer, 1L)
    .unwrap()
    .to_submessage(),
  )
  message.add(
    second
    .to_data_submessage(@core.EntityId::unknown(), publication_writer, 2L)
    .unwrap()
    .to_submessage(),
  )
  send_message(sender, message, session.local_addr()).unwrap()
  let (first_event, _) = test_receive(() => session.receive_once()).unwrap()
  match first_event {
    Publication(publication) => assert_eq(publication.topic_name(), "rt/first")
    _ => fail("expected the first SEDP publication")
  }
  send_data(
    sender,
    third
    .to_data_submessage(@core.EntityId::unknown(), publication_writer, 3L)
    .unwrap(),
    remote_prefix,
    vendor_id,
    session.local_addr(),
  ).unwrap()
  let (second_event, _) = test_receive(() => session.receive_once()).unwrap()
  match second_event {
    Publication(publication) => assert_eq(publication.topic_name(), "rt/second")
    _ => fail("expected the second SEDP publication")
  }
  let (third_event, _) = test_receive(() => session.receive_once()).unwrap()
  match third_event {
    Publication(publication) => assert_eq(publication.topic_name(), "rt/third")
    _ => fail("expected the third SEDP publication")
  }
  session.close()
  sender.close()
}

///|
async test "discovery session reassembles out-of-order SEDP DATA_FRAG" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let vendor_id = @core.VendorId::new(1, 15)
  let participant_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let session = @discovery.DiscoverySession::new({
    socket: receiver,
    participant,
    reader_id,
    writer_id: participant_id,
    destination: sender.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let publication_writer = @participant_discovery.SedpEndpointKind::Publication.builtin_writer_id()
  let endpoint = @participant_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(
      remote_prefix,
      @core.EntityId::new(
        b"pub",
        @participant_discovery.ENTITYID_SEDP_PUBLICATIONS_WRITER,
      ).unwrap(),
    ),
    "rt/fragmented",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let payload = endpoint
    .to_data_submessage(@core.EntityId::unknown(), publication_writer, 1L)
    .unwrap()
    .serialized_payload()
  let fragment_size = (payload.length() + 1) / 2
  let final_payload : Array[Byte] = []
  for index in fragment_size..<payload.length() {
    final_payload.push(payload[index])
  }
  let first_payload : Array[Byte] = []
  for index in 0..<fragment_size {
    first_payload.push(payload[index])
  }
  let message = @core.Message::new(@core.Header::new(remote_prefix, vendor_id))
  message.add(
    @core.DataFragSubmessage::new(
      @core.EntityId::unknown(),
      publication_writer,
      1L,
      2U,
      1U.to_uint16(),
      fragment_size.to_uint16(),
      payload.length().reinterpret_as_uint(),
      Bytes::from_array(final_payload),
    )
    .unwrap()
    .to_submessage(),
  )
  message.add(
    @core.DataFragSubmessage::new(
      @core.EntityId::unknown(),
      publication_writer,
      1L,
      1U,
      1U.to_uint16(),
      fragment_size.to_uint16(),
      payload.length().reinterpret_as_uint(),
      Bytes::from_array(first_payload),
    )
    .unwrap()
    .to_submessage(),
  )
  let remote_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  message.add(
    remote_participant
    .to_data_submessage(reader_id, participant_id, 1L)
    .to_submessage(),
  )
  send_message(sender, message, session.local_addr()).unwrap()
  let (publication_event, _) = test_receive(() => session.receive_once()).unwrap()
  match publication_event {
    Publication(publication) =>
      assert_eq(publication.topic_name(), "rt/fragmented")
    _ => fail("expected the reassembled SEDP publication")
  }
  let (participant_event, _) = test_receive(() => session.receive_once()).unwrap()
  match participant_event {
    Participant(discovered) =>
      assert_eq(discovered.participant_guid().prefix(), remote_prefix)
    _ => fail("expected the coalesced SPDP participant")
  }
  let dispose = endpoint.to_dispose_data_submessage(
    @core.EntityId::unknown(),
    publication_writer,
    2L,
  )
  let key_payload = dispose.serialized_payload()
  let first_key_payload : Array[Byte] = []
  let final_key_payload : Array[Byte] = []
  for index in 0..<8 {
    first_key_payload.push(key_payload[index])
    final_key_payload.push(key_payload[index + 8])
  }
  let final_key_fragment = @core.DataFragSubmessage::new(
    @core.EntityId::unknown(),
    publication_writer,
    2L,
    2U,
    1U.to_uint16(),
    8U.to_uint16(),
    16U,
    Bytes::from_array(final_key_payload),
  ).unwrap()
  let first_key_fragment = @core.DataFragSubmessage::new(
      @core.EntityId::unknown(),
      publication_writer,
      2L,
      1U,
      1U.to_uint16(),
      8U.to_uint16(),
      16U,
      Bytes::from_array(first_key_payload),
    )
    .unwrap()
    .with_inline_qos(dispose.inline_qos())
  let fragmented_dispose = @core.Message::new(
    @core.Header::new(remote_prefix, vendor_id),
  )
  fragmented_dispose.add(
    @core.Submessage::new(
      DataFrag,
      final_key_fragment.flags() | @core.DATA_FRAG_FLAG_KEY,
      final_key_fragment.to_payload(),
    ),
  )
  fragmented_dispose.add(
    @core.Submessage::new(
      DataFrag,
      first_key_fragment.flags() | @core.DATA_FRAG_FLAG_KEY,
      first_key_fragment.to_payload(),
    ),
  )
  send_message(sender, fragmented_dispose, session.local_addr()).unwrap()
  match test_receive(() => session.receive_once()).unwrap().0 {
    EndpointRemoved(kind, endpoint_guid) => {
      assert_eq(kind, Publication)
      assert_eq(endpoint_guid, endpoint.endpoint_guid())
    }
    _ => fail("expected the reassembled SEDP endpoint removal")
  }
  session.close()
  sender.close()
}

///|
async test "discovery session requests missing SEDP fragments" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let vendor_id = @core.VendorId::new(1, 15)
  let participant_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let session = @discovery.DiscoverySession::new({
    socket: receiver,
    participant,
    reader_id,
    writer_id: participant_id,
    destination: sender.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let publication_writer = @participant_discovery.SedpEndpointKind::Publication.builtin_writer_id()
  let endpoint = @participant_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(
      remote_prefix,
      @core.EntityId::new(
        b"pub",
        @participant_discovery.ENTITYID_SEDP_PUBLICATIONS_WRITER,
      ).unwrap(),
    ),
    "rt/fragmented",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let payload = endpoint
    .to_data_submessage(@core.EntityId::unknown(), publication_writer, 1L)
    .unwrap()
    .serialized_payload()
  let fragment_size = (payload.length() + 1) / 2
  let first_payload : Array[Byte] = []
  for index in 0..<fragment_size {
    first_payload.push(payload[index])
  }
  let fragment = @core.DataFragSubmessage::new(
    @core.EntityId::unknown(),
    publication_writer,
    1L,
    1U,
    1U.to_uint16(),
    fragment_size.to_uint16(),
    payload.length().reinterpret_as_uint(),
    Bytes::from_array(first_payload),
  ).unwrap()
  let heartbeat = @core.HeartbeatFragSubmessage::new(
    @core.EntityId::unknown(),
    publication_writer,
    1L,
    2U,
    1U,
  ).unwrap()
  let remote_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let message = @core.Message::new(@core.Header::new(remote_prefix, vendor_id))
  message.add(fragment.to_submessage())
  message.add(heartbeat.to_submessage())
  message.add(
    remote_participant
    .to_data_submessage(reader_id, participant_id, 1L)
    .to_submessage(),
  )
  send_message(sender, message, session.local_addr()).unwrap()
  match test_receive(() => session.receive_once()).unwrap().0 {
    Participant(_) => ()
    _ => fail("expected the coalesced SPDP participant")
  }
  let (nackfrag, source) = test_receive(() => receive_nack_frag(sender)).unwrap()
  assert_eq(
    nackfrag.reader_id(),
    @participant_discovery.SedpEndpointKind::Publication.builtin_reader_id(),
  )
  assert_eq(nackfrag.writer_id(), publication_writer)
  assert_eq(nackfrag.writer_sequence_number(), 1L)
  assert_eq(nackfrag.bitmap_base(), 1U)
  assert_eq(nackfrag.num_bits(), 2U)
  assert_eq(nackfrag.bitmap(), [0x40000000U])
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  session.close()
  sender.close()
}

///|
