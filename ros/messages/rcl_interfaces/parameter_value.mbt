///|
/// A ROS 2 parameter value, covering every `rcl_interfaces/msg/ParameterValue`
/// variant.
#derive(Eq, Debug)
pub(all) enum RosParameterValue {
  NotSet
  BoolValue(Bool)
  IntegerValue(Int64)
  DoubleValue(Double)
  StringValue(String)
  ByteArrayValue(Bytes)
  BoolArrayValue(Array[Bool])
  IntegerArrayValue(Array[Int64])
  DoubleArrayValue(Array[Double])
  StringArrayValue(Array[String])
}

///|
pub extend RosParameterValue with Eq::{not_equal, equal}

///|
pub extend RosParameterValue with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Return the `rcl_interfaces` parameter type id for a value.
pub fn RosParameterValue::parameter_type(self : RosParameterValue) -> Int32 {
  match self {
    NotSet => ROS_PARAMETER_TYPE_NOT_SET
    BoolValue(_) => ROS_PARAMETER_TYPE_BOOL
    IntegerValue(_) => ROS_PARAMETER_TYPE_INTEGER
    DoubleValue(_) => ROS_PARAMETER_TYPE_DOUBLE
    StringValue(_) => ROS_PARAMETER_TYPE_STRING
    ByteArrayValue(_) => ROS_PARAMETER_TYPE_BYTE_ARRAY
    BoolArrayValue(_) => ROS_PARAMETER_TYPE_BOOL_ARRAY
    IntegerArrayValue(_) => ROS_PARAMETER_TYPE_INTEGER_ARRAY
    DoubleArrayValue(_) => ROS_PARAMETER_TYPE_DOUBLE_ARRAY
    StringArrayValue(_) => ROS_PARAMETER_TYPE_STRING_ARRAY
  }
}

///|
/// Return whether this value represents an unset parameter.
pub fn RosParameterValue::is_unset(self : RosParameterValue) -> Bool {
  self is NotSet
}

///|
/// Return a deep copy that shares no mutable array payloads.
pub fn RosParameterValue::copy(self : RosParameterValue) -> RosParameterValue {
  match self {
    BoolArrayValue(values) => BoolArrayValue(values.copy())
    IntegerArrayValue(values) => IntegerArrayValue(values.copy())
    DoubleArrayValue(values) => DoubleArrayValue(values.copy())
    StringArrayValue(values) => StringArrayValue(values.copy())
    other => other
  }
}

///|
/// Write this parameter value's `ParameterValue` fields into a CDR stream.
pub fn RosParameterValue::write_cdr(
  self : RosParameterValue,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_u8(self.parameter_type().to_byte())
  match self {
    BoolValue(value) => writer.write_bool(value)
    _ => writer.write_bool(false)
  }
  match self {
    IntegerValue(value) => writer.write_i64(value)
    _ => writer.write_i64(0L)
  }
  match self {
    DoubleValue(value) => writer.write_f64(value)
    _ => writer.write_f64(0.0)
  }
  match self {
    StringValue(value) => writer.write_string(value)
    _ => writer.write_string("")
  }
  match self {
    ByteArrayValue(value) => ros_parameter_write_byte_array(writer, value)
    _ => writer.write_u32(0U)
  }
  match self {
    BoolArrayValue(values) => ros_parameter_write_bool_array(writer, values)
    _ => writer.write_u32(0U)
  }
  match self {
    IntegerArrayValue(values) =>
      ros_parameter_write_integer_array(writer, values)
    _ => writer.write_u32(0U)
  }
  match self {
    DoubleArrayValue(values) => ros_parameter_write_double_array(writer, values)
    _ => writer.write_u32(0U)
  }
  match self {
    StringArrayValue(values) => ros_parameter_write_string_array(writer, values)
    _ => writer.write_u32(0U)
  }
  Ok(())
}

