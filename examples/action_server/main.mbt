///|
fn fibonacci_sequence_payload(sequence : Array[Int32]) -> Bytes {
  let writer = @cdr.Writer::new()
  writer.write_u32(sequence.length().reinterpret_as_uint())
  for value in sequence {
    writer.write_i32(value)
  }
  writer.to_bytes()
}

///|
priv struct FibonacciServerState {
  mut has_goal : Bool
  mut goal_id : Bytes
  mut goal_order : Int32
  mut sequence : Array[Int32]
  mut finished_status : Int32?
  mut cancel_requested : Bool
  mut pending_result_goal_id : Bytes
  mut pending_result_identity : @rtps.SampleIdentity?
}

///|
fn FibonacciServerState::new() -> FibonacciServerState {
  {
    has_goal: false,
    goal_id: b"",
    goal_order: 0,
    sequence: [],
    finished_status: None,
    cancel_requested: false,
    pending_result_goal_id: b"",
    pending_result_identity: None,
  }
}

///|
async fn respond_pending_result(
  server : @transport.RosActionServer,
  identity : @rtps.SampleIdentity,
  status : Int32,
  sequence : Array[Int32],
) -> Result[Unit, @errors.RosError] {
  server.respond_get_result_payload(
    identity,
    status,
    fibonacci_sequence_payload(sequence),
  )
}

///|
async fn fibonacci_server_tick(
  server : @transport.RosActionServer,
  state : FibonacciServerState,
) -> Result[Unit, @errors.RosError] {
  match server.take_cancel_goal_request() {
    Ok(Some((cancel_request, cancel_identity))) => {
      let cancel_goal_info = cancel_request.goal_info()
      if state.has_goal &&
        state.finished_status is None &&
        cancel_goal_info.goal_id() == state.goal_id {
        let response = @ros.RosCancelGoalResponse::new(0, [cancel_goal_info])
        match server.respond_cancel_goal(cancel_identity, response) {
          Ok(_) => state.cancel_requested = true
          Err(message) => return Err(message)
        }
      }
    }
    Ok(None) => ()
    Err(message) => return Err(message)
  }
  match server.take_get_result_request_payload() {
    Ok(Some((result_goal_id, result_identity))) =>
      match state.finished_status {
        Some(status) if state.has_goal && result_goal_id == state.goal_id =>
          match
            respond_pending_result(
              server,
              result_identity,
              status,
              state.sequence,
            ) {
            Ok(_) => ()
            Err(message) => return Err(message)
          }
        _ => {
          state.pending_result_goal_id = result_goal_id
          state.pending_result_identity = Some(result_identity)
        }
      }
    Ok(None) => ()
    Err(message) => return Err(message)
  }
  if !state.has_goal || state.finished_status is Some(_) {
    match server.take_send_goal_request_payload() {
      Ok(Some((send_goal_request, goal_identity))) => {
        let reader = match
          @cdr.Reader::from_bytes(send_goal_request.goal_payload()) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        let order = match reader.read_i32() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        match server.respond_send_goal(goal_identity, true, 0, 0U) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
        state.goal_id = send_goal_request.goal_id()
        state.goal_order = order
        state.cancel_requested = false
        state.sequence = if order <= 0 {
          []
        } else if order == 1 {
          [0]
        } else {
          [0, 1]
        }
        state.has_goal = true
        state.finished_status = None
        match
          server.publish_goal_status(
            state.goal_id,
            @ros.ROS_ACTION_GOAL_STATUS_ACCEPTED,
            0,
            0U,
          ) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
        match
          server.publish_goal_status(
            state.goal_id,
            @ros.ROS_ACTION_GOAL_STATUS_EXECUTING,
            0,
            0U,
          ) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
        if state.sequence.length() >= state.goal_order {
          match
            server.publish_goal_status(
              state.goal_id,
              @ros.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
              0,
              0U,
            ) {
            Ok(_) => ()
            Err(message) => return Err(message)
          }
          state.finished_status = Some(@ros.ROS_ACTION_GOAL_STATUS_SUCCEEDED)
        }
        println("Accepted Fibonacci goal order " + order.to_string())
      }
      Ok(None) => ()
      Err(message) => return Err(message)
    }
  }
  if state.has_goal && state.finished_status is None {
    if state.cancel_requested {
      match
        server.publish_goal_status(
          state.goal_id,
          @ros.ROS_ACTION_GOAL_STATUS_CANCELED,
          0,
          0U,
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
      state.finished_status = Some(@ros.ROS_ACTION_GOAL_STATUS_CANCELED)
      state.cancel_requested = false
      match state.pending_result_identity {
        Some(identity) if state.pending_result_goal_id == state.goal_id =>
          match
            respond_pending_result(
              server,
              identity,
              @ros.ROS_ACTION_GOAL_STATUS_CANCELED,
              state.sequence,
            ) {
            Ok(_) => state.pending_result_identity = None
            Err(message) => return Err(message)
          }
        _ => ()
      }
      println("Canceled Fibonacci goal")
    } else if state.sequence.length() < state.goal_order {
      let next = state.sequence[state.sequence.length() - 1] +
        state.sequence[state.sequence.length() - 2]
      state.sequence.push(next)
      match
        server.publish_feedback_payload(
          state.goal_id,
          fibonacci_sequence_payload(state.sequence),
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
      if state.sequence.length() == state.goal_order {
        match
          server.publish_goal_status(
            state.goal_id,
            @ros.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
            0,
            0U,
          ) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
        state.finished_status = Some(@ros.ROS_ACTION_GOAL_STATUS_SUCCEEDED)
        match state.pending_result_identity {
          Some(identity) if state.pending_result_goal_id == state.goal_id =>
            match
              respond_pending_result(
                server,
                identity,
                @ros.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
                state.sequence,
              ) {
              Ok(_) => state.pending_result_identity = None
              Err(message) => return Err(message)
            }
          _ => ()
        }
        println(
          "Completed Fibonacci goal: " +
          state.sequence.map(fn(v) { v.to_string() }).join(", "),
        )
      }
    }
  }
  Ok(())
}

///|
async fn with_executor(
  executor : @transport.Executor,
  operation : async () -> Result[Unit, @errors.RosError],
) -> Result[Unit, @errors.RosError] {
  let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
  let mut spin_done = false
  let mut operation_result : Result[Unit, @errors.RosError] = Ok(())
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      spin_result = executor.spin()
      spin_done = true
    }
    while !executor.is_running() {
      @async.pause()
    }
    operation_result = operation()
    executor.shutdown()
    while !spin_done {
      @async.pause()
    }
  }
  match operation_result {
    Err(message) => Err(message)
    Ok(_) => spin_result
  }
}

