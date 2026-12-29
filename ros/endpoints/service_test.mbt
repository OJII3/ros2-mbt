///|
test "Cyclone DDS service payload header round trips" {
  let body_writer = @cdr.Writer::new()
  body_writer.write_i64(2L)
  body_writer.write_i64(3L)
  let client_id = 9L.reinterpret_as_uint64()
  let header = @endpoints.RosServicePayloadHeader::new(client_id, 12L)
  let encoded = header.to_cdr_payload(body_writer.to_bytes().unwrap()).unwrap()
  assert_eq(encoded.length(), 36)
  assert_eq(encoded[0], 0)
  assert_eq(encoded[1], 1)
  assert_eq(encoded[4], 9)
  assert_eq(encoded[12], 12)
  assert_eq(encoded[20], 2)
  let (decoded_header, decoded_body) = @endpoints.ros_service_payload_from_cdr(
    encoded,
  ).unwrap()
  assert_eq(decoded_header, header)
  assert_eq(decoded_body, body_writer.to_bytes().unwrap())
}

///|
test "ROS service descriptor maps request and response endpoints" {
  let service = match
    @endpoints.RosService::from_name(
      "/add_two_ints", "example_interfaces", "AddTwoInts",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(service.ros_name(), "/add_two_ints")
  assert_eq(service.name().value(), "/add_two_ints")
  assert_eq(service.dds_request_name(), "rq/add_two_intsRequest")
  assert_eq(service.dds_response_name(), "rr/add_two_intsReply")
  assert_eq(
    service.dds_request_type_name(),
    "example_interfaces::srv::dds_::AddTwoInts_Request_",
  )
  assert_eq(
    service.dds_response_type_name(),
    "example_interfaces::srv::dds_::AddTwoInts_Response_",
  )
  assert_eq(
    service.request_identity(),
    @names.RosTypeIdentity::new(
      "example_interfaces", "srv", "AddTwoInts_Request",
    ).unwrap(),
  )
  assert_eq(
    service.response_identity(),
    @names.RosTypeIdentity::new(
      "example_interfaces", "srv", "AddTwoInts_Response",
    ).unwrap(),
  )
}

///|
test "ROS service rejects malformed names and identities" {
  assert_true(@endpoints.RosService::from_name("", "pkg", "Type") is Err(_))
  assert_true(
    @endpoints.RosService::from_name("/service", "bad-pkg", "Type") is Err(_),
  )
  assert_true(
    @endpoints.RosService::from_name(
      "/service",
      "pkg",
      "Type",
      interface_namespace="msg",
    )
    is Err(_),
  )
}
