///|
priv struct ManagedAddRequest {
  a : Int64
  b : Int64
}

///|
priv struct ManagedAddResponse {
  sum : Int64
}

///|
fn managed_add_service_type(
  ros_name : String,
) -> @ros_types.RosServiceType[ManagedAddRequest, ManagedAddResponse] {
  let request_type : @ros_types.RosMessageType[ManagedAddRequest] = @ros_types.RosMessageType::from_parts(
    "example_interfaces",
    "srv",
    "AddTwoInts_Request",
    "RIHS01_3333333333333333333333333333333333333333333333333333333333333333",
    fn(request : ManagedAddRequest) {
      let writer = @cdr.Writer::new()
      writer.write_i64(request.a)
      writer.write_i64(request.b)
      Ok(writer.to_bytes())
    },
    fn(payload : Bytes) {
      let reader = match @cdr.Reader::from_bytes(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let a = match reader.read_i64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let b = match reader.read_i64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if !reader.remaining_is_zero_filled() {
        return Err(
          @errors.RosError::invalid_data("trailing test request bytes"),
        )
      }
      Ok({ a, b, })
    },
    fn(request : ManagedAddRequest, writer : @cdr.Writer) {
      writer.write_i64(request.a)
      writer.write_i64(request.b)
      Ok(())
    },
    fn(reader : @cdr.Reader) {
      let a = match reader.read_i64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let b = match reader.read_i64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      Ok({ a, b, })
    },
  ).unwrap()
  let response_type : @ros_types.RosMessageType[ManagedAddResponse] = @ros_types.RosMessageType::from_parts(
    "example_interfaces",
    "srv",
    "AddTwoInts_Response",
    "RIHS01_4444444444444444444444444444444444444444444444444444444444444444",
    fn(response : ManagedAddResponse) {
      let writer = @cdr.Writer::new()
      writer.write_i64(response.sum)
      Ok(writer.to_bytes())
    },
    fn(payload : Bytes) {
      let reader = match @cdr.Reader::from_bytes(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let sum = match reader.read_i64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if !reader.remaining_is_zero_filled() {
        return Err(
          @errors.RosError::invalid_data("trailing test response bytes"),
        )
      }
      Ok({ sum, })
    },
    fn(response : ManagedAddResponse, writer : @cdr.Writer) {
      writer.write_i64(response.sum)
      Ok(())
    },
    fn(reader : @cdr.Reader) { reader.read_i64().map(fn(sum) { { sum, } }) },
  ).unwrap()
  @ros_types.RosServiceType::from_name(
    ros_name, "example_interfaces", "AddTwoInts", request_type, response_type,
  ).unwrap()
}

///|
priv struct ManagedNodeFixture {
  client_node : RosNode
  server_node : RosNode
  client_user_socket : @wire.Udp
  server_user_socket : @wire.Udp
}

///|
fn ManagedNodeFixture::close(self : ManagedNodeFixture) -> Unit {
  self.client_node.close()
  self.server_node.close()
  self.client_user_socket.close()
  self.server_user_socket.close()
}

///|
async fn managed_node_fixture() -> ManagedNodeFixture {
  let client_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let server_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let vendor_id = @core.VendorId::new(1, 15)
  let participant_id = @core.EntityId::new(b"prt", 0xC1).unwrap()
  let spdp_reader = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let spdp_writer = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let client_discovery_socket = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  let server_discovery_socket = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  let client_user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let server_user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let client_discovery_locator = client_discovery_socket
    .local_unicast_locator()
    .unwrap()
  let server_discovery_locator = server_discovery_socket
    .local_unicast_locator()
    .unwrap()
  let client_data = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(client_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    0,
  )
  client_data.add_metatraffic_unicast(client_discovery_locator)
  let server_data = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(server_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    0,
  )
  server_data.add_metatraffic_unicast(server_discovery_locator)
  let client_session = @discovery.DiscoverySession::new({
    socket: client_discovery_socket,
    participant: client_data,
    reader_id: spdp_reader,
    writer_id: spdp_writer,
    destination: server_discovery_socket.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let server_session = @discovery.DiscoverySession::new({
    socket: server_discovery_socket,
    participant: server_data,
    reader_id: spdp_reader,
    writer_id: spdp_writer,
    destination: client_discovery_socket.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let client_participant = @rmw_dds.RosParticipant::from_discovery_session(
    client_session, client_user_socket,
  ).unwrap()
  let server_participant = @rmw_dds.RosParticipant::from_discovery_session(
    server_session, server_user_socket,
  ).unwrap()
  let client_node = RosNode::new(client_participant, "/test", "client").unwrap()
  let server_node = RosNode::new(server_participant, "/test", "server").unwrap()
  { client_node, server_node, client_user_socket, server_user_socket, }
}

///|
async fn wait_executor_running(executor : Executor) -> Unit {
  while !executor.is_running() {
    @async.pause()
  }
  @async.pause()
}

///|
priv struct ManagedSpinState {
  mut done : Bool
  mut result : Result[Unit, @errors.RosError]
}

///|
fn ManagedSpinState::new() -> ManagedSpinState {
  { done: false, result: Ok(()), }
}

///|
async fn respond_pending_add(
  server : @rmw_dds.RosServiceServer,
  service_type : @ros_types.RosServiceType[
    ManagedAddRequest,
    ManagedAddResponse,
  ],
) -> Result[Unit, @errors.RosError] {
  match server.take_request_for(service_type) {
    Ok(Some((request, identity, _))) => {
      let response = ManagedAddResponse::{ sum: request.a + request.b, }
      server.respond_for(service_type, identity, response)
    }
    Ok(None) => Ok(())
    Err(message) => Err(message)
  }
}

///|
async test "discovery wait wakes from events processed by a spinning executor" {
  let fixture = managed_node_fixture()
  defer fixture.close()
  let executor = Executor::new()
  executor.add_node(fixture.client_node).unwrap()
  let spin = ManagedSpinState::new()
  @async.with_timeout(5000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin.result = executor.spin()
        spin.done = true
      }
      wait_executor_running(executor)
      let started = @async.now()
      match
        fixture.client_node.middleware.participant.wait_for_discovery(
          fn(graph) { graph.participant_count() > 0 },
          timeout_ms=60,
        ) {
        Ok(_) => fail("discovery wait succeeded without a peer")
        Err(message) => {
          assert_eq(message.kind(), Timeout)
          assert_true(message.to_string().contains("timed out after 60 ms"))
        }
      }
      assert_true(@async.now() - started < 1000L)
      fixture.server_node.middleware.participant.announce_spdp_once().unwrap()
      let graph = match
        fixture.client_node.middleware.participant.wait_for_discovery(
          fn(graph) { graph.participant_count() > 0 },
          timeout_ms=2000,
        ) {
        Ok(value) => value
        Err(message) => fail(message.to_string())
      }
      assert_eq(graph.participant_count(), 1)
      executor.shutdown()
      while !spin.done {
        @async.pause()
      }
    }
  })
  assert_eq(spin.result, Ok(()))
}

///|
async test "node service endpoints share executor dispatch for concurrent calls" {
  let fixture = managed_node_fixture()
  defer fixture.close()
  let executor = Executor::new()
  executor.add_node(fixture.client_node).unwrap()
  executor.add_node(fixture.server_node).unwrap()
  let spin = ManagedSpinState::new()
  let service_type = managed_add_service_type("/add_two_ints")
  let second_service_type = managed_add_service_type("/add_two_ints_2")
  @async.with_timeout(8000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin.result = executor.spin()
        spin.done = true
      }
      wait_executor_running(executor)
      let mut client1_result : Result[
        @rmw_dds.RosServiceClient,
        @errors.RosError,
      ] = Err(@errors.RosError::invalid_state("client 1 creation did not run"))
      let mut client2_result : Result[
        @rmw_dds.RosServiceClient,
        @errors.RosError,
      ] = Err(@errors.RosError::invalid_state("client 2 creation did not run"))
      let mut server1_result : Result[
        @rmw_dds.RosServiceServer,
        @errors.RosError,
      ] = Err(@errors.RosError::invalid_state("server 1 creation did not run"))
      let mut server2_result : Result[
        @rmw_dds.RosServiceServer,
        @errors.RosError,
      ] = Err(@errors.RosError::invalid_state("server 2 creation did not run"))
      @async.with_task_group() <| setup => {
        setup.spawn_bg() <| () => {
          client1_result = fixture.client_node.create_service_client_for(
            service_type,
            timeout_ms=3000,
          )
        }
        setup.spawn_bg() <| () => {
          client2_result = fixture.client_node.create_service_client_for(
            second_service_type,
            timeout_ms=3000,
          )
        }
        setup.spawn_bg() <| () => {
          server1_result = fixture.server_node.create_service_server_for(
            service_type,
            timeout_ms=3000,
          )
        }
        setup.spawn_bg() <| () => {
          server2_result = fixture.server_node.create_service_server_for(
            second_service_type,
            timeout_ms=3000,
          )
        }
      }
      let client1 = match client1_result {
        Ok(value) => value
        Err(message) => fail("client1: " + message.to_string())
      }
      let client2 = match client2_result {
        Ok(value) => value
        Err(message) => fail("client2: " + message.to_string())
      }
      let server1 = match server1_result {
        Ok(value) => value
        Err(message) => fail("server1: " + message.to_string())
      }
      let server2 = match server2_result {
        Ok(value) => value
        Err(message) => fail("server2: " + message.to_string())
      }
      let timer = fixture.server_node
        .create_timer(10, async fn() {
          respond_pending_add(server1, service_type).unwrap()
          respond_pending_add(server2, second_service_type).unwrap()
          Ok(())
        })
        .unwrap()
      let mut call1_result : Result[ManagedAddResponse, @errors.RosError] = Err(
        @errors.RosError::invalid_state("call 1 did not run"),
      )
      let mut call2_result : Result[ManagedAddResponse, @errors.RosError] = Err(
        @errors.RosError::invalid_state("call 2 did not run"),
      )
      @async.with_task_group() <| calls => {
        calls.spawn_bg() <| () => {
          call1_result = client1.call(service_type, { a: 2L, b: 3L, })
        }
        calls.spawn_bg() <| () => {
          call2_result = client2.call(second_service_type, { a: 10L, b: 20L, })
        }
      }
      assert_eq(call1_result.unwrap().sum, 5L)
      assert_eq(call2_result.unwrap().sum, 30L)
      timer.cancel().unwrap()
      executor.shutdown()
      while !spin.done {
        @async.pause()
      }
      // Closing nodes shuts down caller-held managed handles: operations
      // reject with InvalidState and close stays idempotently successful.
      fixture.client_node.close()
      fixture.server_node.close()
      match client1.request(b"after_node_close") {
        Ok(_) => fail("managed client accepted a request after node close")
        Err(message) => assert_eq(message.kind(), InvalidState)
      }
      client1.close().unwrap()
      client1.close().unwrap()
      match server1.take_request() {
        Ok(_) => fail("managed server accepted a request after node close")
        Err(message) => assert_eq(message.kind(), InvalidState)
      }
      server1.close().unwrap()
      server2.close().unwrap()
      client2.close().unwrap()
      assert_eq(
        fixture.client_node.middleware.participant.local_endpoints().length(),
        0,
      )
      assert_eq(
        fixture.server_node.middleware.participant.local_endpoints().length(),
        0,
      )
    }
  })
  assert_eq(spin.result, Ok(()))
}