///|
async fn main {
  let action_package = match @env.get_env_var("ROS2_MBT_ACTION_PACKAGE") {
    Some(value) => value
    None => "example_interfaces"
  }
  let type_hashes : @ros.RosActionTypeHashes = match action_package {
    "example_interfaces" =>
      match
        @ros.RosActionTypeHashes::from_parts(
          "RIHS01_3d088942b413247db536576f0286768c6be8fcd5d0c9a5d544f359fba090a238",
          "RIHS01_d8c07bb3d5b766fe4b43159c9a5222af5214e2fcc29229b991d826166c512be1",
          "RIHS01_c8a4f5e7d13b81286ee1043e2ecd084281cecf1ff06aaa799464f5f15479f003",
          "RIHS01_6021dc98ab9b4bbe395e48aa4de81ee5f68eb570f88358affcc648146668b24f",
          "RIHS01_3d3c84653c1f96918086887e1dcb236faec88b81a5b14fd4cf4840065bcdf8af",
          "RIHS01_35e682cf3f510e83c70a82a4aac888496dedee56773bf9d8e5e0aa81f9e1c960",
          "RIHS01_c1de71afd52e49a89c53d8262366884185bc0a02f78ce051c4e46b0a7fe59bb2",
          "RIHS01_6c1684b00f177d37438febe6e709fc4e2b0d4248dca4854946f9ed8b30cda83e",
        ) {
        Ok(value) => value
        Err(message) => {
          println(message.to_string())
          return
        }
      }
    "action_tutorials_interfaces" =>
      match
        @ros.RosActionTypeHashes::from_parts(
          "RIHS01_cf867fa8462d62fc5436ec5605ff7894053a03a856d4bbaaef97808389ded602",
          "RIHS01_7fbc4b8abac3cd2a14e146c4b635ecee917cb7ffcad38868d8afa4a31115b542",
          "RIHS01_b200a8bd0b94170de44d257a5147443fb863c3e608fcda16399e090018b1af0d",
          "RIHS01_b3385a6fc65e215c75cd72821baaf303335df6ead7c7be343d2f2ff94bdf29b6",
          "RIHS01_3d3c84653c1f96918086887e1dcb236faec88b81a5b14fd4cf4840065bcdf8af",
          "RIHS01_35e682cf3f510e83c70a82a4aac888496dedee56773bf9d8e5e0aa81f9e1c960",
          "RIHS01_e852234f7e7085fc3e14da27175b5b56a59463eea51e9146e8da58a5115f5f3d",
          "RIHS01_6c1684b00f177d37438febe6e709fc4e2b0d4248dca4854946f9ed8b30cda83e",
        ) {
        Ok(value) => value
        Err(message) => {
          println(message.to_string())
          return
        }
      }
    _ => {
      println("unsupported ROS action package: " + action_package)
      return
    }
  }
  let config = match @config.load() {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let prefix = match
    @rtps.GuidPrefix::from_array([
      0x4D, 0x42, 0x54, 0x52, 0x50, 0x53, 0, 0, 0, 0, 0, 49,
    ]) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let vendor_id = @rtps.VendorId::new(1, 15)
  let action = match
    @ros.RosAction::from_name("/fibonacci", action_package, "Fibonacci") {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let participant = match
    @transport.RosParticipant::new_ddsi(
      {
        guid_prefix: prefix,
        vendor_id,
        domain_id: config.domain_id,
        participant_id: 49U,
        ip: config.ip,
        lease_seconds: 60,
        first_sequence_number: 1L,
      },
      multicast_interface?=config.multicast_interface,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let node = match
    @transport.RosNode::new(
      participant, "/demo", "moon_fibonacci_action_server",
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let executor = @transport.Executor::new()
  match executor.add_node(node) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      node.close()
      return
    }
  }
  eprintln("FIBONACCI_ACTION_SERVER_READY")
  match
    with_executor(executor, async fn() {
      let server = match node.create_action_server(action, type_hashes) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let state = FibonacciServerState::new()
      let timer = match
        node.create_timer(100, async fn() {
          fibonacci_server_tick(server, state)
        }) {
        Ok(value) => value
        Err(message) => {
          ignore(server.close())
          return Err(message)
        }
      }
      while executor.is_running() {
        @async.sleep(100)
      }
      match timer.cancel() {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
      match server.send_heartbeats() {
        Ok(_) => ()
        Err(_) => ()
      }
      server.close()
    }) {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
  node.close()
}
