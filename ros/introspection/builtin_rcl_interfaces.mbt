///|
fn builtin_rcl_interfaces_message_source(type_name : String) -> String? {
  match type_name {
    "FloatingPointRange" =>
      Some("float64 from_value\nfloat64 to_value\nfloat64 step\n")
    "IntegerRange" => Some("int64 from_value\nint64 to_value\nuint64 step\n")
    "ListParametersResult" => Some("string[] names\nstring[] prefixes\n")
    "ParameterDescriptor" =>
      Some(
        "string name\nuint8 parameter_type\nstring description\nstring additional_constraints\nbool read_only\nbool dynamic_typing\nFloatingPointRange[<=1] floating_point_range\nIntegerRange[<=1] integer_range\n",
      )
    "ParameterValue" =>
      Some(
        "uint8 parameter_type\nbool bool_value\nint64 integer_value\nfloat64 double_value\nstring string_value\nbyte[] byte_array_value\nbool[] bool_array_value\nint64[] integer_array_value\nfloat64[] double_array_value\nstring[] string_array_value\n",
      )
    "SetParametersResult" => Some("bool successful\nstring reason\n")
    _ => None
  }
}
