///|
/// Give the service server time to discover this client before requesting.
/// A response written before the peer has matched this client is dropped.
const SERVICE_CLIENT_SETTLE_MS : Int32 = 1000

///|
/// Call one `example_interfaces/srv/AddTwoInts` service over ROS 2 DDS.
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
  let request_writer_id = match @rtps.EntityId::new(b"\x00\x00\x2E", 0x03) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let response_reader_id = match @rtps.EntityId::new(b"\x00\x00\x2F", 0x04) {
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
  match
    participant.register_service_client(
      service,
      request_writer_id,
      response_reader_id,
      request_type_hash="RIHS01_000c5fd92d6b2e1a05949348f584d6d652adea1e92d691792011ac2273508302",
      response_type_hash="RIHS01_de5c030d4af33cba2749310b249737b631594703f9300495f48bffb2b44dcc2f",
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  let mut discovered_endpoints : Result[
    (@rtps.SedpEndpointData, @rtps.SedpEndpointData),
    @errors.RosError,
  ] = Err(@errors.RosError::invalid_state("service discovery did not run"))
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      match participant.announce_spdp_forever(1000) {
        Ok(_) => ()
        Err(message) => fail(message.to_string())
      }
    }
    discovered_endpoints = participant.wait_for_service_endpoints(
      service,
      Subscription,
      Publication,
    )
  }
  let (request_subscription, response_publication) = match
    discovered_endpoints {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  let service_wire_format = match
    participant
    .graph()
    .participant_vendor_id(response_publication.participant_guid()) {
    Some(vendor) if vendor == @rtps.VendorId::new(1, 16) =>
      @transport.RosServiceWireFormat::CycloneDdsPayload
    _ => DdsRpcInline
  }
  let client = match
    @transport.RosServiceClient::new(
      {
        service,
        request_socket: participant.user_socket(),
        response_socket: participant.user_socket(),
        guid_prefix: prefix,
        vendor_id,
        request_writer_id,
        request_subscription,
        response_reader_id,
        response_publication,
        first_request_sequence_number: 1L,
      },
      wire_format=service_wire_format,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  let request_writer = @cdr.Writer::new()
  request_writer.write_i64(2L)
  request_writer.write_i64(3L)
  // Keep the client visible to discovery while the call is outstanding. The
  // server may not have discovered this client when the request is sent, and
  // it cannot deliver a response before the response reader is matched.
  let mut response_payload : Bytes? = None
  let mut call_error : @errors.RosError? = None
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
    @async.sleep(SERVICE_CLIENT_SETTLE_MS)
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
  }
  let response_payload = match response_payload {
    Some(value) => value
    None => {
      match call_error {
        Some(message) => println(message.to_string())
        None => println("the service call did not run")
      }
      participant.close()
      return
    }
  }
  let response_reader = match @cdr.Reader::from_bytes(response_payload) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match response_reader.read_i64() {
    Ok(value) => println("AddTwoInts result: " + value.to_string())
    Err(message) => println(message.to_string())
  }
  participant.close()
}
