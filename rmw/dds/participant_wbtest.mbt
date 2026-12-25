///|
async test "ROS participant owns discovery and user-data sockets" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant = match
    @rtps_discovery.new_ddsi_participant({
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      domain_id: 0,
      participant_id: 0,
      ip: 0x7F000001U,
      lease_seconds: 60,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer discovery_socket.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let node = match
    RosParticipant::from_sockets({
      discovery_socket,
      user_socket,
      participant,
      domain_id: 0,
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(
    node.participant().participant_guid(),
    participant.participant_guid(),
  )
  assert_eq(node.user_locator().kind(), @core.LOCATOR_KIND_UDP_V4)
  assert_eq(node.user_locator().port(), user_socket.local_addr().port.to_uint())
  assert_eq(node.graph().participant_count(), 0)
  node.close()
}

///|
async test "ROS participant disposal removes its SEDP endpoints and SPDP participant" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let vendor_id = @core.VendorId::new(1, 15)
  let participant_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let spdp_reader = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let local_participant = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    @rtps_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @rtps_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  let remote_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote_receiver.close()
  let remote_sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote_sender.close()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer discovery_socket.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let remote_participant = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    @rtps_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @rtps_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR,
  )
  remote_participant.add_metatraffic_unicast(
    remote_receiver.local_unicast_locator().unwrap(),
  )
  let session = @discovery.DiscoverySession::new({
    socket: discovery_socket,
    participant: local_participant,
    reader_id: spdp_reader,
    writer_id: participant_id,
    destination: remote_sender.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let node = RosParticipant::from_discovery_session(session, user_socket).unwrap()
  send_data(
    remote_sender,
    remote_participant.to_data_submessage(spdp_reader, participant_id, 1L),
    remote_prefix,
    vendor_id,
    discovery_socket.local_addr(),
  ).unwrap()
  match test_receive(() => node.receive_discovery_once()).unwrap().1 {
    Participant(_) => ()
    _ => fail("expected the remote SPDP participant")
  }
  let endpoint = @rtps_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(
      local_prefix,
      @core.EntityId::new(
        b"pub",
        @rtps_discovery.ENTITYID_SEDP_PUBLICATIONS_WRITER,
      ).unwrap(),
    ),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  endpoint.add_unicast_locator(node.user_locator())
  node.register_endpoint(endpoint).unwrap()
  match test_receive(() => receive_discovery(remote_receiver)).unwrap().0 {
    Publication(publication) =>
      assert_eq(publication.topic_name(), "rt/chatter")
    _ => fail("expected the SEDP publication announcement")
  }
  ignore(test_receive(() => receive_heartbeat(remote_receiver)).unwrap())
  node.dispose_and_close().unwrap()
  match test_receive(() => receive_discovery(remote_receiver)).unwrap().0 {
    EndpointRemoved(kind, endpoint_guid) => {
      assert_eq(kind, Publication)
      assert_eq(endpoint_guid, endpoint.endpoint_guid())
    }
    _ => fail("expected the SEDP endpoint removal")
  }
  ignore(test_receive(() => receive_heartbeat(remote_receiver)).unwrap())
  match test_receive(() => receive_discovery(remote_sender)).unwrap().0 {
    ParticipantRemoved(participant_guid) =>
      assert_eq(participant_guid, local_participant.participant_guid())
    _ => fail("expected the SPDP participant removal")
  }
  remote_receiver.close()
  remote_sender.close()
}

///|
async test "ROS participant rejects an invalid DDSI domain before binding" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_true(
    RosParticipant::new_ddsi({
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      domain_id: 0xFFFFFFFFU,
      participant_id: 0,
      ip: 0x7F000001U,
      lease_seconds: 60,
      first_sequence_number: 1L,
    })
    is Err(_),
  )
}

///|
test "DDSI participant ID limit stays inside the domain port window" {
  match max_ddsi_participant_id(0U) {
    Ok(value) => assert_eq(value, 119U)
    Err(message) => fail(message.to_string())
  }
  match max_ddsi_participant_id(232U) {
    Ok(value) => assert_eq(value, 62U)
    Err(message) => fail(message.to_string())
  }
  match max_ddsi_participant_id(233U) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("expected domain 233 to be rejected")
  }
}

///|
async test "ROS participant enforces the domain participant ID boundary" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant = RosParticipant::new_ddsi({
    guid_prefix: prefix,
    vendor_id: @core.VendorId::new(1, 15),
    domain_id: 0U,
    participant_id: 119U,
    ip: 0x7F000001U,
    lease_seconds: 60,
    first_sequence_number: 1L,
  }).unwrap()
  assert_eq(participant.user_locator().port(), 7649U)
  participant.close()
  match
    RosParticipant::new_ddsi({
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      domain_id: 0U,
      participant_id: 120U,
      ip: 0x7F000001U,
      lease_seconds: 60,
      first_sequence_number: 1L,
    }) {
    Err(error) => {
      assert_eq(error.kind(), InvalidArgument)
      assert_true(error.message().contains("120"))
    }
    Ok(value) => {
      value.close()
      fail("expected participant ID 120 to be rejected")
    }
  }
}

