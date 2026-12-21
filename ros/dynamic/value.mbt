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
  let value = decode_schema_message(schema, schema.root(), reader, 0) catch {
    DecodeFailure(message) => return Err(message)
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
priv suberror DecodeFailure {
  DecodeFailure(@errors.RosError)
}

///|
priv enum DecodeElement {
  ScalarElement(ScalarType, Int32?)
  NestedElement(DecodeNestedTarget)
}

///|
priv enum DecodeShape {
  SingleField(DecodeElement)
  FixedArrayField(Int32, DecodeElement)
  SequenceField(Int32?, DecodeElement)
}

///|
priv struct DecodeField {
  name : String
  shape : DecodeShape
}

///|
priv enum DecodeNestedTarget {
  ResolvedTarget(@introspection.SchemaMessage, Array[DecodeMessage?])
  UnresolvedTarget(@errors.RosError)
}

///|
priv struct DecodeMessage {
  fields : Array[DecodeField]
}

///|
fn compile_message(
  schema : @introspection.MessageSchema,
  definition : @introspection.SchemaMessage,
) -> DecodeMessage {
  let fields = definition.fields_view()
  let compiled : Array[DecodeField] = []
  compiled.reserve_capacity(fields.length())
  let mut index = 0
  while index < fields.length() {
    let field = fields[index]
    let element = match field_type_of(field.type_name()) {
      Scalar(scalar_type) =>
        ScalarElement(scalar_type, field.string_upper_bound())
      Nested =>
        NestedElement(
          compile_nested_target(schema, definition, field.type_name()),
        )
    }
    let collection = field.collection()
    let shape = match collection.fixed_array_length() {
      Some(length) => FixedArrayField(length, element)
      None if collection.is_sequence() =>
        SequenceField(collection.sequence_bound(), element)
      None => SingleField(element)
    }
    compiled.push({ name: field.name(), shape, })
    index += 1
  }
  { fields: compiled, }
}

///|
fn compile_nested_target(
  schema : @introspection.MessageSchema,
  owner : @introspection.SchemaMessage,
  type_name : String,
) -> DecodeNestedTarget {
  let identity = match
    @names.RosTypeIdentity::resolve_reference(
      owner.package_name(),
      owner.interface_namespace(),
      type_name,
    ) {
    Ok(value) => value
    Err(message) => return UnresolvedTarget(message)
  }
  match schema.find(identity) {
    Some(definition) => ResolvedTarget(definition, [None])
    None =>
      UnresolvedTarget(
        @errors.RosError::not_found(
          "missing nested ROS message definition: " + type_name,
        ),
      )
  }
}

///|
fn resolve_nested_definition(
  schema : @introspection.MessageSchema,
  owner : @introspection.SchemaMessage,
  type_name : String,
) -> @introspection.SchemaMessage raise DecodeFailure {
  let identity = match
    @names.RosTypeIdentity::resolve_reference(
      owner.package_name(),
      owner.interface_namespace(),
      type_name,
    ) {
    Ok(value) => value
    Err(message) => raise DecodeFailure(message)
  }
  match schema.find(identity) {
    Some(value) => value
    None =>
      raise DecodeFailure(
        @errors.RosError::not_found(
          "missing nested ROS message definition: " + type_name,
        ),
      )
  }
}

///|
fn resolve_nested_target(
  target : DecodeNestedTarget,
) -> @introspection.SchemaMessage raise DecodeFailure {
  match target {
    UnresolvedTarget(message) => raise DecodeFailure(message)
    ResolvedTarget(definition, _) => definition
  }
}

///|
fn resolve_nested_message(
  schema : @introspection.MessageSchema,
  target : DecodeNestedTarget,
) -> DecodeMessage raise DecodeFailure {
  match target {
    UnresolvedTarget(message) => raise DecodeFailure(message)
    ResolvedTarget(definition, cache) =>
      match cache[0] {
        Some(compiled) => compiled
        None => {
          let compiled = compile_message(schema, definition)
          cache[0] = Some(compiled)
          compiled
        }
      }
  }
}

///|
fn decode_schema_message(
  schema : @introspection.MessageSchema,
  definition : @introspection.SchemaMessage,
  reader : @cdr.Reader,
  depth : Int32,
) -> Value raise DecodeFailure {
  if depth > 128 {
    raise DecodeFailure(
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
    values.push(
      (
        field.name(),
        decode_schema_field(
          schema, definition, field, field_type, reader, depth,
        ),
      ),
    )
    index += 1
  }
  ObjectValue(values)
}

///|
fn decode_schema_field(
  schema : @introspection.MessageSchema,
  owner : @introspection.SchemaMessage,
  field : @introspection.SchemaField,
  field_type : FieldType,
  reader : @cdr.Reader,
  depth : Int32,
) -> Value raise DecodeFailure {
  let collection = field.collection()
  match collection.fixed_array_length() {
    Some(length) =>
      decode_schema_array(
        schema, owner, field, field_type, reader, length, depth,
      )
    None if collection.is_sequence() => {
      let length = match reader.read_u32() {
        Ok(value) => value.reinterpret_as_int()
        Err(message) => raise DecodeFailure(message)
      }
      if length < 0 || length > 1_000_000 {
        raise DecodeFailure(
          @errors.RosError::capacity_exceeded(
            "ROS sequence length is outside the supported range",
          ),
        )
      }
      match collection.sequence_bound() {
        Some(bound) if length > bound =>
          raise DecodeFailure(
            @errors.RosError::capacity_exceeded(
              "ROS sequence exceeds its declared bound",
            ),
          )
        _ => ()
      }
      decode_schema_array(
        schema, owner, field, field_type, reader, length, depth,
      )
    }
    None =>
      match field_type {
        Scalar(scalar_type) =>
          decode_primitive(scalar_type, field.string_upper_bound(), reader)
        Nested => {
          let nested = resolve_nested_definition(
            schema,
            owner,
            field.type_name(),
          )
          decode_schema_message(schema, nested, reader, depth + 2)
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
fn decode_schema_array(
  schema : @introspection.MessageSchema,
  owner : @introspection.SchemaMessage,
  field : @introspection.SchemaField,
  field_type : FieldType,
  reader : @cdr.Reader,
  length : Int32,
  depth : Int32,
) -> Value raise DecodeFailure {
  if length <= 0 {
    return ArrayValue([])
  }
  match field_type {
    Scalar(scalar_type) =>
      ArrayValue(
        decode_primitive_array(
          scalar_type,
          field.string_upper_bound(),
          reader,
          length,
        ),
      )
    Nested => {
      let definition = resolve_nested_definition(
        schema,
        owner,
        field.type_name(),
      )
      let nested = compile_message(schema, definition)
      let values : Array[Value] = []
      values.reserve_capacity(length.min(MAX_EAGER_ARRAY_RESERVE))
      let mut index = 0
      while index < length {
        values.push(decode_message(schema, nested, reader, depth + 2))
        index += 1
      }
      ArrayValue(values)
    }
  }
}

///|
fn decode_message(
  schema : @introspection.MessageSchema,
  definition : DecodeMessage,
  reader : @cdr.Reader,
  depth : Int32,
) -> Value raise DecodeFailure {
  if depth > 128 {
    raise DecodeFailure(
      @errors.RosError::capacity_exceeded(
        "ROS message nesting exceeds 128 levels",
      ),
    )
  }
  let fields = definition.fields
  let values : Array[(String, Value)] = []
  values.reserve_capacity(fields.length())
  let mut index = 0
  while index < fields.length() {
    let field = fields[index]
    values.push((field.name, decode_field(schema, field, reader, depth)))
    index += 1
  }
  ObjectValue(values)
}

///|
fn decode_field(
  schema : @introspection.MessageSchema,
  field : DecodeField,
  reader : @cdr.Reader,
  depth : Int32,
) -> Value raise DecodeFailure {
  match field.shape {
    SingleField(ScalarElement(scalar_type, string_bound)) =>
      decode_primitive(scalar_type, string_bound, reader)
    SingleField(NestedElement(target)) => {
      let nested = resolve_nested_target(target)
      decode_schema_message(schema, nested, reader, depth + 2)
    }
    FixedArrayField(length, element) =>
      decode_array(schema, element, reader, length, depth)
    SequenceField(bound, element) => {
      let length = match reader.read_u32() {
        Ok(value) => value.reinterpret_as_int()
        Err(message) => raise DecodeFailure(message)
      }
      if length < 0 || length > 1_000_000 {
        raise DecodeFailure(
          @errors.RosError::capacity_exceeded(
            "ROS sequence length is outside the supported range",
          ),
        )
      }
      match bound {
        Some(bound) if length > bound =>
          raise DecodeFailure(
            @errors.RosError::capacity_exceeded(
              "ROS sequence exceeds its declared bound",
            ),
          )
        _ => ()
      }
      decode_array(schema, element, reader, length, depth)
    }
  }
}

///|
fn decode_array(
  schema : @introspection.MessageSchema,
  element : DecodeElement,
  reader : @cdr.Reader,
  length : Int32,
  depth : Int32,
) -> Value raise DecodeFailure {
  if length <= 0 {
    return ArrayValue([])
  }
  match element {
    ScalarElement(scalar_type, string_bound) =>
      ArrayValue(
        decode_primitive_array(scalar_type, string_bound, reader, length),
      )
    NestedElement(target) => {
      let nested = resolve_nested_message(schema, target)
      let values : Array[Value] = []
      values.reserve_capacity(length.min(MAX_EAGER_ARRAY_RESERVE))
      let mut index = 0
      while index < length {
        values.push(decode_message(schema, nested, reader, depth + 2))
        index += 1
      }
      ArrayValue(values)
    }
  }
}

///|
fn decode_primitive(
  scalar_type : ScalarType,
  string_bound : Int32?,
  reader : @cdr.Reader,
) -> Value raise DecodeFailure {
  match scalar_type {
    BoolScalar =>
      match reader.read_bool() {
        Ok(value) => BoolValue(value)
        Err(message) => raise DecodeFailure(message)
      }
    Int8Scalar =>
      match reader.read_i8() {
        Ok(value) => SignedValue(value.to_int64())
        Err(message) => raise DecodeFailure(message)
      }
    Int16Scalar =>
      match reader.read_i16() {
        Ok(value) => SignedValue(value.to_int64())
        Err(message) => raise DecodeFailure(message)
      }
    Int32Scalar =>
      match reader.read_i32() {
        Ok(value) => SignedValue(value.to_int64())
        Err(message) => raise DecodeFailure(message)
      }
    Int64Scalar =>
      match reader.read_i64() {
        Ok(value) => SignedValue(value)
        Err(message) => raise DecodeFailure(message)
      }
    UInt8Scalar =>
      match reader.read_u8() {
        Ok(value) => UnsignedValue(value.to_int().to_uint64())
        Err(message) => raise DecodeFailure(message)
      }
    UInt16Scalar =>
      match reader.read_u16() {
        Ok(value) => UnsignedValue(value.to_uint64())
        Err(message) => raise DecodeFailure(message)
      }
    UInt32Scalar =>
      match reader.read_u32() {
        Ok(value) => UnsignedValue(value.to_uint64())
        Err(message) => raise DecodeFailure(message)
      }
    UInt64Scalar =>
      match reader.read_u64() {
        Ok(value) => UnsignedValue(value)
        Err(message) => raise DecodeFailure(message)
      }
    Float32Scalar =>
      match reader.read_f32() {
        Ok(value) => FloatValue(value.to_double())
        Err(message) => raise DecodeFailure(message)
      }
    Float64Scalar =>
      match reader.read_f64() {
        Ok(value) => FloatValue(value)
        Err(message) => raise DecodeFailure(message)
      }
    StringScalar =>
      match
        (match string_bound {
          Some(bound) => reader.read_bounded_string(bound)
          None => reader.read_string()
        }) {
        Ok(value) => StringValue(value)
        Err(message) => raise DecodeFailure(message)
      }
    WStringScalar =>
      match
        (match string_bound {
          Some(bound) => reader.read_bounded_wstring(bound)
          None => reader.read_wstring()
        }) {
        Ok(value) => StringValue(value)
        Err(message) => raise DecodeFailure(message)
      }
  }
}

///|
fn decode_primitive_array(
  scalar_type : ScalarType,
  string_bound : Int32?,
  reader : @cdr.Reader,
  length : Int32,
) -> Array[Value] raise DecodeFailure {
  match scalar_type {
    Float64Scalar => {
      let raw = match reader.read_f64_array(length) {
        Ok(value) => value
        Err(message) => raise DecodeFailure(message)
      }
      let values : Array[Value] = Array::unsafe_make_uninit(length)
      let mut index = 0
      while index < length {
        values.unsafe_set(index, FloatValue(raw[index]))
        index += 1
      }
      return values
    }
    Float32Scalar => {
      let raw = match reader.read_f32_array(length) {
        Ok(value) => value
        Err(message) => raise DecodeFailure(message)
      }
      let values : Array[Value] = Array::unsafe_make_uninit(length)
      let mut index = 0
      while index < length {
        values.unsafe_set(index, FloatValue(raw[index].to_double()))
        index += 1
      }
      return values
    }
    Int32Scalar => {
      let raw = match reader.read_i32_array(length) {
        Ok(value) => value
        Err(message) => raise DecodeFailure(message)
      }
      let values : Array[Value] = Array::unsafe_make_uninit(length)
      let mut index = 0
      while index < length {
        values.unsafe_set(index, SignedValue(raw[index].to_int64()))
        index += 1
      }
      return values
    }
    UInt32Scalar => {
      let raw = match reader.read_u32_array(length) {
        Ok(value) => value
        Err(message) => raise DecodeFailure(message)
      }
      let values : Array[Value] = Array::unsafe_make_uninit(length)
      let mut index = 0
      while index < length {
        values.unsafe_set(index, UnsignedValue(raw[index].to_uint64()))
        index += 1
      }
      return values
    }
    _ => ()
  }
  let values : Array[Value] = match scalar_element_size(scalar_type) {
    Some(element_size) => {
      if length > reader.remaining() / element_size {
        raise DecodeFailure(
          @errors.RosError::invalid_data("truncated CDR payload"),
        )
      }
      Array::make(length, BoolValue(false))
    }
    None => {
      if length > reader.remaining() / 4 {
        raise DecodeFailure(
          @errors.RosError::invalid_data("truncated CDR payload"),
        )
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
          Err(message) => raise DecodeFailure(message)
        }
        values.unsafe_set(index, BoolValue(value))
        index += 1
      }
    Int8Scalar =>
      while index < length {
        let value = match reader.read_i8() {
          Ok(value) => value
          Err(message) => raise DecodeFailure(message)
        }
        values.unsafe_set(index, SignedValue(value.to_int64()))
        index += 1
      }
    Int16Scalar =>
      while index < length {
        let value = match reader.read_i16() {
          Ok(value) => value
          Err(message) => raise DecodeFailure(message)
        }
        values.unsafe_set(index, SignedValue(value.to_int64()))
        index += 1
      }
    Int64Scalar =>
      while index < length {
        let value = match reader.read_i64() {
          Ok(value) => value
          Err(message) => raise DecodeFailure(message)
        }
        values.unsafe_set(index, SignedValue(value))
        index += 1
      }
    UInt8Scalar =>
      while index < length {
        let value = match reader.read_u8() {
          Ok(value) => value
          Err(message) => raise DecodeFailure(message)
        }
        values.unsafe_set(index, UnsignedValue(value.to_int().to_uint64()))
        index += 1
      }
    UInt16Scalar =>
      while index < length {
        let value = match reader.read_u16() {
          Ok(value) => value
          Err(message) => raise DecodeFailure(message)
        }
        values.unsafe_set(index, UnsignedValue(value.to_uint64()))
        index += 1
      }
    UInt64Scalar =>
      while index < length {
        let value = match reader.read_u64() {
          Ok(value) => value
          Err(message) => raise DecodeFailure(message)
        }
        values.unsafe_set(index, UnsignedValue(value))
        index += 1
      }
    StringScalar =>
      while index < length {
        let value = match string_bound {
          Some(bound) => reader.read_bounded_string(bound)
          None => reader.read_string()
        }
        let value = match value {
          Ok(value) => value
          Err(message) => raise DecodeFailure(message)
        }
        values.push(StringValue(value))
        index += 1
      }
    WStringScalar =>
      while index < length {
        let value = match string_bound {
          Some(bound) => reader.read_bounded_wstring(bound)
          None => reader.read_wstring()
        }
        let value = match value {
          Ok(value) => value
          Err(message) => raise DecodeFailure(message)
        }
        values.push(StringValue(value))
        index += 1
      }
    _ => ()
  }
  values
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
