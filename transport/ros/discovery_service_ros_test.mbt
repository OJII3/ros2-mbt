///|
async test "ROS participant ingests ros_discovery_info samples" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant_id = match @core.EntityId::new(b"abc", 0xC1) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    0,
  )
  let spdp_reader = match @core.EntityId::new(b"rdr", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let spdp_writer = match @core.EntityId::new(b"wrt", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let receiver_address = receiver.local_addr()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let session = match
    @discovery.DiscoverySession::new({
      socket: receiver,
      participant,
      reader_id: spdp_reader,
      writer_id: spdp_writer,
      destination: receiver_address,
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let ros_participant = match
    @ros.RosParticipant::from_discovery_session(session, user_socket) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let gid = @ros_types.Gid::new(b"0123456789abcdef")
  let info = @ros_types.ParticipantEntitiesInfo::new(gid)
  let node = @ros_types.NodeEntitiesInfo::new("/demo", "talker")
  info.add_node(node)
  match
    @ros.send_ros_discovery_info(
      sender,
      info,
      prefix,
      @core.VendorId::new(1, 15),
      spdp_reader,
      spdp_writer,
      1L,
      receiver_address,
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (source, decoded) = match
    test_receive(() => ros_participant.receive_ros_discovery_info_from(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  assert_eq(decoded.to_cdr_bytes().unwrap(), info.to_cdr_bytes().unwrap())
  assert_eq(ros_participant.graph().ros_participant_count(), 1)
  ros_participant.close()
  sender.close()
}

///|
async test "reliable ros_discovery_info reaches a discovered reader" {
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
  let publisher_id = match @core.EntityId::new(b"pub", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscriber_id = match @core.EntityId::new(b"sub", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publisher_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer publisher_socket.close()
  let subscriber_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer subscriber_socket.close()
  let publisher_locator = match
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      publisher_socket.local_addr().port.to_uint(),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscriber_locator = match
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      subscriber_socket.local_addr().port.to_uint(),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publication = match
    @ros_types.ros_discovery_info_to_sedp(
      Publication,
      @core.Guid::new(publisher_prefix, publisher_id),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscription = match
    @ros_types.ros_discovery_info_to_sedp(
      Subscription,
      @core.Guid::new(subscriber_prefix, subscriber_id),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  publication.add_unicast_locator(publisher_locator)
  subscription.add_unicast_locator(subscriber_locator)
  let service_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer service_socket.close()
  let service_address = service_socket.local_addr()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let service_participant_id = match @core.EntityId::new(b"gph", 0xC1) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let service_participant = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(subscriber_prefix, service_participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    0,
  )
  let service_reader_id = match
    @core.EntityId::new(
      b"\x00\x01\x00",
      @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let service_writer_id = match
    @core.EntityId::new(
      b"\x00\x01\x00",
      @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let service_session = match
    @discovery.DiscoverySession::new({
      socket: service_socket,
      participant: service_participant,
      reader_id: service_reader_id,
      writer_id: service_writer_id,
      destination: service_address,
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let ros_participant = match
    @ros.RosParticipant::from_discovery_session(service_session, user_socket) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader_config = match
    @discovery.wire_reader_session_config_for_publication(
      subscriber_socket,
      subscriber_prefix,
      @core.VendorId::new(1, 15),
      subscriber_id,
      publication,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader = match @wire.ReliableDataReaderSession::new(reader_config) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_config = match
    @discovery.wire_writer_config_for_subscription(
      publisher_socket,
      publisher_prefix,
      @core.VendorId::new(1, 15),
      publisher_id,
      subscription,
      1L,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer = match @wire.ReliableDataWriter::new(writer_config) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let gid = @ros_types.Gid::new(b"0123456789abcdef")
  let info = @ros_types.ParticipantEntitiesInfo::new(gid)
  let node = @ros_types.NodeEntitiesInfo::new("/demo", "talker")
  let writer_gid = @ros_types.gid_from_guid(
    @core.Guid::new(publisher_prefix, publisher_id),
  ).unwrap()
  node.add_writer_gid(writer_gid)
  info.add_node(node)
  match writer.write(info.to_cdr_bytes().unwrap()) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match writer.send_heartbeat() {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (source, decoded) = match
    test_receive(() => {
      ros_participant.receive_ros_discovery_info_reliable(reader)
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (heartbeat, _) = match test_receive(() => reader.receive_heartbeat()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (acknack, _) = match test_receive(() => writer.receive_acknack()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.to_cdr_bytes().unwrap(), info.to_cdr_bytes().unwrap())
  assert_eq(decoded.node_entities_info_seq().length(), 1)
  assert_eq(heartbeat.last_sequence_number(), 1L)
  assert_eq(acknack.bitmap_base(), 2L)
  assert_eq(acknack.num_bits(), 0U)
  assert_eq(acknack.bitmap(), [])
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  assert_eq(ros_participant.graph().ros_participant_count(), 1)
  ros_participant.close()
}
