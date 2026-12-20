///|
async fn serve_once(
  participant : @transport.RosParticipant,
  service : @ros.RosService,
) -> Result[Unit, @errors.RosError] {
  let mut result : Result[Unit, @errors.RosError] = Err(
    @errors.RosError::invalid_state("service dispatcher stopped"),
  )
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      while true {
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
        @async.sleep(1000)
      }
    }
    let server_result = participant.create_service_server(
      service,
      request_type_hash="RIHS01_000c5fd92d6b2e1a05949348f584d6d652adea1e92d691792011ac2273508302",
      response_type_hash="RIHS01_de5c030d4af33cba2749310b249737b631594703f9300495f48bffb2b44dcc2f",
    )
    let server = match server_result {
      Ok(value) => value
      Err(message) => {
        result = Err(message)
        return
      }
    }
    while true {
      let (message, source) = match participant.receive_user_message() {
        Ok(value) => value
        Err(message) => {
          result = Err(message)
          return
        }
      }
      match server.handle_message(message, source) {
        Ok(_) => ()
        Err(message) => {
          result = Err(message)
          return
        }
      }
      match server.take_request() {
        Ok(Some((payload, identity, _))) => {
          let reader = match @cdr.Reader::from_bytes(payload) {
            Ok(reader) => reader
            Err(message) => {
              result = Err(message)
              return
            }
          }
          let a = match reader.read_i64() {
            Ok(value) => value
            Err(message) => {
              result = Err(message)
              return
            }
          }
          let b = match reader.read_i64() {
            Ok(value) => value
            Err(message) => {
              result = Err(message)
              return
            }
          }
          let response = @cdr.Writer::new()
          response.write_i64(a + b)
          result = server.respond(identity, response.to_bytes())
          match server.close() {
            Ok(_) => ()
            Err(message) => result = Err(message)
          }
          return
        }
        Ok(None) => ()
        Err(message) => {
          result = Err(message)
          return
        }
      }
    }
  }
  result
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
  match participant.set_ros_node_identity("/demo", "moon_add_two_ints_server") {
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
  eprintln("SERVICE_SERVER_READY")
  match serve_once(participant, service) {
    Ok(_) => println("served AddTwoInts request")
    Err(message) => println(message.to_string())
  }
  participant.close()
}
