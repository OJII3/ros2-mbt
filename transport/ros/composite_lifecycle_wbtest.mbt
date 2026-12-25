///|
fn composite_add_locator(endpoint : @rmw_dds.SedpEndpointData) -> Unit {
  endpoint.add_unicast_locator(
    @rmw_dds.Locator::udp_v4(b"\x7F\x00\x00\x01", 12345U).unwrap(),
  )
}

///|
fn composite_client_config(
  service : @ros_types.RosService,
  local_prefix : @rmw_dds.GuidPrefix,
  remote_prefix : @rmw_dds.GuidPrefix,
  socket : @rmw_dds.Udp,
  tag : Byte,
) -> @rmw_dds.RosServiceClientConfig {
  let request_writer_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x61, tag, 0x01]),
    0xC2,
  ).unwrap()
  let response_reader_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x61, tag, 0x02]),
    0xC7,
  ).unwrap()
  let remote_request_reader_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x62, tag, 0x01]),
    0xC7,
  ).unwrap()
  let remote_response_writer_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x62, tag, 0x02]),
    0xC2,
  ).unwrap()
  let request_subscription = @dds_core.ros_service_request_to_sedp(
    service,
    Subscription,
    @rmw_dds.Guid::new(remote_prefix, remote_request_reader_id),
    related_endpoint=@rmw_dds.Guid::new(
      remote_prefix, remote_response_writer_id,
    ),
  ).unwrap()
  composite_add_locator(request_subscription)
  let response_publication = @dds_core.ros_service_response_to_sedp(
    service,
    Publication,
    @rmw_dds.Guid::new(remote_prefix, remote_response_writer_id),
    related_endpoint=@rmw_dds.Guid::new(remote_prefix, remote_request_reader_id),
  ).unwrap()
  composite_add_locator(response_publication)
  @rmw_dds.RosServiceClientConfig::new(
    service~,
    request_socket=socket,
    response_socket=socket,
    guid_prefix=local_prefix,
    vendor_id=dispatch_test_vendor(),
    request_writer_id~,
    request_subscription~,
    response_reader_id~,
    response_publication~,
    first_request_sequence_number=1L,
  )
}

///|
fn composite_server_config(
  service : @ros_types.RosService,
  local_prefix : @rmw_dds.GuidPrefix,
  remote_prefix : @rmw_dds.GuidPrefix,
  socket : @rmw_dds.Udp,
  tag : Byte,
) -> @rmw_dds.RosServiceServerConfig {
  let request_reader_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x63, tag, 0x01]),
    0xC7,
  ).unwrap()
  let response_writer_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x63, tag, 0x02]),
    0xC2,
  ).unwrap()
  let remote_request_writer_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x64, tag, 0x01]),
    0xC2,
  ).unwrap()
  let remote_response_reader_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x64, tag, 0x02]),
    0xC7,
  ).unwrap()
  let request_publication = @dds_core.ros_service_request_to_sedp(
    service,
    Publication,
    @rmw_dds.Guid::new(remote_prefix, remote_request_writer_id),
    related_endpoint=@rmw_dds.Guid::new(
      remote_prefix, remote_response_reader_id,
    ),
  ).unwrap()
  composite_add_locator(request_publication)
  let response_subscription = @dds_core.ros_service_response_to_sedp(
    service,
    Subscription,
    @rmw_dds.Guid::new(remote_prefix, remote_response_reader_id),
    related_endpoint=@rmw_dds.Guid::new(remote_prefix, remote_request_writer_id),
  ).unwrap()
  composite_add_locator(response_subscription)
  @rmw_dds.RosServiceServerConfig::new(
    service~,
    request_socket=socket,
    response_socket=socket,
    guid_prefix=local_prefix,
    vendor_id=dispatch_test_vendor(),
    request_reader_id~,
    request_publication~,
    response_writer_id~,
    response_subscription~,
    first_response_sequence_number=1L,
  )
}

