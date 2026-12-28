///|
/// Generated from demo/msg/IntegerConstants.msg
#derive(Eq, Debug)
pub struct IntegerConstants {
  present : Bool
}

///|
pub extend IntegerConstants with Eq::{not_equal, equal}

///|
pub extend IntegerConstants with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub const IntegerConstants_TYPE_HASH : String = "RIHS01_6c45fd022ab7348d2e02156b94b09284f96f6cafe32aef56e454c213d435ddb6"

///|
/// Return the ROS message identity and CDR codecs for this type.
/// The generated package must import `OJII3/ros2-mbt/cdr` as `@cdr`, `OJII3/ros2-mbt/errors` as `@errors`, `OJII3/ros2-mbt/ros/message_type` as `@message_type`, and `moonbitlang/core/debug` for the derived `Debug` implementation.
pub fn IntegerConstants::type_support() -> Result[
  @message_type.RosMessageType[IntegerConstants],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "demo",
    "msg",
    "IntegerConstants",
    "RIHS01_6c45fd022ab7348d2e02156b94b09284f96f6cafe32aef56e454c213d435ddb6",
    IntegerConstants::to_cdr_bytes,
    IntegerConstants::from_cdr_bytes,
    IntegerConstants::write_cdr,
    IntegerConstants::read_cdr,
  )
}

///|
pub const MIN : Int32 = -128

///|
pub const BYTE : Byte = 255

///|
pub const OCTAL : Int32 = 32767

///|
pub const BINARY : UInt32 = 4294967295

///|
pub const WIDE : Int64 = -9223372036854775808L

///|
pub const UNSIGNED : UInt64 = 18446744073709551615UL

///|
pub fn IntegerConstants::new(present : Bool) -> IntegerConstants {
  { present, }
}

///|
pub fn IntegerConstants::default() -> IntegerConstants {
  let present : Bool = false
  { present, }
}

///|
pub fn IntegerConstants::present(self : IntegerConstants) -> Bool {
  self.present
}

///|
pub fn IntegerConstants::write_cdr(
  self : IntegerConstants,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_bool(self.present)
  Ok(())
}

///|
pub fn IntegerConstants::read_cdr(
  reader : @cdr.Reader,
) -> Result[IntegerConstants, @errors.RosError] {
  let present = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ present, })
}

///|
pub fn IntegerConstants::to_cdr_bytes(
  self : IntegerConstants,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(12 + 1)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
pub fn IntegerConstants::from_cdr_bytes(
  input : Bytes,
) -> Result[IntegerConstants, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match IntegerConstants::read_cdr(reader) {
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
