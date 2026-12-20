///|
priv enum ServerEvent {
  Incoming(Result[(@rtps.Message, @socket.Addr), @errors.RosError])
  Tick
}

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
async fn main {
  let action_package = match @env.get_env_var("ROS2_MBT_ACTION_PACKAGE") {
    Some(value) => value
    None => "example_interfaces"
  }
  let type_hashes : @ros.RosActionTypeHashes = match action_package {
    "example_interfaces" =>
      {
        send_goal_request: "RIHS01_3d088942b413247db536576f0286768c6be8fcd5d0c9a5d544f359fba090a238",
        send_goal_response: "RIHS01_d8c07bb3d5b766fe4b43159c9a5222af5214e2fcc29229b991d826166c512be1",
        get_result_request: "RIHS01_c8a4f5e7d13b81286ee1043e2ecd084281cecf1ff06aaa799464f5f15479f003",
        get_result_response: "RIHS01_6021dc98ab9b4bbe395e48aa4de81ee5f68eb570f88358affcc648146668b24f",
        cancel_goal_request: "RIHS01_3d3c84653c1f96918086887e1dcb236faec88b81a5b14fd4cf4840065bcdf8af",
        cancel_goal_response: "RIHS01_35e682cf3f510e83c70a82a4aac888496dedee56773bf9d8e5e0aa81f9e1c960",
        feedback: "RIHS01_c1de71afd52e49a89c53d8262366884185bc0a02f78ce051c4e46b0a7fe59bb2",
        status: "RIHS01_6c1684b00f177d37438febe6e709fc4e2b0d4248dca4854946f9ed8b30cda83e",
      }
    "action_tutorials_interfaces" =>
      {
        send_goal_request: "RIHS01_cf867fa8462d62fc5436ec5605ff7894053a03a856d4bbaaef97808389ded602",
        send_goal_response: "RIHS01_7fbc4b8abac3cd2a14e146c4b635ecee917cb7ffcad38868d8afa4a31115b542",
        get_result_request: "RIHS01_b200a8bd0b94170de44d257a5147443fb863c3e608fcda16399e090018b1af0d",
        get_result_response: "RIHS01_b3385a6fc65e215c75cd72821baaf303335df6ead7c7be343d2f2ff94bdf29b6",
        cancel_goal_request: "RIHS01_3d3c84653c1f96918086887e1dcb236faec88b81a5b14fd4cf4840065bcdf8af",
        cancel_goal_response: "RIHS01_35e682cf3f510e83c70a82a4aac888496dedee56773bf9d8e5e0aa81f9e1c960",
        feedback: "RIHS01_e852234f7e7085fc3e14da27175b5b56a59463eea51e9146e8da58a5115f5f3d",
        status: "RIHS01_6c1684b00f177d37438febe6e709fc4e2b0d4248dca4854946f9ed8b30cda83e",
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
    @ros.RosAction::new("/fibonacci", action_package, "Fibonacci") {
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
  match
    participant.set_ros_node_identity("/demo", "moon_fibonacci_action_server") {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match participant.register_default_ros_discovery_info() {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  eprintln("FIBONACCI_ACTION_SERVER_READY")
  let mut server_result : Result[@transport.RosActionServer, @errors.RosError] = Err(
    @errors.RosError::invalid_state("action server creation did not run"),
  )
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      while true {
        ignore(participant.announce_spdp_once())
        ignore(participant.send_ros_discovery_heartbeats())
        @async.sleep(200)
      }
    }
    server_result = participant.create_action_server(action, type_hashes)
  }
  let server_result = match server_result {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }

  let mut result : Result[Unit, @errors.RosError] = Err(
    @errors.RosError::invalid_state("action server dispatcher stopped"),
  )
  let mut server_handle : @transport.RosActionServer? = None
  @async.with_task_group() <| group => {
    let events : @aqueue.Queue[ServerEvent] = Queue(kind=Unbounded)
    group.spawn_bg(no_wait=true) <| () => {
      while true {
        match participant.receive_discovery_once() {
          Ok(_) => ()
          Err(_) => return
        }
      }
    }
    group.spawn_bg(no_wait=true) <| () => {
      while true {
        let incoming = participant.receive_user_message()
        events.put(Incoming(incoming))
        if incoming is Err(_) {
          break
        }
      }
    }
    group.spawn_bg(no_wait=true) <| () => {
      while true {
        events.put(Tick)
        @async.sleep(200)
      }
    }

    server_handle = Some(server_result)
    let server : @transport.RosActionServer? = server_handle
    let mut has_goal = false
    let mut goal_id : Bytes = b""
    let mut goal_order = 0
    let mut sequence : Array[Int32] = []
    let mut finished_status : Int32? = None
    let mut cancel_requested = false
    let mut pending_result_goal_id : Bytes = b""
    let mut pending_result_identity : @rtps.SampleIdentity? = None

    while true {
      match events.get() {
        Tick => {
          match participant.announce_spdp_once() {
            Ok(_) => ()
            Err(message) => {
              result = Err(message)
              return
            }
          }
          match participant.send_ros_discovery_heartbeats() {
            Ok(_) => ()
            Err(message) => {
              result = Err(message)
              return
            }
          }
          match server {
            Some(action_server) if has_goal && finished_status is None =>
              if cancel_requested {
                match
                  action_server.publish_goal_status(
                    goal_id,
                    @ros.ROS_ACTION_GOAL_STATUS_CANCELED,
                    0,
                    0U,
                  ) {
                  Ok(_) => ()
                  Err(message) => {
                    result = Err(message)
                    return
                  }
                }
                finished_status = Some(@ros.ROS_ACTION_GOAL_STATUS_CANCELED)
                cancel_requested = false
                match pending_result_identity {
                  Some(identity) if pending_result_goal_id == goal_id =>
                    match
                      respond_pending_result(
                        action_server,
                        identity,
                        @ros.ROS_ACTION_GOAL_STATUS_CANCELED,
                        sequence,
                      ) {
                      Ok(_) => pending_result_identity = None
                      Err(message) => {
                        result = Err(message)
                        return
                      }
                    }
                  _ => ()
                }
                println("Canceled Fibonacci goal")
              } else if sequence.length() < goal_order {
                let next = sequence[sequence.length() - 1] +
                  sequence[sequence.length() - 2]
                sequence.push(next)
                match
                  action_server.publish_feedback_payload(
                    goal_id,
                    fibonacci_sequence_payload(sequence),
                  ) {
                  Ok(_) => ()
                  Err(message) => {
                    result = Err(message)
                    return
                  }
                }
                if sequence.length() == goal_order {
                  match
                    action_server.publish_goal_status(
                      goal_id,
                      @ros.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
                      0,
                      0U,
                    ) {
                    Ok(_) => ()
                    Err(message) => {
                      result = Err(message)
                      return
                    }
                  }
                  finished_status = Some(@ros.ROS_ACTION_GOAL_STATUS_SUCCEEDED)
                  match pending_result_identity {
                    Some(identity) if pending_result_goal_id == goal_id =>
                      match
                        respond_pending_result(
                          action_server,
                          identity,
                          @ros.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
                          sequence,
                        ) {
                        Ok(_) => pending_result_identity = None
                        Err(message) => {
                          result = Err(message)
                          return
                        }
                      }
                    _ => ()
                  }
                  println(
                    "Completed Fibonacci goal: " +
                    sequence.map(fn(v) { v.to_string() }).join(", "),
                  )
                }
              }
            _ => ()
          }
        }
        Incoming(Err(message)) => {
          result = Err(message)
          return
        }
        Incoming(Ok((message, source))) =>
          match server {
            Some(action_server) => {
              match action_server.handle_message(message, source) {
                Ok(_) => ()
                Err(message) => {
                  result = Err(message)
                  return
                }
              }
              match action_server.take_cancel_goal_request() {
                Ok(Some((cancel_request, cancel_identity))) => {
                  let cancel_goal_info = cancel_request.goal_info()
                  if has_goal &&
                    finished_status is None &&
                    cancel_goal_info.goal_id() == goal_id {
                    let response = match
                      @ros.RosCancelGoalResponse::new(0, [cancel_goal_info]) {
                      Ok(value) => value
                      Err(message) => {
                        result = Err(message)
                        return
                      }
                    }
                    match
                      action_server.respond_cancel_goal(
                        cancel_identity, response,
                      ) {
                      Ok(_) => cancel_requested = true
                      Err(message) => {
                        result = Err(message)
                        return
                      }
                    }
                  }
                }
                Ok(None) => ()
                Err(message) => {
                  result = Err(message)
                  return
                }
              }
              match action_server.take_get_result_request_payload() {
                Ok(Some((result_goal_id, result_identity))) =>
                  match finished_status {
                    Some(status) if has_goal && result_goal_id == goal_id =>
                      match
                        respond_pending_result(
                          action_server, result_identity, status, sequence,
                        ) {
                        Ok(_) => ()
                        Err(message) => {
                          result = Err(message)
                          return
                        }
                      }
                    _ => {
                      pending_result_goal_id = result_goal_id
                      pending_result_identity = Some(result_identity)
                    }
                  }
                Ok(None) => ()
                Err(message) => {
                  result = Err(message)
                  return
                }
              }
              if !has_goal || finished_status is Some(_) {
                match action_server.take_send_goal_request_payload() {
                  Ok(Some((send_goal_request, goal_identity))) => {
                    let reader = match
                      @cdr.Reader::from_bytes(send_goal_request.goal_payload()) {
                      Ok(value) => value
                      Err(message) => {
                        result = Err(message)
                        return
                      }
                    }
                    let order = match reader.read_i32() {
                      Ok(value) => value
                      Err(message) => {
                        result = Err(message)
                        return
                      }
                    }
                    match
                      action_server.respond_send_goal(
                        goal_identity, true, 0, 0U,
                      ) {
                      Ok(_) => ()
                      Err(message) => {
                        result = Err(message)
                        return
                      }
                    }
                    goal_id = send_goal_request.goal_id()
                    goal_order = order
                    cancel_requested = false
                    sequence = if order <= 0 {
                      []
                    } else if order == 1 {
                      [0]
                    } else {
                      [0, 1]
                    }
                    has_goal = true
                    finished_status = None
                    match
                      action_server.publish_goal_status(
                        goal_id,
                        @ros.ROS_ACTION_GOAL_STATUS_ACCEPTED,
                        0,
                        0U,
                      ) {
                      Ok(_) => ()
                      Err(message) => {
                        result = Err(message)
                        return
                      }
                    }
                    match
                      action_server.publish_goal_status(
                        goal_id,
                        @ros.ROS_ACTION_GOAL_STATUS_EXECUTING,
                        0,
                        0U,
                      ) {
                      Ok(_) => ()
                      Err(message) => {
                        result = Err(message)
                        return
                      }
                    }
                    if sequence.length() >= goal_order {
                      match
                        action_server.publish_goal_status(
                          goal_id,
                          @ros.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
                          0,
                          0U,
                        ) {
                        Ok(_) => ()
                        Err(message) => {
                          result = Err(message)
                          return
                        }
                      }
                      finished_status = Some(
                        @ros.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
                      )
                    }
                    println(
                      "Accepted Fibonacci goal order " + order.to_string(),
                    )
                  }
                  Ok(None) => ()
                  Err(message) => {
                    result = Err(message)
                    return
                  }
                }
              }
            }
            None => ()
          }
      }
    }
  }
  match result {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
  match server_handle {
    Some(action_server) =>
      match action_server.close() {
        Ok(_) => ()
        Err(message) => println(message.to_string())
      }
    None => ()
  }
  participant.close()
}
