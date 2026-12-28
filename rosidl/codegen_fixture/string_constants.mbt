///|
/// Generated from demo/msg/StringConstants.msg
#derive(Eq, Debug)
pub struct StringConstants {
  present : Bool
}

///|
pub extend StringConstants with Eq::{not_equal, equal}

///|
pub extend StringConstants with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub const StringConstants_TYPE_HASH : String = "RIHS01_1e0984ddf633296f1413092bb69cd557b8a57325b83f649e6ac3abf37b461ce5"

///|
/// Return the ROS message identity and CDR codecs for this type.
/// The generated package must import `OJII3/ros2-mbt/cdr` as `@cdr`, `OJII3/ros2-mbt/errors` as `@errors`, `OJII3/ros2-mbt/ros/message_type` as `@message_type`, and `moonbitlang/core/debug` for the derived `Debug` implementation.
pub fn StringConstants::type_support() -> Result[
  @message_type.RosMessageType[StringConstants],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "demo",
    "msg",
    "StringConstants",
    "RIHS01_1e0984ddf633296f1413092bb69cd557b8a57325b83f649e6ac3abf37b461ce5",
    StringConstants::to_cdr_bytes,
    StringConstants::from_cdr_bytes,
    StringConstants::write_cdr,
    StringConstants::read_cdr,
  )
}

///|
pub const SINGLE : String = "single quoted"

///|
pub const RAW : String = "unquoted value"

///|
pub const ESCAPED : String = "say \"hi\""

///|
pub const UNICODE : String = "猫"

///|
pub fn StringConstants::new(present : Bool) -> StringConstants {
  { present, }
}

///|
pub fn StringConstants::default() -> StringConstants {
  let present : Bool = false
  { present, }
}

///|
pub fn StringConstants::present(self : StringConstants) -> Bool {
  self.present
}

///|
pub fn StringConstants::write_cdr(
  self : StringConstants,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_bool(self.present)
  Ok(())
}

///|
pub fn StringConstants::read_cdr(
  reader : @cdr.Reader,
) -> Result[StringConstants, @errors.RosError] {
  let present = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ present, })
}

///|
pub fn StringConstants::to_cdr_bytes(
  self : StringConstants,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(12 + 1)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
pub fn StringConstants::from_cdr_bytes(
  input : Bytes,
) -> Result[StringConstants, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match StringConstants::read_cdr(reader) {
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
