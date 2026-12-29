///|
test "parameter service prefix extracts the node prefix" {
  assert_eq(
    parameter_service_prefix(
      "/demo/moon_parameter_server/get_parameters", "get_parameters",
    ),
    Ok("/demo/moon_parameter_server"),
  )
  assert_true(
    parameter_service_prefix("/demo/node/set_parameters", "get_parameters")
    is Err(_),
  )
  assert_true(
    parameter_service_prefix("get_parameters", "get_parameters") is Err(_),
  )
}

///|
test "parameter requests encode names and typed parameters" {
  let names_request = ros_parameter_encode_names_request(["a", "b"]).unwrap()
  let reader = @cdr.Reader::from_bytes(names_request).unwrap()
  assert_eq(reader.read_u32(), Ok(2U))
  assert_eq(reader.read_string(), Ok("a"))
  assert_eq(reader.read_string(), Ok("b"))
  assert_true(reader.remaining_is_zero_filled())

  let parameters_request = ros_parameter_encode_parameters_request([
    ("answer", IntegerValue(42L)),
    ("label", StringValue("hello")),
  ]).unwrap()
  let reader = @cdr.Reader::from_bytes(parameters_request).unwrap()
  assert_eq(reader.read_u32(), Ok(2U))
  assert_eq(reader.read_string(), Ok("answer"))
  assert_eq(
    @rcl_interfaces.RosParameterValue::read_cdr(reader),
    Ok(IntegerValue(42L)),
  )
  assert_eq(reader.read_string(), Ok("label"))
  assert_eq(
    @rcl_interfaces.RosParameterValue::read_cdr(reader),
    Ok(StringValue("hello")),
  )
  assert_true(reader.remaining_is_zero_filled())

  let list_request = ros_parameter_encode_list_request(["node"], 2UL).unwrap()
  let reader = @cdr.Reader::from_bytes(list_request).unwrap()
  assert_eq(reader.read_u32(), Ok(1U))
  assert_eq(reader.read_string(), Ok("node"))
  assert_eq(reader.read_u64(), Ok(2UL))
}

///|
test "parameter responses decode typed values for all variants" {
  let values : Array[@rcl_interfaces.RosParameterValue] = [
    NotSet,
    BoolValue(true),
    IntegerValue(-7L),
    DoubleValue(2.5),
    StringValue("text"),
    ByteArrayValue(b"\x01\x02"),
    BoolArrayValue([true, false]),
    IntegerArrayValue([1L, 2L]),
    DoubleArrayValue([0.5, 1.5]),
    StringArrayValue(["x", "y"]),
  ]
  let writer = @cdr.Writer::new()
  writer.write_u32(values.length().reinterpret_as_uint())
  for value in values {
    value.write_cdr(writer).unwrap()
  }
  let payload = writer.to_bytes().unwrap() +
    Bytes::from_array([0, 0, 0, 0, 0, 0, 0, 0])
  let decoded = ros_parameter_decode_get_parameters_response(
    payload,
    values.length(),
  ).unwrap()
  assert_eq(decoded, values)
  assert_true(
    ros_parameter_decode_get_parameters_response(payload, 2) is Err(_),
  )
}

