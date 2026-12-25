///|
fn action_server_payload_request_message(
  config : @rmw_dds.RosServiceServerConfig,
  remote_prefix : @rmw_dds.GuidPrefix,
  tag : Byte,
  sequence : Int64,
  client_id : UInt64,
  header_sequence : Int64,
  body : Bytes,
) -> @rmw_dds.Message {
  let header = @ros_types.RosServicePayloadHeader::new(
    client_id, header_sequence,
  )
  let payload = header.to_cdr_payload(body).unwrap()
  let writer_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x64, tag, 0x01]),
    0xC2,
  ).unwrap()
  @rmw_dds.DataSubmessage::new(
    config.request_reader_id(),
    writer_id,
    sequence,
    payload,
  ).to_message(remote_prefix, dispatch_test_vendor())
}

///|
async fn action_server_payload_send(
  server : RosActionServer,
  config : @rmw_dds.RosServiceServerConfig,
  remote_prefix : @rmw_dds.GuidPrefix,
  tag : Byte,
  sequence : Int64,
  client_id : UInt64,
  header_sequence : Int64,
  body : Bytes,
  source : @socket.Addr,
) -> Unit {
  let message = action_server_payload_request_message(
    config, remote_prefix, tag, sequence, client_id, header_sequence, body,
  )
  server.handle_message(message, source).unwrap()
}

///|
fn action_server_payload_server(
  action : @ros_types.RosAction,
  local_prefix : @rmw_dds.GuidPrefix,
  remote_prefix : @rmw_dds.GuidPrefix,
  socket : @rmw_dds.Udp,
) -> (
  RosActionServer,
  @rmw_dds.RosServiceServerConfig,
  @rmw_dds.RosServiceServerConfig,
  @rmw_dds.RosServiceServerConfig,
) {
  let send_goal_config = composite_server_config(
    action.send_goal_service(),
    local_prefix,
    remote_prefix,
    socket,
    1,
  )
  let get_result_config = composite_server_config(
    action.get_result_service(),
    local_prefix,
    remote_prefix,
    socket,
    2,
  )
  let cancel_goal_config = composite_server_config(
    action.cancel_goal_service(),
    local_prefix,
    remote_prefix,
    socket,
    3,
  )
  let send_goal_server = @rmw_dds.DdsServiceServer::new(
    send_goal_config,
    wire_format=CycloneDdsPayload,
  ).unwrap()
  let get_result_server = @rmw_dds.DdsServiceServer::new(
    get_result_config,
    wire_format=CycloneDdsPayload,
  ).unwrap()
  let cancel_goal_server = @rmw_dds.DdsServiceServer::new(
    cancel_goal_config,
    wire_format=CycloneDdsPayload,
  ).unwrap()
  let feedback_publisher = @rmw_dds.ReliableRosPublisher::new(
    @rmw_dds.ReliableRosPublisherConfig::new(
      topic=action.feedback_topic(),
      socket~,
      guid_prefix=local_prefix,
      vendor_id=dispatch_test_vendor(),
      writer_id=@rmw_dds.EntityId::new(Bytes::from_array([0x68, 1, 0x01]), 0xC2).unwrap(),
      first_sequence_number=1L,
    ),
  ).unwrap()
  let status_publisher = @rmw_dds.ReliableRosPublisher::new(
    @rmw_dds.ReliableRosPublisherConfig::new(
      topic=action.status_topic(),
      socket~,
      guid_prefix=local_prefix,
      vendor_id=dispatch_test_vendor(),
      writer_id=@rmw_dds.EntityId::new(Bytes::from_array([0x68, 2, 0x01]), 0xC2).unwrap(),
      first_sequence_number=1L,
    ),
  ).unwrap()
  let server = RosActionServer::new({
    action,
    send_goal_server,
    get_result_server,
    cancel_goal_server,
    feedback_publisher,
    status_publisher,
  }).unwrap()
  (server, send_goal_config, get_result_config, cancel_goal_config)
}

