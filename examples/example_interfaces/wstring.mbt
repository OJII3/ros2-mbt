///|
/// Public interface for this example message helper.
pub struct WStringMessage {
  priv data : String
}

///|
/// Public interface for this example message helper.
pub fn WStringMessage::new(data : String) -> WStringMessage {
  { data, }
}

///|
/// Public interface for this example message helper.
pub fn WStringMessage::data(self : WStringMessage) -> String {
  self.data
}

///|
/// Public interface for this example message helper.
pub fn WStringMessage::write_cdr(
  self : WStringMessage,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_wstring(self.data)
}

///|
/// Public interface for this example message helper.
pub fn WStringMessage::read_cdr(
  reader : @cdr.Reader,
) -> Result[WStringMessage, @errors.RosError] {
  let data = match reader.read_wstring() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(WStringMessage::new(data))
}

///|
/// Public interface for this example message helper.
pub fn WStringMessage::to_cdr_bytes(
  self : WStringMessage,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::new()
  match self.write_cdr(writer) {
    Ok(_) => Ok(writer.to_bytes())
    Err(message) => Err(message)
  }
}

///|
/// Public interface for this example message helper.
pub fn WStringMessage::from_cdr_bytes(
  input : Bytes,
) -> Result[WStringMessage, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message = match WStringMessage::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after example_interfaces/msg/WString",
      ),
    )
  }
  Ok(message)
}

///|
/// Public interface for this example message helper.
pub fn WStringMessage::type_support() -> Result[
  @ros.RosMessageType[WStringMessage],
  @errors.RosError,
] {
  @ros.RosMessageType::from_parts(
    "example_interfaces",
    "msg",
    "WString",
    "RIHS01_32033e06d9dfe5468c5d6e1dc8b7a23c8910bad071cfd4e151a951d580e68dd8",
    WStringMessage::to_cdr_bytes,
    WStringMessage::from_cdr_bytes,
    WStringMessage::write_cdr,
    WStringMessage::read_cdr,
  )
}
