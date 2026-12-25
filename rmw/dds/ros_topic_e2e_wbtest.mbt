///|
async test "ROS String topic flows through discovered best-effort endpoints" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @core.EntityId::new(b"pub", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader_id = match @core.EntityId::new(b"sub", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let topic = match
    @ros_types.RosTopic::from_name("/chatter", "std_msgs", "msg", "String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let best_effort_qos = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_BEST_EFFORT,
    @rtps_discovery.DURABILITY_VOLATILE,
    @rtps_discovery.HISTORY_KEEP_LAST,
    1,
  )
  let publication = match
    @dds_core.ros_topic_to_sedp(
      topic,
      Publication,
      @core.Guid::new(prefix, writer_id),
      qos=best_effort_qos,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscription = match
    @dds_core.ros_topic_to_sedp(
      topic,
      Subscription,
      @core.Guid::new(prefix, reader_id),
      qos=best_effort_qos,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let receiver_address = receiver.local_addr()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let sender_address = sender.local_addr()
  let receiver_locator = match
    @core.Locator::udp_v4(b"\x7F\x00\x00\x01", receiver_address.port.to_uint()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let sender_locator = match
    @core.Locator::udp_v4(b"\x7F\x00\x00\x01", sender_address.port.to_uint()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  subscription.add_unicast_locator(receiver_locator)
  publication.add_unicast_locator(sender_locator)
  let writer_config = match
    @discovery.wire_writer_config_for_subscription(
      sender,
      prefix,
      @core.VendorId::new(1, 15),
      writer_id,
      subscription,
      1L,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer = match @wire.DataWriter::new(writer_config) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader_config = match
    @discovery.wire_reader_config_for_publication(
      receiver, reader_id, publication,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader = @wire.DataReader::new(reader_config)
  let message = @ros_types.StringMessage::new("hello from MoonBit")
  match writer.write(message.to_cdr_bytes().unwrap()) {
    Ok(_) => ()
    Err(error) => fail(error.to_string())
  }
  let (data, source) = match test_receive(() => reader.receive()) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  let decoded = match
    @ros_types.StringMessage::from_cdr_bytes(data.serialized_payload()) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  assert_eq(decoded.data(), "hello from MoonBit")
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
}

///|
async test "two discovery services establish a ROS String data path" {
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
  let publisher_spdp = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer publisher_spdp.close()
  let subscriber_spdp = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer subscriber_spdp.close()
  let publisher_participant = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(publisher_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @rtps_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @rtps_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR |
    @rtps_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_ANNOUNCER |
    @rtps_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_DETECTOR |
    @rtps_discovery.BUILTIN_ENDPOINT_SUBSCRIPTIONS_ANNOUNCER |
    @rtps_discovery.BUILTIN_ENDPOINT_SUBSCRIPTIONS_DETECTOR,
  )
  let subscriber_participant = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(subscriber_prefix, participant_id),
    @core.VendorId::new(1, 15),
    0,
    60,
    0,
    @rtps_discovery.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER |
    @rtps_discovery.BUILTIN_ENDPOINT_PARTICIPANT_DETECTOR |
    @rtps_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_ANNOUNCER |
    @rtps_discovery.BUILTIN_ENDPOINT_PUBLICATIONS_DETECTOR |
    @rtps_discovery.BUILTIN_ENDPOINT_SUBSCRIPTIONS_ANNOUNCER |
    @rtps_discovery.BUILTIN_ENDPOINT_SUBSCRIPTIONS_DETECTOR,
  )
  let publisher_locator = match
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      publisher_spdp.local_addr().port.to_uint(),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscriber_locator = match
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      subscriber_spdp.local_addr().port.to_uint(),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  publisher_participant.add_metatraffic_unicast(publisher_locator)
  subscriber_participant.add_metatraffic_unicast(subscriber_locator)
  let publisher_session = match
    @discovery.DiscoverySession::new({
      socket: publisher_spdp,
      participant: publisher_participant,
      reader_id: spdp_reader,
      writer_id: spdp_writer,
      destination: subscriber_spdp.local_addr(),
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscriber_session = match
    @discovery.DiscoverySession::new({
      socket: subscriber_spdp,
      participant: subscriber_participant,
      reader_id: spdp_reader,
      writer_id: spdp_writer,
      destination: publisher_spdp.local_addr(),
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publisher_service = @discovery.DiscoveryService::new(publisher_session)
  let subscriber_service = @discovery.DiscoveryService::new(subscriber_session)
  match publisher_service.announce_once() {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match subscriber_service.announce_once() {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match test_receive(() => publisher_service.receive_once()) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match test_receive(() => subscriber_service.receive_once()) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let topic = match
    @ros_types.RosTopic::from_name("/chatter", "std_msgs", "msg", "String") {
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
  let best_effort_qos = @rtps_discovery.SedpQos::new(
    @rtps_discovery.RELIABILITY_BEST_EFFORT,
    @rtps_discovery.DURABILITY_VOLATILE,
    @rtps_discovery.HISTORY_KEEP_LAST,
    1,
  )
  let publication = match
    @dds_core.ros_topic_to_sedp(
      topic,
      Publication,
      @core.Guid::new(publisher_prefix, publisher_id),
      qos=best_effort_qos,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscription = match
    @dds_core.ros_topic_to_sedp(
      topic,
      Subscription,
      @core.Guid::new(subscriber_prefix, subscriber_id),
      qos=best_effort_qos,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publisher_user = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer publisher_user.close()
  let subscriber_user = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer subscriber_user.close()
  let publisher_user_locator = match
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      publisher_user.local_addr().port.to_uint(),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscriber_user_locator = match
    @core.Locator::udp_v4(
      b"\x7F\x00\x00\x01",
      subscriber_user.local_addr().port.to_uint(),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  publication.add_unicast_locator(publisher_user_locator)
  subscription.add_unicast_locator(subscriber_user_locator)
  match
    publisher_service.announce_sedp_once(publication, subscriber_participant) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match
    subscriber_service.announce_sedp_once(subscription, publisher_participant) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match test_receive(() => subscriber_service.receive_once()) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match test_receive(() => publisher_service.receive_once()) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let writer_config = match
    @discovery.wire_writer_config_for_subscription(
      publisher_user,
      publisher_prefix,
      @core.VendorId::new(1, 15),
      publisher_id,
      publisher_service.graph().subscriptions()[0],
      1L,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer = match @wire.DataWriter::new(writer_config) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader_config = match
    @discovery.wire_reader_config_for_publication(
      subscriber_user,
      subscriber_id,
      subscriber_service.graph().publications()[0],
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader = @wire.DataReader::new(reader_config)
  match
    writer.write(
      @ros_types.StringMessage::new("discovered hello").to_cdr_bytes().unwrap(),
    ) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (data, source) = match test_receive(() => reader.receive()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let message = match
    @ros_types.StringMessage::from_cdr_bytes(data.serialized_payload()) {
    Ok(value) => value
    Err(error) => fail(error.to_string())
  }
  assert_eq(message.data(), "discovered hello")
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  publisher_service.close()
  subscriber_service.close()
}
