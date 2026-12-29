///|
fn rosidl_type_hash_error(
  definition : MessageDefinition,
  cause : @errors.RosError,
) -> @errors.RosError {
  cause.with_context(
    "cannot generate the ROS message " +
    definition.package_name() +
    "/" +
    definition.interface_namespace() +
    "/" +
    definition.type_name() +
    " without its type hash",
  )
}

///|
/// Generate request and response codecs for one service definition.
/// The request, response, and synthetic service type hashes are emitted as
/// `<Name>_TYPE_HASH` constants, so the result is `Err` with `InvalidState`
/// when one of them cannot be resolved; nested request or response fields
/// need a `MessageWorkspace` for that.
pub fn ServiceDefinition::generate_moonbit(
  self : ServiceDefinition,
) -> Result[String, @errors.RosError] {
  let request_type_hash = match self.request.type_hash() {
    Ok(value) => value
    Err(message) => return Err(rosidl_type_hash_error(self.request, message))
  }
  let response_type_hash = match self.response.type_hash() {
    Ok(value) => value
    Err(message) => return Err(rosidl_type_hash_error(self.response, message))
  }
  let service_type_hash = match self.type_hash() {
    Ok(value) => value
    Err(message) =>
      return Err(
        message.with_context(
          "cannot generate the ROS service " +
          self.package_name() +
          "/srv/" +
          self.service_name() +
          " without its type hash",
        ),
      )
  }
  self.generate_code(request_type_hash, response_type_hash, service_type_hash)
}

