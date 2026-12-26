///|
pub const STD_MSGS_STRING_TYPE_HASH : String = "RIHS01_df668c740482bbd48fb39d76a70dfd4bd59db1288021743503259e948f6b1a18"

///|
pub struct StringMessage {
  data : String
}

///|
pub fn StringMessage::new(data : String) -> StringMessage {
  { data, }
}

///|
pub fn StringMessage::data(self : StringMessage) -> String {
  self.data
}

///|
pub fn StringMessage::write_cdr(
  self : StringMessage,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_string(self.data)
  Ok(())
}

///|
pub fn StringMessage::read_cdr(
  reader : @cdr.Reader,
) -> Result[StringMessage, @errors.RosError] {
  let data = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(StringMessage::new(data))
}

///|
pub fn StringMessage::to_cdr_bytes(
  self : StringMessage,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(12 + (5 + self.data.length() * 3))
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
pub fn StringMessage::from_cdr_bytes(
  input : Bytes,
) -> Result[StringMessage, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match StringMessage::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after std_msgs/msg/String"),
    )
  }
  Ok(value)
}
