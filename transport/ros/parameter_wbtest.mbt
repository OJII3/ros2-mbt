///|
priv struct FakeParameterServer {
  entries : Array[(String, @rcl_interfaces.RosParameterValue)]
}

///|
fn FakeParameterServer::new() -> FakeParameterServer {
  { entries: [], }
}

///|
fn FakeParameterServer::get(
  self : FakeParameterServer,
  name : String,
) -> @rcl_interfaces.RosParameterValue {
  for entry in self.entries {
    if entry.0 == name {
      return entry.1
    }
  }
  NotSet
}

///|
fn FakeParameterServer::set(
  self : FakeParameterServer,
  name : String,
  value : @rcl_interfaces.RosParameterValue,
) -> Unit {
  let mut index = 0
  while index < self.entries.length() {
    if self.entries[index].0 == name {
      self.entries[index] = (name, value)
      return
    }
    index += 1
  }
  self.entries.push((name, value))
}

///|
fn fake_parameter_decode_names(
  payload : Bytes,
) -> Result[Array[String], @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  let names : Array[String] = []
  for _ in 0..<count {
    let name = match reader.read_string() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    names.push(name)
  }
  Ok(names)
}

///|
fn fake_parameter_decode_set_request(
  payload : Bytes,
) -> Result[
  Array[(String, @rcl_interfaces.RosParameterValue)],
  @errors.RosError,
] {
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  let parameters : Array[(String, @rcl_interfaces.RosParameterValue)] = []
  for _ in 0..<count {
    let name = match reader.read_string() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let value = match @rcl_interfaces.RosParameterValue::read_cdr(reader) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    parameters.push((name, value))
  }
  Ok(parameters)
}

///|
fn fake_parameter_encode_get_response(
  values : Array[@rcl_interfaces.RosParameterValue],
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::new()
  writer.write_u32(values.length().reinterpret_as_uint())
  for value in values {
    match value.write_cdr(writer) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  Ok(writer.to_bytes())
}

///|
fn fake_parameter_encode_set_response(
  results : Array[@rcl_interfaces.RosParameterSetResult],
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::new()
  writer.write_u32(results.length().reinterpret_as_uint())
  for result in results {
    match result.write_cdr(writer) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  Ok(writer.to_bytes())
}

///|
fn FakeParameterServer::tick(
  self : FakeParameterServer,
  get_server : RosServiceServer,
  set_server : RosServiceServer,
) -> Result[Unit, @errors.RosError] {
  match get_server.take_request() {
    Ok(Some((payload, token))) => {
      let names = match fake_parameter_decode_names(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let values = names.map(fn(name) { self.get(name) })
      let response = match fake_parameter_encode_get_response(values) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      match get_server.respond(token, response) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
    Ok(None) => ()
    Err(message) => return Err(message)
  }
  match set_server.take_request() {
    Ok(Some((payload, token))) => {
      let parameters = match fake_parameter_decode_set_request(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      for parameter in parameters {
        let (name, value) = parameter
        self.set(name, value)
      }
      let results : Array[@rcl_interfaces.RosParameterSetResult] = Array::makei(
        parameters.length(),
        fn(_index) { @rcl_interfaces.RosParameterSetResult::new(true, "") },
      )
      let response = match fake_parameter_encode_set_response(results) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      match set_server.respond(token, response) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
    Ok(None) => ()
    Err(message) => return Err(message)
  }
  Ok(())
}

///|
async test "parameter client get and set over runtime handles" {
  @async.with_timeout(15000, async fn() {
    let server_node = test_node(40U, "/param", "server")
    let client_node = test_node(40U, "/param", "client")
    let target = "/param/server"
    let services = ros_parameter_services(target).unwrap()
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut set_result : Result[Bool, @errors.RosError] = Ok(false)
    let mut get_result : Result[Int64, @errors.RosError] = Ok(0L)
    let mut typed_result : Result[
      @rcl_interfaces.RosParameterValue,
      @errors.RosError,
    ] = Ok(NotSet)
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let get_server = server_node
        .create_service_server(
          services.get.service,
          request_type_hash=services.get.request_type_hash,
          response_type_hash=services.get.response_type_hash,
        )
        .unwrap()
      let set_server = server_node
        .create_service_server(
          services.set.service,
          request_type_hash=services.set.request_type_hash,
          response_type_hash=services.set.response_type_hash,
        )
        .unwrap()
      let state = FakeParameterServer::new()
      let timer = server_node
        .create_timer(5, fn() { state.tick(get_server, set_server) })
        .unwrap()
      let client = client_node
        .create_parameter_client(target, timeout_ms=5000)
        .unwrap()
      set_result = client.set_integer_parameter("answer", 99L)
      get_result = client.get_integer_parameter("answer")
      typed_result = client.get_parameter("answer")
      ignore(timer.cancel())
      ignore(client.close())
      ignore(get_server.close())
      ignore(set_server.close())
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_eq(set_result, Ok(true))
    assert_eq(get_result, Ok(99L))
    assert_eq(typed_result, Ok(IntegerValue(99L)))
    ignore(server_node.close())
    ignore(client_node.close())
  })
}
