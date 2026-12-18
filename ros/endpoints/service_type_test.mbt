///|
fn add_two_ints_request_type() -> @endpoints.RosMessageType[Int64] {
  @endpoints.RosMessageType::new(
    "example_interfaces",
    "srv",
    "AddTwoInts_Request",
    "RIHS01_request",
    fn(value) {
      let writer = @cdr.Writer::new()
      writer.write_i64(value)
      Ok(writer.to_bytes())
    },
    fn(payload) {
      let reader = @cdr.Reader::from_bytes(payload).unwrap()
      reader.read_i64()
    },
  )
}

///|
fn add_two_ints_response_type() -> @endpoints.RosMessageType[Int64] {
  @endpoints.RosMessageType::new(
    "example_interfaces",
    "srv",
    "AddTwoInts_Response",
    "RIHS01_response",
    fn(value) {
      let writer = @cdr.Writer::new()
      writer.write_i64(value)
      Ok(writer.to_bytes())
    },
    fn(payload) {
      let reader = @cdr.Reader::from_bytes(payload).unwrap()
      reader.read_i64()
    },
  )
}

///|
test "typed ROS service descriptor validates and encodes both messages" {
  let request_type = add_two_ints_request_type()
  let response_type = add_two_ints_response_type()
  let service_type = @endpoints.RosServiceType::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts", request_type, response_type,
  ).unwrap()
  assert_eq(service_type.service().ros_name(), "/add_two_ints")
  assert_eq(service_type.request_type().type_name(), "AddTwoInts_Request")
  assert_eq(service_type.response_type().type_name(), "AddTwoInts_Response")
  let request_payload = service_type.encode_request(5L).unwrap()
  assert_eq(service_type.decode_request(request_payload), Ok(5L))
  let response_payload = service_type.encode_response(8L).unwrap()
  assert_eq(service_type.decode_response(response_payload), Ok(8L))

  let descriptor = @endpoints.RosService::new(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  assert_eq(
    @endpoints.RosServiceType::new(descriptor, request_type, response_type)
    .unwrap()
    .service(),
    descriptor,
  )
}

///|
test "typed ROS service descriptor rejects mismatched message identities" {
  let descriptor = @endpoints.RosService::new(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let request_type = add_two_ints_request_type()
  let response_type = add_two_ints_response_type()
  assert_true(
    @endpoints.RosServiceType::new(descriptor, response_type, request_type)
    is Err(_),
  )
  let wrong_namespace = @endpoints.RosMessageType::new(
    "example_interfaces",
    "msg",
    "AddTwoInts_Request",
    "RIHS01_request",
    fn(value) { request_type.encode(value) },
    fn(payload) { request_type.decode(payload) },
  )
  assert_true(
    @endpoints.RosServiceType::new(descriptor, wrong_namespace, response_type)
    is Err(_),
  )
  let wrong_name = @endpoints.RosMessageType::new(
    "example_interfaces",
    "srv",
    "Other_Request",
    "RIHS01_request",
    fn(value) { request_type.encode(value) },
    fn(payload) { request_type.decode(payload) },
  )
  assert_true(
    @endpoints.RosServiceType::new(descriptor, wrong_name, response_type)
    is Err(_),
  )
  let wrong_package = @endpoints.RosMessageType::new(
    "other_interfaces",
    "srv",
    "AddTwoInts_Request",
    "RIHS01_request",
    fn(value) { request_type.encode(value) },
    fn(payload) { request_type.decode(payload) },
  )
  assert_true(
    @endpoints.RosServiceType::new(descriptor, wrong_package, response_type)
    is Err(_),
  )
}
