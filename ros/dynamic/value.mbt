///|
/// A dynamically decoded ROS message value.
#derive(Eq, Debug)
pub enum Value {
  BoolValue(Bool)
  SignedValue(Int64)
  UnsignedValue(UInt64)
  FloatValue(Double)
  StringValue(String)
  ArrayValue(Array[Value])
  ObjectValue(Array[(String, Value)])
}

///|
pub extend Value with Eq::{not_equal, equal}

///|
pub extend Value with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Decode one serialized ROS message using its installed interface definition.
pub fn decode(
  schema : @introspection.MessageSchema,
  payload : Bytes,
) -> Result[Value, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match decode_definition(schema, schema.root(), reader, 0) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after ROS message"),
    )
  }
  Ok(value)
}

///|
priv enum ScalarType {
  BoolScalar
  Int8Scalar
  Int16Scalar
  Int32Scalar
  Int64Scalar
  UInt8Scalar
  UInt16Scalar
  UInt32Scalar
  UInt64Scalar
  Float32Scalar
  Float64Scalar
  StringScalar
  WStringScalar
}

///|
priv enum FieldType {
  Scalar(ScalarType)
  Nested
}

///|
fn field_type_of(type_name : String) -> FieldType {
  match type_name {
    "bool" => Scalar(BoolScalar)
    "int8" => Scalar(Int8Scalar)
    "int16" => Scalar(Int16Scalar)
    "int32" => Scalar(Int32Scalar)
    "int64" => Scalar(Int64Scalar)
    "byte" | "char" | "uint8" => Scalar(UInt8Scalar)
    "uint16" => Scalar(UInt16Scalar)
    "uint32" => Scalar(UInt32Scalar)
    "uint64" => Scalar(UInt64Scalar)
    "float32" => Scalar(Float32Scalar)
    "float64" => Scalar(Float64Scalar)
    "string" => Scalar(StringScalar)
    "wstring" => Scalar(WStringScalar)
    _ => Nested
  }
}

///|
fn decode_definition(
  schema : @introspection.MessageSchema,
  definition : @introspection.SchemaMessage,
  reader : @cdr.Reader,
  depth : Int32,
) -> Result[Value, @errors.RosError] {
  if depth > 128 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "ROS message nesting exceeds 128 levels",
      ),
    )
  }
  let fields = definition.fields_view()
  let values : Array[(String, Value)] = []
  values.reserve_capacity(fields.length())
  let mut index = 0
  while index < fields.length() {
    let field = fields[index]
    let field_type = field_type_of(field.type_name())
    let value = match
      decode_field(schema, definition, field, field_type, reader, depth) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    values.push((field.name(), value))
    index += 1
  }
  Ok(ObjectValue(values))
}

///|
fn decode_field(
  schema : @introspection.MessageSchema,
  owner : @introspection.SchemaMessage,
  field : @introspection.SchemaField,
  field_type : FieldType,
  reader : @cdr.Reader,
  depth : Int32,
) -> Result[Value, @errors.RosError] {
  let collection = field.collection()
  match collection.fixed_array_length() {
    Some(length) =>
      decode_array(schema, owner, field, field_type, reader, length, depth)
    None if collection.is_sequence() => {
      let length = match reader.read_u32() {
        Ok(value) => value.reinterpret_as_int()
        Err(message) => return Err(message)
      }
      if length < 0 || length > 1_000_000 {
        return Err(
          @errors.RosError::capacity_exceeded(
            "ROS sequence length is outside the supported range",
          ),
        )
      }
      match collection.sequence_bound() {
        Some(bound) if length > bound =>
          return Err(
            @errors.RosError::capacity_exceeded(
              "ROS sequence exceeds its declared bound",
            ),
          )
        _ => ()
      }
      decode_array(schema, owner, field, field_type, reader, length, depth)
    }
    None =>
      match field_type {
        Scalar(scalar_type) => decode_primitive(field, scalar_type, reader)
        Nested => {
          let nested = match resolve_nested(schema, owner, field.type_name()) {
            Ok(value) => value
            Err(message) => return Err(message)
          }
          decode_definition(schema, nested, reader, depth + 2)
        }
      }
  }
}

///|
const MAX_EAGER_ARRAY_RESERVE : Int32 = 256

///|
fn scalar_element_size(scalar_type : ScalarType) -> Int32? {
  match scalar_type {
    BoolScalar | Int8Scalar | UInt8Scalar => Some(1)
    Int16Scalar | UInt16Scalar => Some(2)
    Int32Scalar | UInt32Scalar | Float32Scalar => Some(4)
    Int64Scalar | UInt64Scalar | Float64Scalar => Some(8)
    StringScalar | WStringScalar => None
  }
}

