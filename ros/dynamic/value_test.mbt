///|
async test "dynamic decode round-trips a generated std_msgs String" {
  let schema = match @schema.load_message_schema("std_msgs/msg/String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let payload = @std_msgs.StringMessage::new("hello").to_cdr_bytes().unwrap()
  let value = match @dynamic.decode(schema, payload) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let yaml = match @dynamic.to_yaml(value) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(yaml, "data: \"hello\"\n")
}

///|
async test "dynamic decode rejects trailing garbage after the message" {
  let schema = match @schema.load_message_schema("std_msgs/msg/String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let mut payload = @std_msgs.StringMessage::new("hi").to_cdr_bytes().unwrap()
  payload = payload + Bytes::from_array([0xFF, 0xFF, 0xFF, 0xFF])
  assert_true(@dynamic.decode(schema, payload) is Err(_))
}

///|
fn malformed_scalar_array_schema() -> @introspection.MessageSchema {
  let root = @names.RosTypeIdentity::new("test_msgs", "msg", "ScalarArray").unwrap()
  @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new(
      "test_msgs", "msg", "ScalarArray", "float64[] values",
    ).unwrap(),
  ]).unwrap()
}

///|
fn malformed_string_array_schema() -> @introspection.MessageSchema {
  let root = @names.RosTypeIdentity::new("test_msgs", "msg", "StringArray").unwrap()
  @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new(
      "test_msgs", "msg", "StringArray", "string[] values",
    ).unwrap(),
  ]).unwrap()
}

///|
fn malformed_nested_array_schema() -> @introspection.MessageSchema {
  let root = @names.RosTypeIdentity::new("test_msgs", "msg", "NestedArray").unwrap()
  @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new(
      "test_msgs", "msg", "NestedArray", "Nested[] items",
    ).unwrap(),
    @rosidl.MessageSource::new("test_msgs", "msg", "Nested", "float64 x").unwrap(),
  ]).unwrap()
}

///|
async test "dynamic decode rejects huge scalar sequence with a short payload" {
  let schema = malformed_scalar_array_schema()
  let writer = @cdr.Writer::new()
  writer.write_u32(1_000_000U)
  match @dynamic.decode(schema, writer.to_bytes()) {
    Ok(_) => fail("expected truncated scalar sequence error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("truncated"))
    }
  }
}

///|
async test "dynamic decode rejects huge string sequence with a short payload" {
  let schema = malformed_string_array_schema()
  let writer = @cdr.Writer::new()
  writer.write_u32(1_000_000U)
  match @dynamic.decode(schema, writer.to_bytes()) {
    Ok(_) => fail("expected truncated string sequence error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("truncated"))
    }
  }
}

///|
async test "dynamic decode rejects huge nested sequence with a short payload" {
  let schema = malformed_nested_array_schema()
  let writer = @cdr.Writer::new()
  writer.write_u32(1_000_000U)
  writer.write_f64(1.0)
  match @dynamic.decode(schema, writer.to_bytes()) {
    Ok(_) => fail("expected truncated nested sequence error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("truncated"))
    }
  }
}

///|
async test "dynamic rcl_interfaces schemas use ROS field names" {
  let descriptor_schema = @schema.load_message_schema(
    "rcl_interfaces/msg/ParameterDescriptor",
  ).unwrap()
  assert_true(
    descriptor_schema
    .root()
    .fields()
    .any(fn(field) { field.name() == "type" && field.type_name() == "uint8" }),
  )
  assert_false(
    descriptor_schema
    .root()
    .fields()
    .any(fn(field) { field.name() == "parameter_type" }),
  )
  let descriptor = @rcl_interfaces.RosParameterDescriptor::new(
    "answer",
    @rcl_interfaces.ROS_PARAMETER_TYPE_INTEGER,
    "",
    "",
    false,
    false,
  )
  let decoded = @dynamic.decode(
    descriptor_schema,
    descriptor.to_cdr_bytes().unwrap(),
  ).unwrap()
  let yaml = @dynamic.to_yaml(decoded).unwrap()
  assert_true(yaml.contains("type: 2\n"))

  let value_schema = @schema.load_message_schema(
    "rcl_interfaces/msg/ParameterValue",
  ).unwrap()
  assert_true(
    value_schema
    .root()
    .fields()
    .any(fn(field) { field.name() == "type" && field.type_name() == "uint8" }),
  )
  let value = @rcl_interfaces.RosParameterValue::from_cdr_bytes(
    @rcl_interfaces.RosParameterValue::IntegerValue(7L).to_cdr_bytes().unwrap(),
  ).unwrap()
  let value_yaml = @dynamic.to_yaml(
    @dynamic.decode(value_schema, value.to_cdr_bytes().unwrap()).unwrap(),
  ).unwrap()
  assert_true(value_yaml.contains("type: 2\n"))
}