///|
fn composite_subscription_config(
  topic : @ros_types.RosTopic,
  local_prefix : @rmw_dds.GuidPrefix,
  remote_prefix : @rmw_dds.GuidPrefix,
  socket : @rmw_dds.Udp,
  tag : Byte,
) -> @rmw_dds.ReliableRosSubscriptionConfig {
  let publication = @dds_core.ros_topic_to_sedp(
    topic,
    Publication,
    @rmw_dds.Guid::new(
      remote_prefix,
      @rmw_dds.EntityId::new(Bytes::from_array([0x65, tag, 0x01]), 0xC2).unwrap(),
    ),
    qos=@rmw_dds.SedpQos::reliable(),
  ).unwrap()
  composite_add_locator(publication)
  @rmw_dds.ReliableRosSubscriptionConfig::new(
    topic~,
    socket~,
    guid_prefix=local_prefix,
    vendor_id=dispatch_test_vendor(),
    reader_id=@rmw_dds.EntityId::new(Bytes::from_array([0x66, tag, 0x01]), 0xC7).unwrap(),
    publication~,
  )
}

///|
fn composite_topic_subscription(
  topic : @ros_types.RosTopic,
  remote_prefix : @rmw_dds.GuidPrefix,
  tag : Byte,
) -> @rmw_dds.SedpEndpointData {
  let subscription = @dds_core.ros_topic_to_sedp(
    topic,
    Subscription,
    @rmw_dds.Guid::new(
      remote_prefix,
      @rmw_dds.EntityId::new(Bytes::from_array([0x67, tag, 0x01]), 0xC7).unwrap(),
    ),
    qos=@rmw_dds.SedpQos::reliable(),
  ).unwrap()
  composite_add_locator(subscription)
  subscription
}

