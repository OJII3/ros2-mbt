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
  let get_service = match
    @ros.RosService::new(
      "/demo/moon_parameter_server/get_parameters", "rcl_interfaces", "GetParameters",
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let get_parameter_types_service = match
    @ros.RosService::new(
      "/demo/moon_parameter_server/get_parameter_types", "rcl_interfaces", "GetParameterTypes",
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let set_service = match
    @ros.RosService::new(
      "/demo/moon_parameter_server/set_parameters", "rcl_interfaces", "SetParameters",
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let set_atomically_service = match
    @ros.RosService::new(
      "/demo/moon_parameter_server/set_parameters_atomically", "rcl_interfaces",
      "SetParametersAtomically",
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let list_service = match
    @ros.RosService::new(
      "/demo/moon_parameter_server/list_parameters", "rcl_interfaces", "ListParameters",
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let describe_service = match
    @ros.RosService::new(
      "/demo/moon_parameter_server/describe_parameters", "rcl_interfaces", "DescribeParameters",
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let get_request_writer_id = @rtps.EntityId::new(b"\x00\x00\x36", 0x03).unwrap()
  let get_response_reader_id = @rtps.EntityId::new(b"\x00\x00\x37", 0x04).unwrap()
  let get_parameter_types_request_writer_id = @rtps.EntityId::new(
    b"\x00\x00\x3C", 0x03,
  ).unwrap()
  let get_parameter_types_response_reader_id = @rtps.EntityId::new(
    b"\x00\x00\x3D", 0x04,
  ).unwrap()
  let set_request_writer_id = @rtps.EntityId::new(b"\x00\x00\x38", 0x03).unwrap()
  let set_response_reader_id = @rtps.EntityId::new(b"\x00\x00\x39", 0x04).unwrap()
  let set_atomically_request_writer_id = @rtps.EntityId::new(
    b"\x00\x00\x3E", 0x03,
  ).unwrap()
  let set_atomically_response_reader_id = @rtps.EntityId::new(
    b"\x00\x00\x3F", 0x04,
  ).unwrap()
  let list_request_writer_id = @rtps.EntityId::new(b"\x00\x00\x3A", 0x03).unwrap()
  let list_response_reader_id = @rtps.EntityId::new(b"\x00\x00\x3B", 0x04).unwrap()
  let describe_request_writer_id = @rtps.EntityId::new(b"\x00\x00\x42", 0x03).unwrap()
  let describe_response_reader_id = @rtps.EntityId::new(b"\x00\x00\x43", 0x04).unwrap()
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
  match participant.set_ros_node_identity("/demo", "moon_parameter_client") {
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
      get_service,
      get_request_writer_id,
      get_response_reader_id,
      request_type_hash="RIHS01_135a9e1c3d7cebef792f6687d7ddf99949b21a0bd9a320d863a9110a3f5cf4d6",
      response_type_hash="RIHS01_9fa773b46e39cc5d02db6224d8fd520bb9caeeffc2b27c96c1e59431baba9f2a",
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match
    participant.register_service_client(
      get_parameter_types_service,
      get_parameter_types_request_writer_id,
      get_parameter_types_response_reader_id,
      request_type_hash="RIHS01_87d7ec5ef545d4daa289d500025d31fb2437bc8b8365ca367161c4dac4be33fd",
      response_type_hash="RIHS01_ac1335dce67c478e669434f6ac2fbff34fcd529580f272d3006785ba8b54e47f",
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match
    participant.register_service_client(
      list_service,
      list_request_writer_id,
      list_response_reader_id,
      request_type_hash="RIHS01_a1b0b5d6b967a5b8ac5bc8563c3ea678f349e312a6a4967227c5a96bc5ce38df",
      response_type_hash="RIHS01_31b937b82de3612426be79f231e386259f97e8dc843e3f2845288b4bfa296bdd",
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match
    participant.register_service_client(
      set_service,
      set_request_writer_id,
      set_response_reader_id,
      request_type_hash="RIHS01_130d46386b7e84ea9ecf60608a4d83cbe5e5cb7c6cc5b712b7a4e3a6c254e932",
      response_type_hash="RIHS01_7a0e8140a0b8d98308fa81a5403a766e610af29a239caf54b7553227906fc266",
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match
    participant.register_service_client(
      set_atomically_service,
      set_atomically_request_writer_id,
      set_atomically_response_reader_id,
      request_type_hash="RIHS01_db0bd950ed5ed867a0e90b225e44dea382d762c0762ff3e0ee842190042a59e5",
      response_type_hash="RIHS01_31b1a38c5b0b9d893ee24da45f69638f4561c78461d82d52750f429b534502b8",
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match
    participant.register_service_client(
      describe_service,
      describe_request_writer_id,
      describe_response_reader_id,
      request_type_hash="RIHS01_05dd1c2bc87dec2627105c8070d6f9725c781a4f2ab852975bf105462b82b644",
      response_type_hash="RIHS01_ad6747319613c6131589e062e095b469a46cc764f7d0f12a001a49e6cd893995",
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  let mut endpoints : Result[@transport.RosParameterEndpoints, @errors.RosError] = Err(
    @errors.RosError::invalid_state("parameter service discovery did not run"),
  )
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      match participant.announce_spdp_forever(1000) {
        Ok(_) => ()
        Err(message) => fail(message.to_string())
      }
    }
    endpoints = @transport.RosParameterEndpoints::discover(
      participant, get_service, get_parameter_types_service, set_service, set_atomically_service,
      list_service, describe_service,
    )
  }
  let endpoints = match endpoints {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  let get_request_subscription = endpoints.get_request_subscription()
  let get_response_publication = endpoints.get_response_publication()
  let set_request_subscription = endpoints.set_request_subscription()
  let set_response_publication = endpoints.set_response_publication()
  let list_request_subscription = endpoints.list_request_subscription()
  let list_response_publication = endpoints.list_response_publication()
  let get_parameter_types_request_subscription = endpoints.get_parameter_types_request_subscription()
  let get_parameter_types_response_publication = endpoints.get_parameter_types_response_publication()
  let set_atomically_request_subscription = endpoints.set_atomically_request_subscription()
  let set_atomically_response_publication = endpoints.set_atomically_response_publication()
  let describe_request_subscription = endpoints.describe_request_subscription()
  let describe_response_publication = endpoints.describe_response_publication()
  let service_wire_format = match
    participant
    .graph()
    .participant_vendor_id(get_response_publication.participant_guid()) {
    Some(vendor) if vendor == @rtps.VendorId::new(1, 16) =>
      @transport.RosServiceWireFormat::CycloneDdsPayload
    _ => DdsRpcInline
  }
  let (discovery, user_socket) = participant.into_parts()
  discovery.close()
  defer user_socket.close()
  let set_client = match
    @transport.RosServiceClient::new(
      {
        service: set_service,
        request_socket: user_socket,
        response_socket: user_socket,
        guid_prefix: prefix,
        vendor_id,
        request_writer_id: set_request_writer_id,
        request_subscription: set_request_subscription,
        response_reader_id: set_response_reader_id,
        response_publication: set_response_publication,
        first_request_sequence_number: 1L,
      },
      wire_format=service_wire_format,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let get_client = match
    @transport.RosServiceClient::new(
      {
        service: get_service,
        request_socket: user_socket,
        response_socket: user_socket,
        guid_prefix: prefix,
        vendor_id,
        request_writer_id: get_request_writer_id,
        request_subscription: get_request_subscription,
        response_reader_id: get_response_reader_id,
        response_publication: get_response_publication,
        first_request_sequence_number: 1L,
      },
      wire_format=service_wire_format,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let list_client = match
    @transport.RosServiceClient::new(
      {
        service: list_service,
        request_socket: user_socket,
        response_socket: user_socket,
        guid_prefix: prefix,
        vendor_id,
        request_writer_id: list_request_writer_id,
        request_subscription: list_request_subscription,
        response_reader_id: list_response_reader_id,
        response_publication: list_response_publication,
        first_request_sequence_number: 1L,
      },
      wire_format=service_wire_format,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let get_parameter_types_client = match
    @transport.RosServiceClient::new(
      {
        service: get_parameter_types_service,
        request_socket: user_socket,
        response_socket: user_socket,
        guid_prefix: prefix,
        vendor_id,
        request_writer_id: get_parameter_types_request_writer_id,
        request_subscription: get_parameter_types_request_subscription,
        response_reader_id: get_parameter_types_response_reader_id,
        response_publication: get_parameter_types_response_publication,
        first_request_sequence_number: 1L,
      },
      wire_format=service_wire_format,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let set_atomically_client = match
    @transport.RosServiceClient::new(
      {
        service: set_atomically_service,
        request_socket: user_socket,
        response_socket: user_socket,
        guid_prefix: prefix,
        vendor_id,
        request_writer_id: set_atomically_request_writer_id,
        request_subscription: set_atomically_request_subscription,
        response_reader_id: set_atomically_response_reader_id,
        response_publication: set_atomically_response_publication,
        first_request_sequence_number: 1L,
      },
      wire_format=service_wire_format,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let describe_client = match
    @transport.RosServiceClient::new(
      {
        service: describe_service,
        request_socket: user_socket,
        response_socket: user_socket,
        guid_prefix: prefix,
        vendor_id,
        request_writer_id: describe_request_writer_id,
        request_subscription: describe_request_subscription,
        response_reader_id: describe_response_reader_id,
        response_publication: describe_response_publication,
        first_request_sequence_number: 1L,
      },
      wire_format=service_wire_format,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let parameter_client = match
    @transport.RosParameterClient::new({
      get_client,
      get_parameter_types_client,
      set_client,
      set_atomically_client,
      list_client,
      describe_client,
    }) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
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
