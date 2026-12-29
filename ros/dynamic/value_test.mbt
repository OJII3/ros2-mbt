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
  match @dynamic.decode(schema, writer.to_bytes().unwrap()) {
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
  match @dynamic.decode(schema, writer.to_bytes().unwrap()) {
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
  match @dynamic.decode(schema, writer.to_bytes().unwrap()) {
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

///|
fn primitive_array_schema() -> @introspection.MessageSchema {
  let root = @names.RosTypeIdentity::new("test_msgs", "msg", "PrimitiveArrays").unwrap()
  @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new(
      "test_msgs", "msg", "PrimitiveArrays", "uint8 prefix\nfloat64[2] f64_fixed\nfloat32[] f32_values\nint32[<=4] i32_bounded\nuint32[3] u32_fixed\nstring<=5[] labels",
    ).unwrap(),
  ]).unwrap()
}

///|
async test "dynamic decode reads fixed and bounded primitive arrays" {
  let schema = primitive_array_schema()
  let writer = @cdr.Writer::new()
  writer.write_u8(7)
  writer.write_f64_array([1.5, -2.25])
  writer.write_u32(2U)
  writer.write_f32_array([0.5F, -1.25F])
  writer.write_u32(2U)
  writer.write_i32_array([-1, 2])
  writer.write_u32_array([4U, 5U, 6U])
  writer.write_u32(2U)
  writer.write_bounded_string("hi", 5).unwrap()
  writer.write_bounded_string("ok", 5).unwrap()
  let value = @dynamic.decode(schema, writer.to_bytes().unwrap()).unwrap()
  let yaml = @dynamic.to_yaml(value).unwrap()
  assert_eq(
    yaml, "prefix: 7\nf64_fixed: [1.5, -2.25]\nf32_values: [0.5, -1.25]\ni32_bounded: [-1, 2]\nu32_fixed: [4, 5, 6]\nlabels: [\"hi\", \"ok\"]\n",
  )
}

///|
async test "dynamic decode reads big-endian primitive arrays" {
  let root = @names.RosTypeIdentity::new("test_msgs", "msg", "BEArray").unwrap()
  let schema = @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new(
      "test_msgs", "msg", "BEArray", "float64[] values",
    ).unwrap(),
  ]).unwrap()
  let payload = Bytes::from_array([
    0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0x3F, 0xF8, 0, 0, 0, 0, 0, 0, 0xC0, 0x02,
    0, 0, 0, 0, 0, 0,
  ])
  let value = @dynamic.decode(schema, payload).unwrap()
  assert_eq(@dynamic.to_yaml(value).unwrap(), "values: [1.5, -2.25]\n")
}

///|
async test "dynamic decode rejects bounded sequence overflow and truncated fixed arrays" {
  let bounded_root = @names.RosTypeIdentity::new(
    "test_msgs", "msg", "BoundedValues",
  ).unwrap()
  let bounded_schema = @schema.resolve_message_schema(bounded_root, [
    @rosidl.MessageSource::new(
      "test_msgs", "msg", "BoundedValues", "int32[<=2] values",
    ).unwrap(),
  ]).unwrap()
  let writer = @cdr.Writer::new()
  writer.write_u32(3U)
  writer.write_i32_array([1, 2, 3])
  match @dynamic.decode(bounded_schema, writer.to_bytes().unwrap()) {
    Ok(_) => fail("expected bounded sequence overflow")
    Err(error) => {
      assert_eq(error.kind(), CapacityExceeded)
      assert_true(error.message().contains("declared bound"))
    }
  }
  let fixed_root = @names.RosTypeIdentity::new(
    "test_msgs", "msg", "FixedValues",
  ).unwrap()
  let fixed_schema = @schema.resolve_message_schema(fixed_root, [
    @rosidl.MessageSource::new(
      "test_msgs", "msg", "FixedValues", "float64[3] values",
    ).unwrap(),
  ]).unwrap()
  let writer = @cdr.Writer::new()
  writer.write_f64_array([1.0, 2.0])
  match @dynamic.decode(fixed_schema, writer.to_bytes().unwrap()) {
    Ok(_) => fail("expected truncated fixed array error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("truncated"))
    }
  }
}

///|
async test "dynamic decode enforces bounded string fields in arrays" {
  let root = @names.RosTypeIdentity::new("test_msgs", "msg", "BoundedStrings").unwrap()
  let schema = @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new(
      "test_msgs", "msg", "BoundedStrings", "string<=2[] names",
    ).unwrap(),
  ]).unwrap()
  let writer = @cdr.Writer::new()
  writer.write_u32(1U)
  writer.write_string("long")
  match @dynamic.decode(schema, writer.to_bytes().unwrap()) {
    Ok(_) => fail("expected bounded string error")
    Err(error) => {
      assert_eq(error.kind(), CapacityExceeded)
      assert_true(error.message().contains("character bound"))
    }
  }
}

///|
async test "dynamic decode defers missing nested definitions for empty arrays" {
  let root = @names.RosTypeIdentity::new(
    "test_msgs", "msg", "MissingNestedArray",
  ).unwrap()
  let schema = @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new(
      "test_msgs", "msg", "MissingNestedArray", "Missing[] items",
    ).unwrap(),
  ]).unwrap()
  let empty_writer = @cdr.Writer::new()
  empty_writer.write_u32(0U)
  let value = @dynamic.decode(schema, empty_writer.to_bytes().unwrap()).unwrap()
  assert_eq(@dynamic.to_yaml(value).unwrap(), "items: []\n")
  let non_empty_writer = @cdr.Writer::new()
  non_empty_writer.write_u32(1U)
  non_empty_writer.write_f64(1.0)
  match @dynamic.decode(schema, non_empty_writer.to_bytes().unwrap()) {
    Ok(_) => fail("expected missing nested definition error")
    Err(error) => {
      assert_eq(error.kind(), NotFound)
      assert_true(error.message().contains("missing nested ROS message"))
    }
  }
}

