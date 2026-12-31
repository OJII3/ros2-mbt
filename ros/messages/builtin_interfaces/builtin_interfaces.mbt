///|
/// Generated from builtin_interfaces/msg/Time.msg
#derive(Eq, Debug)
pub struct Time {
  sec : Int32
  nanosec : UInt32
}

///|
pub extend Time with Eq::{not_equal, equal}

///|
pub extend Time with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub const Time_TYPE_HASH : String = "RIHS01_b106235e25a4c5ed35098aa0a61a3ee9c9b18d197f398b0e4206cea9acf9c197"

///|
/// Return the ROS message identity and CDR codecs for this type.
/// The generated package must import `OJII3/ros2-mbt/cdr` as `@cdr`, `OJII3/ros2-mbt/errors` as `@errors`, `OJII3/ros2-mbt/ros/message_type` as `@message_type`, and `moonbitlang/core/debug` for the derived `Debug` implementation.
pub fn Time::type_support() -> Result[
  @message_type.RosMessageType[Time],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "builtin_interfaces",
    "msg",
    "Time",
    "RIHS01_b106235e25a4c5ed35098aa0a61a3ee9c9b18d197f398b0e4206cea9acf9c197",
    Time::to_cdr_bytes,
    Time::from_cdr_bytes,
    Time::write_cdr,
    Time::read_cdr,
  )
}

///|
pub fn Time::new(sec : Int32, nanosec : UInt32) -> Time {
  { sec, nanosec, }
}

///|
pub fn Time::default() -> Time {
  let sec : Int32 = 0
  let nanosec : UInt32 = 0
  { sec, nanosec, }
}

///|
pub fn Time::sec(self : Time) -> Int32 {
  self.sec
}

///|
pub fn Time::nanosec(self : Time) -> UInt32 {
  self.nanosec
}

///|
pub fn Time::write_cdr(
  self : Time,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_i32(self.sec)
  writer.write_u32(self.nanosec)
  Ok(())
}

///|
pub fn Time::read_cdr(reader : @cdr.Reader) -> Result[Time, @errors.RosError] {
  let sec = match reader.read_i32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let nanosec = match reader.read_u32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ sec, nanosec, })
}

///|
pub fn Time::to_cdr_bytes(self : Time) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20 + 4 + 4)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.to_bytes()
}

///|
pub fn Time::from_cdr_bytes(input : Bytes) -> Result[Time, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match Time::read_cdr(reader) {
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

///|
/// Generated from builtin_interfaces/msg/Duration.msg
#derive(Eq, Debug)
pub struct Duration {
  sec : Int32
  nanosec : UInt32
}

///|
pub extend Duration with Eq::{not_equal, equal}

///|
pub extend Duration with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub const Duration_TYPE_HASH : String = "RIHS01_e8d009f659816f758b75334ee1a9ca5b5c0b859843261f14c7f937349599d93b"

///|
/// Return the ROS message identity and CDR codecs for this type.
/// The generated package must import `OJII3/ros2-mbt/cdr` as `@cdr`, `OJII3/ros2-mbt/errors` as `@errors`, `OJII3/ros2-mbt/ros/message_type` as `@message_type`, and `moonbitlang/core/debug` for the derived `Debug` implementation.
pub fn Duration::type_support() -> Result[
  @message_type.RosMessageType[Duration],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "builtin_interfaces",
    "msg",
    "Duration",
    "RIHS01_e8d009f659816f758b75334ee1a9ca5b5c0b859843261f14c7f937349599d93b",
    Duration::to_cdr_bytes,
    Duration::from_cdr_bytes,
    Duration::write_cdr,
    Duration::read_cdr,
  )
}

///|
pub fn Duration::new(sec : Int32, nanosec : UInt32) -> Duration {
  { sec, nanosec, }
}

///|
pub fn Duration::default() -> Duration {
  let sec : Int32 = 0
  let nanosec : UInt32 = 0
  { sec, nanosec, }
}

///|
pub fn Duration::sec(self : Duration) -> Int32 {
  self.sec
}

///|
pub fn Duration::nanosec(self : Duration) -> UInt32 {
  self.nanosec
}

///|
pub fn Duration::write_cdr(
  self : Duration,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_i32(self.sec)
  writer.write_u32(self.nanosec)
  Ok(())
}

///|
pub fn Duration::read_cdr(
  reader : @cdr.Reader,
) -> Result[Duration, @errors.RosError] {
  let sec = match reader.read_i32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let nanosec = match reader.read_u32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ sec, nanosec, })
}

///|
pub fn Duration::to_cdr_bytes(
  self : Duration,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20 + 4 + 4)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.to_bytes()
}

///|
pub fn Duration::from_cdr_bytes(
  input : Bytes,
) -> Result[Duration, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match Duration::read_cdr(reader) {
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
