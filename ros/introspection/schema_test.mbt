///|
async test "built-in std_msgs String schema loads without AMENT_PREFIX_PATH" {
  let schema = match @introspection.load_message_schema("std_msgs/msg/String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(schema.root().type_name(), "String")
  assert_eq(schema.root().package_name(), "std_msgs")
  let identity = @names.RosTypeIdentity::new("std_msgs", "msg", "String").unwrap()
  assert_true(schema.find(identity) is Some(_))
  assert_true(
    schema.find(
      @names.RosTypeIdentity::new("std_msgs", "msg", "Missing").unwrap(),
    )
    is None,
  )
  assert_true(
    schema.find(
      @names.RosTypeIdentity::new("std_msgs", "srv", "String").unwrap(),
    )
    is None,
  )
}

///|
async test "nested built-in definitions are loaded with the root schema" {
  let schema = match @introspection.load_message_schema("sensor_msgs/msg/Imu") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(schema.root().type_name(), "Imu")
  assert_true(
    schema.find(
      @names.RosTypeIdentity::new("builtin_interfaces", "msg", "Time").unwrap(),
    )
    is Some(_),
  )
  assert_true(
    schema.find(
      @names.RosTypeIdentity::new("geometry_msgs", "msg", "Quaternion").unwrap(),
    )
    is Some(_),
  )
}

///|
async test "built-in rcl_interfaces schemas are available" {
  for
    type_name in [
      "ParameterValue", "ParameterDescriptor", "FloatingPointRange", "IntegerRange",
      "ListParametersResult", "SetParametersResult",
    ] {
    let schema = match
      @introspection.load_message_schema("rcl_interfaces/msg/" + type_name) {
      Ok(value) => value
      Err(message) => fail(message.to_string())
    }
    assert_eq(schema.root().type_name(), type_name)
    assert_eq(schema.root().package_name(), "rcl_interfaces")
  }
}

///|
async test "invalid and unknown type paths are rejected" {
  match @introspection.load_message_schema("String") {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("expected malformed type path to fail")
  }
  match @introspection.load_message_schema("no_such_pkg/msg/Nope") {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("expected unknown type path to fail")
  }
  match @introspection.load_message_schema("std_msgs/srv/String") {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("expected service schema path to be rejected")
  }
}
