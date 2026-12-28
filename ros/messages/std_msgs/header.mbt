///|
/// Generated from std_msgs/msg/Header.msg
#derive(Eq, Debug)
pub struct Header {
  stamp : @builtin_interfaces.Time
  frame_id : String
}

///|
pub extend Header with Eq::{not_equal, equal}

///|
pub extend Header with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub const Header_TYPE_HASH : String = "RIHS01_f49fb3ae2cf070f793645ff749683ac6b06203e41c891e17701b1cb597ce6a01"

///|
/// Return the ROS message identity and CDR codecs for this type.
/// The generated package must import `OJII3/ros2-mbt/cdr` as `@cdr`, `OJII3/ros2-mbt/errors` as `@errors`, `OJII3/ros2-mbt/ros/message_type` as `@message_type`, and `moonbitlang/core/debug` for the derived `Debug` implementation.
pub fn Header::type_support() -> Result[
  @message_type.RosMessageType[Header],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "std_msgs",
    "msg",
    "Header",
    "RIHS01_f49fb3ae2cf070f793645ff749683ac6b06203e41c891e17701b1cb597ce6a01",
    Header::to_cdr_bytes,
    Header::from_cdr_bytes,
    Header::write_cdr,
    Header::read_cdr,
  )
}

///|
pub fn Header::new(
  stamp : @builtin_interfaces.Time,
  frame_id : String,
) -> Header {
  { stamp, frame_id, }
}

///|
pub fn Header::default() -> Header {
  let stamp : @builtin_interfaces.Time = @builtin_interfaces.Time::default()
  let frame_id : String = ""
  { stamp, frame_id, }
}

///|
pub fn Header::stamp(self : Header) -> @builtin_interfaces.Time {
  self.stamp
}

///|
pub fn Header::frame_id(self : Header) -> String {
  self.frame_id
}

///|
pub fn Header::write_cdr(
  self : Header,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.stamp.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.write_string(self.frame_id)
  Ok(())
}

///|
pub fn Header::read_cdr(
  reader : @cdr.Reader,
) -> Result[Header, @errors.RosError] {
  let stamp = match @builtin_interfaces.Time::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let frame_id = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ stamp, frame_id, })
}

///|
pub fn Header::to_cdr_bytes(self : Header) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20 + (5 + self.frame_id.length() * 3))
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
pub fn Header::from_cdr_bytes(
  input : Bytes,
) -> Result[Header, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match Header::read_cdr(reader) {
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
