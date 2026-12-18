///|
async test "built-in std_msgs String schema loads without AMENT_PREFIX_PATH" {
  let schema = match @introspection.load_message_schema("std_msgs/msg/String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(schema.root().type_name(), "String")
  assert_eq(schema.root().package_name(), "std_msgs")
  assert_true(schema.find("std_msgs", "String") is Some(_))
  assert_true(schema.find("std_msgs", "Missing") is None)
}

///|
async test "nested built-in definitions are loaded with the root schema" {
  let schema = match @introspection.load_message_schema("sensor_msgs/msg/Imu") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(schema.root().type_name(), "Imu")
  assert_true(schema.find("builtin_interfaces", "Time") is Some(_))
  assert_true(schema.find("geometry_msgs", "Quaternion") is Some(_))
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
}
