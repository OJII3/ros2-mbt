///|
/// Generated from demo/msg/BoundedString.msg
#derive(Eq, Debug)
pub struct BoundedString {
  name : String
}

///|
pub extend BoundedString with Eq::{not_equal, equal}

///|
pub extend BoundedString with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Type hash for `demo/msg/BoundedString`.
pub const BoundedString_TYPE_HASH : String = "RIHS01_8052629c483a2c158d8ae1d74f6e52ec8e9969320cd4fab8b6680a2d8882db92"

///|
/// Return the ROS message identity and CDR codecs for this type.
pub fn BoundedString::type_support() -> Result[
  @message_type.RosMessageType[BoundedString],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "demo",
    "msg",
    "BoundedString",
    BoundedString_TYPE_HASH,
    BoundedString::to_cdr_bytes,
    BoundedString::from_cdr_bytes,
    BoundedString::write_cdr,
    BoundedString::read_cdr,
  )
}

///|
/// Create a bounded string message.
pub fn BoundedString::new(name : String) -> BoundedString {
  { name, }
}

///|
/// Return the bounded string value.
pub fn BoundedString::name(self : BoundedString) -> String {
  self.name
}

///|
/// Serialize the bounded string as ROS 2 CDR.
pub fn BoundedString::write_cdr(
  self : BoundedString,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if writer.write_bounded_string(self.name, 3) is Err(message) {
    return Err(message)
  }
  Ok(())
}

///|
/// Parse a bounded string from ROS 2 CDR.
pub fn BoundedString::read_cdr(
  reader : @cdr.Reader,
) -> Result[BoundedString, @errors.RosError] {
  let name = match reader.read_bounded_string(3) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ name, })
}

///|
/// Serialize the bounded string as CDR bytes.
pub fn BoundedString::to_cdr_bytes(
  self : BoundedString,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(12 + (5 + self.name.length() * 3))
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a bounded string from CDR bytes.
pub fn BoundedString::from_cdr_bytes(
  input : Bytes,
) -> Result[BoundedString, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match BoundedString::read_cdr(reader) {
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
