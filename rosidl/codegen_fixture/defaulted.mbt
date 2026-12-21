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
/// Type hash for `demo/msg/Defaulted`.
pub const Defaulted_TYPE_HASH : String = "RIHS01_8c05e4b03f35bfc30cddde6bcdae4947d3693b5a2a5ffcb8ae62608c7bb76565"

///|
/// Return the ROS message identity and CDR codecs for this type.
pub fn Defaulted::type_support() -> Result[
  @message_type.RosMessageType[Defaulted],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "demo",
    "msg",
    "Defaulted",
    Defaulted_TYPE_HASH,
    Defaulted::to_cdr_bytes,
    Defaulted::from_cdr_bytes,
    Defaulted::write_cdr,
    Defaulted::read_cdr,
  )
}

///|
/// Create a message with the defaulted fields.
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
/// Create the message using its declared default values.
pub fn Defaulted::default() -> Defaulted {
  let enabled : Bool = true
  let count : Int32 = 42
  let label : String = "hello world"
  let samples : Array[Int32] = [1, 2, 3]
  let history : Array[Int32] = []
  let zeros : Array[Int32] = Array::make(2, 0)
  { enabled, count, label, samples, history, zeros, }
}

///|
/// Return whether the message is enabled.
pub fn Defaulted::enabled(self : Defaulted) -> Bool {
  self.enabled
}

///|
/// Return the message count.
pub fn Defaulted::count(self : Defaulted) -> Int32 {
  self.count
}

///|
/// Return the message label.
pub fn Defaulted::label(self : Defaulted) -> String {
  self.label
}

///|
/// Return the message samples.
pub fn Defaulted::samples(self : Defaulted) -> Array[Int32] {
  self.samples.copy()
}

///|
/// Return the message history.
pub fn Defaulted::history(self : Defaulted) -> Array[Int32] {
  self.history.copy()
}

///|
/// Return the message zero values.
pub fn Defaulted::zeros(self : Defaulted) -> Array[Int32] {
  self.zeros.copy()
}

///|
/// Serialize the defaulted message as ROS 2 CDR.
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
  for value in self.samples {
    writer.write_i32(value)
  }
  if self.history.length() > 3 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "generated ROS bounded sequence exceeds its bound",
      ),
    )
  }
  writer.write_u32(self.history.length().reinterpret_as_uint())
  for value in self.history {
    writer.write_i32(value)
  }
  if self.zeros.length() != 2 {
    return Err(
      @errors.RosError::invalid_argument(
        "generated ROS fixed array length does not match its declaration",
      ),
    )
  }
  for value in self.zeros {
    writer.write_i32(value)
  }
  Ok(())
}

///|
/// Parse the defaulted message from ROS 2 CDR.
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
  let samples : Array[Int32] = []
  for _ in 0..<3 {
    samples.push(
      match reader.read_i32() {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    )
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
  if history_length > reader.remaining() / 4 {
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
  let zeros : Array[Int32] = []
  for _ in 0..<2 {
    zeros.push(
      match reader.read_i32() {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    )
  }
  Ok({ enabled, count, label, samples, history, zeros, })
}

///|
/// Serialize the defaulted message as CDR bytes.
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
/// Parse the defaulted message from CDR bytes.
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