///|
async test "borrowed participant user socket survives participant close" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant_data = @rtps_discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @core.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer discovery_socket.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let participant = RosParticipant::from_sockets({
    discovery_socket,
    user_socket,
    participant: participant_data,
    domain_id: 0,
    first_sequence_number: 1L,
  }).unwrap()
  participant.close()
  let probe = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer probe.close()
  probe.send_to(b"still open", user_socket.local_addr()).unwrap()
  let (payload, _) = test_receive(() => user_socket.receive())
  assert_eq(payload, b"still open")
}

///|
async test "participant constructor failure leaves borrowed sockets open" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant_data = @rtps_discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @core.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer discovery_socket.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  assert_true(
    RosParticipant::from_sockets({
      discovery_socket,
      user_socket,
      participant: participant_data,
      domain_id: 0xFFFFFFFFU,
      first_sequence_number: 1L,
    })
    is Err(_),
  )
  let probe = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer probe.close()
  probe.send_to(b"discovery open", discovery_socket.local_addr()).unwrap()
  probe.send_to(b"user open", user_socket.local_addr()).unwrap()
  let (discovery_payload, _) = test_receive(() => discovery_socket.receive())
  assert_eq(discovery_payload, b"discovery open")
  let (user_payload, _) = test_receive(() => user_socket.receive())
  assert_eq(user_payload, b"user open")
}

///|
async test "participant constructor failure closes discovery socket and keeps borrowed user socket open" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant_data = @rtps_discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @core.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let discovery_addr = discovery_socket.local_addr()
  let ipv6_loopback = @socket.IpAddr::v6(
    Bytes::from_array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]),
  )
  let user_socket = @wire.Udp::bind(Addr(ipv6_loopback, 0)).unwrap()
  assert_true(
    RosParticipant::from_sockets({
      discovery_socket,
      user_socket,
      participant: participant_data,
      domain_id: 0,
      first_sequence_number: 1L,
    })
    is Err(_),
  )
  let rebound_discovery = @wire.Udp::bind(discovery_addr).unwrap()
  rebound_discovery.close()
  let receiver = @wire.Udp::bind(Addr(ipv6_loopback, 0)).unwrap()
  defer receiver.close()
  user_socket.send_to(b"user open", receiver.local_addr()).unwrap()
  let (payload, _) = test_receive(() => receiver.receive())
  assert_eq(payload, b"user open")
  user_socket.close()
}

///|
async test "from_discovery_session failure closes session sockets and keeps borrowed user socket open" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant_data = @rtps_discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @core.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let writer_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let discovery_addr = discovery_socket.local_addr()
  let receive_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let receive_addr = receive_socket.local_addr()
  let destination = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer destination.close()
  let session = @discovery.DiscoverySession::new(
    {
      socket: discovery_socket,
      participant: participant_data,
      reader_id,
      writer_id,
      destination: destination.local_addr(),
      first_sequence_number: 1L,
    },
    receive_sockets=[receive_socket],
  ).unwrap()
  let ipv6_loopback = @socket.IpAddr::v6(
    Bytes::from_array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]),
  )
  let user_socket = @wire.Udp::bind(Addr(ipv6_loopback, 0)).unwrap()
  assert_true(
    RosParticipant::from_discovery_session(session, user_socket) is Err(_),
  )
  let rebound_discovery = @wire.Udp::bind(discovery_addr).unwrap()
  rebound_discovery.close()
  let rebound_receive = @wire.Udp::bind(receive_addr).unwrap()
  rebound_receive.close()
  let receiver = @wire.Udp::bind(Addr(ipv6_loopback, 0)).unwrap()
  defer receiver.close()
  user_socket.send_to(b"user open", receiver.local_addr()).unwrap()
  let (payload, _) = test_receive(() => receiver.receive())
  assert_eq(payload, b"user open")
  user_socket.close()
}

