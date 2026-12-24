///|
priv struct ManagedTestContext {
  participant : @rmw_dds.RosParticipant
  user_socket : @wire.Udp
  sender : @wire.Udp
  remote_prefix : @core.GuidPrefix
  remote_locator : @core.Locator
  discovery_destination : @socket.Addr
  mut publication_sequence : Int64
  mut subscription_sequence : Int64
}

///|
fn managed_test_prefix(values : Array[Byte]) -> @core.GuidPrefix {
  @core.GuidPrefix::from_array(values).unwrap()
}

///|
async fn managed_test_context() -> ManagedTestContext {
  let local_prefix = managed_test_prefix([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
  let remote_prefix = managed_test_prefix([11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0])
  let participant_data = @discovery.new_ddsi_participant({
    guid_prefix: local_prefix,
    vendor_id: @core.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let discovery_destination = discovery_socket.local_addr()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let participant = @rmw_dds.RosParticipant::from_sockets({
    discovery_socket,
    user_socket,
    participant: participant_data,
    domain_id: 0,
    first_sequence_number: 1L,
  }).unwrap()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let remote_locator = sender.local_unicast_locator().unwrap()
  {
    participant,
    user_socket,
    sender,
    remote_prefix,
    remote_locator,
    discovery_destination,
    publication_sequence: 0L,
    subscription_sequence: 0L,
  }
}

///|
fn ManagedTestContext::close(self : ManagedTestContext) -> Unit {
  self.participant.close()
  self.user_socket.close()
  self.sender.close()
}

///|
async fn ManagedTestContext::send_endpoint(
  self : ManagedTestContext,
  endpoint : @rtps_discovery.SedpEndpointData,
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
  let vendor_id = @core.VendorId::new(1, 15)
  let data = endpoint
    .to_data_submessage(
      kind.builtin_reader_id(),
      kind.builtin_writer_id(),
      sequence,
      vendor_id~,
    )
    .unwrap()
  send_data(
    self.sender,
    data,
    self.remote_prefix,
    vendor_id,
    self.discovery_destination,
  ).unwrap()
}

///|
fn managed_test_remote_entity(key : Bytes, kind : Byte) -> @core.EntityId {
  @core.EntityId::new(key, kind).unwrap()
}

///|
async fn ManagedTestContext::send_service_server_endpoints(
  self : ManagedTestContext,
  service : @ros_types.RosService,
  tag : Byte,
) -> Unit {
  let request_guid = @core.Guid::new(
    self.remote_prefix,
    managed_test_remote_entity(Bytes::from_array([0x70, tag, 0x01]), 0xC7),
  )
  let response_guid = @core.Guid::new(
    self.remote_prefix,
    managed_test_remote_entity(Bytes::from_array([0x70, tag, 0x02]), 0xC2),
  )
  let request = @rmw_dds.ros_service_request_to_sedp(
    service,
    Subscription,
    request_guid,
    related_endpoint=response_guid,
  ).unwrap()
  request.add_unicast_locator(self.remote_locator)
  let response = @rmw_dds.ros_service_response_to_sedp(
    service,
    Publication,
    response_guid,
    related_endpoint=request_guid,
  ).unwrap()
  response.add_unicast_locator(self.remote_locator)
  self.send_endpoint(request)
  self.send_endpoint(response)
}

///|
async fn ManagedTestContext::send_service_client_endpoints(
  self : ManagedTestContext,
  service : @ros_types.RosService,
  tag : Byte,
) -> Unit {
  let request_guid = @core.Guid::new(
    self.remote_prefix,
    managed_test_remote_entity(Bytes::from_array([0x71, tag, 0x01]), 0xC2),
  )
  let response_guid = @core.Guid::new(
    self.remote_prefix,
    managed_test_remote_entity(Bytes::from_array([0x71, tag, 0x02]), 0xC7),
  )
  let request = @rmw_dds.ros_service_request_to_sedp(
    service,
    Publication,
    request_guid,
    related_endpoint=response_guid,
  ).unwrap()
  request.add_unicast_locator(self.remote_locator)
  let response = @rmw_dds.ros_service_response_to_sedp(
    service,
    Subscription,
    response_guid,
    related_endpoint=request_guid,
  ).unwrap()
  response.add_unicast_locator(self.remote_locator)
  self.send_endpoint(request)
  self.send_endpoint(response)
}

///|
async fn ManagedTestContext::send_topic_endpoint(
  self : ManagedTestContext,
  topic : @ros_types.RosTopic,
  kind : @rtps_discovery.SedpEndpointKind,
  key : Bytes,
  qos : @rtps_discovery.SedpQos,
) -> Unit {
  let guid = @core.Guid::new(
    self.remote_prefix,
    managed_test_remote_entity(
      key,
      if kind == Publication {
        0xC2
      } else {
        0xC7
      },
    ),
  )
  let endpoint = @rmw_dds.ros_topic_to_sedp(topic, kind, guid, qos~).unwrap()
  endpoint.add_unicast_locator(self.remote_locator)
  self.send_endpoint(endpoint)
}

///|
fn managed_test_action_hashes() -> @ros_types.RosActionTypeHashes {
  @ros_types.RosActionTypeHashes::from_parts(
    "RIHS01_1111111111111111111111111111111111111111111111111111111111111111", "RIHS01_2222222222222222222222222222222222222222222222222222222222222222",
    "RIHS01_3333333333333333333333333333333333333333333333333333333333333333", "RIHS01_4444444444444444444444444444444444444444444444444444444444444444",
    "RIHS01_5555555555555555555555555555555555555555555555555555555555555555", "RIHS01_6666666666666666666666666666666666666666666666666666666666666666",
    "RIHS01_7777777777777777777777777777777777777777777777777777777777777777", "RIHS01_8888888888888888888888888888888888888888888888888888888888888888",
  ).unwrap()
}

///|
async test "managed service client registers endpoints and closes cleanly" {
  let context = managed_test_context()
  defer context.close()
  let service_type = test_add_two_ints_service_type()
  let service = service_type.service()
  context.send_service_server_endpoints(service, 1)
  let client = context.participant
    .create_service_client_for(service_type, timeout_ms=1000)
    .unwrap()
  assert_eq(client.service(), service)
  assert_eq(context.participant.local_endpoints().length(), 2)
  let endpoints = context.participant.local_endpoints()
  assert_eq(endpoints[0].kind(), Publication)
  assert_eq(
    endpoints[0].type_hash(),
    Ok(Some(service_type.request_type().type_hash())),
  )
  assert_eq(endpoints[1].kind(), Subscription)
  assert_eq(
    endpoints[1].type_hash(),
    Ok(Some(service_type.response_type().type_hash())),
  )
  client.close().unwrap()
  assert_eq(context.participant.local_endpoints().length(), 0)
  match client.request(b"closed") {
    Ok(_) => fail("closed service client accepted a request")
    Err(message) => assert_eq(message.kind(), InvalidState)
  }
  client.close().unwrap()
}

///|
async test "managed service server registers endpoints and closes cleanly" {
  let context = managed_test_context()
  defer context.close()
  let service_type = test_add_two_ints_service_type()
  let service = service_type.service()
  context.send_service_client_endpoints(service, 1)
  let server = context.participant
    .create_service_server_for(service_type, timeout_ms=1000)
    .unwrap()
  assert_eq(server.service(), service)
  assert_eq(context.participant.local_endpoints().length(), 2)
  let endpoints = context.participant.local_endpoints()
  assert_eq(endpoints[0].kind(), Subscription)
  assert_eq(endpoints[1].kind(), Publication)
  server.close().unwrap()
  assert_eq(context.participant.local_endpoints().length(), 0)
  match server.take_request() {
    Ok(_) => fail("closed service server still accepted requests")
    Err(message) => assert_eq(message.kind(), InvalidState)
  }
}

///|
async test "managed service factories roll back on discovery timeout" {
  let context = managed_test_context()
  defer context.close()
  let service_type = test_add_two_ints_service_type()
  match
    context.participant.create_service_client_for(service_type, timeout_ms=20) {
    Ok(_) => fail("service client discovery succeeded without a peer")
    Err(message) => assert_eq(message.kind(), Timeout)
  }
  assert_eq(context.participant.local_endpoints().length(), 0)
  match
    context.participant.create_service_server_for(service_type, timeout_ms=20) {
    Ok(_) => fail("service server discovery succeeded without a peer")
    Err(message) => assert_eq(message.kind(), Timeout)
  }
  assert_eq(context.participant.local_endpoints().length(), 0)
}

///|
async test "service pair registration rolls back the first endpoint on collision" {
  let context = managed_test_context()
  defer context.close()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let prefix = context.participant.participant().participant_guid().prefix()
  let existing_response_id = @core.EntityId::new(b"dup", 0x04).unwrap()
  let fresh_request_id = @core.EntityId::new(b"new", 0x03).unwrap()
  let existing_response_guid = @core.Guid::new(prefix, existing_response_id)
  let fresh_request_guid = @core.Guid::new(prefix, fresh_request_id)
  let existing = @rmw_dds.ros_service_response_to_sedp(
    service,
    Subscription,
    existing_response_guid,
    related_endpoint=fresh_request_guid,
  ).unwrap()
  context.participant.register_endpoint(existing).unwrap()
  assert_eq(context.participant.local_endpoints().length(), 1)
  match
    context.participant.register_service_client(
      service, fresh_request_id, existing_response_id,
    ) {
    Ok(_) => fail("service client registration accepted a duplicate endpoint")
    Err(_) => ()
  }
  let endpoints = context.participant.local_endpoints()
  assert_eq(endpoints.length(), 1)
  assert_eq(endpoints[0].endpoint_guid(), existing_response_guid)
}

///|
async test "managed action client registers resources and closes cleanly" {
  let context = managed_test_context()
  defer context.close()
  let action = @ros_types.RosAction::from_name(
    "/fibonacci", "example_interfaces", "Fibonacci",
  ).unwrap()
  context.send_service_server_endpoints(action.send_goal_service(), 1)
  context.send_service_server_endpoints(action.get_result_service(), 2)
  context.send_service_server_endpoints(action.cancel_goal_service(), 3)
  context.send_topic_endpoint(
    action.feedback_topic(),
    Publication,
    b"fb1",
    @rtps_discovery.SedpQos::reliable(),
  )
  context.send_topic_endpoint(
    action.status_topic(),
    Publication,
    b"st1",
    @rtps_discovery.SedpQos::new(
      @rtps_discovery.RELIABILITY_RELIABLE,
      @rtps_discovery.DURABILITY_TRANSIENT_LOCAL,
      @rtps_discovery.HISTORY_KEEP_LAST,
      1,
    ),
  )
  let client = ros_participant_create_action_client(
    context.participant,
    action,
    managed_test_action_hashes(),
    timeout_ms=1000,
  ).unwrap()
  assert_eq(client.action().ros_name(), "/fibonacci")
  assert_eq(context.participant.local_endpoints().length(), 8)
  client.close().unwrap()
  assert_eq(context.participant.local_endpoints().length(), 0)
  match client.request_send_goal_payload(b"closed") {
    Ok(_) => fail("closed action client accepted a request")
    Err(message) => assert_eq(message.kind(), InvalidState)
  }
}

///|
async test "managed action server registers resources and closes cleanly" {
  let context = managed_test_context()
  defer context.close()
  let action = @ros_types.RosAction::from_name(
    "/fibonacci", "example_interfaces", "Fibonacci",
  ).unwrap()
  context.send_service_client_endpoints(action.send_goal_service(), 1)
  context.send_service_client_endpoints(action.get_result_service(), 2)
  context.send_service_client_endpoints(action.cancel_goal_service(), 3)
  context.send_topic_endpoint(
    action.feedback_topic(),
    Subscription,
    b"fb2",
    @rtps_discovery.SedpQos::reliable(),
  )
  context.send_topic_endpoint(
    action.status_topic(),
    Subscription,
    b"st2",
    @rtps_discovery.SedpQos::new(
      @rtps_discovery.RELIABILITY_RELIABLE,
      @rtps_discovery.DURABILITY_TRANSIENT_LOCAL,
      @rtps_discovery.HISTORY_KEEP_LAST,
      1,
    ),
  )
  let server = ros_participant_create_action_server(
    context.participant,
    action,
    managed_test_action_hashes(),
    timeout_ms=1000,
  ).unwrap()
  assert_eq(server.action().ros_name(), "/fibonacci")
  assert_eq(context.participant.local_endpoints().length(), 8)
  server.close().unwrap()
  assert_eq(context.participant.local_endpoints().length(), 0)
  match server.take_cancel_goal_request() {
    Ok(_) => fail("closed action server accepted a request")
    Err(message) => assert_eq(message.kind(), InvalidState)
  }
}

///|
async test "managed action factories roll back on discovery timeout" {
  let context = managed_test_context()
  defer context.close()
  let action = @ros_types.RosAction::from_name(
    "/fibonacci", "example_interfaces", "Fibonacci",
  ).unwrap()
  let hashes = managed_test_action_hashes()
  match
    ros_participant_create_action_client(
      context.participant,
      action,
      hashes,
      timeout_ms=20,
    ) {
    Ok(_) => fail("action client discovery succeeded without a peer")
    Err(message) => assert_eq(message.kind(), Timeout)
  }
  assert_eq(context.participant.local_endpoints().length(), 0)
  match
    ros_participant_create_action_server(
      context.participant,
      action,
      hashes,
      timeout_ms=20,
    ) {
    Ok(_) => fail("action server discovery succeeded without a peer")
    Err(message) => assert_eq(message.kind(), Timeout)
  }
  assert_eq(context.participant.local_endpoints().length(), 0)
}

///|
async test "parameter discovery and managed client use the target node prefix" {
  let context = managed_test_context()
  defer context.close()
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
    context.send_service_server_endpoints(service, tag)
  }
  let endpoints = RosParameterEndpoints::discover(
    context.participant,
    "/node",
    timeout_ms=1000,
  ).unwrap()
  assert_eq(
    endpoints.get_request_subscription().type_name(),
    "rcl_interfaces::srv::dds_::GetParameters_Request_",
  )
  let client = ros_participant_create_parameter_client(
    context.participant,
    "/node",
    timeout_ms=1000,
  ).unwrap()
  assert_eq(context.participant.local_endpoints().length(), 12)
  client.close().unwrap()
  assert_eq(context.participant.local_endpoints().length(), 0)
  match client.get_parameters([]) {
    Ok(_) => fail("closed parameter client accepted a request")
    Err(message) => assert_eq(message.kind(), InvalidState)
  }
}

///|
async test "managed parameter client rolls back all endpoints on timeout" {
  let context = managed_test_context()
  defer context.close()
  match
    ros_participant_create_parameter_client(
      context.participant,
      "/node",
      timeout_ms=20,
    ) {
    Ok(_) => fail("parameter client discovery succeeded without a peer")
    Err(message) => assert_eq(message.kind(), Timeout)
  }
  assert_eq(context.participant.local_endpoints().length(), 0)
}

///|
async test "service wire format detection uses the remote vendor id" {
  let context = managed_test_context()
  defer context.close()
  assert_eq(
    @rmw_dds.RosServiceWireFormat::from_vendor_id(@core.VendorId::new(1, 16)),
    CycloneDdsPayload,
  )
  assert_eq(
    @rmw_dds.RosServiceWireFormat::from_vendor_id(@core.VendorId::new(1, 15)),
    DdsRpcInline,
  )
  let spdp_writer_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let spdp_reader_id = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let vendor_id = @core.VendorId::new(1, 16)
  let remote = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(context.remote_prefix, spdp_writer_id),
    vendor_id,
    0U,
    60,
    0U,
    3U,
  )
  remote.add_metatraffic_unicast(context.remote_locator)
  send_data(
    context.sender,
    remote.to_data_submessage(spdp_reader_id, spdp_writer_id, 1L),
    context.remote_prefix,
    vendor_id,
    context.discovery_destination,
  ).unwrap()
  ignore(
    test_receive(() => context.participant.receive_discovery_once()).unwrap(),
  )
  let endpoint = @rtps_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(
      context.remote_prefix,
      @core.EntityId::new(b"pub", 0xC2).unwrap(),
    ),
    "rt/test",
    "test::msg::dds_::Test_",
  ).unwrap()
  assert_eq(
    context.participant.service_wire_format_for(endpoint),
    CycloneDdsPayload,
  )
  let unknown = @rtps_discovery.SedpEndpointData::new(
    Publication,
    @core.Guid::new(
      managed_test_prefix([1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]),
      @core.EntityId::new(b"pub", 0xC2).unwrap(),
    ),
    "rt/test",
    "test::msg::dds_::Test_",
  ).unwrap()
  assert_eq(context.participant.service_wire_format_for(unknown), DdsRpcInline)
}
