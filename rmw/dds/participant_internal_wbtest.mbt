///|
const WBTEST_RECEIVE_TIMEOUT_MS : Int32 = 5_000

///|
async fn[T] wbtest_receive(receive : async () -> T) -> T {
  @async.with_timeout(WBTEST_RECEIVE_TIMEOUT_MS, receive)
}

///|
async fn wbtest_receive_message(
  socket : @wire.Udp,
) -> Result[(@core.Message, @socket.Addr), @errors.RosError] {
  @wire.receive_rtps_message(socket)
}

///|
async fn wbtest_send_data(
  socket : @wire.Udp,
  data : @core.DataSubmessage,
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  @wire.send_rtps_message(
    socket,
    data.to_message(guid_prefix, vendor_id),
    destination,
  )
}

///|
async fn wbtest_participant_history_sequences(
  socket : @wire.Udp,
) -> Array[Int64] {
  let sequences : Array[Int64] = []
  while sequences.length() < 2 {
    let (message, _) = @async.with_timeout(1000, async fn() {
      wbtest_receive_message(socket).unwrap()
    })
    for submessage in message.submessages() {
      if submessage.id() == Data {
        sequences.push(
          @core.DataSubmessage::from_submessage(submessage)
          .unwrap()
          .writer_sequence_number(),
        )
      }
    }
  }
  sequences
}