///|
async test "node parameter client shares executor dispatch across six services" {
  let fixture = managed_node_fixture()
  defer fixture.close()
  let executor = Executor::new()
  executor.add_node(fixture.client_node).unwrap()
  executor.add_node(fixture.server_node).unwrap()
  let spin = ManagedSpinState::new()
  let specs : Array[(String, String)] = [
    ("get_parameters", "GetParameters"),
    ("get_parameter_types", "GetParameterTypes"),
    ("set_parameters", "SetParameters"),
    ("set_parameters_atomically", "SetParametersAtomically"),
    ("list_parameters", "ListParameters"),
    ("describe_parameters", "DescribeParameters"),
  ]
  @async.with_timeout(8000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin.result = executor.spin()
        spin.done = true
      }
      wait_executor_running(executor)
      let mut client_result : Result[RosParameterClient, @errors.RosError] = Err(
        @errors.RosError::invalid_state("parameter client did not run"),
      )
      let mut servers_result : Result[
        Array[@rmw_dds.RosServiceServer],
        @errors.RosError,
      ] = Err(@errors.RosError::invalid_state("parameter servers did not run"))
      @async.with_task_group() <| setup => {
        setup.spawn_bg() <| () => {
          client_result = fixture.client_node.create_parameter_client(
            "/node",
            timeout_ms=3000,
          )
        }
        setup.spawn_bg() <| () => {
          let servers : Array[@rmw_dds.RosServiceServer] = []
          for (suffix, type_name) in specs {
            let service = @ros_types.RosService::from_name(
              "/node/" + suffix,
              "rcl_interfaces",
              type_name,
            ).unwrap()
            match
              fixture.server_node.create_service_server(
                service,
                timeout_ms=3000,
              ) {
              Ok(server) => servers.push(server)
              Err(message) => {
                servers_result = Err(message)
                return
              }
            }
          }
          servers_result = Ok(servers)
        }
      }
      let client = client_result.unwrap()
      let servers = servers_result.unwrap()
      let get_types_server = servers[1]
      let set_server = servers[2]
      let timer = fixture.server_node
        .create_timer(10, async fn() {
          match get_types_server.take_request() {
            Ok(Some((_, identity, _))) => {
              let writer = @cdr.Writer::new()
              writer.write_u32(1U)
              writer.write_u8(2)
              get_types_server.respond(identity, writer.to_bytes()).unwrap()
            }
            Ok(None) => ()
            Err(message) => return Err(message)
          }
          match set_server.take_request() {
            Ok(Some((_, identity, _))) => {
              let writer = @cdr.Writer::new()
              writer.write_u32(1U)
              let result = @ros_types.RosParameterSetResult::new(true, "")
              result.write_cdr(writer).unwrap()
              set_server.respond(identity, writer.to_bytes()).unwrap()
            }
            Ok(None) => ()
            Err(message) => return Err(message)
          }
          Ok(())
        })
        .unwrap()
      let mut type_result : Result[Int32, @errors.RosError] = Err(
        @errors.RosError::invalid_state("parameter type call did not run"),
      )
      let mut set_result : Result[Bool, @errors.RosError] = Err(
        @errors.RosError::invalid_state("parameter set call did not run"),
      )
      @async.with_task_group() <| calls => {
        calls.spawn_bg() <| () => {
          type_result = client.get_parameter_type("answer")
        }
        calls.spawn_bg() <| () => {
          set_result = client.set_integer_parameter("answer", 99L)
        }
      }
      assert_eq(type_result.unwrap(), 2)
      assert_true(set_result.unwrap())
      timer.cancel().unwrap()
      client.close().unwrap()
      for server in servers {
        server.close().unwrap()
      }
      executor.shutdown()
      while !spin.done {
        @async.pause()
      }
    }
  })
  assert_eq(spin.result, Ok(()))
}

