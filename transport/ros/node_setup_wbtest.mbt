///|
async test "create_ddsi_node creates a participant with node identity" {
  let failed = create_ddsi_node(
    String::repeat("x", 257),
    "node_setup_test",
    domain_id=200U,
    participant_id=100U,
    ip=0x7F000001U,
  )
  assert_true(failed is Err(_))
  let node = match
    create_ddsi_node(
      "/node_setup_test",
      "node_setup_test",
      domain_id=200U,
      participant_id=100U,
      ip=0x7F000001U,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let graph = node.graph()
  let mut found = false
  for info in graph.node_names() {
    if info.full_name() == "/node_setup_test/node_setup_test" {
      found = true
    }
  }
  assert_true(found)
  assert_eq(node.close(), Ok(()))
  assert_eq(node.close(), Ok(()))
  assert_eq(node.close(), Ok(()))
}

///|
async test "create_ddsi_node auto-allocates distinct participant IDs" {
  let first = match
    create_ddsi_node("/auto_test", "first", domain_id=210U, ip=0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let second = match
    create_ddsi_node("/auto_test", "second", domain_id=210U, ip=0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(first.close(), Ok(()))
  assert_eq(second.close(), Ok(()))
}

///|
async test "create_ddsi_node rejects conflicting explicit participant IDs" {
  let explicit = match
    create_ddsi_node(
      "/auto_test",
      "explicit",
      domain_id=210U,
      participant_id=0U,
      ip=0x7F000001U,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let conflict = create_ddsi_node(
    "/auto_test",
    "conflict",
    domain_id=210U,
    participant_id=0U,
    ip=0x7F000001U,
  )
  assert_true(conflict is Err(_))
  let auto = match
    create_ddsi_node("/auto_test", "auto", domain_id=210U, ip=0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(auto.close(), Ok(()))
  assert_eq(explicit.close(), Ok(()))
}

///|
async test "create_ddsi_node repeated create and close releases participant ports" {
  for _ in 0..<4 {
    let node = match
      create_ddsi_node("/auto_test", "repeat", domain_id=211U, ip=0x7F000001U) {
      Ok(value) => value
      Err(message) => fail(message.to_string())
    }
    assert_eq(node.close(), Ok(()))
  }
}

///|
async test "create_ddsi_node rejects an out-of-range domain" {
  let result = create_ddsi_node(
    "/auto_test",
    "domain",
    domain_id=233U,
    ip=0x7F000001U,
  )
  match result {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(node) => {
      ignore(node.close())
      fail("expected an out-of-range domain to be rejected")
    }
  }
}

///|
async test "RosNode::new creates a node with default DDS settings" {
  let node = match RosNode::new("/default_test", "node") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let graph = node.graph()
  let mut found = false
  for info in graph.node_names() {
    if info.full_name() == "/default_test/node" {
      found = true
    }
  }
  assert_true(found)
  assert_eq(node.close(), Ok(()))
  assert_eq(node.close(), Ok(()))
}