///|
fn decode_array(
  schema : @introspection.MessageSchema,
  owner : @introspection.SchemaMessage,
  field : @introspection.SchemaField,
  field_type : FieldType,
  reader : @cdr.Reader,
  length : Int32,
  depth : Int32,
) -> Result[Value, @errors.RosError] {
  if length <= 0 {
    return Ok(ArrayValue([]))
  }
  match field_type {
    Scalar(scalar_type) => {
      let values = match
        decode_primitive_array(field, scalar_type, reader, length) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      Ok(ArrayValue(values))
    }
    Nested => {
      let nested = match resolve_nested(schema, owner, field.type_name()) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let values : Array[Value] = []
      values.reserve_capacity(length.min(MAX_EAGER_ARRAY_RESERVE))
      let mut index = 0
      while index < length {
        let value = match decode_definition(schema, nested, reader, depth + 2) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.push(value)
        index += 1
      }
      Ok(ArrayValue(values))
    }
  }
}

///|
fn resolve_nested(
  schema : @introspection.MessageSchema,
  owner : @introspection.SchemaMessage,
  type_name : String,
) -> Result[@introspection.SchemaMessage, @errors.RosError] {
  let identity = match
    @names.RosTypeIdentity::resolve_reference(
      owner.package_name(),
      owner.interface_namespace(),
      type_name,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match schema.find(identity) {
    Some(value) => Ok(value)
    None =>
      Err(
        @errors.RosError::not_found(
          "missing nested ROS message definition: " + type_name,
        ),
      )
  }
}

///|
fn decode_primitive(
  field : @introspection.SchemaField,
  scalar_type : ScalarType,
  reader : @cdr.Reader,
) -> Result[Value, @errors.RosError] {
  match scalar_type {
    BoolScalar => reader.read_bool().map(fn(value) { BoolValue(value) })
    Int8Scalar =>
      reader.read_i8().map(fn(value) { SignedValue(value.to_int64()) })
    Int16Scalar =>
      reader.read_i16().map(fn(value) { SignedValue(value.to_int64()) })
    Int32Scalar =>
      reader.read_i32().map(fn(value) { SignedValue(value.to_int64()) })
    Int64Scalar => reader.read_i64().map(fn(value) { SignedValue(value) })
    UInt8Scalar =>
      reader
      .read_u8()
      .map(fn(value) { UnsignedValue(value.to_int().to_uint64()) })
    UInt16Scalar =>
      reader.read_u16().map(fn(value) { UnsignedValue(value.to_uint64()) })
    UInt32Scalar =>
      reader.read_u32().map(fn(value) { UnsignedValue(value.to_uint64()) })
    UInt64Scalar => reader.read_u64().map(fn(value) { UnsignedValue(value) })
    Float32Scalar =>
      reader.read_f32().map(fn(value) { FloatValue(value.to_double()) })
    Float64Scalar => reader.read_f64().map(fn(value) { FloatValue(value) })
    StringScalar => {
      let value = match field.string_upper_bound() {
        Some(bound) => reader.read_bounded_string(bound)
        None => reader.read_string()
      }
      value.map(fn(value) { StringValue(value) })
    }
    WStringScalar => {
      let value = match field.string_upper_bound() {
        Some(bound) => reader.read_bounded_wstring(bound)
        None => reader.read_wstring()
      }
      value.map(fn(value) { StringValue(value) })
    }
  }
}

///|
fn decode_primitive_array(
  field : @introspection.SchemaField,
  scalar_type : ScalarType,
  reader : @cdr.Reader,
  length : Int32,
) -> Result[Array[Value], @errors.RosError] {
  let values : Array[Value] = match scalar_element_size(scalar_type) {
    Some(element_size) => {
      if length > reader.remaining() / element_size {
        return Err(@errors.RosError::invalid_data("truncated CDR payload"))
      }
      Array::make(length, BoolValue(false))
    }
    None => {
      if length > reader.remaining() / 4 {
        return Err(@errors.RosError::invalid_data("truncated CDR payload"))
      }
      let values : Array[Value] = []
      values.reserve_capacity(length.min(MAX_EAGER_ARRAY_RESERVE))
      values
    }
  }
  let mut index = 0
  match scalar_type {
    BoolScalar =>
      while index < length {
        let value = match reader.read_bool() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.unsafe_set(index, BoolValue(value))
        index += 1
      }
    Int8Scalar =>
      while index < length {
        let value = match reader.read_i8() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.unsafe_set(index, SignedValue(value.to_int64()))
        index += 1
      }
    Int16Scalar =>
      while index < length {
        let value = match reader.read_i16() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.unsafe_set(index, SignedValue(value.to_int64()))
        index += 1
      }
    Int32Scalar =>
      while index < length {
        let value = match reader.read_i32() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.unsafe_set(index, SignedValue(value.to_int64()))
        index += 1
      }
    Int64Scalar =>
      while index < length {
        let value = match reader.read_i64() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.unsafe_set(index, SignedValue(value))
        index += 1
      }
    UInt8Scalar =>
      while index < length {
        let value = match reader.read_u8() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.unsafe_set(index, UnsignedValue(value.to_int().to_uint64()))
        index += 1
      }
    UInt16Scalar =>
      while index < length {
        let value = match reader.read_u16() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.unsafe_set(index, UnsignedValue(value.to_uint64()))
        index += 1
      }
    UInt32Scalar =>
      while index < length {
        let value = match reader.read_u32() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.unsafe_set(index, UnsignedValue(value.to_uint64()))
        index += 1
      }
    UInt64Scalar =>
      while index < length {
        let value = match reader.read_u64() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.unsafe_set(index, UnsignedValue(value))
        index += 1
      }
    Float32Scalar =>
      while index < length {
        let value = match reader.read_f32() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.unsafe_set(index, FloatValue(value.to_double()))
        index += 1
      }
    Float64Scalar =>
      while index < length {
        let value = match reader.read_f64() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.unsafe_set(index, FloatValue(value))
        index += 1
      }
    StringScalar => {
      let bound = field.string_upper_bound()
      while index < length {
        let value = match bound {
          Some(bound) => reader.read_bounded_string(bound)
          None => reader.read_string()
        }
        let value = match value {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.push(StringValue(value))
        index += 1
      }
    }
    WStringScalar => {
      let bound = field.string_upper_bound()
      while index < length {
        let value = match bound {
          Some(bound) => reader.read_bounded_wstring(bound)
          None => reader.read_wstring()
        }
        let value = match value {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        values.push(StringValue(value))
        index += 1
      }
    }
  }
  Ok(values)
}

///|
/// Format a dynamically decoded ROS message as YAML.
pub fn to_yaml(value : Value) -> Result[String, @errors.RosError] {
  match value {
    ObjectValue(fields) => {
      if fields.length() == 0 {
        return Ok("{}\n")
      }
      let lines : Array[String] = []
      for (name, field_value) in fields {
        append_yaml_field(lines, name, field_value, "")
      }
      Ok(lines.join("\n") + "\n")
    }
    _ =>
      Err(
        @errors.RosError::invalid_argument(
          "a ROS message root must be a mapping",
        ),
      )
  }
}

///|
fn append_yaml_field(
  lines : Array[String],
  name : String,
  value : Value,
  indent : String,
) -> Unit {
  let prefix = indent + name + ":"
  match value {
    ObjectValue(fields) => {
      if fields.length() == 0 {
        lines.push(prefix + " {}")
        return
      }
      lines.push(prefix)
      let child_indent = indent + "  "
      for (child_name, child_value) in fields {
        append_yaml_field(lines, child_name, child_value, child_indent)
      }
    }
    ArrayValue(values) =>
      if values.length() == 0 {
        lines.push(prefix + " []")
      } else if dynamic_array_is_scalar(values) {
        lines.push(prefix + " " + dynamic_yaml_array(values))
      } else {
        lines.push(prefix)
        let count = if values.length() > 128 { 128 } else { values.length() }
        let item_indent = indent + "  "
        let field_indent = indent + "    "
        for index in 0..<count {
          let item = values[index]
          match item {
            ObjectValue(fields) =>
              if fields.length() == 0 {
                lines.push(item_indent + "- {}")
              } else {
                let first_name = fields[0].0
                let first_value = fields[0].1
                append_yaml_sequence_object_first(
                  lines, first_name, first_value, item_indent,
                )
                for field_index in 1..<fields.length() {
                  let (child_name, child_value) = fields[field_index]
                  append_yaml_field(
                    lines, child_name, child_value, field_indent,
                  )
                }
              }
            _ => lines.push(item_indent + "- " + dynamic_yaml_scalar(item))
          }
        }
        if count < values.length() {
          lines.push(item_indent + "- ...")
        }
      }
    _ => lines.push(prefix + " " + dynamic_yaml_scalar(value))
  }
}

///|
fn append_yaml_sequence_object_first(
  lines : Array[String],
  name : String,
  value : Value,
  indent : String,
) -> Unit {
  match value {
    ObjectValue(fields) => {
      lines.push(indent + "- " + name + ":")
      let child_indent = indent + "    "
      for (child_name, child_value) in fields {
        append_yaml_field(lines, child_name, child_value, child_indent)
      }
    }
    ArrayValue(values) =>
      lines.push(indent + "- " + name + ": " + dynamic_yaml_array(values))
    _ => lines.push(indent + "- " + name + ": " + dynamic_yaml_scalar(value))
  }
}

///|
fn dynamic_array_is_scalar(values : Array[Value]) -> Bool {
  values.all(fn(value) {
    !(value is ObjectValue(_)) && !(value is ArrayValue(_))
  })
}

///|
fn dynamic_yaml_array(values : Array[Value]) -> String {
  let count = values.length().min(128)
  let parts = values[:count].map(dynamic_yaml_scalar)
  if count < values.length() {
    parts.push("...")
  }
  "[" + parts.join(", ") + "]"
}

///|
fn dynamic_yaml_scalar(value : Value) -> String {
  match value {
    BoolValue(value) => value.to_string()
    SignedValue(value) => value.to_string()
    UnsignedValue(value) => value.to_string()
    FloatValue(value) => value.to_string()
    StringValue(value) => Json::string(value).stringify()
    _ => "null"
  }
}
