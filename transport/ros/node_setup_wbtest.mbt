///|
async test "RosNode::new_ddsi creates a participant with node identity" {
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
  assert_eq(node.dispose_and_close(), Ok(()))
}

///|
async test "RosNode::new_ddsi auto-allocates distinct participant IDs" {
  let first = match
    RosNode::new_ddsi("/auto_test", "first", domain_id=210U, ip=0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let second = match
    RosNode::new_ddsi("/auto_test", "second", domain_id=210U, ip=0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(first.dispose_and_close(), Ok(()))
  assert_eq(second.dispose_and_close(), Ok(()))
}

///|
async test "RosNode::new_ddsi rejects conflicting explicit participant IDs" {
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
  let conflict = RosNode::new_ddsi(
    "/auto_test",
    "conflict",
    domain_id=210U,
    participant_id=0U,
    ip=0x7F000001U,
  )
  assert_true(conflict is Err(_))
  let auto = match
    RosNode::new_ddsi("/auto_test", "auto", domain_id=210U, ip=0x7F000001U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(auto.dispose_and_close(), Ok(()))
  assert_eq(explicit.dispose_and_close(), Ok(()))
}

///|
async test "RosNode::new_ddsi repeated create and close releases participant ports" {
  for _ in 0..<4 {
    let node = match
      RosNode::new_ddsi("/auto_test", "repeat", domain_id=211U, ip=0x7F000001U) {
      Ok(value) => value
      Err(message) => fail(message.to_string())
    }
    assert_eq(node.dispose_and_close(), Ok(()))
  }
}

///|
async test "RosNode::new_ddsi rejects an out-of-range domain" {
  let result = RosNode::new_ddsi(
    "/auto_test",
    "domain",
    domain_id=233U,
    ip=0x7F000001U,
  )
  match result {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(node) => {
      ignore(node.dispose_and_close())
      fail("expected an out-of-range domain to be rejected")
    }
  }
}
