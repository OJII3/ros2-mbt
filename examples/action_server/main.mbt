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
  action_type : @ros.RosActionType[
    @example_interfaces.FibonacciGoal,
    @example_interfaces.FibonacciResult,
    @example_interfaces.FibonacciFeedback,
  ],
  identity : @rtps.SampleIdentity,
  status : Int32,
  sequence : Array[Int32],
) -> Result[Unit, @errors.RosError] {
  server.respond_get_result(
    action_type,
    identity,
    status,
    @example_interfaces.FibonacciResult::new(sequence),
  )
}

///|
async fn fibonacci_server_tick(
  server : @transport.RosActionServer,
  action_type : @ros.RosActionType[
    @example_interfaces.FibonacciGoal,
    @example_interfaces.FibonacciResult,
    @example_interfaces.FibonacciFeedback,
  ],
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
  match server.take_get_result_request(action_type) {
    Ok(Some((result_goal_id, result_identity))) =>
      match state.finished_status {
        Some(status) if state.has_goal && result_goal_id == state.goal_id =>
          match
            respond_pending_result(
              server,
              action_type,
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
    match server.take_send_goal_request(action_type) {
      Ok(Some((send_goal_request, goal_identity))) => {
        let order = send_goal_request.goal().order()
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
              action_type,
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
        server.publish_feedback(
          action_type,
          state.goal_id,
          @example_interfaces.FibonacciFeedback::new(state.sequence),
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
                action_type,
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
  let action_type = match
    @example_interfaces.fibonacci_action_type(action_package) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let type_hashes = match
    @example_interfaces.fibonacci_action_hashes(action_package) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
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
  let node = match
    @transport.RosNode::new_ddsi(
      "/demo",
      "moon_fibonacci_action_server",
      domain_id=config.domain_id,
      participant_id=49U,
      ip=config.ip,
      multicast_interface?=config.multicast_interface,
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
      ignore(node.dispose_and_close())
      return
    }
  }
  eprintln("FIBONACCI_ACTION_SERVER_READY")
  match
    with_executor(executor, async fn() {
      let server = match
        node.create_action_server_for(action_type, type_hashes) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let state = FibonacciServerState::new()
      let timer = match
        node.create_timer(100, async fn() {
          fibonacci_server_tick(server, action_type, state)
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
  match node.dispose_and_close() {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
}
