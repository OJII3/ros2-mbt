///|
async test "discovery service ingests received participant events" {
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
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let receiver_address = receiver.local_addr()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let session = match
    @discovery.DiscoverySession::new({
      socket: receiver,
      participant,
      reader_id,
      writer_id,
      destination: receiver_address,
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let service = @discovery.DiscoveryService::new(session)
  match
    send_spdp(sender, participant, reader_id, writer_id, 1L, receiver_address) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (_, _) = match test_receive(() => service.receive_once()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(service.graph().participant_count(), 1)
  service.close()
  sender.close()
}

///|
async test "discovery service resolves unspecified SEDP endpoint locators" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let participant_id = @core.EntityId::new(
    b"abc",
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
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  remote_participant.add_default_unicast(
    @core.Locator::udp_v4(Bytes::from_array([0, 0, 0, 0]), 7411U).unwrap(),
  )
  remote_participant.add_default_unicast(
    @core.Locator::udp_v4(Bytes::from_array([127, 0, 0, 1]), 7411U).unwrap(),
  )
  remote_participant.add_default_unicast(
    @core.Locator::udp_v4(Bytes::from_array([192, 168, 1, 10]), 7411U).unwrap(),
  )
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let receiver_address = socket.local_addr()
  let session = @discovery.DiscoverySession::new({
    socket,
    participant: local_participant,
    reader_id,
    writer_id: participant_id,
    destination: receiver_address,
    first_sequence_number: 1L,
  }).unwrap()
  let service = @discovery.DiscoveryService::new(session)
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  send_spdp(
    sender, remote_participant, reader_id, participant_id, 1L, receiver_address,
  ).unwrap()
  let (_, participant_event) = test_receive(() => service.receive_once()).unwrap()
  assert_true(participant_event is Participant(_))
  let endpoint = @participant_discovery.SedpEndpointData::new(
    Subscription,
    @core.Guid::new(
      remote_prefix,
      @core.EntityId::new(b"\x00\x00\x02", 0x04).unwrap(),
    ),
    "ros_discovery_info",
    "rmw_dds_common::msg::dds_::ParticipantEntitiesInfo_",
  ).unwrap()
  endpoint.add_parameter(
    @participant_discovery.qos_reliability(
      @participant_discovery.RELIABILITY_RELIABLE,
      0,
      0,
    ),
  )
  endpoint.add_parameter(
    @participant_discovery.qos_durability(
      @participant_discovery.DURABILITY_TRANSIENT_LOCAL,
    ),
  )
  endpoint.add_unicast_locator(
    @core.Locator::udp_v4(Bytes::from_array([0, 0, 0, 0]), 7002U).unwrap(),
  )
  send_sedp(
    sender,
    endpoint,
    @core.VendorId::new(1, 15),
    @participant_discovery.SedpEndpointKind::Subscription.builtin_reader_id(),
    @participant_discovery.SedpEndpointKind::Subscription.builtin_writer_id(),
    1L,
    receiver_address,
  ).unwrap()
  let (_, endpoint_event) = test_receive(() => service.receive_once()).unwrap()
  let normalized = match endpoint_event {
    Subscription(endpoint) => endpoint
    _ => fail("expected the normalized SEDP subscription")
  }
  assert_eq(normalized.unicast_locators(), [
    @core.Locator::udp_v4(Bytes::from_array([127, 0, 0, 1]), 7002U).unwrap(),
    @core.Locator::udp_v4(Bytes::from_array([192, 168, 1, 10]), 7002U).unwrap(),
  ])
  service.close()
  sender.close()
}

///|
async test "discovery service expires participants after the SPDP lease" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let participant_entity = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let local_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_entity),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  let remote_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, participant_entity),
    @core.VendorId::new(1, 15),
    0,
    0,
    500_000_000U,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let writer_id = participant_entity
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let receiver_address = socket.local_addr()
  let session = @discovery.DiscoverySession::new({
    socket,
    participant: local_participant,
    reader_id,
    writer_id,
    destination: receiver_address,
    first_sequence_number: 1L,
  }).unwrap()
  let service = @discovery.DiscoveryService::new(session)
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  send_spdp(
    sender, remote_participant, reader_id, writer_id, 1L, receiver_address,
  ).unwrap()
  let (_, first_event) = test_receive(() => service.receive_once()).unwrap()
  assert_true(first_event is Participant(_))
  assert_eq(service.graph().participant_count(), 1)
  let publication = @participant_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(remote_prefix, @core.EntityId::new(b"pub", 0xC2).unwrap()),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  send_sedp(
    sender,
    publication,
    @core.VendorId::new(1, 15),
    @participant_discovery.SedpEndpointKind::Publication.builtin_reader_id(),
    @participant_discovery.SedpEndpointKind::Publication.builtin_writer_id(),
    1L,
    receiver_address,
  ).unwrap()
  let (_, publication_event) = test_receive(() => service.receive_once()).unwrap()
  assert_true(publication_event is Publication(_))
  assert_eq(service.graph().publication_count(), 1)
  let found = service.find_publications(
    "rt/chatter", "std_msgs::msg::dds_::String_",
  )
  assert_eq(found.length(), 1)
  found[0].add_unicast_locator(
    @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 9000U).unwrap(),
  )
  assert_eq(
    service.find_publications("rt/chatter", "std_msgs::msg::dds_::String_")[0]
    .unicast_locators()
    .length(),
    0,
  )
  assert_eq(
    service
    .find_subscriptions("rt/chatter", "std_msgs::msg::dds_::String_")
    .length(),
    0,
  )

  send_spdp(
    sender, remote_participant, reader_id, writer_id, 2L, receiver_address,
  ).unwrap()
  let (_, refresh_event) = test_receive(() => service.receive_once()).unwrap()
  assert_true(refresh_event is Participant(_))
  let before_expiry = @async.with_timeout_opt(300, async fn() {
    test_receive(() => service.receive_once())
  })
  assert_true(before_expiry is None)

  let (_, event) = test_receive(() => service.receive_once()).unwrap()
  match event {
    ParticipantRemoved(guid) =>
      assert_eq(guid, remote_participant.participant_guid())
    _ => fail("expected the expired participant removal")
  }
  assert_eq(service.graph().participant_count(), 0)
  assert_eq(service.graph().publication_count(), 0)
  service.close()
  sender.close()
}

