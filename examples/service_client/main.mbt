///|
const SERVICE_CLIENT_DISCOVERY_SETTLE_MS : Int32 = 1000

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
async fn run_service_request(
  node : @transport.RosNode,
  service_type : @ros.RosServiceType[
    @example_interfaces.AddTwoIntsRequest,
    @example_interfaces.AddTwoIntsResponse,
  ],
) -> Result[Unit, @errors.RosError] {
  let client = match node.create_service_client_for(service_type) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  @async.sleep(SERVICE_CLIENT_DISCOVERY_SETTLE_MS)
  let call_result = client.call(
    service_type,
    @example_interfaces.AddTwoIntsRequest::new(2L, 3L),
  )
  let close_result = client.close()
  match call_result {
    Ok(response) => {
      println("AddTwoInts result: " + response.sum().to_string())
      match close_result {
        Ok(_) => Ok(())
        Err(message) => Err(message)
      }
    }
    Err(message) => {
      match close_result {
        Ok(_) => ()
        Err(close_message) => println(close_message.to_string())
      }
      Err(message)
    }
  }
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
      "moon_add_two_ints_client",
      domain_id=config.domain_id,
      participant_id=45U,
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
      run_service_request(node, service_type)
    }) {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
  match node.dispose_and_close() {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
}