///|
priv struct TestActionServerState {
  mut has_goal : Bool
  mut goal_id : Bytes
  mut feedback_sent : Bool
  mut terminal_sent : Bool
}

///|
async fn test_action_server_tick(
  server : RosActionServer,
  state : TestActionServerState,
  feedback_payload : Bytes,
  result_payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  match server.take_send_goal_request_payload() {
    Ok(Some((request, identity))) => {
      match server.respond_send_goal(identity, true, 0, 0U) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
      state.has_goal = true
      state.goal_id = request.goal_id()
      match
        server.publish_goal_status(
          state.goal_id,
          @ros_types.ROS_ACTION_GOAL_STATUS_ACCEPTED,
          0,
          0U,
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
      match
        server.publish_goal_status(
          state.goal_id,
          @ros_types.ROS_ACTION_GOAL_STATUS_EXECUTING,
          0,
          0U,
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
    Ok(None) => ()
    Err(message) => return Err(message)
  }
  if state.has_goal && !state.feedback_sent {
    match server.publish_feedback_payload(state.goal_id, feedback_payload) {
      Ok(_) => state.feedback_sent = true
      Err(message) => return Err(message)
    }
  }
  match server.take_get_result_request_payload() {
    Ok(Some((goal_id, identity))) =>
      if state.has_goal && goal_id == state.goal_id {
        match
          server.respond_get_result_payload(
            identity,
            @ros_types.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
            result_payload,
          ) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
        if !state.terminal_sent {
          match
            server.publish_goal_status(
              state.goal_id,
              @ros_types.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
              0,
              0U,
            ) {
            Ok(_) => state.terminal_sent = true
            Err(message) => return Err(message)
          }
        }
      }
    Ok(None) => ()
    Err(message) => return Err(message)
  }
  Ok(())
}

///|
fn test_action_hashes() -> @ros_types.RosActionTypeHashes {
  @ros_types.RosActionTypeHashes::from_parts(
    "RIHS01_1111111111111111111111111111111111111111111111111111111111111111", "RIHS01_2222222222222222222222222222222222222222222222222222222222222222",
    "RIHS01_3333333333333333333333333333333333333333333333333333333333333333", "RIHS01_4444444444444444444444444444444444444444444444444444444444444444",
    "RIHS01_5555555555555555555555555555555555555555555555555555555555555555", "RIHS01_6666666666666666666666666666666666666666666666666666666666666666",
    "RIHS01_7777777777777777777777777777777777777777777777777777777777777777", "RIHS01_8888888888888888888888888888888888888888888888888888888888888888",
  ).unwrap()
}

///|
async test "node action client and server use executor dispatch for all endpoints" {
  let fixture = managed_node_fixture()
  defer fixture.close()
  let executor = Executor::new()
  executor.add_node(fixture.client_node).unwrap()
  executor.add_node(fixture.server_node).unwrap()
  let spin = ManagedSpinState::new()
  let action = @ros_types.RosAction::from_name(
    "/fibonacci", "example_interfaces", "Fibonacci",
  ).unwrap()
  let hashes = test_action_hashes()
  @async.with_timeout(8000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin.result = executor.spin()
        spin.done = true
      }
      wait_executor_running(executor)
      let mut client_result : Result[RosActionClient, @errors.RosError] = Err(
        @errors.RosError::invalid_state("action client did not run"),
      )
      let mut server_result : Result[RosActionServer, @errors.RosError] = Err(
        @errors.RosError::invalid_state("action server did not run"),
      )
      @async.with_task_group() <| setup => {
        setup.spawn_bg() <| () => {
          client_result = fixture.client_node.create_action_client(
            action,
            hashes,
            timeout_ms=3000,
          )
        }
        setup.spawn_bg() <| () => {
          server_result = fixture.server_node.create_action_server(
            action,
            hashes,
            timeout_ms=3000,
          )
        }
      }
      let client = client_result.unwrap()
      let server = server_result.unwrap()
      assert_eq(fixture.client_node.middleware.dispatcher.route_count(), 8)
      assert_eq(fixture.server_node.middleware.dispatcher.route_count(), 8)
      assert_eq(
        fixture.client_node.middleware.participant.dispatcher.route_count(),
        0,
      )
      let state = TestActionServerState::{
        has_goal: false,
        goal_id: b"",
        feedback_sent: false,
        terminal_sent: false,
      }
      let feedback_writer = @cdr.Writer::new()
      feedback_writer.write_i32(42)
      let result_writer = @cdr.Writer::new()
      result_writer.write_i32(7)
      let timer = fixture.server_node
        .create_timer(10, async fn() {
          test_action_server_tick(
            server,
            state,
            feedback_writer.to_bytes(),
            result_writer.to_bytes(),
          )
        })
        .unwrap()
      let goal_id = Bytes::from_array([
        1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
      ])
      let goal_writer = @cdr.Writer::new()
      goal_writer.write_i32(6)
      let goal = client
        .send_goal_payload(goal_id, goal_writer.to_bytes())
        .unwrap()
      assert_true(goal.accepted())
      let feedback_payload = client.receive_goal_feedback_payload(goal).unwrap()
      let feedback_reader = @cdr.Reader::from_bytes(feedback_payload).unwrap()
      assert_eq(feedback_reader.read_i32(), Ok(42))
      let result_payload = client.get_result_payload(goal).unwrap()
      let result_reader = @cdr.Reader::from_bytes(result_payload).unwrap()
      assert_eq(result_reader.read_i8(), Ok(4))
      let status = client.receive_goal_terminal_status(goal).unwrap()
      assert_eq(status.status(), @ros_types.ROS_ACTION_GOAL_STATUS_SUCCEEDED)
      timer.cancel().unwrap()
      client.close().unwrap()
      server.close().unwrap()
      assert_eq(fixture.client_node.middleware.dispatcher.route_count(), 0)
      assert_eq(fixture.server_node.middleware.dispatcher.route_count(), 0)
      executor.shutdown()
      while !spin.done {
        @async.pause()
      }
    }
  })
  assert_eq(spin.result, Ok(()))
}

