///|
/// The result of setting one parameter (`rcl_interfaces/msg/SetParametersResult`).
#derive(Eq, Debug)
pub struct RosParameterSetResult {
  successful : Bool
  reason : String
}

///|
pub extend RosParameterSetResult with Eq::{not_equal, equal}

///|
pub extend RosParameterSetResult with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a parameter set result.
pub fn RosParameterSetResult::new(
  successful : Bool,
  reason : String,
) -> RosParameterSetResult {
  { successful, reason, }
}

///|
/// Return whether the parameter update succeeded.
pub fn RosParameterSetResult::successful(self : RosParameterSetResult) -> Bool {
  self.successful
}

///|
/// Return the failure reason reported by the parameter server.
pub fn RosParameterSetResult::reason(self : RosParameterSetResult) -> String {
  self.reason
}

///|
/// Write a `SetParametersResult` message into a CDR stream.
pub fn RosParameterSetResult::write_cdr(
  self : RosParameterSetResult,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_bool(self.successful)
  writer.write_string(self.reason)
  Ok(())
}

///|
/// Read a `SetParametersResult` message from a CDR stream.
pub fn RosParameterSetResult::read_cdr(
  reader : @cdr.Reader,
) -> Result[RosParameterSetResult, @errors.RosError] {
  let successful = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reason = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ successful, reason, })
}

///|
/// Serialize `SetParametersResult` as CDR bytes.
pub fn RosParameterSetResult::to_cdr_bytes(
  self : RosParameterSetResult,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(
    20 + 1 + (5 + self.reason.length() * 3),
  )
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.to_bytes()
}

///|
/// Parse `SetParametersResult` from CDR bytes.
pub fn RosParameterSetResult::from_cdr_bytes(
  input : Bytes,
) -> Result[RosParameterSetResult, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match RosParameterSetResult::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after SetParametersResult"),
    )
  }
  Ok(value)
}

///|
/// The result prefixes and nested names returned by `ListParameters`.
#derive(Eq, Debug)
pub struct RosParameterListResult {
  names : Array[String]
  prefixes : Array[String]
}

///|
pub extend RosParameterListResult with Eq::{not_equal, equal}

///|
pub extend RosParameterListResult with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a parameter list result with isolated copies of its sequences.
pub fn RosParameterListResult::new(
  names : Array[String],
  prefixes : Array[String],
) -> RosParameterListResult {
  { names: names.copy(), prefixes: prefixes.copy(), }
}

///|
/// Return a deep copy of the list result.
pub fn RosParameterListResult::copy(
  self : RosParameterListResult,
) -> RosParameterListResult {
  { names: self.names.copy(), prefixes: self.prefixes.copy(), }
}

///|
/// Return a snapshot of the parameter names in the list result.
pub fn RosParameterListResult::names(
  self : RosParameterListResult,
) -> Array[String] {
  self.names.copy()
}

///|
/// Return a snapshot of the parameter prefixes in the list result.
pub fn RosParameterListResult::prefixes(
  self : RosParameterListResult,
) -> Array[String] {
  self.prefixes.copy()
}

///|
/// Write a `ListParametersResult` message into a CDR stream.
pub fn RosParameterListResult::write_cdr(
  self : RosParameterListResult,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  ros_parameter_write_string_sequence(writer, self.names)
  ros_parameter_write_string_sequence(writer, self.prefixes)
  Ok(())
}

///|
/// Read a `ListParametersResult` message from a CDR stream.
pub fn RosParameterListResult::read_cdr(
  reader : @cdr.Reader,
) -> Result[RosParameterListResult, @errors.RosError] {
  let names = match ros_parameter_read_string_sequence(reader, "names") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let prefixes = match ros_parameter_read_string_sequence(reader, "prefixes") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ names, prefixes, })
}

///|
/// Serialize `ListParametersResult` as CDR bytes.
pub fn RosParameterListResult::to_cdr_bytes(
  self : RosParameterListResult,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(
    20 + (5 + self.names.length() * 3) + (5 + self.prefixes.length() * 3),
  )
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.to_bytes()
}

///|
/// Parse `ListParametersResult` from CDR bytes.
pub fn RosParameterListResult::from_cdr_bytes(
  input : Bytes,
) -> Result[RosParameterListResult, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match RosParameterListResult::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after ListParametersResult",
      ),
    )
  }
  Ok(value)
}

