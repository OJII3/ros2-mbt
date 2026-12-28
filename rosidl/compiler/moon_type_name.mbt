///|
/// MoonBit prelude type names that generated ROS types must not shadow.
fn rosidl_moon_reserved_type_names() -> Array[String] {
  [
    "Array", "ArrayView", "Bool", "Byte", "Bytes", "Char", "Double", "Error", "FixedArray",
    "Float", "Int", "Int64", "Json", "Map", "Option", "Ref", "Result", "Self", "String",
    "UInt", "UInt64", "Unit",
  ]
}

///|
/// MoonBit keywords that generated ROS types must not shadow.
fn rosidl_moon_keywords() -> Array[String] {
  [
    "as", "async", "break", "catch", "const", "continue", "defer", "derive", "else",
    "enum", "extern", "false", "fn", "fnalias", "for", "guard", "if", "impl", "import",
    "in", "init", "is", "let", "loop", "match", "mut", "noraise", "not", "package",
    "priv", "pub", "raise", "return", "self", "static", "struct", "super", "test",
    "throw", "trait", "true", "try", "type", "typealias", "using", "while", "with",
  ]
}

///|
/// Map a ROS interface type name to the MoonBit type name generated for it.
/// A name that is a MoonBit prelude type or keyword gets a `Message` suffix,
/// so `std_msgs/msg/String` generates `StringMessage`. Every other name is
/// generated unchanged, so `geometry_msgs/msg/Pose` stays `Pose`,
/// `demo/msg/BoundedString` stays `BoundedString`, and `Fibonacci_Result`
/// stays `Fibonacci_Result`.
pub fn moon_message_type_name(ros_type_name : String) -> String {
  for name in rosidl_moon_reserved_type_names() {
    if ros_type_name == name {
      return ros_type_name + "Message"
    }
  }
  for keyword in rosidl_moon_keywords() {
    if ros_type_name == keyword {
      return ros_type_name + "Message"
    }
  }
  ros_type_name
}