///|
/// Read one `ParameterValue` message from a CDR stream.
pub fn RosParameterValue::read_cdr(
  reader : @cdr.Reader,
) -> Result[RosParameterValue, @errors.RosError] {
  let parameter_type = match reader.read_u8() {
    Ok(value) => value.to_int()
    Err(message) => return Err(message)
  }
  let bool_value = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let integer_value = match reader.read_i64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let double_value = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let string_value = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let byte_array_value = match ros_parameter_read_byte_array(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let bool_array_value = match ros_parameter_read_bool_array(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let integer_array_value = match ros_parameter_read_integer_array(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let double_array_value = match ros_parameter_read_double_array(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let string_array_value = match ros_parameter_read_string_array(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match parameter_type {
    ROS_PARAMETER_TYPE_NOT_SET => Ok(NotSet)
    ROS_PARAMETER_TYPE_BOOL => Ok(BoolValue(bool_value))
    ROS_PARAMETER_TYPE_INTEGER => Ok(IntegerValue(integer_value))
    ROS_PARAMETER_TYPE_DOUBLE => Ok(DoubleValue(double_value))
    ROS_PARAMETER_TYPE_STRING => Ok(StringValue(string_value))
    ROS_PARAMETER_TYPE_BYTE_ARRAY => Ok(ByteArrayValue(byte_array_value))
    ROS_PARAMETER_TYPE_BOOL_ARRAY => Ok(BoolArrayValue(bool_array_value))
    ROS_PARAMETER_TYPE_INTEGER_ARRAY =>
      Ok(IntegerArrayValue(integer_array_value))
    ROS_PARAMETER_TYPE_DOUBLE_ARRAY => Ok(DoubleArrayValue(double_array_value))
    ROS_PARAMETER_TYPE_STRING_ARRAY => Ok(StringArrayValue(string_array_value))
    other =>
      Err(
        @errors.RosError::invalid_data(
          "unknown ROS parameter type id: " + other.to_string(),
        ),
      )
  }
}

///|
/// Serialize a standalone `ParameterValue` payload.
pub fn RosParameterValue::to_cdr_bytes(
  self : RosParameterValue,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::new()
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a standalone `ParameterValue` payload.
pub fn RosParameterValue::from_cdr_bytes(
  input : Bytes,
) -> Result[RosParameterValue, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match RosParameterValue::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after ParameterValue"),
    )
  }
  Ok(value)
}

///|
fn ros_parameter_write_byte_array(writer : @cdr.Writer, values : Bytes) -> Unit {
  writer.write_u32(values.length().reinterpret_as_uint())
  writer.write_byte_array(values)
}

///|
fn ros_parameter_write_bool_array(
  writer : @cdr.Writer,
  values : Array[Bool],
) -> Unit {
  writer.write_u32(values.length().reinterpret_as_uint())
  for value in values {
    writer.write_bool(value)
  }
}

///|
fn ros_parameter_write_integer_array(
  writer : @cdr.Writer,
  values : Array[Int64],
) -> Unit {
  writer.write_u32(values.length().reinterpret_as_uint())
  for value in values {
    writer.write_i64(value)
  }
}

///|
fn ros_parameter_write_double_array(
  writer : @cdr.Writer,
  values : Array[Double],
) -> Unit {
  writer.write_u32(values.length().reinterpret_as_uint())
  for value in values {
    writer.write_f64(value)
  }
}

///|
fn ros_parameter_write_string_array(
  writer : @cdr.Writer,
  values : Array[String],
) -> Unit {
  writer.write_u32(values.length().reinterpret_as_uint())
  for value in values {
    writer.write_string(value)
  }
}

///|
fn ros_parameter_read_sequence_length(
  reader : @cdr.Reader,
  label : String,
) -> Result[Int32, @errors.RosError] {
  let length = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if length < 0 || length > reader.remaining() {
    return Err(
      @errors.RosError::invalid_data(
        "truncated CDR parameter " + label + " length",
      ),
    )
  }
  Ok(length)
}

///|
fn ros_parameter_read_byte_array(
  reader : @cdr.Reader,
) -> Result[Bytes, @errors.RosError] {
  let length = match ros_parameter_read_sequence_length(reader, "byte array") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  reader.read_byte_array(length)
}

///|
fn ros_parameter_read_bool_array(
  reader : @cdr.Reader,
) -> Result[Array[Bool], @errors.RosError] {
  let length = match ros_parameter_read_sequence_length(reader, "bool array") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let values : Array[Bool] = []
  for _ in 0..<length {
    match reader.read_bool() {
      Ok(value) => values.push(value)
      Err(message) => return Err(message)
    }
  }
  Ok(values)
}

///|
fn ros_parameter_read_integer_array(
  reader : @cdr.Reader,
) -> Result[Array[Int64], @errors.RosError] {
  let length = match
    ros_parameter_read_sequence_length(reader, "integer array") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if length > reader.remaining() / 8 {
    return Err(
      @errors.RosError::invalid_data("truncated CDR parameter integer array"),
    )
  }
  let values : Array[Int64] = []
  for _ in 0..<length {
    match reader.read_i64() {
      Ok(value) => values.push(value)
      Err(message) => return Err(message)
    }
  }
  Ok(values)
}

///|
fn ros_parameter_read_double_array(
  reader : @cdr.Reader,
) -> Result[Array[Double], @errors.RosError] {
  let length = match
    ros_parameter_read_sequence_length(reader, "double array") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if length > reader.remaining() / 8 {
    return Err(
      @errors.RosError::invalid_data("truncated CDR parameter double array"),
    )
  }
  let values : Array[Double] = []
  for _ in 0..<length {
    match reader.read_f64() {
      Ok(value) => values.push(value)
      Err(message) => return Err(message)
    }
  }
  Ok(values)
}

///|
fn ros_parameter_read_string_array(
  reader : @cdr.Reader,
) -> Result[Array[String], @errors.RosError] {
  let length = match
    ros_parameter_read_sequence_length(reader, "string array") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if length > reader.remaining() / 4 {
    return Err(
      @errors.RosError::invalid_data("truncated CDR parameter string array"),
    )
  }
  let values : Array[String] = []
  for _ in 0..<length {
    match reader.read_string() {
      Ok(value) => values.push(value)
      Err(message) => return Err(message)
    }
  }
  Ok(values)
}