///|
fn ServiceDefinition::generate_code(
  self : ServiceDefinition,
  request_type_hash : String,
  response_type_hash : String,
  service_type_hash : String,
) -> Result[String, @errors.RosError] {
  let request = match self.request.generate_code(request_type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response = match self.response.generate_code(response_type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(
    request +
    "\n" +
    response +
    "\n///|\n" +
    "pub const " +
    rosidl_moon_constant_type_name(self.service_name) +
    "_TYPE_HASH : String = \"" +
    service_type_hash +
    "\"\n",
  )
}

///|
/// Generate the MoonBit struct, CDR codecs, and type support for one ROS
/// message. The RIHS01 type hash is always emitted as `<Type>_TYPE_HASH`, so
/// the result is `Err` with `InvalidState` when the hash cannot be resolved;
/// nested message fields need a `MessageWorkspace` for that.
pub fn MessageDefinition::generate_moonbit(
  self : MessageDefinition,
) -> Result[String, @errors.RosError] {
  let type_hash = match self.type_hash() {
    Ok(value) => value
    Err(message) => return Err(rosidl_type_hash_error(self, message))
  }
  self.generate_code(type_hash)
}

///|
fn MessageDefinition::generate_code(
  self : MessageDefinition,
  type_hash : String,
) -> Result[String, @errors.RosError] {
  let moon_name = moon_message_type_name(self.type_name)
  let mut output = "///|\n" +
    "/// Generated from " +
    self.package_name +
    "/" +
    self.interface_namespace +
    "/" +
    self.type_name +
    ".msg\n" +
    "#derive(Eq, Debug)\n" +
    "pub struct " +
    moon_name +
    " {\n"
  for field in self.fields {
    let field_type = match rosidl_field_moon_type(field, self.nested_types) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    output += "  " + field.name + " : " + field_type + "\n"
  }
  output += "}\n\n"
  output += "///|\n"
  output += "pub extend " + moon_name + " with Eq::{not_equal, equal}\n\n"
  output += "///|\n"
  output += "pub extend " +
    moon_name +
    " with @moonbitlang/core/debug.Debug::{to_repr}\n\n"
  output += "///|\n"
  output += "pub const " +
    moon_name +
    "_TYPE_HASH : String = \"" +
    type_hash +
    "\"\n\n"
  output += self.generate_type_support(type_hash)
  for constant in self.constants {
    let constant_type = match rosidl_moon_type(constant.type_name) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let literal = match
      rosidl_constant_literal(constant.type_name, constant.value) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    output += "///|\n"
    output += "pub const " +
      constant.name +
      " : " +
      constant_type +
      " = " +
      literal +
      "\n\n"
  }
  output += "///|\n"
  output += "pub fn " + moon_name + "::new(\n"
  for field in self.fields {
    let field_type = match rosidl_field_moon_type(field, self.nested_types) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    output += "  " + field.name + " : " + field_type + ",\n"
  }
  output += ") -> " + moon_name + " {\n  {\n"
  for field in self.fields {
    output += "    " + rosidl_generated_field_initializer(field) + ",\n"
  }
  output += "  }\n}\n\n"
  output += "///|\n"
  output += "pub fn " + moon_name + "::default() -> " + moon_name + " {\n"
  for field in self.fields {
    let default_field = match
      rosidl_generate_default_field(field, self.nested_types) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    output += default_field
  }
  output += "  {\n"
  for field in self.fields {
    output += "    " + field.name + ",\n"
  }
  output += "  }\n}\n\n"
  for field in self.fields {
    let field_type = match rosidl_field_moon_type(field, self.nested_types) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    output += "///|\n"
    output += "pub fn " +
      moon_name +
      "::" +
      field.name +
      "(self : " +
      moon_name +
      ") -> " +
      field_type +
      " {\n"
    output += "  " + rosidl_generated_field_getter_value(field) + "\n}\n\n"
    if rosidl_is_byte_array_field(field) {
      output += "///|\n"
      output += "pub fn " +
        moon_name +
        "::" +
        field.name +
        "_view(self : " +
        moon_name +
        ") -> ArrayView[Byte] {\n"
      output += "  self." + field.name + "\n}\n\n"
      output += "///|\n"
      output += "pub fn " +
        moon_name +
        "::" +
        field.name +
        "_length(self : " +
        moon_name +
        ") -> Int32 {\n"
      output += "  self." + field.name + ".length()\n}\n\n"
    }
  }
  output += "///|\n"
  output += "pub fn " +
    moon_name +
    "::write_cdr(self : " +
    moon_name +
    ", writer : @cdr.Writer) -> Result[Unit, @errors.RosError] {\n"
  for field in self.fields {
    output += rosidl_generate_writer(field)
  }
  output += "  Ok(())\n}\n\n"
  output += "///|\n"
  output += "pub fn " +
    moon_name +
    "::read_cdr(reader : @cdr.Reader) -> Result[" +
    moon_name +
    ", @errors.RosError] {\n"
  for field in self.fields {
    let reader_code = match rosidl_generate_reader(field, self.nested_types) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    output += reader_code
  }
  output += "  Ok({\n"
  for field in self.fields {
    output += "    " + field.name + ",\n"
  }
  output += "  })\n}\n\n"
  output += "///|\n"
  output += "pub fn " +
    moon_name +
    "::to_cdr_bytes(self : " +
    moon_name +
    ") -> Result[Bytes, @errors.RosError] {\n"
  output += "  let writer = " + rosidl_generated_writer_constructor(self) + "\n"
  output += "  if self.write_cdr(writer) is Err(message) {\n"
  output += "    return Err(message)\n"
  output += "  }\n"
  output += "  Ok(writer.to_bytes())\n}\n\n"
  output += "///|\n"
  output += "pub fn " +
    moon_name +
    "::from_cdr_bytes(input : Bytes) -> Result[" +
    moon_name +
    ", @errors.RosError] {\n"
  output += "  let reader = match @cdr.Reader::from_bytes(input) {\n"
  output += "    Ok(value) => value\n"
  output += "    Err(message) => return Err(message)\n"
  output += "  }\n"
  output += "  let value = match " + moon_name + "::read_cdr(reader) {\n"
  output += "    Ok(value) => value\n"
  output += "    Err(message) => return Err(message)\n"
  output += "  }\n"
  output += "  if !reader.remaining_is_zero_filled() {\n"
  output += "    return Err(@errors.RosError::invalid_data(\"trailing bytes after generated ROS message\"))\n"
  output += "  }\n"
  output += "  Ok(value)\n}\n"
  Ok(output)
}

///|
fn MessageDefinition::generate_type_support(
  self : MessageDefinition,
  type_hash : String,
) -> String {
  let moon_name = moon_message_type_name(self.type_name)
  "///|\n" +
  "/// Return the ROS message identity and CDR codecs for this type.\n" +
  "/// The generated package must import `OJII3/ros2-mbt/cdr` as `@cdr`, `OJII3/ros2-mbt/errors` as `@errors`, `OJII3/ros2-mbt/ros/message_type` as `@message_type`, and `moonbitlang/core/debug` for the derived `Debug` implementation.\n" +
  "pub fn " +
  moon_name +
  "::type_support() -> Result[@message_type.RosMessageType[" +
  moon_name +
  "], @errors.RosError] {\n" +
  "  @message_type.RosMessageType::from_parts(\n" +
  "    \"" +
  self.package_name +
  "\",\n" +
  "    \"" +
  self.interface_namespace +
  "\",\n" +
  "    \"" +
  self.type_name +
  "\",\n" +
  "    \"" +
  type_hash +
  "\",\n" +
  "    " +
  moon_name +
  "::to_cdr_bytes,\n" +
  "    " +
  moon_name +
  "::from_cdr_bytes,\n" +
  "    " +
  moon_name +
  "::write_cdr,\n" +
  "    " +
  moon_name +
  "::read_cdr,\n" +
  "  )\n" +
  "}\n"
}

///|
fn rosidl_field_moon_type(
  field : MessageField,
  nested_types : Array[MessageTypeReference],
) -> Result[String, @errors.RosError] {
  let base = match rosidl_moon_type_for_field(field.type_name, nested_types) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match field.collection {
    Scalar => Ok(base)
    FixedArray(_) => Ok("Array[" + base + "]")
    Sequence => Ok("Array[" + base + "]")
    BoundedSequence(_) => Ok("Array[" + base + "]")
  }
}

///|
fn rosidl_field_is_array(field : MessageField) -> Bool {
  match field.collection {
    Scalar => false
    FixedArray(_) | Sequence | BoundedSequence(_) => true
  }
}

///|
fn rosidl_generated_field_initializer(field : MessageField) -> String {
  if rosidl_field_is_array(field) {
    field.name + ": " + field.name + ".copy()"
  } else {
    field.name
  }
}

///|
fn rosidl_generated_field_getter_value(field : MessageField) -> String {
  let value = "self." + field.name
  if rosidl_field_is_array(field) {
    value + ".copy()"
  } else {
    value
  }
}

///|
fn rosidl_is_byte_array_field(field : MessageField) -> Bool {
  rosidl_is_byte_type(field.type_name) && rosidl_field_is_array(field)
}

///|
fn rosidl_generated_writer_constructor(
  definition : MessageDefinition,
) -> String {
  let mut capacity = (4 + definition.fields.length() * 8).to_string()
  for field in definition.fields {
    match rosidl_field_capacity_term(field) {
      Some(term) => capacity += " + " + term
      None => ()
    }
  }
  "@cdr.Writer::with_capacity(" + capacity + ")"
}

///|
fn rosidl_field_capacity_term(field : MessageField) -> String? {
  let value = "self." + field.name
  let element_bytes = match field.type_name {
    "bool" | "byte" | "char" | "int8" | "uint8" => Some(1)
    "int16" | "uint16" => Some(2)
    "int32" | "uint32" | "float32" => Some(4)
    "int64" | "uint64" | "float64" => Some(8)
    _ => None
  }
  match element_bytes {
    Some(size) =>
      match field.collection {
        Scalar => Some(size.to_string())
        FixedArray(length) => Some((length * size).to_string())
        Sequence | BoundedSequence(_) =>
          Some("(4 + " + value + ".length() * " + size.to_string() + ")")
      }
    None =>
      match field.type_name {
        "string" => Some("(5 + " + value + ".length() * 3)")
        "wstring" => Some("(4 + " + value + ".length() * 4)")
        _ => None
      }
  }
}

///|
fn rosidl_generate_default_field(
  field : MessageField,
  nested_types : Array[MessageTypeReference],
) -> Result[String, @errors.RosError] {
  let field_type = match rosidl_field_moon_type(field, nested_types) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match field.default_value {
    Some(value) =>
      Ok("  let " + field.name + " : " + field_type + " = " + value + "\n")
    None =>
      match field.collection {
        Scalar => {
          let default = match rosidl_default_scalar(field, nested_types) {
            Ok(value) => value
            Err(message) => return Err(message)
          }
          Ok(
            "  let " + field.name + " : " + field_type + " = " + default + "\n",
          )
        }
        FixedArray(length) => {
          let default = match rosidl_default_scalar(field, nested_types) {
            Ok(value) => value
            Err(message) => return Err(message)
          }
          let initializer = if rosidl_moon_type(field.type_name) is Ok(_) {
            "Array::make(" + length.to_string() + ", " + default + ")"
          } else {
            "Array::makei(" +
            length.to_string() +
            ", fn(_) { " +
            default +
            " })"
          }
          Ok(
            "  let " +
            field.name +
            " : " +
            field_type +
            " = " +
            initializer +
            "\n",
          )
        }
        Sequence | BoundedSequence(_) =>
          Ok("  let " + field.name + " : " + field_type + " = []\n")
      }
  }
}

///|
fn rosidl_default_scalar(
  field : MessageField,
  nested_types : Array[MessageTypeReference],
) -> Result[String, @errors.RosError] {
  match field.type_name {
    "bool" => Ok("false")
    "byte"
    | "char"
    | "int8"
    | "uint8"
    | "int16"
    | "uint16"
    | "int32"
    | "uint32" => Ok("0")
    "int64" => Ok("0L")
    "uint64" => Ok("0UL")
    "float32" => Ok("0.0F")
    "float64" => Ok("0.0")
    "string" | "wstring" => Ok("\"\"")
    _ =>
      match rosidl_moon_type_for_field(field.type_name, nested_types) {
        Ok(base) => Ok(base + "::default()")
        Err(message) => Err(message)
      }
  }
}

///|
fn rosidl_generate_fixed_array_check(
  field : MessageField,
  length : Int32,
) -> String {
  "  if self." +
  field.name +
  ".length() != " +
  length.to_string() +
  " {\n    return Err(@errors.RosError::invalid_argument(\"generated ROS fixed array length does not match its declaration\"))\n  }\n"
}

///|
fn rosidl_generate_writer(field : MessageField) -> String {
  let codec_method = rosidl_writer_method(field.type_name)
  if rosidl_moon_type(field.type_name) is Err(_) {
    return rosidl_generate_nested_writer(field)
  }
  if rosidl_is_byte_type(field.type_name) {
    match field.collection {
      Scalar => ()
      FixedArray(length) =>
        return rosidl_generate_fixed_array_check(field, length) +
          "  writer.write_byte_array_view(self." +
          field.name +
          ")\n"
      Sequence =>
        return "  writer.write_byte_sequence_view(self." + field.name + ")\n"
      BoundedSequence(bound) =>
        return "  if self." +
          field.name +
          ".length() > " +
          bound.to_string() +
          " {\n    return Err(@errors.RosError::capacity_exceeded(\"generated ROS bounded sequence exceeds its bound\"))\n  }\n" +
          "  writer.write_byte_sequence_view(self." +
          field.name +
          ")\n"
    }
  }
  if rosidl_bulk_array_suffix(field.type_name) is Some(suffix) {
    let accessor = "writer.write_" + suffix
    match field.collection {
      Scalar => ()
      FixedArray(length) =>
        return rosidl_generate_fixed_array_check(field, length) +
          "  " +
          accessor +
          "_array(self." +
          field.name +
          ")\n"
      Sequence =>
        return "  " + accessor + "_sequence(self." + field.name + ")\n"
      BoundedSequence(bound) =>
        return "  if self." +
          field.name +
          ".length() > " +
          bound.to_string() +
          " {\n    return Err(@errors.RosError::capacity_exceeded(\"generated ROS bounded sequence exceeds its bound\"))\n  }\n  " +
          accessor +
          "_sequence(self." +
          field.name +
          ")\n"
    }
  }
  match field.collection {
    Scalar =>
      rosidl_generate_writer_call(
        field,
        codec_method,
        "self." + field.name,
        "  ",
      )
    FixedArray(length) =>
      rosidl_generate_fixed_array_check(field, length) +
      "  for value in self." +
      field.name +
      " {\n" +
      rosidl_generate_writer_call(field, codec_method, "value", "    ") +
      "  }\n"
    Sequence =>
      "  writer.write_u32(self." +
      field.name +
      ".length().reinterpret_as_uint())\n" +
      "  for value in self." +
      field.name +
      " {\n" +
      rosidl_generate_writer_call(field, codec_method, "value", "    ") +
      "  }\n"
    BoundedSequence(bound) =>
      "  if self." +
      field.name +
      ".length() > " +
      bound.to_string() +
      " {\n    return Err(@errors.RosError::capacity_exceeded(\"generated ROS bounded sequence exceeds its bound\"))\n  }\n" +
      "  writer.write_u32(self." +
      field.name +
      ".length().reinterpret_as_uint())\n" +
      "  for value in self." +
      field.name +
      " {\n" +
      rosidl_generate_writer_call(field, codec_method, "value", "    ") +
      "  }\n"
  }
}

///|
fn rosidl_generate_writer_call(
  field : MessageField,
  codec_method : String,
  value : String,
  indent : String,
) -> String {
  let range_check = rosidl_generate_writer_range_check(field, value, indent)
  range_check +
  (match field.string_upper_bound {
    Some(bound) => {
      let bounded_method = if field.type_name == "wstring" {
        "write_bounded_wstring"
      } else {
        "write_bounded_string"
      }
      indent +
      "if writer." +
      bounded_method +
      "(" +
      value +
      ", " +
      bound.to_string() +
      ") is Err(message) {\n" +
      indent +
      "  return Err(message)\n" +
      indent +
      "}\n"
    }
    None if field.type_name == "wstring" =>
      indent +
      "if writer." +
      codec_method +
      "(" +
      value +
      ") is Err(message) {\n" +
      indent +
      "  return Err(message)\n" +
      indent +
      "}\n"
    None => indent + "writer." + codec_method + "(" + value + ")\n"
  })
}

///|
fn rosidl_generate_writer_range_check(
  field : MessageField,
  value : String,
  indent : String,
) -> String {
  let condition = match field.type_name {
    "int8" => value + " < -128 || " + value + " > 127"
    "int16" => value + " < -32768 || " + value + " > 32767"
    "uint16" => value + " > 65535U"
    _ => ""
  }
  if condition.length() == 0 {
    return ""
  }
  indent +
  "if " +
  condition +
  " {\n" +
  indent +
  "  return Err(@errors.RosError::invalid_argument(\"generated ROS " +
  field.type_name +
  " value is out of range\"))\n" +
  indent +
  "}\n"
}

///|
fn rosidl_generate_reader(
  field : MessageField,
  nested_types : Array[MessageTypeReference],
) -> Result[String, @errors.RosError] {
  let base = match rosidl_moon_type_for_field(field.type_name, nested_types) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(rosidl_generate_reader_with_base(field, base))
}

///|
fn rosidl_generate_reader_with_base(
  field : MessageField,
  base : String,
) -> String {
  let codec_method = rosidl_reader_method(field.type_name)
  let codec_call = match field.string_upper_bound {
    Some(bound) => {
      let bounded_method = if field.type_name == "wstring" {
        "read_bounded_wstring"
      } else {
        "read_bounded_string"
      }
      "reader." + bounded_method + "(" + bound.to_string() + ")"
    }
    None => "reader." + codec_method + "()"
  }
  if rosidl_moon_type(field.type_name) is Err(_) {
    return rosidl_generate_nested_reader(field, base)
  }
  if rosidl_is_byte_type(field.type_name) {
    match field.collection {
      Scalar => ()
      FixedArray(length) =>
        return "  let " +
          field.name +
          " = match reader.read_byte_array_to_array(" +
          length.to_string() +
          ") {\n" +
          "    Ok(value) => value\n" +
          "    Err(message) => return Err(message)\n" +
          "  }\n"
      Sequence =>
        return "  let " +
          field.name +
          "_length = match reader.read_u32() {\n" +
          "    Ok(value) => value.reinterpret_as_int()\n" +
          "    Err(message) => return Err(message)\n" +
          "  }\n" +
          "  if " +
          field.name +
          "_length < 0 || " +
          field.name +
          "_length > reader.remaining() {\n" +
          "    return Err(@errors.RosError::invalid_data(\"generated ROS sequence is truncated\"))\n" +
          "  }\n" +
          "  let " +
          field.name +
          " = match reader.read_byte_array_to_array(" +
          field.name +
          "_length) {\n" +
          "    Ok(value) => value\n" +
          "    Err(message) => return Err(message)\n" +
          "  }\n"
      BoundedSequence(bound) =>
        return "  let " +
          field.name +
          "_length = match reader.read_u32() {\n" +
          "    Ok(value) => value.reinterpret_as_int()\n" +
          "    Err(message) => return Err(message)\n" +
          "  }\n" +
          "  if " +
          field.name +
          "_length < 0 || " +
          field.name +
          "_length > " +
          bound.to_string() +
          " {\n" +
          "    return Err(@errors.RosError::capacity_exceeded(\"generated ROS bounded sequence exceeds its bound\"))\n" +
          "  }\n" +
          "  if " +
          field.name +
          "_length > reader.remaining() {\n" +
          "    return Err(@errors.RosError::invalid_data(\"generated ROS sequence is truncated\"))\n" +
          "  }\n" +
          "  let " +
          field.name +
          " = match reader.read_byte_array_to_array(" +
          field.name +
          "_length) {\n" +
          "    Ok(value) => value\n" +
          "    Err(message) => return Err(message)\n" +
          "  }\n"
    }
  }
  if rosidl_bulk_array_suffix(field.type_name) is Some(suffix) {
    let accessor = "reader.read_" + suffix
    match field.collection {
      Scalar => ()
      FixedArray(length) =>
        return "  let " +
          field.name +
          " = match " +
          accessor +
          "_array(" +
          length.to_string() +
          ") {\n" +
          "    Ok(value) => value\n" +
          "    Err(message) => return Err(message)\n" +
          "  }\n"
      Sequence =>
        return "  let " +
          field.name +
          " = match " +
          accessor +
          "_sequence() {\n" +
          "    Ok(value) => value\n" +
          "    Err(message) => return Err(message)\n" +
          "  }\n"
      BoundedSequence(_) => ()
    }
  }
  match field.collection {
    Scalar =>
      "  let " +
      field.name +
      " = match " +
      codec_call +
      " {\n" +
      "    Ok(value) => value\n" +
      "    Err(message) => return Err(message)\n" +
      "  }\n"
    FixedArray(length) =>
      "  let " +
      field.name +
      " : Array[" +
      base +
      "] = []\n" +
      "  for _ in 0..<" +
      length.to_string() +
      " {\n" +
      "    " +
      field.name +
      ".push(match " +
      codec_call +
      " {\n" +
      "      Ok(value) => value\n" +
      "      Err(message) => return Err(message)\n" +
      "    })\n" +
      "  }\n"
    Sequence =>
      "  let " +
      field.name +
      "_length = match reader.read_u32() {\n" +
      "    Ok(value) => value.reinterpret_as_int()\n" +
      "    Err(message) => return Err(message)\n" +
      "  }\n" +
      "  if " +
      field.name +
      "_length < 0 || " +
      field.name +
      "_length > reader.remaining() {\n" +
      "    return Err(@errors.RosError::invalid_data(\"generated ROS sequence is truncated\"))\n" +
      "  }\n" +
      "  let " +
      field.name +
      " : Array[" +
      base +
      "] = []\n" +
      "  for _ in 0..<" +
      field.name +
      "_length {\n" +
      "    " +
      field.name +
      ".push(match " +
      codec_call +
      " {\n" +
      "      Ok(value) => value\n" +
      "      Err(message) => return Err(message)\n" +
      "    })\n" +
      "  }\n"
    BoundedSequence(bound) =>
      "  let " +
      field.name +
      "_length = match reader.read_u32() {\n" +
      "    Ok(value) => value.reinterpret_as_int()\n" +
      "    Err(message) => return Err(message)\n" +
      "  }\n" +
      "  if " +
      field.name +
      "_length < 0 || " +
      field.name +
      "_length > " +
      bound.to_string() +
      " {\n" +
      "    return Err(@errors.RosError::capacity_exceeded(\"generated ROS bounded sequence exceeds its bound\"))\n" +
      "  }\n" +
      "  if " +
      field.name +
      "_length > reader.remaining() {\n" +
      "    return Err(@errors.RosError::invalid_data(\"generated ROS sequence is truncated\"))\n" +
      "  }\n" +
      "  let " +
      field.name +
      " : Array[" +
      base +
      "] = []\n" +
      "  for _ in 0..<" +
      field.name +
      "_length {\n" +
      "    " +
      field.name +
      ".push(match " +
      codec_call +
      " {\n" +
      "      Ok(value) => value\n" +
      "      Err(message) => return Err(message)\n" +
      "    })\n" +
      "  }\n"
  }
}

///|
fn rosidl_generate_nested_writer(field : MessageField) -> String {
  match field.collection {
    Scalar => rosidl_generate_nested_writer_call("self." + field.name, "  ")
    FixedArray(length) =>
      rosidl_generate_fixed_array_check(field, length) +
      "  for value in self." +
      field.name +
      " {\n" +
      rosidl_generate_nested_writer_call("value", "    ") +
      "  }\n"
    Sequence =>
      "  writer.write_u32(self." +
      field.name +
      ".length().reinterpret_as_uint())\n" +
      "  for value in self." +
      field.name +
      " {\n" +
      rosidl_generate_nested_writer_call("value", "    ") +
      "  }\n"
    BoundedSequence(bound) =>
      "  if self." +
      field.name +
      ".length() > " +
      bound.to_string() +
      " {\n    return Err(@errors.RosError::capacity_exceeded(\"generated ROS bounded sequence exceeds its bound\"))\n  }\n" +
      "  writer.write_u32(self." +
      field.name +
      ".length().reinterpret_as_uint())\n" +
      "  for value in self." +
      field.name +
      " {\n" +
      rosidl_generate_nested_writer_call("value", "    ") +
      "  }\n"
  }
}

///|
fn rosidl_generate_nested_writer_call(
  value : String,
  indent : String,
) -> String {
  indent +
  "if " +
  value +
  ".write_cdr(writer) is Err(message) {\n" +
  indent +
  "  return Err(message)\n" +
  indent +
  "}\n"
}

///|
fn rosidl_generate_nested_reader(
  field : MessageField,
  nested_type : String,
) -> String {
  match field.collection {
    Scalar =>
      "  let " +
      field.name +
      " = match " +
      nested_type +
      "::read_cdr(reader) {\n" +
      "    Ok(value) => value\n" +
      "    Err(message) => return Err(message)\n" +
      "  }\n"
    FixedArray(length) =>
      "  let " +
      field.name +
      " : Array[" +
      nested_type +
      "] = []\n" +
      "  for _ in 0..<" +
      length.to_string() +
      " {\n" +
      "    " +
      field.name +
      ".push(match " +
      nested_type +
      "::read_cdr(reader) {\n" +
      "      Ok(value) => value\n" +
      "      Err(message) => return Err(message)\n" +
      "    })\n" +
      "  }\n"
    Sequence => rosidl_generate_nested_sequence_reader(field, nested_type, None)
    BoundedSequence(bound) =>
      rosidl_generate_nested_sequence_reader(field, nested_type, Some(bound))
  }
}

///|
fn rosidl_generate_nested_sequence_reader(
  field : MessageField,
  nested_type : String,
  bound : Int32?,
) -> String {
  let mut output = "  let " +
    field.name +
    "_length = match reader.read_u32() {\n" +
    "    Ok(value) => value.reinterpret_as_int()\n" +
    "    Err(message) => return Err(message)\n" +
    "  }\n"
  match bound {
    None =>
      output += "  if " +
        field.name +
        "_length < 0 {\n" +
        "    return Err(@errors.RosError::invalid_data(\"generated ROS sequence is truncated\"))\n" +
        "  }\n"
    Some(value) =>
      output += "  if " +
        field.name +
        "_length < 0 || " +
        field.name +
        "_length > " +
        value.to_string() +
        " {\n" +
        "    return Err(@errors.RosError::capacity_exceeded(\"generated ROS bounded sequence exceeds its bound\"))\n" +
        "  }\n"
  }
  output += "  if " +
    field.name +
    "_length > reader.remaining() {\n" +
    "    return Err(@errors.RosError::invalid_data(\"generated ROS sequence is truncated\"))\n" +
    "  }\n" +
    "  let " +
    field.name +
    " : Array[" +
    nested_type +
    "] = []\n" +
    "  for _ in 0..<" +
    field.name +
    "_length {\n" +
    "    " +
    field.name +
    ".push(match " +
    nested_type +
    "::read_cdr(reader) {\n" +
    "      Ok(value) => value\n" +
    "      Err(message) => return Err(message)\n" +
    "    })\n" +
    "  }\n"
  output
}
