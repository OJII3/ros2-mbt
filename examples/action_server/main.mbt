///|
/// A Fibonacci action server built on `RosActionServer`.
///
/// This is the MoonBit counterpart of `scripts/ros2_fibonacci_action_server.py`;
/// it serves `example_interfaces/action/Fibonacci` (or the
/// `action_tutorials_interfaces` variant selected by
/// `ROS2_MBT_ACTION_PACKAGE`) for the MoonBit action client example.
priv enum ServerEvent {
  Incoming(Result[(@rtps.Message, @socket.Addr), @errors.RosError])
  Discovered(Result[@transport.RosActionServerEndpoints, @errors.RosError])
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
fn action_server_wire_format(
  participant : @transport.RosParticipant,
  client_endpoint : @rtps.SedpEndpointData,
) -> @transport.RosServiceWireFormat {
  match
    participant
    .graph()
    .participant_vendor_id(client_endpoint.participant_guid()) {
    Some(vendor) if vendor == @rtps.VendorId::new(1, 16) => CycloneDdsPayload
    _ => DdsRpcInline
  }
}

///|
async fn main {
  let action_package = match @env.get_env_var("ROS2_MBT_ACTION_PACKAGE") {
    Some(value) => value
    None => "example_interfaces"
  }
  let (
    feedback_type_hash,
    send_goal_request_type_hash,
    send_goal_response_type_hash,
    get_result_request_type_hash,
    get_result_response_type_hash,
  ) = match action_package {
    "example_interfaces" =>
      (
        "RIHS01_c1de71afd52e49a89c53d8262366884185bc0a02f78ce051c4e46b0a7fe59bb2",
        "RIHS01_3d088942b413247db536576f0286768c6be8fcd5d0c9a5d544f359fba090a238",
        "RIHS01_d8c07bb3d5b766fe4b43159c9a5222af5214e2fcc29229b991d826166c512be1",
        "RIHS01_c8a4f5e7d13b81286ee1043e2ecd084281cecf1ff06aaa799464f5f15479f003",
        "RIHS01_6021dc98ab9b4bbe395e48aa4de81ee5f68eb570f88358affcc648146668b24f",
      )
    "action_tutorials_interfaces" =>
      (
        "RIHS01_e852234f7e7085fc3e14da27175b5b56a59463eea51e9146e8da58a5115f5f3d",
        "RIHS01_cf867fa8462d62fc5436ec5605ff7894053a03a856d4bbaaef97808389ded602",
        "RIHS01_7fbc4b8abac3cd2a14e146c4b635ecee917cb7ffcad38868d8afa4a31115b542",
        "RIHS01_b200a8bd0b94170de44d257a5147443fb863c3e608fcda16399e090018b1af0d",
        "RIHS01_b3385a6fc65e215c75cd72821baaf303335df6ead7c7be343d2f2ff94bdf29b6",
      )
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
  let send_goal = action.send_goal_service()
  let get_result = action.get_result_service()
  let cancel_goal = action.cancel_goal_service()
  let feedback_topic = action.feedback_topic()
  let status_topic = action.status_topic()
  let send_goal_request_id = @rtps.EntityId::new(b"\x00\x00\x30", 0x03).unwrap()
  let send_goal_response_id = @rtps.EntityId::new(b"\x00\x00\x31", 0x04).unwrap()
  let get_result_request_id = @rtps.EntityId::new(b"\x00\x00\x32", 0x03).unwrap()
  let get_result_response_id = @rtps.EntityId::new(b"\x00\x00\x33", 0x04).unwrap()
  let cancel_goal_request_id = @rtps.EntityId::new(b"\x00\x00\x34", 0x03).unwrap()
  let cancel_goal_response_id = @rtps.EntityId::new(b"\x00\x00\x35", 0x04).unwrap()
  let feedback_writer_id = @rtps.EntityId::new(b"\x00\x00\x36", 0x03).unwrap()
  let status_writer_id = @rtps.EntityId::new(b"\x00\x00\x37", 0x03).unwrap()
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
  match
    participant.register_service_server(
      send_goal,
      send_goal_request_id,
      send_goal_response_id,
      request_type_hash=send_goal_request_type_hash,
      response_type_hash=send_goal_response_type_hash,
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match
    participant.register_service_server(
      get_result,
      get_result_request_id,
      get_result_response_id,
      request_type_hash=get_result_request_type_hash,
      response_type_hash=get_result_response_type_hash,
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match
    participant.register_service_server(
      cancel_goal,
      cancel_goal_request_id,
      cancel_goal_response_id,
      request_type_hash="RIHS01_3d3c84653c1f96918086887e1dcb236faec88b81a5b14fd4cf4840065bcdf8af",
      response_type_hash="RIHS01_35e682cf3f510e83c70a82a4aac888496dedee56773bf9d8e5e0aa81f9e1c960",
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match
    participant.register_topic_endpoint(
      feedback_topic,
      Publication,
      feedback_writer_id,
      @rtps.SedpQos::new(
        @rtps.RELIABILITY_RELIABLE,
        @rtps.DURABILITY_VOLATILE,
        @rtps.HISTORY_KEEP_LAST,
        10,
      ),
      type_hash=feedback_type_hash,
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match
    participant.register_topic_endpoint(
      status_topic,
      Publication,
      status_writer_id,
      @rtps.SedpQos::new(
        @rtps.RELIABILITY_RELIABLE,
        @rtps.DURABILITY_TRANSIENT_LOCAL,
        @rtps.HISTORY_KEEP_LAST,
        1,
      ),
      type_hash="RIHS01_6c1684b00f177d37438febe6e709fc4e2b0d4248dca4854946f9ed8b30cda83e",
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }

  let mut result : Result[Unit, @errors.RosError] = Err(
    @errors.RosError::invalid_state("action server dispatcher stopped"),
  )
  @async.with_task_group() <| group => {
    let events : @aqueue.Queue[ServerEvent] = Queue(kind=Unbounded)
    group.spawn_bg(no_wait=true) <| () => {
      let discovered = @transport.RosActionServerEndpoints::discover(
        participant, action,
      )
      events.put(Discovered(discovered))
      if discovered is Ok(_) {
        while true {
          match participant.receive_discovery_once() {
            Ok(_) => ()
            Err(message) => {
              events.put(Discovered(Err(message)))
              break
            }
          }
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

    let mut server : @transport.RosActionServer? = None
    let early_messages : Array[(@rtps.Message, @socket.Addr)] = []
    let mut has_goal = false
    let mut goal_id : Bytes = b""
    let mut goal_order = 0
    let mut sequence : Array[Int32] = []
    let mut finished_status : Int32? = None
    let mut cancel_requested = false
    // GetResult requests that arrive before the goal finishes are retained
    // and answered when the terminal status is published, like rclpy.
    let mut pending_result_goal_id : Bytes = b""
    let mut pending_result_identity : @rtps.SampleIdentity? = None
    eprintln("FIBONACCI_ACTION_SERVER_READY")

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
        Discovered(Err(message)) | Incoming(Err(message)) => {
          result = Err(message)
          return
        }
        Discovered(Ok(endpoints)) => {
          let user_socket = participant.user_socket()
          let send_goal_server = match
            @transport.RosServiceServer::new(
              {
                service: send_goal,
                request_socket: user_socket,
                response_socket: user_socket,
                guid_prefix: prefix,
                vendor_id,
                request_reader_id: send_goal_request_id,
                request_publication: endpoints.send_goal_request_publication(),
                response_writer_id: send_goal_response_id,
                response_subscription: endpoints.send_goal_response_subscription(),
                first_response_sequence_number: 1L,
              },
              wire_format=action_server_wire_format(
                participant,
                endpoints.send_goal_request_publication(),
              ),
            ) {
            Ok(value) => value
            Err(message) => {
              result = Err(message)
              return
            }
          }
          let get_result_server = match
            @transport.RosServiceServer::new(
              {
                service: get_result,
                request_socket: user_socket,
                response_socket: user_socket,
                guid_prefix: prefix,
                vendor_id,
                request_reader_id: get_result_request_id,
                request_publication: endpoints.get_result_request_publication(),
                response_writer_id: get_result_response_id,
                response_subscription: endpoints.get_result_response_subscription(),
                first_response_sequence_number: 1L,
              },
              wire_format=action_server_wire_format(
                participant,
                endpoints.get_result_request_publication(),
              ),
            ) {
            Ok(value) => value
            Err(message) => {
              result = Err(message)
              return
            }
          }
          let cancel_goal_server = match
            @transport.RosServiceServer::new(
              {
                service: cancel_goal,
                request_socket: user_socket,
                response_socket: user_socket,
                guid_prefix: prefix,
                vendor_id,
                request_reader_id: cancel_goal_request_id,
                request_publication: endpoints.cancel_goal_request_publication(),
                response_writer_id: cancel_goal_response_id,
                response_subscription: endpoints.cancel_goal_response_subscription(),
                first_response_sequence_number: 1L,
              },
              wire_format=action_server_wire_format(
                participant,
                endpoints.cancel_goal_request_publication(),
              ),
            ) {
            Ok(value) => value
            Err(message) => {
              result = Err(message)
              return
            }
          }
          let feedback_publisher = match
            @transport.ReliableRosPublisher::new(
              {
                topic: feedback_topic,
                socket: user_socket,
                guid_prefix: prefix,
                vendor_id,
                writer_id: feedback_writer_id,
                first_sequence_number: 1L,
              },
              subscription=endpoints.feedback_subscription(),
            ) {
            Ok(value) => value
            Err(message) => {
              result = Err(message)
              return
            }
          }
          let status_publisher = match
            @transport.ReliableRosPublisher::new(
              {
                topic: status_topic,
                socket: user_socket,
                guid_prefix: prefix,
                vendor_id,
                writer_id: status_writer_id,
                first_sequence_number: 1L,
              },
              subscription=endpoints.status_subscription(),
            ) {
            Ok(value) => value
            Err(message) => {
              result = Err(message)
              return
            }
          }
          let ready = match
            @transport.RosActionServer::new({
              action,
              send_goal_server,
              get_result_server,
              cancel_goal_server,
              feedback_publisher,
              status_publisher,
            }) {
            Ok(value) => value
            Err(message) => {
              result = Err(message)
              return
            }
          }
          for (message, source) in early_messages {
            match ready.handle_message(message, source) {
              Ok(_) => ()
              Err(message) => {
                result = Err(message)
                return
              }
            }
          }
          early_messages.clear()
          server = Some(ready)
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
              // CancelGoal for the executing goal.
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
              // GetResult for a finished goal.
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
              // SendGoal when idle: accept and start executing.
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
            None => early_messages.push((message, source))
          }
      }
    }
  }
  match result {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
  participant.close()
}
