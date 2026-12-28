///|
/// Generated from demo/msg/WideStrings.msg
#derive(Eq, Debug)
pub struct WideStrings {
  data : String
  bounded : String
  values : Array[String]
}

///|
pub extend WideStrings with Eq::{not_equal, equal}

///|
pub extend WideStrings with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub const WideStrings_TYPE_HASH : String = "RIHS01_50e40758e6627308224cb9408d673b3feae849efd98a771dc02977d7cfc156fb"

///|
/// Return the ROS message identity and CDR codecs for this type.
/// The generated package must import `OJII3/ros2-mbt/cdr` as `@cdr`, `OJII3/ros2-mbt/errors` as `@errors`, `OJII3/ros2-mbt/ros/message_type` as `@message_type`, and `moonbitlang/core/debug` for the derived `Debug` implementation.
pub fn WideStrings::type_support() -> Result[
  @message_type.RosMessageType[WideStrings],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "demo",
    "msg",
    "WideStrings",
    "RIHS01_50e40758e6627308224cb9408d673b3feae849efd98a771dc02977d7cfc156fb",
    WideStrings::to_cdr_bytes,
    WideStrings::from_cdr_bytes,
    WideStrings::write_cdr,
    WideStrings::read_cdr,
  )
}

///|
pub fn WideStrings::new(
  data : String,
  bounded : String,
  values : Array[String],
) -> WideStrings {
  { data, bounded, values: values.copy(), }
}

///|
pub fn WideStrings::default() -> WideStrings {
  let data : String = "A猫🙂"
  let bounded : String = "🙂"
  let values : Array[String] = ["猫", "🙂"]
  { data, bounded, values, }
}

///|
pub fn WideStrings::data(self : WideStrings) -> String {
  self.data
}

///|
pub fn WideStrings::bounded(self : WideStrings) -> String {
  self.bounded
}

///|
pub fn WideStrings::values(self : WideStrings) -> Array[String] {
  self.values.copy()
}

///|
pub fn WideStrings::write_cdr(
  self : WideStrings,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if writer.write_wstring(self.data) is Err(message) {
    return Err(message)
  }
  if writer.write_bounded_wstring(self.bounded, 2) is Err(message) {
    return Err(message)
  }
  writer.write_u32(self.values.length().reinterpret_as_uint())
  for value in self.values {
    if writer.write_wstring(value) is Err(message) {
      return Err(message)
    }
  }
  Ok(())
}

///|
pub fn WideStrings::read_cdr(
  reader : @cdr.Reader,
) -> Result[WideStrings, @errors.RosError] {
  let data = match reader.read_wstring() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let bounded = match reader.read_bounded_wstring(2) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let values_length = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if values_length < 0 || values_length > reader.remaining() {
    return Err(
      @errors.RosError::invalid_data("generated ROS sequence is truncated"),
    )
  }
  let values : Array[String] = []
  for _ in 0..<values_length {
    values.push(
      match reader.read_wstring() {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    )
  }
  Ok({ data, bounded, values, })
}

///|
pub fn WideStrings::to_cdr_bytes(
  self : WideStrings,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(
    28 +
    (4 + self.data.length() * 4) +
    (4 + self.bounded.length() * 4) +
    (4 + self.values.length() * 4),
  )
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
pub fn WideStrings::from_cdr_bytes(
  input : Bytes,
) -> Result[WideStrings, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match WideStrings::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after generated ROS message",
      ),
    )
  }
  Ok(value)
}