///|
priv struct MultiGoalActionState {
  mut goal1 : Bytes
  mut goal2 : Bytes
  mut saw_goal1 : Bool
  mut saw_goal2 : Bool
  mut feedback_sent : Bool
  mut status_sent : Bool
}

///|
async test "action client preserves interleaved feedback and multi-entry status for concurrent goals" {
  let fixture = managed_node_fixture()
  defer fixture.close()
  let executor = Executor::new()
  executor.add_node(fixture.client_node).unwrap()
  executor.add_node(fixture.server_node).unwrap()
  let spin = ManagedSpinState::new()
  let action = @ros_types.RosAction::from_name(
    "/fibonacci", "example_interfaces", "Fibonacci",
  ).unwrap()
  let hashes = test_action_hashes()
  @async.with_timeout(8000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin.result = executor.spin()
        spin.done = true
      }
      wait_executor_running(executor)
      let mut client_result : Result[RosActionClient, @errors.RosError] = Err(
        @errors.RosError::invalid_state("action client did not run"),
      )
      let mut server_result : Result[RosActionServer, @errors.RosError] = Err(
        @errors.RosError::invalid_state("action server did not run"),
      )
      @async.with_task_group() <| setup => {
        setup.spawn_bg() <| () => {
          client_result = fixture.client_node.create_action_client(
            action,
            hashes,
            timeout_ms=3000,
          )
        }
        setup.spawn_bg() <| () => {
          server_result = fixture.server_node.create_action_server(
            action,
            hashes,
            timeout_ms=3000,
          )
        }
      }
      let client = client_result.unwrap()
      let server = server_result.unwrap()
      let goal1 = Bytes::from_array([
        1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
      ])
      let goal2 = Bytes::from_array([
        16, 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1,
      ])
      let state = MultiGoalActionState::{
        goal1: b"",
        goal2: b"",
        saw_goal1: false,
        saw_goal2: false,
        feedback_sent: false,
        status_sent: false,
      }
      let timer = fixture.server_node
        .create_timer(5, async fn() {
          match server.take_send_goal_request_payload() {
            Ok(Some((request, identity))) => {
              match server.respond_send_goal(identity, true, 0, 0U) {
                Ok(_) => ()
                Err(message) => return Err(message)
              }
              let id = request.goal_id()
              if id == goal1 {
                state.goal1 = id
                state.saw_goal1 = true
              }
              if id == goal2 {
                state.goal2 = id
                state.saw_goal2 = true
              }
            }
            Ok(None) => ()
            Err(message) => return Err(message)
          }
          if state.saw_goal1 && state.saw_goal2 && !state.feedback_sent {
            let feedback_writer = @cdr.Writer::new()
            feedback_writer.write_i32(99)
            match
              server.publish_feedback_payload(
                state.goal2,
                feedback_writer.to_bytes(),
              ) {
              Ok(_) => ()
              Err(message) => return Err(message)
            }
            match
              server.publish_feedback_payload(
                state.goal1,
                feedback_writer.to_bytes(),
              ) {
              Ok(_) => ()
              Err(message) => return Err(message)
            }
            let second_writer = @cdr.Writer::new()
            second_writer.write_i32(100)
            match
              server.publish_feedback_payload(
                state.goal2,
                second_writer.to_bytes(),
              ) {
              Ok(_) => ()
              Err(message) => return Err(message)
            }
            state.feedback_sent = true
          }
          if state.saw_goal1 && state.saw_goal2 && !state.status_sent {
            let info1 = @ros_types.RosActionGoalInfo::new(state.goal1, 0, 0U)
            let info2 = @ros_types.RosActionGoalInfo::new(state.goal2, 0, 0U)
            let status_array = @ros_types.RosActionGoalStatusArray::new([
              @ros_types.RosActionGoalStatus::new(
                info2,
                @ros_types.ROS_ACTION_GOAL_STATUS_EXECUTING,
              ),
              @ros_types.RosActionGoalStatus::new(
                info1,
                @ros_types.ROS_ACTION_GOAL_STATUS_ACCEPTED,
              ),
              @ros_types.RosActionGoalStatus::new(
                info2,
                @ros_types.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
              ),
            ])
            let payload = match status_array.to_cdr_bytes() {
              Ok(value) => value
              Err(message) => return Err(message)
            }
            if server.status_publisher.publish(payload) is Err(message) {
              return Err(message)
            }
            state.status_sent = true
          }
          Ok(())
        })
        .unwrap()
      let goal_writer = @cdr.Writer::new()
      goal_writer.write_i32(6)
      let handle1 = client
        .send_goal_payload(goal1, goal_writer.to_bytes())
        .unwrap()
      let handle2 = client
        .send_goal_payload(goal2, goal_writer.to_bytes())
        .unwrap()
      assert_true(handle1.accepted() && handle2.accepted())
      let mut feedback1 : Result[Bytes, @errors.RosError] = Err(
        @errors.RosError::invalid_state("goal 1 feedback did not run"),
      )
      let mut feedback2 : Result[Bytes, @errors.RosError] = Err(
        @errors.RosError::invalid_state("goal 2 feedback did not run"),
      )
      @async.with_task_group() <| receivers => {
        receivers.spawn_bg() <| () => {
          feedback1 = client.receive_feedback_payload(goal1)
        }
        receivers.spawn_bg() <| () => {
          feedback2 = client.receive_feedback_payload(goal2)
        }
      }
      let payload1 = feedback1.unwrap()
      let payload2 = feedback2.unwrap()
      assert_eq(payload1[4:20].to_owned(), goal1)
      assert_eq(payload2[4:20].to_owned(), goal2)
      let mut status_goal1 : Result[
        @ros_types.RosActionGoalStatus,
        @errors.RosError,
      ] = Err(@errors.RosError::invalid_state("goal 1 status did not run"))
      let mut status_goal2 : Result[
        @ros_types.RosActionGoalStatus,
        @errors.RosError,
      ] = Err(@errors.RosError::invalid_state("goal 2 status did not run"))
      @async.with_task_group() <| receivers => {
        receivers.spawn_bg() <| () => {
          status_goal1 = client.receive_next_goal_status(goal1)
        }
        receivers.spawn_bg() <| () => {
          status_goal2 = client.receive_next_goal_status(goal2)
        }
      }
      assert_eq(
        status_goal1.unwrap().status(),
        @ros_types.ROS_ACTION_GOAL_STATUS_ACCEPTED,
      )
      assert_eq(
        status_goal2.unwrap().status(),
        @ros_types.ROS_ACTION_GOAL_STATUS_EXECUTING,
      )
      let remaining_status = client.receive_next_goal_status(goal2).unwrap()
      assert_eq(
        remaining_status.status(),
        @ros_types.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
      )
      timer.cancel().unwrap()
      client.close().unwrap()
      server.close().unwrap()
      executor.shutdown()
      while !spin.done {
        @async.pause()
      }
    }
  })
  assert_eq(spin.result, Ok(()))
}

