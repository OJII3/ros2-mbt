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
  let client_prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let server_prefix = @rtps.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let vendor_id = @rtps.VendorId::new(1, 15)
  let participant_id = @rtps.EntityId::new(b"prt", 0xC1).unwrap()
  let spdp_reader = @rtps.EntityId::new(
    b"\x00\x01\x00",
    @rtps.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let spdp_writer = @rtps.EntityId::new(
    b"\x00\x01\x00",
    @rtps.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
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
  let client_data = @rtps.SpdpParticipantData::new(
    @rtps.Guid::new(client_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    0,
  )
  client_data.add_metatraffic_unicast(client_discovery_locator)
  let server_data = @rtps.SpdpParticipantData::new(
    @rtps.Guid::new(server_prefix, participant_id),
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
  let client_participant = RosParticipant::from_discovery_session(
    client_session, client_user_socket,
  ).unwrap()
  let server_participant = RosParticipant::from_discovery_session(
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
  server : RosServiceServer,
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
        fixture.client_node.middleware.backend.wait_for_discovery(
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
      fixture.server_node.middleware.backend.announce_spdp_once().unwrap()
      let graph = match
        fixture.client_node.middleware.backend.wait_for_discovery(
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
      let mut client1_result : Result[RosServiceClient, @errors.RosError] = Err(
        @errors.RosError::invalid_state("client 1 creation did not run"),
      )
      let mut client2_result : Result[RosServiceClient, @errors.RosError] = Err(
        @errors.RosError::invalid_state("client 2 creation did not run"),
      )
      let mut server1_result : Result[RosServiceServer, @errors.RosError] = Err(
        @errors.RosError::invalid_state("server 1 creation did not run"),
      )
      let mut server2_result : Result[RosServiceServer, @errors.RosError] = Err(
        @errors.RosError::invalid_state("server 2 creation did not run"),
      )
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
      client1.close().unwrap()
      client2.close().unwrap()
      server1.close().unwrap()
      server2.close().unwrap()
      executor.shutdown()
      while !spin.done {
        @async.pause()
      }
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
      let mut servers_result : Result[Array[RosServiceServer], @errors.RosError] = Err(
        @errors.RosError::invalid_state("parameter servers did not run"),
      )
      @async.with_task_group() <| setup => {
        setup.spawn_bg() <| () => {
          client_result = fixture.client_node.create_parameter_client(
            "/node",
            timeout_ms=3000,
          )
        }
        setup.spawn_bg() <| () => {
          let servers : Array[RosServiceServer] = []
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
      executor.shutdown()
      while !spin.done {
        @async.pause()
      }
    }
  })
  assert_eq(spin.result, Ok(()))
}