///|
async test "SPDP refresh reuses registered history and new or rediscovered peers receive all endpoints" {
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer discovery_socket.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let remote1_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote1_socket.close()
  let remote2_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote2_socket.close()
  let participant_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let participants : Array[@rtps_discovery.SpdpParticipantData] = []
  for id in 0..<3 {
    participants.push(
      @rtps_discovery.SpdpParticipantData::new(
        @core.Guid::new(
          @core.GuidPrefix::from_array([
            id.to_byte(),
            1,
            2,
            3,
            4,
            5,
            6,
            7,
            8,
            9,
            10,
            11,
          ]).unwrap(),
          participant_id,
        ),
        @core.VendorId::new(1, 15),
        0,
        60,
        0U,
        3U,
      ),
    )
  }
  participants[1].add_metatraffic_unicast(
    remote1_socket.local_unicast_locator().unwrap(),
  )
  participants[2].add_metatraffic_unicast(
    remote2_socket.local_unicast_locator().unwrap(),
  )
  let session = @discovery.DiscoverySession::new({
    socket: discovery_socket,
    participant: participants[0],
    reader_id,
    writer_id: participant_id,
    destination: remote1_socket.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let node = RosParticipant::from_discovery_session(session, user_socket).unwrap()
  defer node.close()
  for id in 1..<3 {
    node
    .register_endpoint(
      @rtps_discovery.SedpEndpointData::new(
        Publication,
        @core.Guid::new(
          participants[0].participant_guid().prefix(),
          @core.EntityId::new(Bytes::from_array([id.to_byte(), 0, 0]), 0x02).unwrap(),
        ),
        "rt/chatter",
        "std_msgs::msg::dds_::String_",
      ).unwrap(),
    )
    .unwrap()
  }
  assert_eq(node.discovery.next_sedp_sequence_number(Publication), 3L)
  for (peer_index, socket) in [(1, remote1_socket), (2, remote2_socket)] {
    let remote = participants[peer_index]
    wbtest_send_data(
      socket,
      remote.to_data_submessage(reader_id, participant_id, 1L),
      remote.participant_guid().prefix(),
      remote.vendor_id(),
      discovery_socket.local_addr(),
    ).unwrap()
    assert_true(
      wbtest_receive(() => node.receive_discovery_once()).unwrap().1
      is Participant(_),
    )
    assert_eq(wbtest_participant_history_sequences(socket), [1L, 2L])
    assert_eq(node.discovery.next_sedp_sequence_number(Publication), 3L)
  }
  let remote = participants[1]
  for sequence in 2..<12 {
    wbtest_send_data(
      remote1_socket,
      remote.to_data_submessage(reader_id, participant_id, sequence.to_int64()),
      remote.participant_guid().prefix(),
      remote.vendor_id(),
      discovery_socket.local_addr(),
    ).unwrap()
    assert_true(
      wbtest_receive(() => node.receive_discovery_once()).unwrap().1
      is Participant(_),
    )
    assert_eq(node.discovery.next_sedp_sequence_number(Publication), 3L)
  }
  wbtest_send_data(
    remote1_socket,
    remote.to_dispose_data_submessage(reader_id, participant_id, 12L),
    remote.participant_guid().prefix(),
    remote.vendor_id(),
    discovery_socket.local_addr(),
  ).unwrap()
  assert_true(
    wbtest_receive(() => node.receive_discovery_once()).unwrap().1
    is ParticipantRemoved(_),
  )
  wbtest_send_data(
    remote1_socket,
    remote.to_data_submessage(reader_id, participant_id, 13L),
    remote.participant_guid().prefix(),
    remote.vendor_id(),
    discovery_socket.local_addr(),
  ).unwrap()
  let received = match wbtest_receive(() => node.receive_discovery_once()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_true(received.1 is Participant(_))
  assert_eq(wbtest_participant_history_sequences(remote1_socket), [1L, 2L])
  assert_eq(node.discovery.next_sedp_sequence_number(Publication), 3L)
}

///|
async test "automatic ROS graph information cache follows endpoint changes" {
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
  node.set_ros_node_identity("/demo", "talker").unwrap()
  assert_true(node.ros_graph.latest_graph_info is Some(_))
  let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
  let topic = @ros_types.RosTopic::from_name(
    "/chatter", "std_msgs", "msg", "String",
  ).unwrap()
  node
  .register_topic_endpoint(
    topic,
    Publication,
    writer_id,
    @rtps_discovery.SedpQos::default(),
  )
  .unwrap()
  let cached = match node.ros_graph.latest_graph_info {
    Some(value) => value
    None => fail("automatic ROS graph information was not cached")
  }
  assert_eq(cached.node_entities_info_seq()[0].writer_gid_seq().length(), 1)
  node.unregister_endpoint(@core.Guid::new(prefix, writer_id)).unwrap()
  let cleared = match node.ros_graph.latest_graph_info {
    Some(value) => value
    None => fail("automatic ROS graph information was not refreshed")
  }
  assert_eq(cleared.node_entities_info_seq()[0].writer_gid_seq().length(), 0)
  node.close()
}

///|
async test "endpoint registration separates admission from send failures" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let data = @rtps_discovery.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @core.VendorId::new(1, 15),
    domain_id: 0U,
    participant_id: 0U,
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
    participant: data,
    domain_id: 0U,
    first_sequence_number: 1L,
  }).unwrap()
  let endpoint = @rtps_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(prefix, @core.EntityId::new(b"pub", 0x02).unwrap()),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  node.register_endpoint(endpoint).unwrap()
  assert_eq(node.local_endpoints().length(), 1)
  assert_eq(node.discovery.next_sedp_sequence_number(Publication), 2L)
  assert_true(node.register_endpoint(endpoint) is Err(_))
  assert_eq(node.local_endpoints().length(), 1)

  let remote_prefix = @core.GuidPrefix::from_array([
    1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let spdp_writer_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let spdp_reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let remote_sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote_sender.close()
  let remote = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, spdp_writer_id),
    data.vendor_id(),
    0U,
    60,
    0U,
    3U,
  )
  remote.add_metatraffic_unicast(remote_sender.local_unicast_locator().unwrap())
  wbtest_send_data(
    remote_sender,
    remote.to_data_submessage(spdp_reader_id, spdp_writer_id, 1L),
    remote_prefix,
    remote.vendor_id(),
    discovery_socket.local_addr(),
  ).unwrap()
  let received = match wbtest_receive(() => node.receive_discovery_once()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_true(received.1 is Participant(_))
  let second = @rtps_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(prefix, @core.EntityId::new(b"two", 0x02).unwrap()),
    "rt/second",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  assert_true(node.register_endpoint(second) is Ok(_))
  assert_eq(node.local_endpoints().length(), 2)
  assert_eq(node.discovery.next_sedp_sequence_number(Publication), 3L)
  discovery_socket.close()
  let third = @rtps_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(prefix, @core.EntityId::new(b"tri", 0x02).unwrap()),
    "rt/third",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  assert_true(node.register_endpoint(third) is Err(_))
  assert_eq(node.local_endpoints().length(), 2)
  assert_eq(node.discovery.next_sedp_sequence_number(Publication), 5L)
  assert_true(node.discovery.flush_outgoing() is Err(_))
  node.close()
}

///|
async test "SPDP metadata changes replay retained SEDP from graph state" {
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let remote_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote_socket.close()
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
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let local_participant = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    0,
  )
  let remote_participant = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    0,
  )
  remote_participant.add_metatraffic_unicast(
    remote_socket.local_unicast_locator().unwrap(),
  )
  let session = @discovery.DiscoverySession::new({
    socket: discovery_socket,
    participant: local_participant,
    reader_id,
    writer_id: participant_id,
    destination: remote_socket.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let node = RosParticipant::from_discovery_session(session, user_socket).unwrap()
  defer node.close()
  for id in 1..<3 {
    node
    .register_endpoint(
      @rtps_discovery.SedpEndpointData::new(
        Publication,
        @core.Guid::new(
          local_prefix,
          @core.EntityId::new(Bytes::from_array([id.to_byte(), 0, 0]), 0x02).unwrap(),
        ),
        "rt/chatter",
        "std_msgs::msg::dds_::String_",
      ).unwrap(),
    )
    .unwrap()
  }
  for sequence in 1L..<4L {
    let participant = if sequence == 1L {
      remote_participant
    } else {
      let changed = @rtps_discovery.SpdpParticipantData::new(
        remote_participant.participant_guid(),
        vendor_id,
        0,
        61,
        0,
        0,
      )
      changed.add_metatraffic_unicast(
        remote_socket.local_unicast_locator().unwrap(),
      )
      changed
    }
    wbtest_send_data(
      remote_socket,
      participant.to_data_submessage(reader_id, participant_id, sequence),
      remote_prefix,
      vendor_id,
      discovery_socket.local_addr(),
    ).unwrap()
    assert_true(
      wbtest_receive(() => node.receive_discovery_once()).unwrap().1
      is Participant(_),
    )
    match sequence {
      1L | 2L =>
        assert_eq(wbtest_participant_history_sequences(remote_socket), [1L, 2L])
      _ =>
        assert_true(
          @async.with_timeout_opt(150, async fn() {
            wbtest_participant_history_sequences(remote_socket)
          })
          is None,
        )
    }
  }
  assert_eq(node.graph().participant_count(), 1)
}

///|
async test "failed SPDP replay retries on identical metadata and then suppresses repeats" {
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer discovery_socket.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let remote_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote_socket.close()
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
  let reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let local_participant = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(local_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    0,
  )
  let remote_participant = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    0,
  )
  remote_participant.add_metatraffic_unicast(
    remote_socket.local_unicast_locator().unwrap(),
  )
  let session = @discovery.DiscoverySession::new({
    socket: discovery_socket,
    participant: local_participant,
    reader_id,
    writer_id: participant_id,
    destination: remote_socket.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let node = RosParticipant::from_discovery_session(session, user_socket).unwrap()
  defer node.close()
  for id in 1..<3 {
    node
    .register_endpoint(
      @rtps_discovery.SedpEndpointData::new(
        Publication,
        @core.Guid::new(
          local_prefix,
          @core.EntityId::new(Bytes::from_array([id.to_byte(), 0, 0]), 0x02).unwrap(),
        ),
        "rt/chatter",
        "std_msgs::msg::dds_::String_",
      ).unwrap(),
    )
    .unwrap()
  }
  node.discovery_state.fail_next_sedp_replay = true
  wbtest_send_data(
    remote_socket,
    remote_participant.to_data_submessage(reader_id, participant_id, 1L),
    remote_prefix,
    vendor_id,
    discovery_socket.local_addr(),
  ).unwrap()
  assert_true(wbtest_receive(() => node.receive_discovery_once()) is Err(_))
  assert_eq(node.graph().participant_count(), 1)
  wbtest_send_data(
    remote_socket,
    remote_participant.to_data_submessage(reader_id, participant_id, 2L),
    remote_prefix,
    vendor_id,
    discovery_socket.local_addr(),
  ).unwrap()
  assert_true(wbtest_receive(() => node.receive_discovery_once()) is Ok(_))
  assert_eq(wbtest_participant_history_sequences(remote_socket), [1L, 2L])
  wbtest_send_data(
    remote_socket,
    remote_participant.to_data_submessage(reader_id, participant_id, 3L),
    remote_prefix,
    vendor_id,
    discovery_socket.local_addr(),
  ).unwrap()
  assert_true(wbtest_receive(() => node.receive_discovery_once()) is Ok(_))
  assert_true(
    @async.with_timeout_opt(150, async fn() {
      wbtest_participant_history_sequences(remote_socket)
    })
    is None,
  )
}

///|
async test "endpoint rollback removes metadata when disposal fails" {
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
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let node = RosParticipant::from_sockets({
    discovery_socket,
    user_socket,
    participant,
    domain_id: 0,
    first_sequence_number: 1L,
  }).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let spdp_writer_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let spdp_reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let remote_sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote_sender.close()
  let remote = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(remote_prefix, spdp_writer_id),
    participant.vendor_id(),
    0U,
    60,
    0U,
    3U,
  )
  remote.add_metatraffic_unicast(remote_sender.local_unicast_locator().unwrap())
  wbtest_send_data(
    remote_sender,
    remote.to_data_submessage(spdp_reader_id, spdp_writer_id, 1L),
    remote_prefix,
    remote.vendor_id(),
    discovery_socket.local_addr(),
  ).unwrap()
  assert_true(
    wbtest_receive(() => node.receive_discovery_once()).unwrap().1
    is Participant(_),
  )
  node.set_ros_node_identity("/rollback", "talker").unwrap()
  let publication_id = @core.EntityId::new(b"gph", 0xC2).unwrap()
  let subscription_id = @core.EntityId::new(b"gph", 0xC7).unwrap()
  node.register_ros_discovery_info(publication_id, subscription_id).unwrap()
  assert_eq(node.local_endpoints().length(), 2)
  assert_true(node.ros_graph.graph_publication_id is Some(_))
  discovery_socket.close()
  node.rollback_endpoint_registration(@core.Guid::new(prefix, publication_id))
  assert_eq(node.local_endpoints().length(), 1)
  assert_eq(
    node.local_endpoints()[0].endpoint_guid(),
    @core.Guid::new(prefix, subscription_id),
  )
  assert_true(node.ros_graph.graph_publication_id is None)
  assert_true(node.ros_graph.latest_graph_info is Some(_))
  assert_true(node.discovery.flush_outgoing() is Err(_))
  node.close()
}