///|
test "parameter responses decode set types list and describe operations" {
  let set_writer = @cdr.Writer::new()
  set_writer.write_u32(2U)
  @rcl_interfaces.RosParameterSetResult::new(true, "")
  .write_cdr(set_writer)
  .unwrap()
  @rcl_interfaces.RosParameterSetResult::new(false, "locked")
  .write_cdr(set_writer)
  .unwrap()
  let set_results = match
    ros_parameter_decode_set_parameters_response(
      set_writer.to_bytes().unwrap(),
      2,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(set_results[0].successful(), true)
  assert_eq(set_results[1].reason(), "locked")
  assert_true(
    ros_parameter_decode_set_parameters_response(
      set_writer.to_bytes().unwrap(),
      1,
    )
    is Err(_),
  )

  let atomic_writer = @cdr.Writer::new()
  @rcl_interfaces.RosParameterSetResult::new(false, "denied")
  .write_cdr(atomic_writer)
  .unwrap()
  let atomic_result = match
    ros_parameter_decode_set_parameters_atomically_response(
      atomic_writer.to_bytes().unwrap(),
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(atomic_result.successful(), false)
  assert_eq(atomic_result.reason(), "denied")

  let types_writer = @cdr.Writer::new()
  types_writer.write_u32(3U)
  types_writer.write_u8(0)
  types_writer.write_u8(2)
  types_writer.write_u8(9)
  let types = ros_parameter_decode_get_parameter_types_response(
    types_writer.to_bytes().unwrap(),
    3,
  ).unwrap()
  assert_eq(types, [0, 2, 9])
  assert_true(
    ros_parameter_decode_get_parameter_types_response(
      types_writer.to_bytes().unwrap(),
      2,
    )
    is Err(_),
  )

  let list_writer = @cdr.Writer::new()
  @rcl_interfaces.RosParameterListResult::new(["a", "b"], ["c"])
  .write_cdr(list_writer)
  .unwrap()
  let list_result = ros_parameter_decode_list_parameters_response(
    list_writer.to_bytes().unwrap(),
  ).unwrap()
  assert_eq(list_result.names(), ["a", "b"])
  assert_eq(list_result.prefixes(), ["c"])

  let describe_writer = @cdr.Writer::new()
  describe_writer.write_u32(1U)
  @rcl_interfaces.RosParameterDescriptor::new(
    "answer",
    @rcl_interfaces.ROS_PARAMETER_TYPE_INTEGER,
    "",
    "",
    false,
    false,
  )
  .write_cdr(describe_writer)
  .unwrap()
  let descriptors = ros_parameter_decode_describe_parameters_response(
    describe_writer.to_bytes().unwrap(),
    1,
  ).unwrap()
  assert_eq(descriptors.length(), 1)
  assert_eq(descriptors[0].name(), "answer")
  assert_eq(descriptors[0].parameter_type(), 2)
  assert_true(
    ros_parameter_decode_describe_parameters_response(
      describe_writer.to_bytes().unwrap(),
      0,
    )
    is Err(_),
  )
}

///|
test "parameter responses reject malformed and truncated payloads" {
  assert_true(
    ros_parameter_decode_get_parameters_response(b"\x00\x01\x00\x00", 0)
    is Err(_),
  )
  let malformed_count = @cdr.Writer::new()
  malformed_count.write_u32(1_000_000U)
  assert_true(
    ros_parameter_decode_get_parameters_response(
      malformed_count.to_bytes().unwrap(),
      1,
    )
    is Err(_),
  )
  let trailing = @cdr.Writer::new()
  trailing.write_u32(0U)
  let payload = trailing.to_bytes().unwrap() + Bytes::from_array([0, 0, 1, 0])
  assert_true(
    ros_parameter_decode_get_parameters_response(payload, 0) is Err(_),
  )

  let truncated_result = @cdr.Writer::new()
  truncated_result.write_u32(1U)
  truncated_result.write_bool(true)
  assert_true(
    ros_parameter_decode_set_parameters_response(
      truncated_result.to_bytes().unwrap(),
      1,
    )
    is Err(_),
  )

  let unknown_type = @cdr.Writer::new()
  unknown_type.write_u32(1U)
  unknown_type.write_u8(10)
  assert_true(
    ros_parameter_decode_get_parameter_types_response(
      unknown_type.to_bytes().unwrap(),
      1,
    )
    is Err(_),
  )

  let truncated_descriptor = @cdr.Writer::new()
  truncated_descriptor.write_u32(1U)
  truncated_descriptor.write_string("bad")
  assert_true(
    ros_parameter_decode_describe_parameters_response(
      truncated_descriptor.to_bytes().unwrap(),
      1,
    )
    is Err(_),
  )
}

///|
test "parameter service set derives the six standard rcl_interfaces services" {
  let services = ros_parameter_services("/demo/node").unwrap()
  assert_eq(services.get.service.ros_name(), "/demo/node/get_parameters")
  assert_eq(
    services.get.service.dds_request_type_name(),
    "rcl_interfaces::srv::dds_::GetParameters_Request_",
  )
  assert_eq(
    services.get_parameter_types.service.dds_request_name(),
    "rq/demo/node/get_parameter_typesRequest",
  )
  assert_eq(services.set.service.ros_name(), "/demo/node/set_parameters")
  assert_eq(
    services.set_atomically.service.ros_name(),
    "/demo/node/set_parameters_atomically",
  )
  assert_eq(
    services.list.service.dds_response_type_name(),
    "rcl_interfaces::srv::dds_::ListParameters_Response_",
  )
  assert_eq(
    services.describe.service.ros_name(),
    "/demo/node/describe_parameters",
  )
  assert_eq(
    services.get.request_type_hash,
    "RIHS01_135a9e1c3d7cebef792f6687d7ddf99949b21a0bd9a320d863a9110a3f5cf4d6",
  )
  assert_eq(
    services.describe.response_type_hash,
    "RIHS01_ad6747319613c6131589e062e095b469a46cc764f7d0f12a001a49e6cd893995",
  )
  assert_true(ros_parameter_services("") is Err(_))
  assert_true(ros_parameter_services("/demo/node/") is Err(_))
}
