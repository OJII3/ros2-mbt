///|
async test "RosNode::new_ddsi creates and closes a participant" {
  let failed = RosNode::new_ddsi(
    String::repeat("x", 257),
    "node_setup_test",
    domain_id=200U,
    participant_id=100U,
    ip=0x7F000001U,
  )
  assert_true(failed is Err(_))
  let node = match
    RosNode::new_ddsi(
      "/node_setup_test",
      "node_setup_test",
      domain_id=200U,
      participant_id=100U,
      ip=0x7F000001U,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant = node.middleware.participant().participant()
  assert_eq(participant.vendor_id(), @rmw_dds.VendorId::new(1, 15))
  let prefix = participant.participant_guid().prefix().as_bytes().to_array()
  assert_eq(prefix[0], 1)
  assert_eq(prefix[1], 15)
  assert_eq(
    node.middleware.participant().ros_node_namespace(),
    Some("/node_setup_test"),
  )
  assert_eq(
    node.middleware.participant().ros_node_name(),
    Some("node_setup_test"),
  )
  assert_true(node.middleware.participant().graph_publication_id() is Some(_))
  assert_true(node.middleware.participant().graph_subscription_id() is Some(_))
  node.dispose_and_close().unwrap()
}

///|
async test "RosNode::new_ddsi auto-allocates distinct participant IDs" {
  let first = match
    RosNode::new_ddsi("/auto_test", "first", domain_id=210U, ip=0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  defer first.close()
  let second = match
    RosNode::new_ddsi("/auto_test", "second", domain_id=210U, ip=0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  defer second.close()
  let first_port = first.middleware.participant().user_locator().port()
  let second_port = second.middleware.participant().user_locator().port()
  assert_true(first_port != second_port)
  first.dispose_and_close().unwrap()
  second.dispose_and_close().unwrap()
}

///|
async test "RosNode::new_ddsi preserves explicit participant IDs and auto skips them" {
  let explicit = match
    RosNode::new_ddsi(
      "/auto_test",
      "explicit",
      domain_id=210U,
      participant_id=0U,
      ip=0x7F000001U,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  defer explicit.close()
  let explicit_port = explicit.middleware.participant().user_locator().port()
  assert_eq(
    explicit_port,
    @rmw_dds.ddsi_user_unicast_port(210U, 0U).unwrap().reinterpret_as_uint(),
  )
  let conflict = RosNode::new_ddsi(
    "/auto_test",
    "conflict",
    domain_id=210U,
    participant_id=0U,
    ip=0x7F000001U,
  )
  assert_true(conflict is Err(error) && error.kind() == Io)
  let auto = match
    RosNode::new_ddsi("/auto_test", "auto", domain_id=210U, ip=0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  defer auto.close()
  let auto_port = auto.middleware.participant().user_locator().port()
  assert_true(auto_port != explicit_port)
  assert_eq(
    auto_port,
    @rmw_dds.ddsi_user_unicast_port(210U, 1U).unwrap().reinterpret_as_uint(),
  )
  auto.dispose_and_close().unwrap()
  explicit.dispose_and_close().unwrap()
}

///|
async test "RosNode::new_ddsi repeated create and close releases participant ports" {
  for _ in 0..<4 {
    let node = match
      RosNode::new_ddsi("/auto_test", "repeat", domain_id=210U, ip=0x7F000001U) {
      Ok(value) => value
      Err(message) => fail(message.to_string())
    }
    let user_port = node.middleware.participant().user_locator().port()
    let spdp_port = node.middleware
    .participant()
    .participant()
    .metatraffic_unicast_locators()[0].port()
    node.dispose_and_close().unwrap()
    let user_probe = @rmw_dds.Udp::bind(
      @rmw_dds.udp_ipv4_addr(0x7F000001U, user_port.reinterpret_as_int()),
    ).unwrap()
    user_probe.close()
    let spdp_probe = @rmw_dds.Udp::bind(
      @rmw_dds.udp_ipv4_addr(0x7F000001U, spdp_port.reinterpret_as_int()),
    ).unwrap()
    spdp_probe.close()
  }
}

///|
async test "RosParticipant::new_ddsi_auto rejects an out-of-range domain" {
  let guid_prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let result = @rmw_dds.RosParticipant::new_ddsi_auto(
    guid_prefix~,
    vendor_id=@rmw_dds.VendorId::new(1, 15),
    domain_id=233U,
    ip=0x7F000001U,
    lease_seconds=60,
    first_sequence_number=1L,
  )
  assert_true(result is Err(error) && error.kind() == InvalidArgument)
}

///|
async test "RosParticipant::new_ddsi_auto returns non-collision bind failures" {
  let guid_prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let result = @rmw_dds.RosParticipant::new_ddsi_auto(
    guid_prefix~,
    vendor_id=@rmw_dds.VendorId::new(1, 15),
    domain_id=0U,
    ip=0xC0000201U,
    lease_seconds=60,
    first_sequence_number=1L,
  )
  match result {
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_true(error.message().contains("could not bind UDP socket"))
      assert_false(error.message().contains("participant ID is available"))
    }
    Ok(participant) => {
      participant.close()
      fail("expected binding an unassigned IPv4 address to fail")
    }
  }
}
