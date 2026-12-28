///|
test "ROS type names colliding with MoonBit types get a Message suffix" {
  assert_eq(@compiler.moon_message_type_name("String"), "StringMessage")
  assert_eq(@compiler.moon_message_type_name("Array"), "ArrayMessage")
  assert_eq(@compiler.moon_message_type_name("Bool"), "BoolMessage")
  assert_eq(@compiler.moon_message_type_name("FixedArray"), "FixedArrayMessage")
}

///|
test "ROS type names without a MoonBit collision are kept" {
  assert_eq(@compiler.moon_message_type_name("Pose"), "Pose")
  assert_eq(@compiler.moon_message_type_name("Header"), "Header")
  assert_eq(@compiler.moon_message_type_name("StringMessage"), "StringMessage")
  assert_eq(@compiler.moon_message_type_name("WString"), "WString")
  assert_eq(@compiler.moon_message_type_name("BoundedString"), "BoundedString")
  assert_eq(
    @compiler.moon_message_type_name("String_Request"),
    "String_Request",
  )
}

///|
test "ROS type names colliding with MoonBit keywords get a Message suffix" {
  assert_eq(@compiler.moon_message_type_name("type"), "typeMessage")
  assert_eq(@compiler.moon_message_type_name("match"), "matchMessage")
}

///|
test "ROS type names with a prelude substring keep their name" {
  assert_eq(
    @compiler.moon_message_type_name("Fibonacci_Result"),
    "Fibonacci_Result",
  )
  assert_eq(@compiler.moon_message_type_name("Vector3"), "Vector3")
}

///|
test "generated String message uses the collision-free MoonBit name" {
  let definition = @compiler.parse_message(
    "std_msgs", "msg", "String", "string data",
  ).unwrap()
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("pub struct StringMessage {"))
  assert_true(generated.contains("pub fn StringMessage::new("))
  assert_true(
    generated.contains("pub const StringMessage_TYPE_HASH : String = "),
  )
  assert_true(generated.contains("@message_type.RosMessageType[StringMessage]"))
  assert_true(generated.contains("\"String\",\n"))
  assert_true(generated.contains("StringMessage::read_cdr(reader)"))
  assert_false(generated.contains("pub struct String {"))
  assert_false(generated.contains("String::read_cdr"))
}