///|
async test "action server discards pending payload headers on malformed requests" {
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let server_socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer server_socket.close()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  let source = sender.local_addr()
  let action_type = test_action_type()
  let action = action_type.action()
  let (server, send_goal_config, get_result_config, cancel_goal_config) = action_server_payload_server(
    action, local_prefix, remote_prefix, server_socket,
  )
  let goal_id = Bytes::make(16, 1)
  let encoded_goal = action_type.encode_goal({ order: 6, }).unwrap()
  let valid_send_goal = ros_action_send_goal_request(goal_id, encoded_goal).unwrap()
  let malformed_send_goal = Bytes::from_array([0, 1, 0, 0])
  let malformed_goal_body = ros_action_send_goal_request(
    goal_id,
    Bytes::from_array([0, 1, 0, 0]),
  ).unwrap()
  let malformed_get_result = Bytes::from_array([0, 1, 0, 0])
  let malformed_cancel_goal = Bytes::from_array([0, 1, 0, 0])

  action_server_payload_send(
    server, send_goal_config, remote_prefix, 1, 1L, 1001UL, 101L, malformed_send_goal,
    source,
  )
  match server.take_send_goal_request_payload() {
    Err(_) => ()
    Ok(_) => fail("expected malformed SendGoal request to fail")
  }
  assert_eq(server.send_goal_server.pending_payload_header_count(), 0)

  action_server_payload_send(
    server, send_goal_config, remote_prefix, 1, 2L, 1002UL, 102L, malformed_goal_body,
    source,
  )
  match server.take_send_goal_request(action_type) {
    Err(_) => ()
    Ok(_) => fail("expected malformed typed goal to fail")
  }
  assert_eq(server.send_goal_server.pending_payload_header_count(), 0)

  action_server_payload_send(
    server, get_result_config, remote_prefix, 2, 3L, 1003UL, 103L, malformed_get_result,
    source,
  )
  match server.take_get_result_request(action_type) {
    Err(_) => ()
    Ok(_) => fail("expected malformed GetResult request to fail")
  }
  assert_eq(server.get_result_server.pending_payload_header_count(), 0)

  action_server_payload_send(
    server, cancel_goal_config, remote_prefix, 3, 4L, 1004UL, 104L, malformed_cancel_goal,
    source,
  )
  match server.take_cancel_goal_request() {
    Err(_) => ()
    Ok(_) => fail("expected malformed CancelGoal request to fail")
  }
  assert_eq(server.cancel_goal_server.pending_payload_header_count(), 0)

  action_server_payload_send(
    server, send_goal_config, remote_prefix, 1, 5L, 1005UL, 105L, valid_send_goal,
    source,
  )
  let (_, valid_identity) = match server.take_send_goal_request_payload() {
    Ok(Some(value)) => value
    Ok(None) => fail("expected retained SendGoal request")
    Err(_) => fail("expected valid SendGoal request to parse")
  }
  assert_eq(server.send_goal_server.pending_payload_header_count(), 1)
  for index in 0..<@rmw_dds.ROS_SERVICE_REQUEST_QUEUE_CAPACITY {
    action_server_payload_send(
      server,
      send_goal_config,
      remote_prefix,
      1,
      10L + index.to_int64(),
      2000UL + index.to_uint64(),
      200L + index.to_int64(),
      malformed_send_goal,
      source,
    )
    match server.take_send_goal_request_payload() {
      Err(_) => ()
      Ok(_) => fail("expected malformed SendGoal request to fail")
    }
  }
  assert_eq(server.send_goal_server.pending_payload_header_count(), 1)
  assert_true(
    server.send_goal_server.has_pending_payload_header(
      @rmw_dds.SampleIdentity::from_bytes(valid_identity.to_bytes()).unwrap(),
    ),
  )
  server.close().unwrap()
}
