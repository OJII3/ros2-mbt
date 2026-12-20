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
  service_type : @ros.RosServiceType[
    @example_interfaces.AddTwoIntsRequest,
    @example_interfaces.AddTwoIntsResponse,
  ],
) -> Result[Unit, @errors.RosError] {
  let server = match node.create_service_server_for(service_type) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut served = false
  let timer = match
    node.create_timer(20, async fn() {
      match server.take_request_for(service_type) {
        Ok(Some((request, identity, _))) => {
          let response = @example_interfaces.AddTwoIntsResponse::new(
            request.a() + request.b(),
          )
          match server.respond_for(service_type, identity, response) {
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
  let service_type = match @example_interfaces.add_two_ints_service_type() {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let node = match
    @transport.RosNode::new_ddsi(
      "/demo",
      "moon_add_two_ints_server",
      domain_id=config.domain_id,
      participant_id=44U,
      ip=config.ip,
      multicast_interface?=config.multicast_interface,
    ) {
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
      ignore(node.dispose_and_close())
      return
    }
  }
  match
    with_executor(executor, async fn() {
      serve_once(node, executor, service_type)
    }) {
    Ok(_) => println("served AddTwoInts request")
    Err(message) => println(message.to_string())
  }
  match node.dispose_and_close() {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
}