///|
async test "ROS participant can send SPDP with DDSI multicast discovery" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant = RosParticipant::new_ddsi(
    {
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      domain_id: 0U,
      participant_id: 0U,
      ip: 0x7F000001U,
      lease_seconds: 60,
      first_sequence_number: 1L,
    },
    multicast_interface=0x7F000001U,
  ).unwrap()
  participant.announce_spdp_once().unwrap()
  participant.close()
}

///|
async test "ROS participant drops graph sessions for removed endpoints" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let participant = @rtps_discovery.new_ddsi_participant({
    guid_prefix: local_prefix,
    vendor_id: @core.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer discovery_socket.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let node = RosParticipant::from_sockets({
    discovery_socket,
    user_socket,
    participant,
    domain_id: 0,
    first_sequence_number: 1L,
  }).unwrap()
  node
  .register_ros_discovery_info(
    @core.EntityId::new(b"gph", 0xC2).unwrap(),
    @core.EntityId::new(b"gph", 0xC7).unwrap(),
  )
  .unwrap()
  let remote_subscription = @ros_types.ros_discovery_info_to_sedp(
    Subscription,
    @core.Guid::new(remote_prefix, @core.EntityId::new(b"sub", 0xC7).unwrap()),
  ).unwrap()
  remote_subscription.add_unicast_locator(node.user_locator())
  let remote_publication = @ros_types.ros_discovery_info_to_sedp(
    Publication,
    @core.Guid::new(remote_prefix, @core.EntityId::new(b"pub", 0xC2).unwrap()),
  ).unwrap()
  remote_publication.add_unicast_locator(node.user_locator())
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let destination = discovery_socket.local_addr()
  let vendor_id = @core.VendorId::new(1, 15)
  let publication_data = remote_publication
    .to_data_submessage(
      @rtps_discovery.SedpEndpointKind::Publication.builtin_reader_id(),
      @rtps_discovery.SedpEndpointKind::Publication.builtin_writer_id(),
      1L,
      vendor_id~,
    )
    .unwrap()
  send_data(sender, publication_data, remote_prefix, vendor_id, destination).unwrap()
  ignore(test_receive(() => node.receive_discovery_once()).unwrap())
  let subscription_data = remote_subscription
    .to_data_submessage(
      @rtps_discovery.SedpEndpointKind::Subscription.builtin_reader_id(),
      @rtps_discovery.SedpEndpointKind::Subscription.builtin_writer_id(),
      1L,
      vendor_id~,
    )
    .unwrap()
  send_data(sender, subscription_data, remote_prefix, vendor_id, destination).unwrap()
  ignore(test_receive(() => node.receive_discovery_once()).unwrap())
  assert_eq(node.ros_discovery_publisher_count(), 1)
  assert_eq(node.ros_discovery_subscription_count(), 1)
  let snapshot = node.graph()
  snapshot.ingest(
    EndpointRemoved(Publication, remote_publication.endpoint_guid()),
  )
  assert_eq(node.graph().publication_count(), 1)
  let snapshot_publications = node.graph().publications()
  snapshot_publications.clear()
  assert_eq(node.graph().publication_count(), 1)
  let publication_dispose = @core.DataSubmessage::new(
      @rtps_discovery.SedpEndpointKind::Publication.builtin_reader_id(),
      @rtps_discovery.SedpEndpointKind::Publication.builtin_writer_id(),
      2L,
      b"",
    )
    .with_key(remote_publication.endpoint_guid().to_bytes())
    .with_status_info(@core.STATUS_INFO_DISPOSED)
  send_data(sender, publication_dispose, remote_prefix, vendor_id, destination).unwrap()
  ignore(test_receive(() => node.receive_discovery_once()).unwrap())
  let subscription_dispose = @core.DataSubmessage::new(
      @rtps_discovery.SedpEndpointKind::Subscription.builtin_reader_id(),
      @rtps_discovery.SedpEndpointKind::Subscription.builtin_writer_id(),
      2L,
      b"",
    )
    .with_key(remote_subscription.endpoint_guid().to_bytes())
    .with_status_info(@core.STATUS_INFO_DISPOSED)
  send_data(sender, subscription_dispose, remote_prefix, vendor_id, destination).unwrap()
  ignore(test_receive(() => node.receive_discovery_once()).unwrap())
  assert_eq(node.ros_discovery_publisher_count(), 0)
  assert_eq(node.ros_discovery_subscription_count(), 0)
  let reappeared_publication = remote_publication
    .to_data_submessage(
      @rtps_discovery.SedpEndpointKind::Publication.builtin_reader_id(),
      @rtps_discovery.SedpEndpointKind::Publication.builtin_writer_id(),
      3L,
      vendor_id~,
    )
    .unwrap()
  send_data(
    sender, reappeared_publication, remote_prefix, vendor_id, destination,
  ).unwrap()
  ignore(test_receive(() => node.receive_discovery_once()).unwrap())
  assert_eq(node.ros_discovery_subscription_count(), 1)
  node.close()
  sender.close()
}

///|
async test "ROS participant registers and retains local SEDP endpoints" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant = match
    @rtps_discovery.new_ddsi_participant({
      guid_prefix: prefix,
      vendor_id: @core.VendorId::new(1, 15),
      domain_id: 0,
      participant_id: 0,
      ip: 0x7F000001U,
      lease_seconds: 60,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer discovery_socket.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let node = match
    RosParticipant::from_sockets({
      discovery_socket,
      user_socket,
      participant,
      domain_id: 0,
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match node.set_ros_node_identity("/demo", "talker") {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @core.EntityId::new(b"pub", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let topic = match
    @ros_types.RosTopic::from_name("/chatter", "std_msgs", "msg", "String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match
    node.register_topic_endpoint(
      topic,
      Publication,
      writer_id,
      @rtps_discovery.SedpQos::default(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_eq(node.local_endpoints().length(), 1)
  let local_endpoints = node.local_endpoints()
  local_endpoints.clear()
  assert_eq(node.local_endpoints().length(), 1)
  let endpoint_snapshot = node.local_endpoints()[0]
  endpoint_snapshot.add_unicast_locator(
    @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 9001).unwrap(),
  )
  assert_eq(node.local_endpoints()[0].unicast_locators().length(), 1)
  let participant_snapshot = node.participant()
  let default_locator_count = participant_snapshot
    .default_unicast_locators()
    .length()
  participant_snapshot.add_default_unicast(
    @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 9002).unwrap(),
  )
  assert_eq(
    node.participant().default_unicast_locators().length(),
    default_locator_count,
  )
  assert_eq(
    node.local_endpoints()[0].participant_guid(),
    participant.participant_guid(),
  )
  assert_eq(node.local_endpoints()[0].unicast_locators().length(), 1)
  let info = match node.participant_entities_info("/demo", "talker") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(info.node_entities_info_seq().length(), 1)
  assert_eq(info.node_entities_info_seq()[0].writer_gid_seq().length(), 1)
  assert_eq(info.node_entities_info_seq()[0].reader_gid_seq().length(), 0)
  let graph_publication_id = match @core.EntityId::new(b"gph", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let graph_subscription_id = match @core.EntityId::new(b"gph", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match
    node.register_ros_discovery_info(
      graph_publication_id, graph_subscription_id,
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_eq(node.local_endpoints().length(), 3)
  let graph_qos = match node.local_endpoints()[1].qos() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(graph_qos.reliability(), @rtps_discovery.RELIABILITY_RELIABLE)
  let info_after_graph_registration = match
    node.participant_entities_info("/demo", "talker") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(
    info_after_graph_registration.node_entities_info_seq()[0]
    .writer_gid_seq()
    .length(),
    1,
  )
  assert_true(node.register_endpoint(node.local_endpoints()[0]) is Err(_))
  match node.unregister_endpoint(@core.Guid::new(prefix, writer_id)) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_eq(node.local_endpoints().length(), 2)
  assert_true(
    node.unregister_endpoint(@core.Guid::new(prefix, writer_id)) is Err(_),
  )
  let cleared_info = match node.participant_entities_info("/demo", "talker") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(
    cleared_info.node_entities_info_seq()[0].writer_gid_seq().length(),
    0,
  )
  node.close()
}

///|
async test "ROS participant registers a topic endpoint with its type hash" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant = @rtps_discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @core.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer discovery_socket.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let node = RosParticipant::from_sockets({
    discovery_socket,
    user_socket,
    participant,
    domain_id: 0,
    first_sequence_number: 1L,
  }).unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let type_hash = "RIHS01_df668c740482bbd48fb39d76a70dfd4bd59db1288021743503259e948f6b1a18"
  match
    node.register_topic_endpoint(
      topic,
      Publication,
      writer_id,
      @rtps_discovery.SedpQos::default(),
      type_hash~,
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_eq(node.local_endpoints().length(), 1)
  let mut found = false
  for parameter in node.local_endpoints()[0].extra_parameters() {
    if parameter.id() == @core.PID_USER_DATA {
      found = true
      assert_eq(parameter, @rtps_discovery.qos_user_data_type_hash(type_hash))
    }
  }
  assert_true(found)
  node.close()
}

///|
async test "ROS participant registers service endpoints with optional type hashes" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant = @rtps_discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @core.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer discovery_socket.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let node = RosParticipant::from_sockets({
    discovery_socket,
    user_socket,
    participant,
    domain_id: 0,
    first_sequence_number: 1L,
  }).unwrap()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let request_writer_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let response_reader_id = @core.EntityId::new(b"crs", 0xC7).unwrap()
  let request_hash = "RIHS01_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let response_hash = "RIHS01_bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  match
    node.register_service_client(
      service,
      request_writer_id,
      response_reader_id,
      request_type_hash=request_hash,
      response_type_hash=response_hash,
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_eq(node.local_endpoints().length(), 2)
  assert_eq(node.local_endpoints()[0].topic_name(), "rq/add_two_intsRequest")
  assert_eq(node.local_endpoints()[0].kind(), Publication)
  assert_eq(node.local_endpoints()[1].topic_name(), "rr/add_two_intsReply")
  assert_eq(node.local_endpoints()[1].kind(), Subscription)
  let request_qos = node.local_endpoints()[0].qos().unwrap()
  assert_eq(request_qos.reliability(), @rtps_discovery.RELIABILITY_RELIABLE)
  assert_eq(node.local_endpoints()[0].type_hash(), Ok(Some(request_hash)))
  assert_eq(node.local_endpoints()[1].type_hash(), Ok(Some(response_hash)))
  let info = node.participant_entities_info("/demo", "client").unwrap()
  assert_eq(info.node_entities_info_seq()[0].writer_gid_seq().length(), 1)
  assert_eq(info.node_entities_info_seq()[0].reader_gid_seq().length(), 1)
  let server_request_reader_id = @core.EntityId::new(b"srq", 0xC7).unwrap()
  let server_response_writer_id = @core.EntityId::new(b"srs", 0xC2).unwrap()
  let server_request_hash = "RIHS01_cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
  match
    node.register_service_server(
      service,
      server_request_reader_id,
      server_response_writer_id,
      request_type_hash=server_request_hash,
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_eq(node.local_endpoints().length(), 4)
  assert_eq(node.local_endpoints()[2].kind(), Subscription)
  assert_eq(
    node.local_endpoints()[2].type_hash(),
    Ok(Some(server_request_hash)),
  )
  assert_eq(node.local_endpoints()[3].kind(), Publication)
  assert_eq(node.local_endpoints()[3].type_hash(), Ok(None))
  node.close()
}

///|
async test "ROS participants discover service endpoints before request reply" {
  let client_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let server_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let participant_id = @core.EntityId::new(b"prt", 0xC1).unwrap()
  let spdp_reader = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let spdp_writer = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let client_discovery_socket = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer client_discovery_socket.close()
  let server_discovery_socket = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer server_discovery_socket.close()
  let client_user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer client_user_socket.close()
  let server_user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_user_socket.close()
  let client_discovery_locator = client_discovery_socket
    .local_unicast_locator()
    .unwrap()
  let server_discovery_locator = server_discovery_socket
    .local_unicast_locator()
    .unwrap()
  let client_data = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(client_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    0,
  )
  let server_data = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(server_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    0,
  )
  client_data.add_metatraffic_unicast(client_discovery_locator)
  server_data.add_metatraffic_unicast(server_discovery_locator)
  let client_session = @discovery.DiscoverySession::new({
    socket: client_discovery_socket,
    participant: client_data,
    reader_id: spdp_reader,
    writer_id: spdp_writer,
    destination: @wire.udp_ipv4_addr(
      0x7F000001U,
      server_discovery_locator.port().reinterpret_as_int(),
    ),
    first_sequence_number: 1L,
  }).unwrap()
  let server_session = @discovery.DiscoverySession::new({
    socket: server_discovery_socket,
    participant: server_data,
    reader_id: spdp_reader,
    writer_id: spdp_writer,
    destination: @wire.udp_ipv4_addr(
      0x7F000001U,
      client_discovery_locator.port().reinterpret_as_int(),
    ),
    first_sequence_number: 1L,
  }).unwrap()
  let client = RosParticipant::from_discovery_session(
    client_session, client_user_socket,
  ).unwrap()
  let server = RosParticipant::from_discovery_session(
    server_session, server_user_socket,
  ).unwrap()
  let client_request_id = @core.EntityId::new(b"crq", 0xC2).unwrap()
  let client_response_id = @core.EntityId::new(b"crs", 0xC7).unwrap()
  let server_request_id = @core.EntityId::new(b"srq", 0xC7).unwrap()
  let server_response_id = @core.EntityId::new(b"srs", 0xC2).unwrap()
  client
  .register_service_client(service, client_request_id, client_response_id)
  .unwrap()
  server
  .register_service_server(service, server_request_id, server_response_id)
  .unwrap()
  client.announce_spdp_once().unwrap()
  server.announce_spdp_once().unwrap()
  ignore(test_receive(() => client.receive_discovery_once()).unwrap())
  ignore(test_receive(() => server.receive_discovery_once()).unwrap())
  for _ in 0..<2 {
    ignore(test_receive(() => client.receive_discovery_once()).unwrap())
    ignore(test_receive(() => server.receive_discovery_once()).unwrap())
  }
  assert_eq(client.graph().publications().length(), 1)
  assert_eq(client.graph().subscriptions().length(), 1)
  assert_eq(server.graph().publications().length(), 1)
  assert_eq(server.graph().subscriptions().length(), 1)
  let client_request_publication = server.graph().publications()[0]
  let client_response_subscription = server.graph().subscriptions()[0]
  let server_request_subscription = client.graph().subscriptions()[0]
  let server_response_publication = client.graph().publications()[0]
  let (client_discovery, client_socket) = match client.into_parts() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (server_discovery, server_socket) = match server.into_parts() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  client_discovery.close()
  server_discovery.close()
  let client_facade = DdsServiceClient::new({
    service,
    request_socket: client_socket,
    response_socket: client_socket,
    guid_prefix: client_prefix,
    vendor_id: @core.VendorId::new(1, 15),
    request_writer_id: client_request_id,
    request_subscription: server_request_subscription,
    response_reader_id: client_response_id,
    response_publication: server_response_publication,
    first_request_sequence_number: 1L,
  }).unwrap()
  let server_facade = DdsServiceServer::new({
    service,
    request_socket: server_socket,
    response_socket: server_socket,
    guid_prefix: server_prefix,
    vendor_id: @core.VendorId::new(1, 15),
    request_reader_id: server_request_id,
    request_publication: client_request_publication,
    response_writer_id: server_response_id,
    response_subscription: client_response_subscription,
    first_response_sequence_number: 1L,
  }).unwrap()
  let service_type = test_add_two_ints_service_type()
  let typed_request = TestAddTwoIntsRequest::{ a: 1L, b: 2L, }
  let typed_response = TestAddTwoIntsResponse::{ sum: 3L, }
  let request_identity = client_facade
    .request(service_type.encode_request(typed_request).unwrap())
    .unwrap()
  let (message, source) = test_receive(() => receive_message(server_socket)).unwrap()
  server_facade.handle_message(message, source).unwrap()
  let (request, received_identity, _) = server_facade
    .take_request_for(service_type)
    .unwrap()
    .unwrap()
  assert_true(server_facade.take_request().unwrap() is None)
  assert_eq(request, typed_request)
  assert_eq(received_identity, request_identity)
  server_facade
  .respond_for(service_type, request_identity, typed_response)
  .unwrap()
  let (response, _) = test_receive(() => {
    client_facade.receive_response(request_identity)
  }).unwrap()
  assert_eq(service_type.decode_response(response).unwrap(), typed_response)
}

///|
async test "ROS participant automatically announces endpoints after SPDP" {
  let publisher_prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscriber_prefix = match
    @core.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant_id = match @core.EntityId::new(b"prt", 0xC1) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let spdp_reader = match
    @core.EntityId::new(
      b"\x00\x01\x00",
      @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let spdp_writer = match
    @core.EntityId::new(
      b"\x00\x01\x00",
      @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publisher_discovery = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer publisher_discovery.close()
  let subscriber_discovery = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer subscriber_discovery.close()
  let publisher_user = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer publisher_user.close()
  let subscriber_user = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer subscriber_user.close()
  let publisher_data = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(publisher_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    0,
  )
  let subscriber_data = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(subscriber_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    0,
  )
  let publisher_locator = match publisher_discovery.local_unicast_locator() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscriber_locator = match subscriber_discovery.local_unicast_locator() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  publisher_data.add_metatraffic_unicast(publisher_locator)
  subscriber_data.add_metatraffic_unicast(subscriber_locator)
  let publisher_session = match
    @discovery.DiscoverySession::new({
      socket: publisher_discovery,
      participant: publisher_data,
      reader_id: spdp_reader,
      writer_id: spdp_writer,
      destination: @wire.udp_ipv4_addr(
        0x7F000001U,
        subscriber_locator.port().reinterpret_as_int(),
      ),
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscriber_session = match
    @discovery.DiscoverySession::new({
      socket: subscriber_discovery,
      participant: subscriber_data,
      reader_id: spdp_reader,
      writer_id: spdp_writer,
      destination: @wire.udp_ipv4_addr(
        0x7F000001U,
        publisher_locator.port().reinterpret_as_int(),
      ),
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publisher = match
    RosParticipant::from_discovery_session(publisher_session, publisher_user) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscriber = match
    RosParticipant::from_discovery_session(subscriber_session, subscriber_user) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match publisher.set_ros_node_identity("/demo", "talker") {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @core.EntityId::new(b"pub", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let topic = match
    @ros_types.RosTopic::from_name("/chatter", "std_msgs", "msg", "String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match
    publisher.register_topic_endpoint(
      topic,
      Publication,
      writer_id,
      @rtps_discovery.SedpQos::default(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let graph_publication_id = match @core.EntityId::new(b"gph", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let graph_subscription_id = match @core.EntityId::new(b"gph", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match
    subscriber.register_ros_discovery_info(
      graph_publication_id, graph_subscription_id,
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let info = match publisher.participant_entities_info("/demo", "talker") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match publisher.announce_spdp_once() {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match subscriber.announce_spdp_once() {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match test_receive(() => publisher.receive_discovery_once()) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match test_receive(() => subscriber.receive_discovery_once()) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  for _ in 0..<2 {
    match test_receive(() => publisher.receive_discovery_once()) {
      Ok(_) => ()
      Err(message) => fail(message.to_string())
    }
  }
  assert_eq(publisher.graph().publication_count(), 1)
  assert_eq(publisher.graph().subscription_count(), 1)
  assert_eq(publisher.ros_discovery_publisher_count(), 0)
  assert_eq(publisher.ros_discovery_subscription_count(), 0)
  match
    publisher.register_ros_discovery_info(
      graph_publication_id, graph_subscription_id,
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  for _ in 0..<3 {
    match test_receive(() => subscriber.receive_discovery_once()) {
      Ok(_) => ()
      Err(message) => fail(message.to_string())
    }
  }
  assert_eq(subscriber.graph().participant_count(), 1)
  assert_eq(subscriber.graph().publication_count(), 2)
  assert_eq(publisher.ros_discovery_publisher_count(), 1)
  assert_eq(publisher.ros_discovery_subscription_count(), 1)
  assert_eq(subscriber.ros_discovery_publisher_count(), 1)
  assert_eq(subscriber.ros_discovery_subscription_count(), 1)
  let (decoded, _) = match
    test_receive(() => subscriber.receive_ros_discovery_info(timeout_ms=1000)) {
    Ok(Some(value)) => value
    Ok(None) => fail("no ros_discovery_info sample was received")
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.to_cdr_bytes().unwrap(), info.to_cdr_bytes().unwrap())
  assert_eq(subscriber.graph().ros_participant_count(), 1)
  let late_writer_id = @core.EntityId::new(b"lat", 0xC2).unwrap()
  let late_topic = @ros_types.RosTopic::from_name(
    "/late_topic", "std_msgs", "msg", "String",
  ).unwrap()
  publisher
  .register_topic_endpoint(
    late_topic,
    Publication,
    late_writer_id,
    @rtps_discovery.SedpQos::default(),
  )
  .unwrap()
  match test_receive(() => subscriber.receive_discovery_once()) {
    Ok((_, Publication(publication))) =>
      assert_eq(publication.topic_name(), "rt/late_topic")
    Ok(_) => fail("expected the late SEDP publication")
    Err(message) => fail(message.to_string())
  }
  let refreshed_info = match
    publisher.participant_entities_info("/demo", "talker") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(
    refreshed_info.node_entities_info_seq()[0].writer_gid_seq().length(),
    2,
  )
  let (decoded_refreshed, _) = match
    test_receive(() => subscriber.receive_ros_discovery_info(timeout_ms=1000)) {
    Ok(Some(value)) => value
    Ok(None) => fail("no refreshed ros_discovery_info sample was received")
    Err(message) => fail(message.to_string())
  }
  assert_eq(
    decoded_refreshed.node_entities_info_seq()[0].writer_gid_seq().length(),
    2,
  )
  publisher
  .unregister_endpoint(
    @core.Guid::new(
      publisher.participant().participant_guid().prefix(),
      late_writer_id,
    ),
  )
  .unwrap()
  let (decoded_removed, _) = match
    test_receive(() => subscriber.receive_ros_discovery_info(timeout_ms=1000)) {
    Ok(Some(value)) => value
    Ok(None) =>
      fail("no removed-endpoint ros_discovery_info sample was received")
    Err(message) => fail(message.to_string())
  }
  assert_eq(
    decoded_removed.node_entities_info_seq()[0].writer_gid_seq().length(),
    1,
  )
  publisher.close()
  subscriber.close()
}

///|
async test "concurrent participant graph mutations and dispatch stay consistent" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let participant = @rtps_discovery.new_ddsi_participant({
    guid_prefix: local_prefix,
    vendor_id: @core.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let node = RosParticipant::from_sockets({
    discovery_socket,
    user_socket,
    participant,
    domain_id: 0,
    first_sequence_number: 1L,
  }).unwrap()
  defer node.close()
  defer discovery_socket.close()
  defer user_socket.close()
  node
  .register_ros_discovery_info(
    @core.EntityId::new(b"gph", 0xC2).unwrap(),
    @core.EntityId::new(b"gph", 0xC7).unwrap(),
  )
  .unwrap()
  node.set_ros_node_identity("/stress", "talker").unwrap()
  let remote_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote_receiver.close()
  let remote_subscription = @ros_types.ros_discovery_info_to_sedp(
    Subscription,
    @core.Guid::new(remote_prefix, @core.EntityId::new(b"sub", 0xC7).unwrap()),
  ).unwrap()
  remote_subscription.add_unicast_locator(
    remote_receiver.local_unicast_locator().unwrap(),
  )
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let vendor_id = @core.VendorId::new(1, 15)
  let discovery_destination = discovery_socket.local_addr()
  let subscription_reader_id = @rtps_discovery.SedpEndpointKind::Subscription.builtin_reader_id()
  let subscription_writer_id = @rtps_discovery.SedpEndpointKind::Subscription.builtin_writer_id()
  let event_count = 24
  for index in 0..<event_count {
    let sequence = (index + 1).to_int64()
    let data = if index % 2 == 0 {
      remote_subscription
      .to_data_submessage(
        subscription_reader_id,
        subscription_writer_id,
        sequence,
        vendor_id~,
      )
      .unwrap()
    } else {
      @core.DataSubmessage::new(
        subscription_reader_id, subscription_writer_id, sequence, b"",
      )
      .with_key(remote_subscription.endpoint_guid().to_bytes())
      .with_status_info(@core.STATUS_INFO_DISPOSED)
    }
    send_data(sender, data, remote_prefix, vendor_id, discovery_destination).unwrap()
  }
  let user_sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_sender.close()
  let noise_reader_id = @core.EntityId::new(b"noi", 0x04).unwrap()
  let noise_writer_id = @core.EntityId::new(b"noi", 0x03).unwrap()
  let noise_message = @core.DataSubmessage::new(
    noise_reader_id, noise_writer_id, 1L, b"noise",
  ).to_message(remote_prefix, vendor_id)
  let user_message_count = 10
  for _ in 0..<user_message_count {
    send_message(user_sender, noise_message, user_socket.local_addr()).unwrap()
  }
  let info = node.participant_entities_info("/stress", "talker").unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/stress", "std_msgs", "msg", "String",
  ).unwrap()
  let mut received_user_messages = 0
  @async.with_timeout(8000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=false) <| () => {
        for _ in 0..<24 {
          @async.pause()
          ignore(node.publish_ros_discovery_info(info))
        }
      }
      group.spawn_bg(no_wait=false) <| () => {
        for _ in 0..<24 {
          @async.pause()
          node.send_ros_discovery_heartbeats().unwrap()
        }
      }
      group.spawn_bg(no_wait=false) <| () => {
        for _ in 0..<user_message_count {
          match node.receive_user_message() {
            Ok(_) => received_user_messages += 1
            Err(message) => fail(message.to_string())
          }
        }
      }
      group.spawn_bg(no_wait=false) <| () => {
        for _ in 0..<event_count {
          match node.receive_discovery_once() {
            Ok(_) => ()
            Err(message) => fail(message.to_string())
          }
        }
      }
      group.spawn_bg(no_wait=false) <| () => {
        for index in 0..<12 {
          let endpoint_id = @core.EntityId::new(
            Bytes::from_array([index.to_byte(), 1, 2]),
            0x03,
          ).unwrap()
          node
          .register_topic_endpoint(
            topic,
            Publication,
            endpoint_id,
            @rtps_discovery.SedpQos::default(),
          )
          .unwrap()
          node
          .unregister_endpoint(@core.Guid::new(local_prefix, endpoint_id))
          .unwrap()
        }
      }
    }
  })
  assert_eq(received_user_messages, user_message_count)
  assert_eq(node.ros_discovery_publisher_count(), 0)
  assert_eq(node.ros_discovery_subscription_count(), 0)
  assert_eq(node.local_endpoints().length(), 2)
}
