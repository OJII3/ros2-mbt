///|
async test "reliable ROS graph facade exchanges participant entities" {
  let prefix = match
    @rtps.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @rtps.EntityId::new(b"pub", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader_id = match @rtps.EntityId::new(b"sub", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let receiver_locator = match receiver.local_unicast_locator() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let sender_locator = match sender.local_unicast_locator() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publication = match
    @ros_types.ros_discovery_info_to_sedp(
      Publication,
      @rtps.Guid::new(prefix, writer_id),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  publication.add_unicast_locator(sender_locator)
  let subscription = match
    @ros_types.ros_discovery_info_to_sedp(
      Subscription,
      @rtps.Guid::new(prefix, reader_id),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  subscription.add_unicast_locator(receiver_locator)
  let publisher = match
    @ros.ReliableRosDiscoveryPublisher::new_for_subscription({
      socket: sender,
      guid_prefix: prefix,
      vendor_id: @rtps.VendorId::new(1, 15),
      writer_id,
      subscription,
      first_sequence_number: 1L,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscriber = match
    @ros.ReliableRosDiscoverySubscription::new_for_publication({
      socket: receiver,
      guid_prefix: prefix,
      vendor_id: @rtps.VendorId::new(1, 15),
      reader_id,
      publication,
    }) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let gid = match @ros_types.Gid::new(b"0123456789abcdef") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let info = @ros_types.ParticipantEntitiesInfo::new(gid)
  let node = match @ros_types.NodeEntitiesInfo::new("/demo", "talker") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  node.add_writer_gid(
    @ros_types.gid_from_guid(@rtps.Guid::new(prefix, writer_id)).unwrap(),
  )
  info.add_node(node)
  match publisher.announce_once(info) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (decoded, source) = match test_receive(() => subscriber.receive()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (heartbeat, _) = match
    test_receive(() => subscriber.receive_heartbeat()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let (acknack, _) = match test_receive(() => publisher.receive_acknack()) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.to_cdr_bytes(), info.to_cdr_bytes())
  assert_eq(decoded.node_entities_info_seq().length(), 1)
  assert_eq(heartbeat.last_sequence_number(), 1L)
  assert_eq(acknack.bitmap_base(), 2L)
  assert_eq(acknack.num_bits(), 0U)
  assert_eq(acknack.bitmap(), [])
  assert_eq(publisher.history_length(), 0)
  assert_eq(subscriber.sample_count(), 1)
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
}

///|
test "ROS graph endpoint validation requires reliable matching SEDP data" {
  let prefix = match
    @rtps.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @rtps.EntityId::new(b"pub", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let endpoint = match
    @rtps.SedpEndpointData::new(
      Publication,
      @rtps.Guid::new(prefix, writer_id),
      @ros_types.ROS_DISCOVERY_INFO_TOPIC_NAME,
      @ros_types.ROS_DISCOVERY_INFO_TYPE_NAME,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  endpoint.add_parameter(
    @rtps.qos_reliability(@rtps.RELIABILITY_BEST_EFFORT, 0, 0),
  )
  assert_true(
    @ros_types.validate_ros_discovery_info_endpoint(endpoint, Publication)
    is Err(_),
  )
}