///|
/// A floating-point range constraint on a parameter descriptor.
#derive(Eq, Debug)
pub struct RosParameterFloatingPointRange {
  from_value : Double
  to_value : Double
  step : Double
}

///|
pub extend RosParameterFloatingPointRange with Eq::{not_equal, equal}

///|
pub extend RosParameterFloatingPointRange with @moonbitlang/core/debug.Debug::{
  to_repr,
}

///|
/// Create a floating-point range constraint.
pub fn RosParameterFloatingPointRange::new(
  from_value : Double,
  to_value : Double,
  step : Double,
) -> RosParameterFloatingPointRange {
  { from_value, to_value, step, }
}

///|
/// Return the inclusive lower bound.
pub fn RosParameterFloatingPointRange::from_value(
  self : RosParameterFloatingPointRange,
) -> Double {
  self.from_value
}

///|
/// Return the inclusive upper bound.
pub fn RosParameterFloatingPointRange::to_value(
  self : RosParameterFloatingPointRange,
) -> Double {
  self.to_value
}

///|
/// Return the range step.
pub fn RosParameterFloatingPointRange::step(
  self : RosParameterFloatingPointRange,
) -> Double {
  self.step
}

///|
/// Write a `FloatingPointRange` message into a CDR stream.
pub fn RosParameterFloatingPointRange::write_cdr(
  self : RosParameterFloatingPointRange,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_f64(self.from_value)
  writer.write_f64(self.to_value)
  writer.write_f64(self.step)
  Ok(())
}

///|
/// Read a `FloatingPointRange` message from a CDR stream.
pub fn RosParameterFloatingPointRange::read_cdr(
  reader : @cdr.Reader,
) -> Result[RosParameterFloatingPointRange, @errors.RosError] {
  let from_value = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let to_value = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let step = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ from_value, to_value, step, })
}

///|
/// Serialize `FloatingPointRange` as CDR bytes.
pub fn RosParameterFloatingPointRange::to_cdr_bytes(
  self : RosParameterFloatingPointRange,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(28 + 8 + 8 + 8)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.to_bytes()
}

///|
/// Parse `FloatingPointRange` from CDR bytes.
pub fn RosParameterFloatingPointRange::from_cdr_bytes(
  input : Bytes,
) -> Result[RosParameterFloatingPointRange, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match RosParameterFloatingPointRange::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after FloatingPointRange"),
    )
  }
  Ok(value)
}

///|
/// An integer range constraint on a parameter descriptor.
#derive(Eq, Debug)
pub struct RosParameterIntegerRange {
  from_value : Int64
  to_value : Int64
  step : UInt64
}

///|
pub extend RosParameterIntegerRange with Eq::{not_equal, equal}

///|
pub extend RosParameterIntegerRange with @moonbitlang/core/debug.Debug::{
  to_repr,
}

///|
/// Create an integer range constraint.
pub fn RosParameterIntegerRange::new(
  from_value : Int64,
  to_value : Int64,
  step : UInt64,
) -> RosParameterIntegerRange {
  { from_value, to_value, step, }
}

///|
/// Return the inclusive lower bound.
pub fn RosParameterIntegerRange::from_value(
  self : RosParameterIntegerRange,
) -> Int64 {
  self.from_value
}

///|
/// Return the inclusive upper bound.
pub fn RosParameterIntegerRange::to_value(
  self : RosParameterIntegerRange,
) -> Int64 {
  self.to_value
}

///|
/// Return the range step.
pub fn RosParameterIntegerRange::step(
  self : RosParameterIntegerRange,
) -> UInt64 {
  self.step
}

///|
/// Write an `IntegerRange` message into a CDR stream.
pub fn RosParameterIntegerRange::write_cdr(
  self : RosParameterIntegerRange,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_i64(self.from_value)
  writer.write_i64(self.to_value)
  writer.write_u64(self.step)
  Ok(())
}

///|
/// Read an `IntegerRange` message from a CDR stream.
pub fn RosParameterIntegerRange::read_cdr(
  reader : @cdr.Reader,
) -> Result[RosParameterIntegerRange, @errors.RosError] {
  let from_value = match reader.read_i64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let to_value = match reader.read_i64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let step = match reader.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ from_value, to_value, step, })
}

///|
/// Serialize `IntegerRange` as CDR bytes.
pub fn RosParameterIntegerRange::to_cdr_bytes(
  self : RosParameterIntegerRange,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(28 + 8 + 8 + 8)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.to_bytes()
}

