///|
/// Generated from demo/msg/FloatConstants.msg
#derive(Eq, Debug)
pub struct FloatConstants {
  present : Bool
}

///|
pub extend FloatConstants with Eq::{not_equal, equal}

///|
pub extend FloatConstants with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub const FloatConstants_TYPE_HASH : String = "RIHS01_e5ac9507e3551d45f170b1d75b549fd841ebf60ab29bfefb40333639692cab11"

///|
/// Return the ROS message identity and CDR codecs for this type.
/// The generated package must import `OJII3/ros2-mbt/cdr` as `@cdr`, `OJII3/ros2-mbt/errors` as `@errors`, `OJII3/ros2-mbt/ros/message_type` as `@message_type`, and `moonbitlang/core/debug` for the derived `Debug` implementation.
pub fn FloatConstants::type_support() -> Result[
  @message_type.RosMessageType[FloatConstants],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "demo",
    "msg",
    "FloatConstants",
    "RIHS01_e5ac9507e3551d45f170b1d75b549fd841ebf60ab29bfefb40333639692cab11",
    FloatConstants::to_cdr_bytes,
    FloatConstants::from_cdr_bytes,
    FloatConstants::write_cdr,
    FloatConstants::read_cdr,
  )
}

///|
pub const SMALL : Float = 1.25e-3F

///|
pub const WHOLE : Float = 1.0F

///|
pub const LARGE : Double = -2.0e+9

///|
pub const LEADING : Double = 0.5

///|
pub const TRAILING : Double = 1.0

///|
pub const GROUPED : Double = 1000.5e+2

///|
pub fn FloatConstants::new(present : Bool) -> FloatConstants {
  { present, }
}

///|
pub fn FloatConstants::default() -> FloatConstants {
  let present : Bool = false
  { present, }
}

///|
pub fn FloatConstants::present(self : FloatConstants) -> Bool {
  self.present
}

///|
pub fn FloatConstants::write_cdr(
  self : FloatConstants,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_bool(self.present)
  Ok(())
}

///|
pub fn FloatConstants::read_cdr(
  reader : @cdr.Reader,
) -> Result[FloatConstants, @errors.RosError] {
  let present = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ present, })
}

///|
pub fn FloatConstants::to_cdr_bytes(
  self : FloatConstants,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(12 + 1)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
pub fn FloatConstants::from_cdr_bytes(
  input : Bytes,
) -> Result[FloatConstants, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match FloatConstants::read_cdr(reader) {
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
