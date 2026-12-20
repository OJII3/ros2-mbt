///|
async fn run_parameter_operations(
  parameter_client : @transport.RosParameterClient,
) -> Unit {
  let set_succeeded = match
    parameter_client.set_integer_parameter("answer", 99L) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  if !set_succeeded {
    println("SetParameters rejected the integer parameter")
    return
  }
  println("SetParameters answer: true")
  let (atomically_succeeded, atomically_reason) = match
    parameter_client.set_integer_parameter_atomically("answer", 123L) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  if !atomically_succeeded {
    println(
      "SetParametersAtomically rejected the integer parameter: " +
      atomically_reason,
    )
    return
  }
  println("SetParametersAtomically answer: true")
  let parameter_type = match parameter_client.get_parameter_type("answer") {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  if parameter_type != 2 {
    println("GetParameterTypes did not return the integer parameter type")
    return
  }
  println("GetParameterTypes answer: " + parameter_type.to_string())
  let parameter_value = match parameter_client.get_integer_parameter("answer") {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  if parameter_value != 123L {
    println("GetParameters did not return the updated parameter value")
    return
  }
  println("GetParameters answer: " + parameter_value.to_string())
  let typed_value = match parameter_client.get_parameter("answer") {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let typed_integer = match typed_value {
    IntegerValue(value) => value
    _ => {
      println("GetParameters did not return a typed integer value")
      return
    }
  }
  let expected_typed_value = @ros.RosParameterValue::IntegerValue(123L)
  if typed_integer != 123L ||
    typed_value != expected_typed_value ||
    typed_value.parameter_type() != @ros.ROS_PARAMETER_TYPE_INTEGER {
    println("GetParameters did not return the expected typed parameter")
    return
  }
  let answer_is_listed = match
    parameter_client.parameter_name_is_listed("answer") {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  if !answer_is_listed {
    println("ListParameters did not include answer")
    return
  }
  println("ListParameters contains: answer")
  let answer_is_described = match
    parameter_client.describes_integer_parameter("answer") {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  if !answer_is_described {
    println("DescribeParameters returned an unexpected answer descriptor")
    return
  }
  println("DescribeParameters answer: integer")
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
  let config = match @config.load() {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let prefix = match
    @rtps.GuidPrefix::from_array([
      0x4D, 0x42, 0x54, 0x52, 0x50, 0x53, 0, 0, 0, 0, 0, 48,
    ]) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let vendor_id = @rtps.VendorId::new(1, 15)
  let participant = match
    @transport.RosParticipant::new_ddsi(
      {
        guid_prefix: prefix,
        vendor_id,
        domain_id: config.domain_id,
        participant_id: 48U,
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
    @transport.RosNode::new(participant, "/demo", "moon_parameter_client") {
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
      let client = match
        node.create_parameter_client("/demo/moon_parameter_server") {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      run_parameter_operations(client)
      client.close()
    }) {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
  node.close()
}