///|
/// Parse `IntegerRange` from CDR bytes.
pub fn RosParameterIntegerRange::from_cdr_bytes(
  input : Bytes,
) -> Result[RosParameterIntegerRange, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match RosParameterIntegerRange::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after IntegerRange"),
    )
  }
  Ok(value)
}

///|
/// A parameter descriptor returned by `DescribeParameters`.
#derive(Eq, Debug)
pub struct RosParameterDescriptor {
  name : String
  parameter_type : Int32
  description : String
  additional_constraints : String
  read_only : Bool
  dynamic_typing : Bool
  floating_point_range : RosParameterFloatingPointRange?
  integer_range : RosParameterIntegerRange?
}

///|
pub extend RosParameterDescriptor with Eq::{not_equal, equal}

///|
pub extend RosParameterDescriptor with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a parameter descriptor. Parameter type validity is enforced when
/// writing the message.
pub fn RosParameterDescriptor::new(
  name : String,
  parameter_type : Int32,
  description : String,
  additional_constraints : String,
  read_only : Bool,
  dynamic_typing : Bool,
  floating_point_range? : RosParameterFloatingPointRange,
  integer_range? : RosParameterIntegerRange,
) -> RosParameterDescriptor {
  {
    name,
    parameter_type,
    description,
    additional_constraints,
    read_only,
    dynamic_typing,
    floating_point_range,
    integer_range,
  }
}

///|
/// Return the parameter name.
pub fn RosParameterDescriptor::name(self : RosParameterDescriptor) -> String {
  self.name
}

///|
/// Return the parameter type id.
pub fn RosParameterDescriptor::parameter_type(
  self : RosParameterDescriptor,
) -> Int32 {
  self.parameter_type
}

///|
/// Return the parameter description.
pub fn RosParameterDescriptor::description(
  self : RosParameterDescriptor,
) -> String {
  self.description
}

///|
/// Return the additional constraint description.
pub fn RosParameterDescriptor::additional_constraints(
  self : RosParameterDescriptor,
) -> String {
  self.additional_constraints
}

///|
/// Return whether the parameter is read-only.
pub fn RosParameterDescriptor::read_only(self : RosParameterDescriptor) -> Bool {
  self.read_only
}

///|
/// Return whether the parameter allows dynamic typing.
pub fn RosParameterDescriptor::dynamic_typing(
  self : RosParameterDescriptor,
) -> Bool {
  self.dynamic_typing
}

///|
/// Return the optional floating-point range constraint.
pub fn RosParameterDescriptor::floating_point_range(
  self : RosParameterDescriptor,
) -> RosParameterFloatingPointRange? {
  self.floating_point_range
}

///|
/// Return the optional integer range constraint.
pub fn RosParameterDescriptor::integer_range(
  self : RosParameterDescriptor,
) -> RosParameterIntegerRange? {
  self.integer_range
}

///|
/// Write a `ParameterDescriptor` message into a CDR stream.
pub fn RosParameterDescriptor::write_cdr(
  self : RosParameterDescriptor,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if !ros_parameter_type_is_valid(self.parameter_type) {
    return Err(
      @errors.RosError::invalid_argument(
        "unknown ROS parameter type id: " + self.parameter_type.to_string(),
      ),
    )
  }
  writer.write_string(self.name)
  writer.write_u8(self.parameter_type.to_byte())
  writer.write_string(self.description)
  writer.write_string(self.additional_constraints)
  writer.write_bool(self.read_only)
  writer.write_bool(self.dynamic_typing)
  match self.floating_point_range {
    Some(range) => {
      writer.write_u32(1U)
      if range.write_cdr(writer) is Err(message) {
        return Err(message)
      }
    }
    None => writer.write_u32(0U)
  }
  match self.integer_range {
    Some(range) => {
      writer.write_u32(1U)
      if range.write_cdr(writer) is Err(message) {
        return Err(message)
      }
    }
    None => writer.write_u32(0U)
  }
  Ok(())
}

