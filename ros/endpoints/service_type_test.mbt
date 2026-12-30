///|
fn add_two_ints_message_type(
  interface_namespace : String,
  type_name : String,
  hash : String,
) -> @message_type.RosMessageType[Int64] {
  @message_type.RosMessageType::from_parts(
    "example_interfaces",
    interface_namespace,
    type_name,
    hash,
    fn(value) {
      let writer = @cdr.Writer::new()
      writer.write_i64(value)
      writer.to_bytes()
    },
    fn(payload) {
      let reader = match @cdr.Reader::from_bytes(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let value = match reader.read_i64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if !reader.remaining_is_zero_filled() {
        return Err(
          @errors.RosError::invalid_data("trailing bytes after service test"),
        )
      }
      Ok(value)
    },
    fn(value, writer) {
      writer.write_i64(value)
      Ok(())
    },
    fn(reader) { reader.read_i64() },
  ).unwrap()
}

///|
fn add_two_ints_request_type() -> @message_type.RosMessageType[Int64] {
  add_two_ints_message_type(
    "srv", "AddTwoInts_Request", "RIHS01_0000000000000000000000000000000000000000000000000000000000000011",
  )
}

///|
fn add_two_ints_response_type() -> @message_type.RosMessageType[Int64] {
  add_two_ints_message_type(
    "srv", "AddTwoInts_Response", "RIHS01_0000000000000000000000000000000000000000000000000000000000000012",
  )
}

///|
test "typed ROS service descriptor validates and encodes both messages" {
  let request_type = add_two_ints_request_type()
  let response_type = add_two_ints_response_type()
  let service_type = @endpoints.RosServiceType::from_name(
    "/add_two_ints",
    "example_interfaces",
    "AddTwoInts",
    request_type,
    response_type,
    service_type_hash="",
  ).unwrap()
  assert_eq(service_type.service().ros_name(), "/add_two_ints")
  assert_eq(service_type.request_type().type_name(), "AddTwoInts_Request")
  assert_eq(service_type.response_type().type_name(), "AddTwoInts_Response")
  let request_payload = service_type.encode_request(5L).unwrap()
  assert_eq(service_type.decode_request(request_payload), Ok(5L))
  let response_payload = service_type.encode_response(8L).unwrap()
  assert_eq(service_type.decode_response(response_payload), Ok(8L))

  let descriptor = @endpoints.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  assert_eq(
    @endpoints.RosServiceType::new(
      descriptor,
      request_type,
      response_type,
      service_type_hash="",
    )
    .unwrap()
    .service(),
    descriptor,
  )
}

///|
test "typed ROS service descriptor rejects mismatched message identities" {
  let descriptor = @endpoints.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let request_type = add_two_ints_request_type()
  let response_type = add_two_ints_response_type()
  assert_true(
    @endpoints.RosServiceType::new(
      descriptor,
      response_type,
      request_type,
      service_type_hash="",
    )
    is Err(_),
  )
  let wrong_namespace = add_two_ints_message_type(
    "msg", "AddTwoInts_Request", "RIHS01_0000000000000000000000000000000000000000000000000000000000000013",
  )
  assert_true(
    @endpoints.RosServiceType::new(
      descriptor,
      wrong_namespace,
      response_type,
      service_type_hash="",
    )
    is Err(_),
  )
  let wrong_name = add_two_ints_message_type(
    "srv", "Other_Request", "RIHS01_0000000000000000000000000000000000000000000000000000000000000014",
  )
  assert_true(
    @endpoints.RosServiceType::new(
      descriptor,
      wrong_name,
      response_type,
      service_type_hash="",
    )
    is Err(_),
  )
  let wrong_package = @message_type.RosMessageType::from_parts(
    "other_interfaces",
    "srv",
    "AddTwoInts_Request",
    "RIHS01_0000000000000000000000000000000000000000000000000000000000000015",
    fn(value) { request_type.encode(value) },
    fn(payload) { request_type.decode(payload) },
    fn(value, writer) { request_type.write_body(writer, value) },
    fn(reader) { request_type.read_body(reader) },
  ).unwrap()
  assert_true(
    @endpoints.RosServiceType::new(
      descriptor,
      wrong_package,
      response_type,
      service_type_hash="",
    )
    is Err(_),
  )
}

///|
test "typed ROS service descriptor carries and validates the service type hash" {
  let request_type = add_two_ints_request_type()
  let response_type = add_two_ints_response_type()
  let service_hash = "RIHS01_e118de6bf5eeb66a2491b5bda11202e7b68f198d6f67922cf30364858239c81a"
  let service_type = @endpoints.RosServiceType::from_name(
    "/add_two_ints",
    "example_interfaces",
    "AddTwoInts",
    request_type,
    response_type,
    service_type_hash=service_hash,
  ).unwrap()
  assert_eq(service_type.service_type_hash(), service_hash)
  let unhashed = @endpoints.RosServiceType::from_name(
    "/add_two_ints",
    "example_interfaces",
    "AddTwoInts",
    request_type,
    response_type,
    service_type_hash="",
  ).unwrap()
  assert_eq(unhashed.service_type_hash(), "")

  let descriptor = @endpoints.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  assert_eq(
    @endpoints.RosServiceType::new(
      descriptor,
      request_type,
      response_type,
      service_type_hash=service_hash,
    )
    .unwrap()
    .service_type_hash(),
    service_hash,
  )
  assert_true(
    @endpoints.RosServiceType::new(
      descriptor,
      request_type,
      response_type,
      service_type_hash="not-a-rihs01-hash",
    )
    is Err(_),
  )
}