///|
async test "discovery service wait timeouts stay usable and share concurrent events" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let participant_entity = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @participant_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let local_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_entity),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  let remote_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, participant_entity),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let receiver_address = socket.local_addr()
  let session = @discovery.DiscoverySession::new({
    socket,
    participant: local_participant,
    reader_id,
    writer_id: participant_entity,
    destination: receiver_address,
    first_sequence_number: 1L,
  }).unwrap()
  let service = @discovery.DiscoveryService::new(session)
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let started = @async.now()
  match
    service.wait_for_graph(
      fn(graph) { graph.participant_count() > 0 },
      timeout_ms=50,
    ) {
    Ok(_) => fail("discovery wait succeeded without any peer")
    Err(message) => {
      assert_eq(message.kind(), Timeout)
      assert_true(message.to_string().contains("timed out after 50 ms"))
    }
  }
  assert_true(@async.now() - started < 1000L)
  let publication = @participant_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(remote_prefix, @core.EntityId::new(b"pub", 0xC2).unwrap()),
    "rt/waiter_chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let mut participant_waiter = false
  let mut publication_waiter = false
  @async.with_task_group() <| group => {
    group.spawn_bg() <| () => {
      match
        service.wait_for_graph(
          fn(graph) { graph.participant_count() > 0 },
          timeout_ms=1000,
        ) {
        Ok(_) => participant_waiter = true
        Err(message) => fail(message.to_string())
      }
    }
    group.spawn_bg() <| () => {
      match
        service.wait_for_graph(
          fn(graph) { graph.publication_count() > 0 },
          timeout_ms=1000,
        ) {
        Ok(_) => publication_waiter = true
        Err(message) => fail(message.to_string())
      }
    }
    group.spawn_bg() <| () => {
      @async.sleep(20)
      send_spdp(
        sender, remote_participant, reader_id, participant_entity, 1L, receiver_address,
      ).unwrap()
      send_sedp(
        sender,
        publication,
        @core.VendorId::new(1, 15),
        @participant_discovery.SedpEndpointKind::Publication.builtin_reader_id(),
        @participant_discovery.SedpEndpointKind::Publication.builtin_writer_id(),
        1L,
        receiver_address,
      ).unwrap()
    }
  }
  assert_true(participant_waiter)
  assert_true(publication_waiter)
  assert_eq(service.graph().participant_count(), 1)
  assert_eq(service.graph().publication_count(), 1)
  service.close()
}