///|
/// Read a `ParameterDescriptor` message from a CDR stream.
pub fn RosParameterDescriptor::read_cdr(
  reader : @cdr.Reader,
) -> Result[RosParameterDescriptor, @errors.RosError] {
  let name = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let parameter_type = match reader.read_u8() {
    Ok(value) => value.to_int()
    Err(message) => return Err(message)
  }
  if !ros_parameter_type_is_valid(parameter_type) {
    return Err(
      @errors.RosError::invalid_data(
        "unknown ROS parameter type id: " + parameter_type.to_string(),
      ),
    )
  }
  let description = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let additional_constraints = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let read_only = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let dynamic_typing = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let floating_point_range = match
    ros_parameter_read_range_length(reader, "floating point range") {
    Ok(0) => None
    Ok(_) =>
      Some(
        match RosParameterFloatingPointRange::read_cdr(reader) {
          Ok(value) => value
          Err(message) => return Err(message)
        },
      )
    Err(message) => return Err(message)
  }
  let integer_range = match
    ros_parameter_read_range_length(reader, "integer range") {
    Ok(0) => None
    Ok(_) =>
      Some(
        match RosParameterIntegerRange::read_cdr(reader) {
          Ok(value) => value
          Err(message) => return Err(message)
        },
      )
    Err(message) => return Err(message)
  }
  Ok({
    name,
    parameter_type,
    description,
    additional_constraints,
    read_only,
    dynamic_typing,
    floating_point_range,
    integer_range,
  })
}

///|
/// Serialize `ParameterDescriptor` as CDR bytes.
pub fn RosParameterDescriptor::to_cdr_bytes(
  self : RosParameterDescriptor,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(
    68 +
    (5 + self.name.length() * 3) +
    1 +
    (5 + self.description.length() * 3) +
    (5 + self.additional_constraints.length() * 3) +
    1 +
    1,
  )
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.to_bytes()
}

///|
/// Parse `ParameterDescriptor` from CDR bytes.
pub fn RosParameterDescriptor::from_cdr_bytes(
  input : Bytes,
) -> Result[RosParameterDescriptor, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match RosParameterDescriptor::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after ParameterDescriptor"),
    )
  }
  Ok(value)
}

///|
fn ros_parameter_read_range_length(
  reader : @cdr.Reader,
  label : String,
) -> Result[Int32, @errors.RosError] {
  let length = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if length < 0 || length > 1 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "ROS parameter " + label + " sequence exceeds its bound",
      ),
    )
  }
  Ok(length)
}

///|
fn ros_parameter_write_string_sequence(
  writer : @cdr.Writer,
  values : Array[String],
) -> Unit {
  writer.write_u32(values.length().reinterpret_as_uint())
  for value in values {
    writer.write_string(value)
  }
}

///|
fn ros_parameter_read_string_sequence(
  reader : @cdr.Reader,
  label : String,
) -> Result[Array[String], @errors.RosError] {
  let length = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if length < 0 || length > reader.remaining() / 4 {
    return Err(
      @errors.RosError::invalid_data(
        "invalid ROS parameter " + label + " sequence length",
      ),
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

///|
/// `rcl_interfaces/msg/ParameterType` ids.
pub const ROS_PARAMETER_TYPE_NOT_SET : Int32 = 0

///|
/// Boolean parameter value type id.
pub const ROS_PARAMETER_TYPE_BOOL : Int32 = 1

///|
/// Integer parameter value type id.
pub const ROS_PARAMETER_TYPE_INTEGER : Int32 = 2

///|
/// Double parameter value type id.
pub const ROS_PARAMETER_TYPE_DOUBLE : Int32 = 3

///|
/// String parameter value type id.
pub const ROS_PARAMETER_TYPE_STRING : Int32 = 4

///|
/// Byte array parameter value type id.
pub const ROS_PARAMETER_TYPE_BYTE_ARRAY : Int32 = 5

///|
/// Boolean parameter value type id.
/// Boolean array parameter value type id.
pub const ROS_PARAMETER_TYPE_BOOL_ARRAY : Int32 = 6

///|
/// Integer parameter value type id.
/// Integer array parameter value type id.
pub const ROS_PARAMETER_TYPE_INTEGER_ARRAY : Int32 = 7

///|
/// Double parameter value type id.
/// Double array parameter value type id.
pub const ROS_PARAMETER_TYPE_DOUBLE_ARRAY : Int32 = 8

///|
/// String parameter value type id.
/// String array parameter value type id.
pub const ROS_PARAMETER_TYPE_STRING_ARRAY : Int32 = 9

///|
/// Return whether an `rcl_interfaces` parameter type id is known.
pub fn ros_parameter_type_is_valid(parameter_type : Int32) -> Bool {
  parameter_type >= ROS_PARAMETER_TYPE_NOT_SET &&
  parameter_type <= ROS_PARAMETER_TYPE_STRING_ARRAY
}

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
  writer.to_bytes()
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
