///|
fn rosidl_moon_reserved_type_names() -> Array[String] {
  [
    "Array", "ArrayView", "Bool", "Byte", "Bytes", "Char", "Compare", "Debug", "Default",
    "Double", "Eq", "Error", "FixedArray", "Float", "FromJson", "Hash", "Int", "Int16",
    "Int32", "Int64", "Json", "Map", "Option", "Ref", "Result", "Self", "Show", "String",
    "ToJson", "UInt", "UInt16", "UInt32", "UInt64", "Unit",
  ]
}

///|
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
fn rosidl_moon_fixed_import_aliases() -> Array[String] {
  ["bench", "cdr", "debug", "errors", "message_type"]
}

///|
fn rosidl_moon_is_reserved_name(name : String) -> Bool {
  for reserved in rosidl_moon_reserved_type_names() {
    if name == reserved {
      return true
    }
  }
  for keyword in rosidl_moon_keywords() {
    if name == keyword {
      return true
    }
  }
  false
}

///|
fn rosidl_moon_strip_leading_underscores(value : String) -> String {
  let bytes = @utf8.encode(value)
  let mut index = 0
  while index < bytes.length() && bytes[index] == b'_' {
    index += 1
  }
  @utf8.decode(bytes[index:]) catch {
    _ => ""
  }
}

///|
fn rosidl_moon_capitalize(value : String) -> String {
  let bytes = @utf8.encode(value)
  if bytes.length() == 0 {
    return value
  }
  let first = bytes[0]
  if first < b'a' || first > b'z' {
    return value
  }
  let output : Array[Byte] = [(first.to_int() - 32).to_byte()]
  for index in 1..<bytes.length() {
    output.push(bytes[index])
  }
  @utf8.decode(Bytes::from_array(output)) catch {
    _ => value
  }
}

///|
fn rosidl_moon_starts_with_uppercase(value : String) -> Bool {
  let bytes = @utf8.encode(value)
  bytes.length() > 0 && bytes[0] >= b'A' && bytes[0] <= b'Z'
}

///|
/// MoonBit type names must start with an uppercase ASCII letter and must not
/// collide with a prelude type, prelude trait, or keyword.
fn rosidl_moon_type_name_is_valid(name : String) -> Bool {
  rosidl_moon_starts_with_uppercase(name) &&
  rosidl_identifier(name) &&
  !rosidl_moon_is_reserved_name(name)
}

///|
/// Import aliases share the identifier rules, and must not shadow the aliases
/// the generated code uses for its own support packages.
fn rosidl_moon_alias_is_valid(moon_alias : String) -> Bool {
  if !rosidl_identifier(moon_alias) || moon_alias == "_" {
    return false
  }
  if rosidl_moon_is_reserved_name(moon_alias) {
    return false
  }
  for fixed in rosidl_moon_fixed_import_aliases() {
    if moon_alias == fixed {
      return false
    }
  }
  true
}

///|
/// Map a ROS interface type name to the MoonBit type name generated for it.
/// Leading underscores are removed and the first character is capitalized so
/// the result is a valid MoonBit type name, and a name that is a MoonBit
/// prelude type, prelude trait, or keyword gets a `Message` suffix, so
/// `std_msgs/msg/String` generates `StringMessage` and a ROS type named `type`
/// generates `TypeMessage`.
pub fn moon_message_type_name(ros_type_name : String) -> String {
  let stripped = rosidl_moon_strip_leading_underscores(ros_type_name)
  let name = rosidl_moon_capitalize(stripped)
  if name.length() == 0 {
    return "Message"
  }
  if rosidl_moon_is_reserved_name(stripped) ||
    rosidl_moon_is_reserved_name(name) {
    name + "Message"
  } else {
    name
  }
}

///|
/// Name the constant generated for a ROS service's synthetic type hash. Unlike
/// a message type name, it has no MoonBit type to collide with, so only the
/// capitalization is applied. A service whose ROS name does not start with an
/// uppercase letter gets a `Service` suffix so its constant cannot collide
/// with the constant of a message with the same derived name.
fn rosidl_moon_constant_type_name(ros_type_name : String) -> String {
  let stripped = rosidl_moon_strip_leading_underscores(ros_type_name)
  let name = rosidl_moon_capitalize(stripped)
  if name.length() == 0 {
    return "Service"
  }
  if rosidl_moon_starts_with_uppercase(ros_type_name) {
    name
  } else {
    name + "Service"
  }
}
