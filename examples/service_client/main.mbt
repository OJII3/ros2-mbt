///|
const SERVICE_CLIENT_DISCOVERY_SETTLE_MS : Int32 = 1000

///|
async fn with_discovery_keepalive(
  participant : @transport.RosParticipant,
  operation : async () -> Unit,
) -> Unit {
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      match participant.announce_spdp_forever(1000) {
        Ok(_) => ()
        Err(message) => println(message.to_string())
      }
    }
    group.spawn_bg(no_wait=true) <| () => {
      while true {
        match participant.receive_discovery_once() {
          Ok(_) => ()
          Err(_) => return
        }
      }
    }
    operation()
  }
}

///|
async fn run_service_request(
  participant : @transport.RosParticipant,
  client : @transport.RosServiceClient,
) -> Unit {
  let request_writer = @cdr.Writer::new()
  request_writer.write_i64(2L)
  request_writer.write_i64(3L)
  let mut response_payload : Bytes? = None
  let mut call_error : @errors.RosError? = None
  with_discovery_keepalive(participant, async fn() {
    @async.sleep(SERVICE_CLIENT_DISCOVERY_SETTLE_MS)
    let request_identity = match client.request(request_writer.to_bytes()) {
      Ok(value) => value
      Err(message) => {
        call_error = Some(message)
        return
      }
    }
    match client.receive_response(request_identity) {
      Ok((payload, _)) => response_payload = Some(payload)
      Err(message) => call_error = Some(message)
    }
  })
  let response_payload = match response_payload {
    Some(value) => value
    None => {
      match call_error {
        Some(message) => println(message.to_string())
        None => println("the service call did not run")
      }
      return
    }
  }
  let response_reader = match @cdr.Reader::from_bytes(response_payload) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  match response_reader.read_i64() {
    Ok(value) => println("AddTwoInts result: " + value.to_string())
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
    @ros.RosService::new("/add_two_ints", "example_interfaces", "AddTwoInts") {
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
  match participant.set_ros_node_identity("/demo", "moon_add_two_ints_client") {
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
  let mut client_result : Result[@transport.RosServiceClient, @errors.RosError] = Err(
    @errors.RosError::invalid_state("service client creation did not run"),
  )
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      match participant.announce_spdp_forever(1000) {
        Ok(_) => ()
        Err(message) => println(message.to_string())
      }
    }
    client_result = participant.create_service_client(
      service,
      request_type_hash="RIHS01_000c5fd92d6b2e1a05949348f584d6d652adea1e92d691792011ac2273508302",
      response_type_hash="RIHS01_de5c030d4af33cba2749310b249737b631594703f9300495f48bffb2b44dcc2f",
    )
  }
  let client = match client_result {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  run_service_request(participant, client)
  match client.close() {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
  participant.close()
}
