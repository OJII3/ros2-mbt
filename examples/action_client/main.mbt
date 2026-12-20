///|
const ACTION_CLIENT_DISCOVERY_SETTLE_MS : Int32 = 1000

///|
async fn receive_fibonacci_feedback(
  client : @transport.RosActionClient,
  goal : @transport.RosActionGoalHandle,
) -> Result[Array[Int32], @errors.RosError] {
  let payload = match client.receive_goal_feedback_payload(goal) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let sequence_length = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if sequence_length < 0 || sequence_length > reader.remaining() / 4 {
    return Err(
      @errors.RosError::invalid_data(
        "invalid Fibonacci feedback sequence length",
      ),
    )
  }
  let sequence : Array[Int32] = []
  for _ in 0..<sequence_length {
    match reader.read_i32() {
      Ok(value) => sequence.push(value)
      Err(message) => return Err(message)
    }
  }
  Ok(sequence)
}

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
async fn main {
  let cancel_requested = @env.get_env_var("ROS2_MBT_CANCEL_GOAL") == Some("1")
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
      0x4D,
      0x42,
      0x54,
      0x52,
      0x50,
      0x53,
      0,
      0,
      0,
      0,
      0,
      if cancel_requested {
        47
      } else {
        46
      },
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
        participant_id: 46U,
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
      participant, "/demo", "moon_fibonacci_action_client",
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
  match
    with_executor(executor, async fn() {
      let action_client = match node.create_action_client(action, type_hashes) {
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
      let goal_order = 6
      let send_goal_writer = @cdr.Writer::new()
      send_goal_writer.write_i32(goal_order)
      let goal = match
        action_client.send_goal_payload(goal_id, send_goal_writer.to_bytes()) {
        Ok(value) => value
        Err(message) => {
          println(message.to_string())
          ignore(action_client.close())
          return Ok(())
        }
      }
      println("Fibonacci goal accepted: " + goal.accepted().to_string())
      if !goal.accepted() {
        ignore(action_client.close())
        return Ok(())
      }
      let feedback_sequence = match
        receive_fibonacci_feedback(action_client, goal) {
        Ok(value) => value
        Err(message) => {
          println(message.to_string())
          ignore(action_client.close())
          return Ok(())
        }
      }
      println(
        "Fibonacci feedback: [" + format_int_sequence(feedback_sequence) + "]",
      )
      if cancel_requested {
        let cancel_response = match
          action_client.request_cancel_goal(goal.goal_id()) {
          Ok(value) => value
          Err(message) => {
            println(message.to_string())
            ignore(action_client.close())
            return Ok(())
          }
        }
        let found_goal = cancel_response
          .goals_canceling()
          .any(fn(canceled_goal) { canceled_goal.goal_id() == goal.goal_id() })
        if !found_goal {
          println("CancelGoal response did not include the requested goal")
          ignore(action_client.close())
          return Ok(())
        }
        let cancel_return_code = cancel_response.return_code()
        println(
          "Fibonacci cancel return code: " + cancel_return_code.to_string(),
        )
        if cancel_return_code != 0 {
          ignore(action_client.close())
          return Ok(())
        }
      }
      let get_result_payload = match action_client.get_result_payload(goal) {
        Ok(value) => value
        Err(message) => {
          println(message.to_string())
          ignore(action_client.close())
          return Ok(())
        }
      }
      let get_result_reader = match
        @cdr.Reader::from_bytes(get_result_payload) {
        Ok(value) => value
        Err(message) => {
          println(message.to_string())
          ignore(action_client.close())
          return Ok(())
        }
      }
      let status = match get_result_reader.read_i8() {
        Ok(value) => value
        Err(message) => {
          println(message.to_string())
          ignore(action_client.close())
          return Ok(())
        }
      }
      let sequence_length = match get_result_reader.read_u32() {
        Ok(value) => value.reinterpret_as_int()
        Err(message) => {
          println(message.to_string())
          ignore(action_client.close())
          return Ok(())
        }
      }
      if sequence_length < 0 ||
        sequence_length > get_result_reader.remaining() / 4 {
        println("invalid Fibonacci result sequence length")
        ignore(action_client.close())
        return Ok(())
      }
      let sequence : Array[Int32] = []
      for _ in 0..<sequence_length {
        match get_result_reader.read_i32() {
          Ok(value) => sequence.push(value)
          Err(message) => {
            println(message.to_string())
            ignore(action_client.close())
            return Ok(())
          }
        }
      }
      println("Fibonacci result status: " + status.to_string())
      println("Fibonacci result: [" + format_int_sequence(sequence) + "]")
      let status_topic_goal_status = match
        action_client.receive_goal_terminal_status(goal) {
        Ok(value) => value
        Err(message) => {
          println(message.to_string())
          ignore(action_client.close())
          return Ok(())
        }
      }
      if status_topic_goal_status.status() != status {
        println(
          "Fibonacci result and GoalStatusArray reported different terminal states",
        )
        ignore(action_client.close())
        return Ok(())
      }
      println(
        "Fibonacci status topic: " +
        status_topic_goal_status.status().to_string(),
      )
      action_client.close()
    }) {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
  node.close()
}
