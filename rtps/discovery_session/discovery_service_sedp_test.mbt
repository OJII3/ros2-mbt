///|
async test "discovery service announces SEDP endpoints to a participant" {
  let local_prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let remote_prefix = match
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
  let locator = match
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      receiver.local_addr().port.to_uint(),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  remote_participant.add_metatraffic_unicast(locator)
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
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
  let session = match
    @discovery.DiscoverySession::new({
      socket: sender,
      participant: local_participant,
      reader_id,
      writer_id,
      destination: receiver.local_addr(),
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let service = @discovery.DiscoveryService::new(session)
  let endpoint_id = match @core.EntityId::new(b"def", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let endpoint = match
    @participant_discovery.SedpEndpointData::new(
      Publication,
      @core.Guid::new(local_prefix, endpoint_id),
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  service.announce_sedp_once(endpoint, remote_participant).unwrap()
  let (decoded, source) = match
    test_receive(() => receive_sedp(receiver, Publication)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.topic_name(), "rt/chatter")
  assert_eq(decoded.type_name(), "std_msgs::msg::dds_::String_")
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  let (heartbeat, _) = match test_receive(() => receive_heartbeat(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(heartbeat.last_sequence_number(), 1L)
  assert_eq(service.next_sedp_sequence_number(Publication), 2L)
  assert_eq(service.next_sedp_sequence_number(Subscription), 1L)
  service.close()
  receiver.close()
}

///|
async test "discovery service announces SEDP to all discovered participants" {
  let local_prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let remote_prefix = match
    @core.GuidPrefix::from_array([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let second_remote_prefix = match
    @core.GuidPrefix::from_array([
      10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120,
    ]) {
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
  let second_remote_participant = @participant_discovery.SpdpParticipantData::new(
    @core.Guid::new(second_remote_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @participant_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_DETECTOR,
  )
  let service_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer service_socket.close()
  let remote_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote_receiver.close()
  let second_remote_receiver = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  defer second_remote_receiver.close()
  let remote_locator = match
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      remote_receiver.local_addr().port.to_uint(),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  remote_participant.add_metatraffic_unicast(remote_locator)
  let second_remote_locator = match
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      second_remote_receiver.local_addr().port.to_uint(),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  second_remote_participant.add_metatraffic_unicast(second_remote_locator)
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
  let session = match
    @discovery.DiscoverySession::new({
      socket: service_socket,
      participant: local_participant,
      reader_id,
      writer_id,
      destination: remote_receiver.local_addr(),
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let service = @discovery.DiscoveryService::new(session)
  send_spdp(
    remote_receiver,
    remote_participant,
    reader_id,
    writer_id,
    1L,
    service_socket.local_addr(),
  ).unwrap()
  match test_receive(() => service.receive_once()) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  send_spdp(
    second_remote_receiver,
    second_remote_participant,
    reader_id,
    writer_id,
    1L,
    service_socket.local_addr(),
  ).unwrap()
  match test_receive(() => service.receive_once()) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let endpoint_id = match @core.EntityId::new(b"def", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let endpoint = match
    @participant_discovery.SedpEndpointData::new(
      Publication,
      @core.Guid::new(local_prefix, endpoint_id),
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match service.announce_sedp_n(endpoint, 1, 2) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (decoded_data, _) = match
    test_receive(() => receive_data(remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let decoded = match
    @participant_discovery.SedpEndpointData::from_data_submessage(
      Publication,
      decoded_data,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (first_heartbeat, _) = match
    test_receive(() => receive_heartbeat(remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (second_remote_decoded_data, _) = match
    test_receive(() => receive_data(second_remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let second_remote_decoded = match
    @participant_discovery.SedpEndpointData::from_data_submessage(
      Publication,
      second_remote_decoded_data,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (second_remote_first_heartbeat, _) = match
    test_receive(() => receive_heartbeat(second_remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (second_data, _) = match
    test_receive(() => receive_data(remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let second = match
    @participant_discovery.SedpEndpointData::from_data_submessage(
      Publication,
      second_data,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (second_heartbeat, _) = match
    test_receive(() => receive_heartbeat(remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (second_remote_second_data, _) = match
    test_receive(() => receive_data(second_remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let second_remote_second = match
    @participant_discovery.SedpEndpointData::from_data_submessage(
      Publication,
      second_remote_second_data,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (second_remote_second_heartbeat, _) = match
    test_receive(() => receive_heartbeat(second_remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.topic_name(), "rt/chatter")
  assert_eq(second.topic_name(), "rt/chatter")
  assert_eq(second_remote_decoded.topic_name(), "rt/chatter")
  assert_eq(second_remote_second.topic_name(), "rt/chatter")
  assert_eq(decoded_data.writer_sequence_number(), 1L)
  assert_eq(second_data.writer_sequence_number(), 2L)
  assert_eq(second_remote_decoded_data.writer_sequence_number(), 1L)
  assert_eq(second_remote_second_data.writer_sequence_number(), 2L)
  assert_eq(first_heartbeat.count(), 1U)
  assert_eq(second_heartbeat.count(), 2U)
  assert_eq(second_remote_first_heartbeat.count(), 1U)
  assert_eq(second_remote_second_heartbeat.count(), 2U)
  assert_eq(service.next_sedp_sequence_number(Publication), 3L)
  match service.dispose_sedp_to_all(endpoint) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (disposed_data, _) = match
    test_receive(() => receive_data(remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(disposed_data.writer_sequence_number(), 3L)
  assert_eq(
    disposed_data.serialized_payload(),
    endpoint.endpoint_guid().to_bytes(),
  )
  assert_eq(
    disposed_data.status_info(),
    Ok(Some(@core.STATUS_INFO_DISPOSED | @core.STATUS_INFO_UNREGISTERED)),
  )
  let (dispose_heartbeat, _) = match
    test_receive(() => receive_heartbeat(remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (second_disposed_data, _) = match
    test_receive(() => receive_data(second_remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(second_disposed_data.writer_sequence_number(), 3L)
  let (second_dispose_heartbeat, _) = match
    test_receive(() => receive_heartbeat(second_remote_receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(dispose_heartbeat.count(), 3U)
  assert_eq(second_dispose_heartbeat.count(), 3U)
  assert_eq(service.next_sedp_sequence_number(Publication), 4L)
  service.close()
  remote_receiver.close()
  second_remote_receiver.close()
}

///|
