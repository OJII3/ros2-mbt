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
async fn serve_once(
  node : @transport.RosNode,
  executor : @transport.Executor,
  service : @ros.RosService,
) -> Result[Unit, @errors.RosError] {
  let server = match
    node.create_service_server(
      service,
      request_type_hash="RIHS01_000c5fd92d6b2e1a05949348f584d6d652adea1e92d691792011ac2273508302",
      response_type_hash="RIHS01_de5c030d4af33cba2749310b249737b631594703f9300495f48bffb2b44dcc2f",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut served = false
  let timer = match
    node.create_timer(20, async fn() {
      match server.take_request() {
        Ok(Some((payload, identity, _))) => {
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
          let response = @cdr.Writer::new()
          response.write_i64(a + b)
          match server.respond(identity, response.to_bytes()) {
            Ok(_) => served = true
            Err(message) => return Err(message)
          }
          Ok(())
        }
        Ok(None) => Ok(())
        Err(message) => Err(message)
      }
    }) {
    Ok(value) => value
    Err(message) => {
      ignore(server.close())
      return Err(message)
    }
  }
  while !served && executor.is_running() {
    @async.sleep(10)
  }
  match timer.cancel() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let close_result = server.close()
  if !served {
    return Err(
      @errors.RosError::invalid_state(
        "the service server stopped before serving a request",
      ),
    )
  }
  close_result
}

///|
async fn main {
  let config = match @config.load() {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let prefix = match
    @rtps.GuidPrefix::from_array([
      0x4D, 0x42, 0x54, 0x52, 0x50, 0x53, 0, 0, 0, 0, 0, 44,
    ]) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let vendor_id = @rtps.VendorId::new(1, 15)
  let service = match
    @ros.RosService::from_name(
      "/add_two_ints", "example_interfaces", "AddTwoInts",
    ) {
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
        participant_id: 44U,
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
    @transport.RosNode::new(participant, "/demo", "moon_add_two_ints_server") {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  eprintln("SERVICE_SERVER_READY")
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
    with_executor(executor, async fn() { serve_once(node, executor, service) }) {
    Ok(_) => println("served AddTwoInts request")
    Err(message) => println(message.to_string())
  }
  node.close()
}