///|
fn composite_action_client_parts(
  action : @ros_types.RosAction,
  local_prefix : @rmw_dds.GuidPrefix,
  remote_prefix : @rmw_dds.GuidPrefix,
  socket : @rmw_dds.Udp,
  dispatch : @rmw_dds.RosDispatchOwnership,
) -> RosActionClient {
  let send_goal_client = @rmw_dds.DdsServiceClient::new_with_dispatch(
    composite_client_config(
      action.send_goal_service(),
      local_prefix,
      remote_prefix,
      socket,
      1,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  let get_result_client = @rmw_dds.DdsServiceClient::new_with_dispatch(
    composite_client_config(
      action.get_result_service(),
      local_prefix,
      remote_prefix,
      socket,
      2,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  let cancel_goal_client = @rmw_dds.DdsServiceClient::new_with_dispatch(
    composite_client_config(
      action.cancel_goal_service(),
      local_prefix,
      remote_prefix,
      socket,
      3,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  let feedback_subscription = @rmw_dds.ReliableRosSubscription::new_with_dispatch(
    composite_subscription_config(
      action.feedback_topic(),
      local_prefix,
      remote_prefix,
      socket,
      1,
    ),
    dispatch,
  ).unwrap()
  let status_subscription = @rmw_dds.ReliableRosSubscription::new_with_dispatch(
    composite_subscription_config(
      action.status_topic(),
      local_prefix,
      remote_prefix,
      socket,
      2,
    ),
    dispatch,
  ).unwrap()
  RosActionClient::new({
    action,
    send_goal_client,
    get_result_client,
    cancel_goal_client,
    feedback_subscription,
    status_subscription,
  }).unwrap()
}

///|
fn composite_action_server_parts(
  action : @ros_types.RosAction,
  local_prefix : @rmw_dds.GuidPrefix,
  remote_prefix : @rmw_dds.GuidPrefix,
  socket : @rmw_dds.Udp,
  dispatcher : @rmw_dds.RosEndpointDispatcher,
) -> RosActionServer {
  let dispatch : @rmw_dds.RosDispatchOwnership = Dispatched(dispatcher, None)
  let send_goal_server = @rmw_dds.DdsServiceServer::new_with_dispatch(
    composite_server_config(
      action.send_goal_service(),
      local_prefix,
      remote_prefix,
      socket,
      1,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  let get_result_server = @rmw_dds.DdsServiceServer::new_with_dispatch(
    composite_server_config(
      action.get_result_service(),
      local_prefix,
      remote_prefix,
      socket,
      2,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  let cancel_goal_server = @rmw_dds.DdsServiceServer::new_with_dispatch(
    composite_server_config(
      action.cancel_goal_service(),
      local_prefix,
      remote_prefix,
      socket,
      3,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  let feedback_publisher = @rmw_dds.ReliableRosPublisher::new_with_dispatch(
    @rmw_dds.ReliableRosPublisherConfig::new(
      topic=action.feedback_topic(),
      socket~,
      guid_prefix=local_prefix,
      vendor_id=dispatch_test_vendor(),
      writer_id=@rmw_dds.EntityId::new(Bytes::from_array([0x68, 1, 0x01]), 0xC2).unwrap(),
      first_sequence_number=1L,
    ),
    Some(
      composite_topic_subscription(action.feedback_topic(), remote_prefix, 1),
    ),
    dispatcher,
    None,
  ).unwrap()
  let status_publisher = @rmw_dds.ReliableRosPublisher::new_with_dispatch(
    @rmw_dds.ReliableRosPublisherConfig::new(
      topic=action.status_topic(),
      socket~,
      guid_prefix=local_prefix,
      vendor_id=dispatch_test_vendor(),
      writer_id=@rmw_dds.EntityId::new(Bytes::from_array([0x68, 2, 0x01]), 0xC2).unwrap(),
      first_sequence_number=1L,
    ),
    Some(composite_topic_subscription(action.status_topic(), remote_prefix, 2)),
    dispatcher,
    None,
  ).unwrap()
  RosActionServer::new({
    action,
    send_goal_server,
    get_result_server,
    cancel_goal_server,
    feedback_publisher,
    status_publisher,
  }).unwrap()
}

///|
fn composite_parameter_client(
  local_prefix : @rmw_dds.GuidPrefix,
  remote_prefix : @rmw_dds.GuidPrefix,
  socket : @rmw_dds.Udp,
  dispatcher : @rmw_dds.RosEndpointDispatcher,
) -> RosParameterClient {
  let services = ros_parameter_services("/node").unwrap()
  let dispatch : @rmw_dds.RosDispatchOwnership = Dispatched(dispatcher, None)
  let get_client = @rmw_dds.DdsServiceClient::new_with_dispatch(
    composite_client_config(
      services.get.service,
      local_prefix,
      remote_prefix,
      socket,
      1,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  let get_parameter_types_client = @rmw_dds.DdsServiceClient::new_with_dispatch(
    composite_client_config(
      services.get_parameter_types.service,
      local_prefix,
      remote_prefix,
      socket,
      2,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  let set_client = @rmw_dds.DdsServiceClient::new_with_dispatch(
    composite_client_config(
      services.set.service,
      local_prefix,
      remote_prefix,
      socket,
      3,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  let set_atomically_client = @rmw_dds.DdsServiceClient::new_with_dispatch(
    composite_client_config(
      services.set_atomically.service,
      local_prefix,
      remote_prefix,
      socket,
      4,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  let list_client = @rmw_dds.DdsServiceClient::new_with_dispatch(
    composite_client_config(
      services.list.service,
      local_prefix,
      remote_prefix,
      socket,
      5,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  let describe_client = @rmw_dds.DdsServiceClient::new_with_dispatch(
    composite_client_config(
      services.describe.service,
      local_prefix,
      remote_prefix,
      socket,
      6,
    ),
    DdsRpcInline,
    dispatch,
  ).unwrap()
  RosParameterClient::new({
    get_client,
    get_parameter_types_client,
    set_client,
    set_atomically_client,
    list_client,
    describe_client,
  }).unwrap()
}

///|
async test "direct action client keeps queued receive mode after manual dispatch" {
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let source_socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let action = @ros_types.RosAction::from_name(
    "/composite_action", "test_pkg", "Test",
  ).unwrap()
  let feedback_config = composite_subscription_config(
    action.feedback_topic(),
    local_prefix,
    remote_prefix,
    socket,
    1,
  )
  let reader_id = feedback_config.reader_id()
  let writer_id = feedback_config.publication().endpoint_guid().entity_id()
  let feedback_subscription = @rmw_dds.ReliableRosSubscription::new_for_publication(
    feedback_config,
  ).unwrap()
  let client = RosActionClient::new({
    action,
    send_goal_client: @rmw_dds.DdsServiceClient::new(
      composite_client_config(
        action.send_goal_service(),
        local_prefix,
        remote_prefix,
        socket,
        1,
      ),
    ).unwrap(),
    get_result_client: @rmw_dds.DdsServiceClient::new(
      composite_client_config(
        action.get_result_service(),
        local_prefix,
        remote_prefix,
        socket,
        2,
      ),
    ).unwrap(),
    cancel_goal_client: @rmw_dds.DdsServiceClient::new(
      composite_client_config(
        action.cancel_goal_service(),
        local_prefix,
        remote_prefix,
        socket,
        3,
      ),
    ).unwrap(),
    feedback_subscription,
    status_subscription: @rmw_dds.ReliableRosSubscription::new_for_publication(
      composite_subscription_config(
        action.status_topic(),
        local_prefix,
        remote_prefix,
        socket,
        2,
      ),
    ).unwrap(),
  }).unwrap()
  let goal_id = Bytes::from_array([
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
  ])
  let payload1 = b"\x00\x01\x00\x00" + goal_id + b"first"
  let payload2 = b"\x00\x01\x00\x00" + goal_id + b"second"
  let message1 = @rmw_dds.DataSubmessage::new(
    reader_id, writer_id, 1L, payload1,
  ).to_message(remote_prefix, dispatch_test_vendor())
  let message2 = @rmw_dds.DataSubmessage::new(
    reader_id, writer_id, 2L, payload2,
  ).to_message(remote_prefix, dispatch_test_vendor())
  let source = source_socket.local_addr()
  client.handle_message(message1, source).unwrap()
  assert_false(client.is_dispatched())
  assert_eq(client.receive_feedback_payload(goal_id).unwrap(), payload1)

  let mut second : Result[Bytes, @errors.RosError] = Err(
    @errors.RosError::invalid_state("second receive did not run"),
  )
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        second = client.receive_feedback_payload(goal_id)
      }
      @async.pause()
      client.handle_message(message2, source).unwrap()
    }
  })
  match second {
    Ok(value) => assert_eq(value, payload2)
    Err(error) => fail("second receive failed: " + error.to_string())
  }
  match client.close() {
    Ok(_) => ()
    Err(error) => fail("action client close failed: " + error.to_string())
  }
  client.close().unwrap()
}

///|
async test "raw-config composite close removes constituent routes and wakes receives" {
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let action = @ros_types.RosAction::from_name(
    "/composite_action", "test_pkg", "Test",
  ).unwrap()

  let client_dispatcher = @rmw_dds.RosEndpointDispatcher::new()
  let client = composite_action_client_parts(
    action,
    local_prefix,
    remote_prefix,
    socket,
    Dispatched(client_dispatcher, None),
  )
  assert_eq(client_dispatcher.route_count(), 8)
  let goal_id = Bytes::make(16, 1)
  let mut blocked : Result[Bytes, @errors.RosError] = Ok(goal_id)
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        blocked = client.receive_feedback_payload(goal_id)
      }
      @async.pause()
      client.close().unwrap()
    }
  })
  match blocked {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("raw-config action client close did not wake blocked receive")
  }
  assert_eq(client_dispatcher.route_count(), 0)
  client.close().unwrap()
  assert_eq(client_dispatcher.route_count(), 0)

  let server_dispatcher = @rmw_dds.RosEndpointDispatcher::new()
  let server = composite_action_server_parts(
    action, local_prefix, remote_prefix, socket, server_dispatcher,
  )
  assert_eq(server_dispatcher.route_count(), 8)
  server.close().unwrap()
  assert_eq(server_dispatcher.route_count(), 0)
  server.close().unwrap()
  assert_eq(server_dispatcher.route_count(), 0)

  let parameter_dispatcher = @rmw_dds.RosEndpointDispatcher::new()
  let parameter = composite_parameter_client(
    local_prefix, remote_prefix, socket, parameter_dispatcher,
  )
  assert_eq(parameter_dispatcher.route_count(), 12)
  parameter.close().unwrap()
  assert_eq(parameter_dispatcher.route_count(), 0)
  parameter.close().unwrap()
  assert_eq(parameter_dispatcher.route_count(), 0)
}

///|
async test "managed-ownership action feedback receive close wakes blocked receive" {
  let context = dispatch_test_participant()
  defer context.close()
  let action = @ros_types.RosAction::from_name(
    "/composite_action_close", "test_pkg", "Test",
  ).unwrap()
  let dispatcher = @rmw_dds.RosEndpointDispatcher::new()
  let client = composite_action_client_parts(
    action,
    dispatch_test_prefix(0, 1),
    dispatch_test_prefix(11, 10),
    context.user_socket,
    Dispatched(dispatcher, Some(context.participant)),
  )
  assert_eq(dispatcher.route_count(), 8)
  let goal_id = Bytes::make(16, 1)
  let mut blocked : Result[Bytes, @errors.RosError] = Ok(goal_id)
  @async.with_timeout(1000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        blocked = client.receive_feedback_payload(goal_id)
      }
      @async.pause()
      @async.sleep(20)
      client.close().unwrap()
    }
  })
  match blocked {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("action client close did not wake blocked feedback receive")
  }
  assert_eq(dispatcher.route_count(), 0)
  client.close().unwrap()
}

///|
priv struct CompositeDiscoverySender {
  socket : @rmw_dds.Udp
  destination : @socket.Addr
  prefix : @rmw_dds.GuidPrefix
  mut publication_sequence : Int64
  mut subscription_sequence : Int64
}

///|
async fn CompositeDiscoverySender::send_endpoint(
  self : CompositeDiscoverySender,
  endpoint : @rmw_dds.SedpEndpointData,
) -> Unit {
  let kind = endpoint.kind()
  let sequence = match kind {
    Publication => {
      self.publication_sequence += 1L
      self.publication_sequence
    }
    Subscription => {
      self.subscription_sequence += 1L
      self.subscription_sequence
    }
  }
  let vendor_id = dispatch_test_vendor()
  let data = endpoint
    .to_data_submessage(
      kind.builtin_reader_id(),
      kind.builtin_writer_id(),
      sequence,
      vendor_id~,
    )
    .unwrap()
  @rmw_dds.send_rtps_message(
    self.socket,
    data.to_message(self.prefix, vendor_id),
    self.destination,
  ).unwrap()
}

///|
fn composite_action_hashes() -> @ros_types.RosActionTypeHashes {
  @ros_types.RosActionTypeHashes::from_parts(
    "RIHS01_1111111111111111111111111111111111111111111111111111111111111111", "RIHS01_2222222222222222222222222222222222222222222222222222222222222222",
    "RIHS01_3333333333333333333333333333333333333333333333333333333333333333", "RIHS01_4444444444444444444444444444444444444444444444444444444444444444",
    "RIHS01_5555555555555555555555555555555555555555555555555555555555555555", "RIHS01_6666666666666666666666666666666666666666666666666666666666666666",
    "RIHS01_7777777777777777777777777777777777777777777777777777777777777777", "RIHS01_8888888888888888888888888888888888888888888888888888888888888888",
  ).unwrap()
}

///|
async fn composite_send_service_server_endpoints(
  sender : CompositeDiscoverySender,
  service : @ros_types.RosService,
  tag : Byte,
) -> Unit {
  let request_guid = @rmw_dds.Guid::new(
    sender.prefix,
    @rmw_dds.EntityId::new(Bytes::from_array([0x71, tag, 0x01]), 0xC7).unwrap(),
  )
  let response_guid = @rmw_dds.Guid::new(
    sender.prefix,
    @rmw_dds.EntityId::new(Bytes::from_array([0x71, tag, 0x02]), 0xC2).unwrap(),
  )
  let request = @dds_core.ros_service_request_to_sedp(
    service,
    Subscription,
    request_guid,
    related_endpoint=response_guid,
  ).unwrap()
  composite_add_locator(request)
  let response = @dds_core.ros_service_response_to_sedp(
    service,
    Publication,
    response_guid,
    related_endpoint=request_guid,
  ).unwrap()
  composite_add_locator(response)
  sender.send_endpoint(request)
  sender.send_endpoint(response)
}

///|
async fn composite_send_service_client_endpoints(
  sender : CompositeDiscoverySender,
  service : @ros_types.RosService,
  tag : Byte,
) -> Unit {
  let request_guid = @rmw_dds.Guid::new(
    sender.prefix,
    @rmw_dds.EntityId::new(Bytes::from_array([0x72, tag, 0x01]), 0xC2).unwrap(),
  )
  let response_guid = @rmw_dds.Guid::new(
    sender.prefix,
    @rmw_dds.EntityId::new(Bytes::from_array([0x72, tag, 0x02]), 0xC7).unwrap(),
  )
  let request = @dds_core.ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
    related_endpoint=response_guid,
  ).unwrap()
  composite_add_locator(request)
  let response = @dds_core.ros_service_response_to_sedp(
    service,
    Subscription,
    response_guid,
    related_endpoint=request_guid,
  ).unwrap()
  composite_add_locator(response)
  sender.send_endpoint(request)
  sender.send_endpoint(response)
}

///|
async fn composite_send_topic_endpoint(
  sender : CompositeDiscoverySender,
  topic : @ros_types.RosTopic,
  kind : @rmw_dds.SedpEndpointKind,
  tag : Byte,
) -> Unit {
  let entity_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x73, tag, if kind == Publication { 0x01 } else { 0x02 }]),
    if kind == Publication {
      0xC2
    } else {
      0xC7
    },
  ).unwrap()
  let endpoint = @dds_core.ros_topic_to_sedp(
    topic,
    kind,
    @rmw_dds.Guid::new(sender.prefix, entity_id),
    qos=@rmw_dds.SedpQos::reliable(),
  ).unwrap()
  composite_add_locator(endpoint)
  sender.send_endpoint(endpoint)
}

///|
async fn composite_discovery_fixture() -> (
  DispatchTestParticipant,
  CompositeDiscoverySender,
) {
  let context = dispatch_test_participant()
  let sender_socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let sender = CompositeDiscoverySender::{
    socket: sender_socket,
    destination: context.discovery_socket.local_addr(),
    prefix: dispatch_test_prefix(11, 10),
    publication_sequence: 0L,
    subscription_sequence: 0L,
  }
  (context, sender)
}

///|
async test "managed composite constructors remove partial constituent routes" {
  let (context, sender) = composite_discovery_fixture()
  defer {
    context.close()
    sender.socket.close()
  }
  let action = @ros_types.RosAction::from_name(
    "/partial_action", "test_pkg", "Test",
  ).unwrap()
  let hashes = composite_action_hashes()

  // Action client: the invalid status publication fails after the three
  // service clients and feedback subscription have registered routes.
  composite_send_service_server_endpoints(sender, action.send_goal_service(), 1)
  composite_send_service_server_endpoints(
    sender,
    action.get_result_service(),
    2,
  )
  composite_send_service_server_endpoints(
    sender,
    action.cancel_goal_service(),
    3,
  )
  composite_send_topic_endpoint(sender, action.feedback_topic(), Publication, 1)
  let invalid_status = @rmw_dds.SedpEndpointData::new(
    Publication,
    @rmw_dds.Guid::new(
      sender.prefix,
      @rmw_dds.EntityId::new(Bytes::from_array([0x74, 0x02, 0x01]), 0xC2).unwrap(),
    ),
    action.status_topic().dds_name(),
    action.status_topic().dds_type_name(),
  ).unwrap()
  invalid_status.add_parameter(
    @rmw_dds.qos_reliability(@rmw_dds.RELIABILITY_RELIABLE, 0, 0),
  )
  invalid_status.add_parameter(
    @rmw_dds.qos_durability(@rmw_dds.DURABILITY_TRANSIENT_LOCAL),
  )
  invalid_status.add_parameter(
    @rmw_dds.qos_history(@rmw_dds.HISTORY_KEEP_LAST, 1),
  )
  sender.send_endpoint(invalid_status)
  match
    ros_participant_create_action_client(
      context.participant,
      action,
      hashes,
      1000,
    ) {
    Ok(_) => fail("action client construction succeeded with no status locator")
    Err(_) => ()
  }
  assert_eq(context.participant.route_count(), 0)
  assert_eq(context.participant.local_endpoints().length(), 0)
}

///|
async test "managed parameter constructor removes partial constituent routes" {
  let (context, sender) = composite_discovery_fixture()
  defer {
    context.close()
    sender.socket.close()
  }
  let specs : Array[(String, String, Byte)] = [
    ("get_parameters", "GetParameters", 1),
    ("get_parameter_types", "GetParameterTypes", 2),
    ("set_parameters", "SetParameters", 3),
    ("set_parameters_atomically", "SetParametersAtomically", 4),
    ("list_parameters", "ListParameters", 5),
    ("describe_parameters", "DescribeParameters", 6),
  ]
  for (suffix, type_name, tag) in specs {
    let service = @ros_types.RosService::from_name(
      "/node/" + suffix,
      "rcl_interfaces",
      type_name,
    ).unwrap()
    if suffix != "get_parameter_types" {
      composite_send_service_server_endpoints(sender, service, tag)
      continue
    }
    // Send a best-effort response publication so endpoint discovery succeeds
    // but the second service client constructor rejects its QoS.
    let request_guid = @rmw_dds.Guid::new(
      sender.prefix,
      @rmw_dds.EntityId::new(Bytes::from_array([0x71, tag, 0x01]), 0xC7).unwrap(),
    )
    let response_guid = @rmw_dds.Guid::new(
      sender.prefix,
      @rmw_dds.EntityId::new(Bytes::from_array([0x71, tag, 0x02]), 0xC2).unwrap(),
    )
    let request = @dds_core.ros_service_request_to_sedp(
      service,
      Subscription,
      request_guid,
      related_endpoint=response_guid,
    ).unwrap()
    composite_add_locator(request)
    sender.send_endpoint(request)
    let response = @rmw_dds.SedpEndpointData::new(
      Publication,
      response_guid,
      service.dds_response_name(),
      service.dds_response_type_name(),
    ).unwrap()
    response.add_parameter(
      @rmw_dds.qos_reliability(@rmw_dds.RELIABILITY_BEST_EFFORT, 0, 0),
    )
    response.add_parameter(
      @rmw_dds.qos_durability(@rmw_dds.DURABILITY_VOLATILE),
    )
    response.add_parameter(@rmw_dds.qos_history(@rmw_dds.HISTORY_KEEP_LAST, 1))
    composite_add_locator(response)
    sender.send_endpoint(response)
  }
  match
    ros_participant_create_parameter_client(context.participant, "/node", 1000) {
    Ok(_) =>
      fail("parameter client construction accepted a best-effort service")
    Err(error) => assert_eq(error.kind(), Protocol)
  }
  assert_eq(context.participant.route_count(), 0)
  assert_eq(context.participant.local_endpoints().length(), 0)
}

///|
async test "managed action server constructor removes partial constituent routes" {
  let (context, sender) = composite_discovery_fixture()
  defer {
    context.close()
    sender.socket.close()
  }
  let action = @ros_types.RosAction::from_name(
    "/partial_action", "test_pkg", "Test",
  ).unwrap()
  let hashes = composite_action_hashes()
  composite_send_service_client_endpoints(sender, action.send_goal_service(), 1)
  composite_send_service_client_endpoints(
    sender,
    action.get_result_service(),
    2,
  )
  composite_send_service_client_endpoints(
    sender,
    action.cancel_goal_service(),
    3,
  )
  composite_send_topic_endpoint(
    sender,
    action.feedback_topic(),
    Subscription,
    1,
  )
  let invalid_status = @rmw_dds.SedpEndpointData::new(
    Subscription,
    @rmw_dds.Guid::new(
      sender.prefix,
      @rmw_dds.EntityId::new(Bytes::from_array([0x75, 0x02, 0x01]), 0xC7).unwrap(),
    ),
    action.status_topic().dds_name(),
    action.status_topic().dds_type_name(),
  ).unwrap()
  invalid_status.add_parameter(
    @rmw_dds.qos_reliability(@rmw_dds.RELIABILITY_RELIABLE, 0, 0),
  )
  invalid_status.add_parameter(
    @rmw_dds.qos_durability(@rmw_dds.DURABILITY_TRANSIENT_LOCAL),
  )
  invalid_status.add_parameter(
    @rmw_dds.qos_history(@rmw_dds.HISTORY_KEEP_LAST, 1),
  )
  sender.send_endpoint(invalid_status)
  match
    ros_participant_create_action_server(
      context.participant,
      action,
      hashes,
      1000,
    ) {
    Ok(_) => fail("action server construction succeeded with no status locator")
    Err(_) => ()
  }
  assert_eq(context.participant.route_count(), 0)
  assert_eq(context.participant.local_endpoints().length(), 0)
}

///|
async test "action client feedback overflow retains the sample for retry" {
  let local_prefix = dispatch_test_prefix(0, 1)
  let remote_prefix = dispatch_test_prefix(11, 10)
  let socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let source_socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let action = @ros_types.RosAction::from_name(
    "/feedback_action", "test_pkg", "Test",
  ).unwrap()
  let dispatcher = @rmw_dds.RosEndpointDispatcher::new()
  let client = composite_action_client_parts(
    action,
    local_prefix,
    remote_prefix,
    socket,
    Dispatched(dispatcher, None),
  )
  let feedback_reader_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x66, 1, 0x01]),
    0xC7,
  ).unwrap()
  let feedback_writer_id = @rmw_dds.EntityId::new(
    Bytes::from_array([0x65, 1, 0x01]),
    0xC2,
  ).unwrap()
  let target_goal = Bytes::make(16, 1)
  let filler_goal = Bytes::make(16, 2)
  let overflow_goal = Bytes::make(16, 3)
  let source = source_socket.local_addr()
  let make_payload = fn(goal_id : Bytes, body : Bytes) {
    b"\x00\x01\x00\x00" + goal_id + body
  }
  let mut sequence = 1L
  let mut overflow_result : Result[Bytes, @errors.RosError] = Err(
    @errors.RosError::invalid_state("overflow receive did not run"),
  )
  let mut overflow_done = false
  @async.with_timeout(5000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        overflow_result = client.receive_feedback_payload(target_goal)
        overflow_done = true
      }
      @async.pause()
      for index in 0..<@rmw_dds.ROS_ACTION_FEEDBACK_QUEUE_CAPACITY {
        let payload = make_payload(filler_goal, b"filler")
        let message = @rmw_dds.DataSubmessage::new(
          feedback_reader_id, feedback_writer_id, sequence, payload,
        ).to_message(remote_prefix, dispatch_test_vendor())
        sequence += 1L
        dispatcher.dispatch(message, source).unwrap()
        while client.feedback_pending.length() < index + 1 {
          @async.pause()
        }
      }
      let overflow_payload = make_payload(overflow_goal, b"overflow")
      let overflow_message = @rmw_dds.DataSubmessage::new(
        feedback_reader_id, feedback_writer_id, sequence, overflow_payload,
      ).to_message(remote_prefix, dispatch_test_vendor())
      sequence += 1L
      dispatcher.dispatch(overflow_message, source).unwrap()
      while !overflow_done {
        @async.pause()
      }
    }
  })
  match overflow_result {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("action feedback queue overflow was accepted")
  }
  // Drain one pending entry, then deliver a target sample. The requeued
  // overflow sample must be processed before the target sample without loss.
  ignore(client.receive_feedback_payload(filler_goal).unwrap())
  let target_payload = make_payload(target_goal, b"target")
  let target_message = @rmw_dds.DataSubmessage::new(
    feedback_reader_id, feedback_writer_id, sequence, target_payload,
  ).to_message(remote_prefix, dispatch_test_vendor())
  dispatcher.dispatch(target_message, source).unwrap()
  assert_eq(
    client.receive_feedback_payload(target_goal).unwrap(),
    target_payload,
  )
  let recovered = client.receive_feedback_payload(overflow_goal).unwrap()
  assert_eq(recovered, make_payload(overflow_goal, b"overflow"))
}