///|
async test "executor releases nodes after spin so reattachment cannot double pump" {
  let helper = managed_node_fixture()
  defer helper.close()
  let executor = Executor::new()
  executor.add_node(helper.client_node).unwrap()
  let spin = ManagedSpinState::new()
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin.result = executor.spin()
        spin.done = true
      }
      wait_executor_running(executor)
      let second = executor.spin()
      match second {
        Err(error) => assert_eq(error.kind(), InvalidState)
        Ok(_) => fail("executor allowed concurrent double spin")
      }
      executor.shutdown()
      while !spin.done {
        @async.pause()
      }
    }
  })
  assert_eq(spin.result, Ok(()))
  // After spin end membership is released; the old executor has no nodes and
  // the node can attach to a new executor.
  assert_eq(executor.nodes.length(), 0)
  let executor2 = Executor::new()
  executor2.add_node(helper.client_node).unwrap()
  let executor3 = Executor::new()
  assert_true(executor3.add_node(helper.client_node) is Err(_))
  executor2.shutdown()
  executor3.add_node(helper.client_node).unwrap()
  executor3.shutdown()
  // Error spin also releases nodes.
  let helper2 = managed_node_fixture()
  defer helper2.close()
  let failing = Executor::new()
  failing.add_node(helper2.client_node).unwrap()
  ignore(
    helper2.client_node
    .create_timer(1, fn() {
      Err(@errors.RosError::invalid_state("timer stops spin"))
    })
    .unwrap(),
  )
  let failed = @async.with_timeout(2000, () => failing.spin())
  assert_true(failed is Err(_))
  assert_false(failing.is_running())
  let rereleased = failing.spin()
  assert_true(rereleased is Err(_))
  let executor4 = Executor::new()
  executor4.add_node(helper2.client_node).unwrap()
  executor4.shutdown()
}

