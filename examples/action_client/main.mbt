///|
const ACTION_CLIENT_DISCOVERY_SETTLE_MS : Int32 = 1000

///|
fn format_int_sequence(sequence : Array[Int32]) -> String {
  sequence.map(fn(value) { value.to_string() }).join(", ")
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
async fn run_fibonacci_client(
  action_client : @transport.RosActionClient,
  action_type : @ros.RosActionType[
    @example_interfaces.FibonacciGoal,
    @example_interfaces.FibonacciResult,
    @example_interfaces.FibonacciFeedback,
  ],
  goal_id : Bytes,
  goal_order : Int32,
  cancel_requested : Bool,
) -> Result[Unit, @errors.RosError] {
  let goal = match
    action_client.send_goal(
      action_type,
      goal_id,
      @example_interfaces.FibonacciGoal::new(goal_order),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  println("Fibonacci goal accepted: " + goal.accepted().to_string())
  if !goal.accepted() {
    return Ok(())
  }
  let feedback = match action_client.receive_goal_feedback(action_type, goal) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  println(
    "Fibonacci feedback: [" + format_int_sequence(feedback.sequence()) + "]",
  )
  if cancel_requested {
    let cancel_response = match action_client.cancel_goal(action_type, goal) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let found_goal = cancel_response
      .goals_canceling()
      .any(fn(canceled_goal) { canceled_goal.goal_id() == goal.goal_id() })
    if !found_goal {
      println("CancelGoal response did not include the requested goal")
      return Ok(())
    }
    let cancel_return_code = cancel_response.return_code()
    println("Fibonacci cancel return code: " + cancel_return_code.to_string())
    if cancel_return_code != 0 {
      return Ok(())
    }
  }
  let result = match action_client.get_result(action_type, goal) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let status = result.status()
  let sequence = result.result().sequence()
  println("Fibonacci result status: " + status.to_string())
  println("Fibonacci result: [" + format_int_sequence(sequence) + "]")
  let status_topic_goal_status = match
    action_client.receive_goal_terminal_status(goal) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if status_topic_goal_status.status() != status {
    println(
      "Fibonacci result and GoalStatusArray reported different terminal states",
    )
    return Ok(())
  }
  println(
    "Fibonacci status topic: " + status_topic_goal_status.status().to_string(),
  )
  Ok(())
}

///|
async fn main {
  let cancel_requested = @env.get_env_var("ROS2_MBT_CANCEL_GOAL") == Some("1")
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
      "moon_fibonacci_action_client",
      domain_id=config.domain_id,
      participant_id=if cancel_requested { 47U } else { 46U },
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
  match
    with_executor(executor, async fn() {
      let action_client = match
        node.create_action_client_for(action_type, type_hashes) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      @async.sleep(ACTION_CLIENT_DISCOVERY_SETTLE_MS)
      let goal_id = Bytes::from_array([
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        if cancel_requested {
          17
        } else {
          16
        },
      ])
      let operation_result = run_fibonacci_client(
        action_client, action_type, goal_id, 6, cancel_requested,
      )
      let close_result = action_client.close()
      match operation_result {
        Err(message) => Err(message)
        Ok(_) => close_result
      }
    }) {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
  match node.dispose_and_close() {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
}
