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
  service : @ros.RosService,
) -> Unit {
  let client = match
    node.create_service_client(
      service,
      request_type_hash="RIHS01_000c5fd92d6b2e1a05949348f584d6d652adea1e92d691792011ac2273508302",
      response_type_hash="RIHS01_de5c030d4af33cba2749310b249737b631594703f9300495f48bffb2b44dcc2f",
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  @async.sleep(SERVICE_CLIENT_DISCOVERY_SETTLE_MS)
  let request_writer = @cdr.Writer::new()
  request_writer.write_i64(2L)
  request_writer.write_i64(3L)
  let request_identity = match client.request(request_writer.to_bytes()) {
    Ok(value) => Some(value)
    Err(message) => {
      println(message.to_string())
      None
    }
  }
  match request_identity {
    Some(identity) =>
      match client.receive_response(identity) {
        Ok((response_payload, _)) =>
          match @cdr.Reader::from_bytes(response_payload) {
            Ok(response_reader) =>
              match response_reader.read_i64() {
                Ok(value) => println("AddTwoInts result: " + value.to_string())
                Err(message) => println(message.to_string())
              }
            Err(message) => println(message.to_string())
          }
        Err(message) => println(message.to_string())
      }
    None => ()
  }
  match client.close() {
    Ok(_) => ()
    Err(message) => println(message.to_string())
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
      0x4D, 0x42, 0x54, 0x52, 0x50, 0x53, 0, 0, 0, 0, 0, 45,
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
        participant_id: 45U,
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
    @transport.RosNode::new(participant, "/demo", "moon_add_two_ints_client") {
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
      run_service_request(node, service)
      Ok(())
    }) {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
  node.close()
}
