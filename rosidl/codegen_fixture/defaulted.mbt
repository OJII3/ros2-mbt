///|
/// Generated from demo/msg/Defaulted.msg
#derive(Eq, Debug)
pub struct Defaulted {
  enabled : Bool
  count : Int32
  label : String
  samples : Array[Int32]
  history : Array[Int32]
  zeros : Array[Int32]
}

///|
pub extend Defaulted with Eq::{not_equal, equal}

///|
pub extend Defaulted with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub const Defaulted_TYPE_HASH : String = "RIHS01_8c05e4b03f35bfc30cddde6bcdae4947d3693b5a2a5ffcb8ae62608c7bb76565"

///|
/// Return the ROS message identity and CDR codecs for this type.
/// The generated package must import `OJII3/ros2-mbt/cdr` as `@cdr`, `OJII3/ros2-mbt/errors` as `@errors`, `OJII3/ros2-mbt/ros/message_type` as `@message_type`, and `moonbitlang/core/debug` for the derived `Debug` implementation.
pub fn Defaulted::type_support() -> Result[
  @message_type.RosMessageType[Defaulted],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "demo",
    "msg",
    "Defaulted",
    "RIHS01_8c05e4b03f35bfc30cddde6bcdae4947d3693b5a2a5ffcb8ae62608c7bb76565",
    Defaulted::to_cdr_bytes,
    Defaulted::from_cdr_bytes,
    Defaulted::write_cdr,
    Defaulted::read_cdr,
  )
}

///|
pub fn Defaulted::new(
  enabled : Bool,
  count : Int32,
  label : String,
  samples : Array[Int32],
  history : Array[Int32],
  zeros : Array[Int32],
) -> Defaulted {
  {
    enabled,
    count,
    label,
    samples: samples.copy(),
    history: history.copy(),
    zeros: zeros.copy(),
  }
}

///|
pub fn Defaulted::default() -> Defaulted {
  let enabled : Bool = true
  let count : Int32 = 42
  let label : String = "hello world"
  let samples : Array[Int32] = [1, 2, 3]
  let history : Array[Int32] = []
  let zeros : Array[Int32] = [0, 0]
  { enabled, count, label, samples, history, zeros, }
}

///|
pub fn Defaulted::enabled(self : Defaulted) -> Bool {
  self.enabled
}

///|
pub fn Defaulted::count(self : Defaulted) -> Int32 {
  self.count
}

///|
pub fn Defaulted::label(self : Defaulted) -> String {
  self.label
}

///|
pub fn Defaulted::samples(self : Defaulted) -> Array[Int32] {
  self.samples.copy()
}

///|
pub fn Defaulted::history(self : Defaulted) -> Array[Int32] {
  self.history.copy()
}

///|
pub fn Defaulted::zeros(self : Defaulted) -> Array[Int32] {
  self.zeros.copy()
}

///|
pub fn Defaulted::write_cdr(
  self : Defaulted,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_bool(self.enabled)
  writer.write_i32(self.count)
  writer.write_string(self.label)
  if self.samples.length() != 3 {
    return Err(
      @errors.RosError::invalid_argument(
        "generated ROS fixed array length does not match its declaration",
      ),
    )
  }
  writer.write_i32_array(self.samples)
  if self.history.length() > 3 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "generated ROS bounded sequence exceeds its bound",
      ),
    )
  }
  writer.write_i32_sequence(self.history)
  if self.zeros.length() != 2 {
    return Err(
      @errors.RosError::invalid_argument(
        "generated ROS fixed array length does not match its declaration",
      ),
    )
  }
  writer.write_i32_array(self.zeros)
  Ok(())
}

///|
pub fn Defaulted::read_cdr(
  reader : @cdr.Reader,
) -> Result[Defaulted, @errors.RosError] {
  let enabled = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let count = match reader.read_i32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let label = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let samples = match reader.read_i32_array(3) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let history_length = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if history_length < 0 || history_length > 3 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "generated ROS bounded sequence exceeds its bound",
      ),
    )
  }
  if history_length > reader.remaining() {
    return Err(
      @errors.RosError::invalid_data("generated ROS sequence is truncated"),
    )
  }
  let history : Array[Int32] = []
  for _ in 0..<history_length {
    history.push(
      match reader.read_i32() {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    )
  }
  let zeros = match reader.read_i32_array(2) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ enabled, count, label, samples, history, zeros, })
}

///|
pub fn Defaulted::to_cdr_bytes(
  self : Defaulted,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(
    52 +
    1 +
    4 +
    (5 + self.label.length() * 3) +
    12 +
    (4 + self.history.length() * 4) +
    8,
  )
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
pub fn Defaulted::from_cdr_bytes(
  input : Bytes,
) -> Result[Defaulted, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match Defaulted::read_cdr(reader) {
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
