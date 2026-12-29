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
  assert_eq(@compiler.moon_message_type_name("type"), "TypeMessage")
  assert_eq(@compiler.moon_message_type_name("match"), "MatchMessage")
}

///|
test "ROS type names colliding with MoonBit prelude traits get a Message suffix" {
  assert_eq(@compiler.moon_message_type_name("Eq"), "EqMessage")
  assert_eq(@compiler.moon_message_type_name("Debug"), "DebugMessage")
  assert_eq(@compiler.moon_message_type_name("Show"), "ShowMessage")
  assert_eq(@compiler.moon_message_type_name("Hash"), "HashMessage")
  assert_eq(@compiler.moon_message_type_name("Compare"), "CompareMessage")
}

///|
test "ROS type names colliding with MoonBit integer aliases get a Message suffix" {
  assert_eq(@compiler.moon_message_type_name("Int16"), "Int16Message")
  assert_eq(@compiler.moon_message_type_name("Int32"), "Int32Message")
  assert_eq(@compiler.moon_message_type_name("UInt16"), "UInt16Message")
  assert_eq(@compiler.moon_message_type_name("UInt32"), "UInt32Message")
  assert_eq(@compiler.moon_message_type_name("int32"), "Int32Message")
}

///|
test "ROS type names are capitalized into valid MoonBit type names" {
  assert_eq(@compiler.moon_message_type_name("pose"), "Pose")
  assert_eq(@compiler.moon_message_type_name("string"), "StringMessage")
}

///|
test "ROS type names with leading underscores derive valid MoonBit type names" {
  assert_eq(@compiler.moon_message_type_name("_Foo"), "Foo")
  assert_eq(@compiler.moon_message_type_name("__pose"), "Pose")
  assert_eq(@compiler.moon_message_type_name("_String"), "StringMessage")
  assert_eq(@compiler.moon_message_type_name("_type"), "TypeMessage")
  assert_eq(@compiler.moon_message_type_name("_"), "Message")
  assert_eq(@compiler.moon_message_type_name("__"), "Message")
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

///|
test "generated message for a leading-underscore type uses a valid name" {
  let definition = @compiler.parse_message("demo", "msg", "_Foo", "int32 value").unwrap()
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("pub struct Foo {"))
  assert_true(generated.contains("pub fn Foo::new("))
  assert_true(generated.contains("pub const Foo_TYPE_HASH : String = "))
}
