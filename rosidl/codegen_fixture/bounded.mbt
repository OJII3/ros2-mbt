///|
/// Generated from demo/msg/Bounded.msg
#derive(Eq, Debug)
pub struct Bounded {
  values : Array[Int32]
}

///|
pub extend Bounded with Eq::{not_equal, equal}

///|
pub extend Bounded with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Type hash for `demo/msg/Bounded`.
pub const Bounded_TYPE_HASH : String = "RIHS01_69505d1f37dd3187aa9337a7c6103be470f44c1341711181175e5e5e6bb951f5"

///|
/// Return the ROS message identity and CDR codecs for this type.
pub fn Bounded::type_support() -> @endpoints.RosMessageType[Bounded] {
  @endpoints.RosMessageType::new(
    "demo",
    "msg",
    "Bounded",
    Bounded_TYPE_HASH,
    Bounded::to_cdr_bytes,
    Bounded::from_cdr_bytes,
    write_cdr=Bounded::write_cdr,
    read_cdr=Bounded::read_cdr,
  )
}

///|
/// Create a bounded integer sequence message.
pub fn Bounded::new(values : Array[Int32]) -> Bounded {
  { values: values.copy(), }
}

///|
/// Return the bounded integer sequence.
pub fn Bounded::values(self : Bounded) -> Array[Int32] {
  self.values.copy()
}

///|
/// Serialize the bounded message as ROS 2 CDR.
pub fn Bounded::write_cdr(
  self : Bounded,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.values.length() > 3 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "generated ROS bounded sequence exceeds its bound",
      ),
    )
  }
  writer.write_u32(self.values.length().reinterpret_as_uint())
  for value in self.values {
    writer.write_i32(value)
  }
  Ok(())
}

///|
/// Parse a bounded message from ROS 2 CDR.
pub fn Bounded::read_cdr(
  reader : @cdr.Reader,
) -> Result[Bounded, @errors.RosError] {
  let values_length = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if values_length < 0 || values_length > 3 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "generated ROS bounded sequence exceeds its bound",
      ),
    )
  }
  if values_length > reader.remaining() {
    return Err(
      @errors.RosError::invalid_data("generated ROS sequence is truncated"),
    )
  }
  let values : Array[Int32] = []
  for _ in 0..<values_length {
    values.push(
      match reader.read_i32() {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    )
  }
  Ok(Bounded::new(values))
}

///|
/// Serialize the bounded message as CDR bytes.
pub fn Bounded::to_cdr_bytes(self : Bounded) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::new()
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a bounded message from CDR bytes.
pub fn Bounded::from_cdr_bytes(
  input : Bytes,
) -> Result[Bounded, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match Bounded::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if reader.remaining() != 0 {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after generated ROS message",
      ),
    )
  }
  Ok(value)
}