///|
async test "dynamic decode reads nested message arrays with mixed field shapes" {
  let root = @names.RosTypeIdentity::new("test_msgs", "msg", "Outer").unwrap()
  let schema = @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new("test_msgs", "msg", "Outer", "Inner[] items").unwrap(),
    @rosidl.MessageSource::new(
      "test_msgs", "msg", "Inner", "float64[2] pair\nint32[<=3] counts\nstring<=4 name",
    ).unwrap(),
  ]).unwrap()
  let writer = @cdr.Writer::new()
  writer.write_u32(1U)
  writer.write_f64_array([1.5, -2.25])
  writer.write_u32(2U)
  writer.write_i32_array([3, 4])
  writer.write_bounded_string("ok", 4).unwrap()
  let value = @dynamic.decode(schema, writer.to_bytes().unwrap()).unwrap()
  assert_eq(
    @dynamic.to_yaml(value).unwrap(),
    "items:\n  - pair: [1.5, -2.25]\n    counts: [3, 4]\n    name: \"ok\"\n",
  )
}

///|
fn sequence_schema(
  type_name : String,
  field_type : String,
) -> @introspection.MessageSchema {
  let root = @names.RosTypeIdentity::new("test_msgs", "msg", type_name).unwrap()
  @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new(
      "test_msgs",
      "msg",
      type_name,
      field_type + " values",
    ).unwrap(),
  ]).unwrap()
}

///|
async test "dynamic to_yaml truncates scalar arrays at the explicit item limit" {
  let schema = sequence_schema("ScalarSequence", "int32[]")
  let writer = @cdr.Writer::new()
  writer.write_u32(4U)
  writer.write_i32_array([1, 2, 3, 4])
  let value = @dynamic.decode(schema, writer.to_bytes().unwrap()).unwrap()
  assert_eq(
    @dynamic.to_yaml(value, max_items=2).unwrap(),
    "values: [1, 2, ...]\n",
  )
  assert_eq(
    @dynamic.to_yaml(value, max_items=4).unwrap(),
    "values: [1, 2, 3, 4]\n",
  )
  assert_eq(@dynamic.to_yaml(value, max_items=0).unwrap(), "values: [...]\n")
  assert_eq(@dynamic.to_yaml(value).unwrap(), "values: [1, 2, 3, 4]\n")
}

///|
async test "dynamic to_yaml truncates block sequences at the explicit item limit" {
  let root = @names.RosTypeIdentity::new("test_msgs", "msg", "Outer").unwrap()
  let schema = @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new("test_msgs", "msg", "Outer", "Inner[] items").unwrap(),
    @rosidl.MessageSource::new("test_msgs", "msg", "Inner", "int32 x").unwrap(),
  ]).unwrap()
  let writer = @cdr.Writer::new()
  writer.write_u32(3U)
  writer.write_i32_array([1, 2, 3])
  let value = @dynamic.decode(schema, writer.to_bytes().unwrap()).unwrap()
  assert_eq(
    @dynamic.to_yaml(value, max_items=2).unwrap(),
    "items:\n  - x: 1\n  - x: 2\n  - ...\n",
  )
  assert_eq(@dynamic.to_yaml(value, max_items=0).unwrap(), "items:\n  - ...\n")
}

///|
async test "dynamic to_yaml rejects a negative item limit" {
  let schema = sequence_schema("SmallSequence", "int32[]")
  let writer = @cdr.Writer::new()
  writer.write_u32(1U)
  writer.write_i32_array([1])
  let value = @dynamic.decode(schema, writer.to_bytes().unwrap()).unwrap()
  match @dynamic.to_yaml(value, max_items=-1) {
    Err(error) => {
      assert_eq(error.kind(), InvalidArgument)
      assert_true(error.message().contains("non-negative"))
    }
    Ok(_) => fail("expected a negative item limit to fail")
  }
}

///|
async test "dynamic decode rejects nesting deeper than 128 message levels" {
  let depth = 70
  let sources : Array[@rosidl.MessageSource] = []
  for index in 0..<depth {
    let source = "Level" + (index + 1).to_string() + " next"
    sources.push(
      @rosidl.MessageSource::new(
        "test_msgs",
        "msg",
        "Level" + index.to_string(),
        source,
      ).unwrap(),
    )
  }
  sources.push(
    @rosidl.MessageSource::new(
      "test_msgs",
      "msg",
      "Level" + depth.to_string(),
      "int32 value",
    ).unwrap(),
  )
  let root = @names.RosTypeIdentity::new("test_msgs", "msg", "Level0").unwrap()
  let schema = @schema.resolve_message_schema(root, sources).unwrap()
  let writer = @cdr.Writer::new()
  writer.write_i32(1)
  match @dynamic.decode(schema, writer.to_bytes().unwrap()) {
    Ok(_) => fail("expected a nesting depth error")
    Err(error) => {
      assert_eq(error.kind(), CapacityExceeded)
      assert_true(error.message().contains("nesting"))
    }
  }
}