///|
priv struct ManagedRaceResource {
  mut adopted : Bool
  mut released : Bool
}

///|
async test "node close racing managed endpoint creation rolls back new endpoint" {
  let fixture = managed_node_fixture()
  defer fixture.close()
  let node = fixture.client_node
  let mut started = false
  let mut proceed = false
  let mut created : ManagedRaceResource? = None
  let mut finished = false
  let mut result : Result[ManagedRaceResource, @errors.RosError] = Err(
    @errors.RosError::invalid_state("race did not run"),
  )
  @async.with_timeout(2000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        result = node.create_managed_endpoint(
          async fn() {
            started = true
            while !proceed {
              @async.pause()
            }
            let resource = ManagedRaceResource::{
              adopted: false,
              released: false,
            }
            created = Some(resource)
            Ok(resource)
          },
          fn(_node, resource) { resource.adopted = true },
          async fn(resource) {
            @async.pause()
            resource.released = true
            Ok(())
          },
        )
        finished = true
      }
      while !started {
        @async.pause()
      }
      node.close()
      proceed = true
      while !finished {
        @async.pause()
      }
    }
  })
  assert_true(result is Err(_))
  match created {
    Some(resource) => {
      assert_true(resource.released)
      assert_false(resource.adopted)
    }
    None => fail("race resource was not created")
  }
  assert_eq(node.service_clients.length(), 0)
}

///|
async test "closing node during managed discovery rejects factory without endpoint ghosts" {
  let fixture = managed_node_fixture()
  defer fixture.close()
  let service_type = managed_add_service_type("/race_service")
  let mut result : Result[@rmw_dds.RosServiceClient, @errors.RosError] = Err(
    @errors.RosError::invalid_state("factory did not run"),
  )
  let mut finished = false
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        result = fixture.client_node.create_service_client_for(
          service_type,
          timeout_ms=2000,
        )
        finished = true
      }
      while fixture.client_node.middleware.participant
            .local_endpoints()
            .length() <
            4 {
        @async.pause()
      }
      fixture.client_node.close()
      while !finished {
        @async.pause()
      }
    }
  })
  match result {
    Ok(_) => fail("managed factory succeeded after node close")
    Err(message) => assert_eq(message.kind(), InvalidState)
  }
  assert_eq(fixture.client_node.service_clients.length(), 0)
  assert_eq(
    fixture.client_node.middleware.participant.local_endpoints().length(),
    0,
  )
}
