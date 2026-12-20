///|
/// Public interface for this example message helper.
pub struct AddTwoIntsRequest {
  priv a : Int64
  priv b : Int64
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsRequest::new(a : Int64, b : Int64) -> AddTwoIntsRequest {
  { a, b, }
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsRequest::a(self : AddTwoIntsRequest) -> Int64 {
  self.a
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsRequest::b(self : AddTwoIntsRequest) -> Int64 {
  self.b
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsRequest::write_cdr(
  self : AddTwoIntsRequest,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_i64(self.a)
  writer.write_i64(self.b)
  Ok(())
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsRequest::read_cdr(
  reader : @cdr.Reader,
) -> Result[AddTwoIntsRequest, @errors.RosError] {
  let a = match reader.read_i64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let b = match reader.read_i64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(AddTwoIntsRequest::new(a, b))
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsRequest::to_cdr_bytes(
  self : AddTwoIntsRequest,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::new()
  match self.write_cdr(writer) {
    Ok(_) => Ok(writer.to_bytes())
    Err(message) => Err(message)
  }
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsRequest::from_cdr_bytes(
  input : Bytes,
) -> Result[AddTwoIntsRequest, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message = match AddTwoIntsRequest::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after example_interfaces/srv/AddTwoInts_Request",
      ),
    )
  }
  Ok(message)
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsRequest::type_support() -> Result[
  @ros.RosMessageType[AddTwoIntsRequest],
  @errors.RosError,
] {
  @ros.RosMessageType::from_parts(
    "example_interfaces",
    "srv",
    "AddTwoInts_Request",
    "RIHS01_000c5fd92d6b2e1a05949348f584d6d652adea1e92d691792011ac2273508302",
    AddTwoIntsRequest::to_cdr_bytes,
    AddTwoIntsRequest::from_cdr_bytes,
    AddTwoIntsRequest::write_cdr,
    AddTwoIntsRequest::read_cdr,
  )
}

///|
/// Public interface for this example message helper.
pub struct AddTwoIntsResponse {
  priv sum : Int64
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsResponse::new(sum : Int64) -> AddTwoIntsResponse {
  { sum, }
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsResponse::sum(self : AddTwoIntsResponse) -> Int64 {
  self.sum
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsResponse::write_cdr(
  self : AddTwoIntsResponse,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_i64(self.sum)
  Ok(())
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsResponse::read_cdr(
  reader : @cdr.Reader,
) -> Result[AddTwoIntsResponse, @errors.RosError] {
  let sum = match reader.read_i64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(AddTwoIntsResponse::new(sum))
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsResponse::to_cdr_bytes(
  self : AddTwoIntsResponse,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::new()
  match self.write_cdr(writer) {
    Ok(_) => Ok(writer.to_bytes())
    Err(message) => Err(message)
  }
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsResponse::from_cdr_bytes(
  input : Bytes,
) -> Result[AddTwoIntsResponse, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message = match AddTwoIntsResponse::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after example_interfaces/srv/AddTwoInts_Response",
      ),
    )
  }
  Ok(message)
}

///|
/// Public interface for this example message helper.
pub fn AddTwoIntsResponse::type_support() -> Result[
  @ros.RosMessageType[AddTwoIntsResponse],
  @errors.RosError,
] {
  @ros.RosMessageType::from_parts(
    "example_interfaces",
    "srv",
    "AddTwoInts_Response",
    "RIHS01_de5c030d4af33cba2749310b249737b631594703f9300495f48bffb2b44dcc2f",
    AddTwoIntsResponse::to_cdr_bytes,
    AddTwoIntsResponse::from_cdr_bytes,
    AddTwoIntsResponse::write_cdr,
    AddTwoIntsResponse::read_cdr,
  )
}

///|
/// Public interface for this example message helper.
pub fn add_two_ints_service_type() -> Result[
  @ros.RosServiceType[AddTwoIntsRequest, AddTwoIntsResponse],
  @errors.RosError,
] {
  let request_type = match AddTwoIntsRequest::type_support() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_type = match AddTwoIntsResponse::type_support() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  @ros.RosServiceType::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts", request_type, response_type,
  )
}
