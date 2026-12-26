///|
fn ros_parameter_encode_names_request(names : Array[String]) -> Bytes {
  let writer = @cdr.Writer::new()
  ros_parameter_write_names(writer, names)
  writer.to_bytes()
}

///|
fn ros_parameter_write_names(
  writer : @cdr.Writer,
  names : Array[String],
) -> Unit {
  writer.write_u32(names.length().reinterpret_as_uint())
  for name in names {
    writer.write_string(name)
  }
}

///|
fn ros_parameter_encode_parameters_request(
  parameters : Array[(String, @rcl_interfaces.RosParameterValue)],
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::new()
  writer.write_u32(parameters.length().reinterpret_as_uint())
  for parameter in parameters {
    let (name, value) = parameter
    writer.write_string(name)
    if value.write_cdr(writer) is Err(message) {
      return Err(message)
    }
  }
  Ok(writer.to_bytes())
}

///|
fn ros_parameter_encode_list_request(
  prefixes : Array[String],
  depth : UInt64,
) -> Bytes {
  let writer = @cdr.Writer::new()
  ros_parameter_write_names(writer, prefixes)
  writer.write_u64(depth)
  writer.to_bytes()
}

///|
async fn ros_parameter_call(
  participant : @runtime.DdsParticipant,
  client : @runtime.ClientHandle,
  payload : Bytes,
  timeout_ms : Int32,
) -> Result[Bytes, @errors.RosError] {
  let deadline = @async.now() + timeout_ms.to_int64()
  match
    ros_wait_for_client_ready_until(
      participant, client, deadline, timeout_ms, "the ROS parameter request",
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let token = match client.request_until(payload, deadline) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response = match
    ros_receive_response_until(
      client, token, deadline, timeout_ms, "the ROS parameter request",
    ) {
    Ok(value) => value
    Err(message) => {
      ignore(client.cancel_request(token))
      return Err(message)
    }
  }
  Ok(response)
}

///|
fn ros_parameter_response_reader(
  payload : Bytes,
) -> Result[@cdr.Reader, @errors.RosError] {
  @cdr.Reader::from_bytes(payload)
}

///|
fn ros_parameter_finish_response(
  reader : @cdr.Reader,
  service_name : String,
) -> Result[Unit, @errors.RosError] {
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after " + service_name + " response",
      ),
    )
  }
  Ok(())
}

///|
fn ros_parameter_read_response_count(
  reader : @cdr.Reader,
  label : String,
) -> Result[Int32, @errors.RosError] {
  let count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if count < 0 || count > reader.remaining() {
    return Err(
      @errors.RosError::invalid_data("invalid " + label + " sequence length"),
    )
  }
  Ok(count)
}

///|
fn ros_parameter_decode_get_parameters_response(
  payload : Bytes,
  expected_count : Int32,
) -> Result[Array[@rcl_interfaces.RosParameterValue], @errors.RosError] {
  let reader = match ros_parameter_response_reader(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let count = match
    ros_parameter_read_response_count(reader, "GetParameters values") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if count != expected_count {
    return Err(
      @errors.RosError::invalid_data(
        "GetParameters returned an unexpected number of values",
      ),
    )
  }
  let values : Array[@rcl_interfaces.RosParameterValue] = []
  for _ in 0..<count {
    let value = match @rcl_interfaces.RosParameterValue::read_cdr(reader) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    values.push(value)
  }
  match ros_parameter_finish_response(reader, "GetParameters") {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(values)
}

///|
fn ros_parameter_decode_set_parameters_response(
  payload : Bytes,
  expected_count : Int32,
) -> Result[Array[@rcl_interfaces.RosParameterSetResult], @errors.RosError] {
  let reader = match ros_parameter_response_reader(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let count = match
    ros_parameter_read_response_count(reader, "SetParameters results") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if count != expected_count {
    return Err(
      @errors.RosError::invalid_data(
        "SetParameters returned an unexpected number of results",
      ),
    )
  }
  let results : Array[@rcl_interfaces.RosParameterSetResult] = []
  for _ in 0..<count {
    let result = match @rcl_interfaces.RosParameterSetResult::read_cdr(reader) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    results.push(result)
  }
  match ros_parameter_finish_response(reader, "SetParameters") {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(results)
}

///|
fn ros_parameter_decode_set_parameters_atomically_response(
  payload : Bytes,
) -> Result[@rcl_interfaces.RosParameterSetResult, @errors.RosError] {
  let reader = match ros_parameter_response_reader(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result = match @rcl_interfaces.RosParameterSetResult::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match ros_parameter_finish_response(reader, "SetParametersAtomically") {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(result)
}

///|
fn ros_parameter_decode_get_parameter_types_response(
  payload : Bytes,
  expected_count : Int32,
) -> Result[Array[Int32], @errors.RosError] {
  let reader = match ros_parameter_response_reader(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let count = match
    ros_parameter_read_response_count(reader, "GetParameterTypes types") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if count != expected_count {
    return Err(
      @errors.RosError::invalid_data(
        "GetParameterTypes returned an unexpected number of types",
      ),
    )
  }
  let types : Array[Int32] = []
  for _ in 0..<count {
    let type_id = match reader.read_u8() {
      Ok(value) => value.to_int()
      Err(message) => return Err(message)
    }
    if !(type_id >= @rcl_interfaces.ROS_PARAMETER_TYPE_NOT_SET &&
      type_id <= @rcl_interfaces.ROS_PARAMETER_TYPE_STRING_ARRAY) {
      return Err(
        @errors.RosError::invalid_data(
          "unknown ROS parameter type id: " + type_id.to_string(),
        ),
      )
    }
    types.push(type_id)
  }
  match ros_parameter_finish_response(reader, "GetParameterTypes") {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(types)
}

///|
fn ros_parameter_decode_list_parameters_response(
  payload : Bytes,
) -> Result[@rcl_interfaces.RosParameterListResult, @errors.RosError] {
  let reader = match ros_parameter_response_reader(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result = match @rcl_interfaces.RosParameterListResult::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match ros_parameter_finish_response(reader, "ListParameters") {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(result)
}

///|
fn ros_parameter_decode_describe_parameters_response(
  payload : Bytes,
  expected_count : Int32,
) -> Result[Array[@rcl_interfaces.RosParameterDescriptor], @errors.RosError] {
  let reader = match ros_parameter_response_reader(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let count = match
    ros_parameter_read_response_count(reader, "DescribeParameters descriptors") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if count != expected_count {
    return Err(
      @errors.RosError::invalid_data(
        "DescribeParameters returned an unexpected number of descriptors",
      ),
    )
  }
  let descriptors : Array[@rcl_interfaces.RosParameterDescriptor] = []
  for _ in 0..<count {
    let descriptor = match
      @rcl_interfaces.RosParameterDescriptor::read_cdr(reader) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    descriptors.push(descriptor)
  }
  match ros_parameter_finish_response(reader, "DescribeParameters") {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(descriptors)
}

///|
/// Get typed values for a list of parameters with the get_parameters service.
pub async fn RosParameterClient::get_parameters(
  self : RosParameterClient,
  names : Array[String],
) -> Result[Array[@rcl_interfaces.RosParameterValue], @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let request = ros_parameter_encode_names_request(names)
  let response = match
    ros_parameter_call(
      self.participant,
      self.get_client,
      request,
      self.timeout_ms,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ros_parameter_decode_get_parameters_response(response, names.length())
}

///|
/// Get one typed parameter value with the get_parameters service.
pub async fn RosParameterClient::get_parameter(
  self : RosParameterClient,
  name : String,
) -> Result[@rcl_interfaces.RosParameterValue, @errors.RosError] {
  let values = match self.get_parameters([name]) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if values.length() != 1 {
    return Err(
      @errors.RosError::invalid_data(
        "GetParameters returned an unexpected number of values",
      ),
    )
  }
  Ok(values[0])
}

///|
/// Set typed parameters with the set_parameters service.
pub async fn RosParameterClient::set_parameters(
  self : RosParameterClient,
  parameters : Array[(String, @rcl_interfaces.RosParameterValue)],
) -> Result[Array[@rcl_interfaces.RosParameterSetResult], @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let request = match ros_parameter_encode_parameters_request(parameters) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response = match
    ros_parameter_call(
      self.participant,
      self.set_client,
      request,
      self.timeout_ms,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ros_parameter_decode_set_parameters_response(response, parameters.length())
}

///|
/// Set one typed parameter with the set_parameters service.
pub async fn RosParameterClient::set_parameter(
  self : RosParameterClient,
  name : String,
  value : @rcl_interfaces.RosParameterValue,
) -> Result[@rcl_interfaces.RosParameterSetResult, @errors.RosError] {
  let results = match self.set_parameters([(name, value)]) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if results.length() != 1 {
    return Err(
      @errors.RosError::invalid_data(
        "SetParameters returned an unexpected number of results",
      ),
    )
  }
  Ok(results[0])
}

///|
/// Set typed parameters atomically with the set_parameters_atomically service.
pub async fn RosParameterClient::set_parameters_atomically(
  self : RosParameterClient,
  parameters : Array[(String, @rcl_interfaces.RosParameterValue)],
) -> Result[@rcl_interfaces.RosParameterSetResult, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let request = match ros_parameter_encode_parameters_request(parameters) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response = match
    ros_parameter_call(
      self.participant,
      self.set_atomically_client,
      request,
      self.timeout_ms,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ros_parameter_decode_set_parameters_atomically_response(response)
}

///|
/// Set one typed parameter with the set_parameters_atomically service.
pub async fn RosParameterClient::set_parameter_atomically(
  self : RosParameterClient,
  name : String,
  value : @rcl_interfaces.RosParameterValue,
) -> Result[@rcl_interfaces.RosParameterSetResult, @errors.RosError] {
  self.set_parameters_atomically([(name, value)])
}

///|
/// Set one integer parameter with the set_parameters service.
pub async fn RosParameterClient::set_integer_parameter(
  self : RosParameterClient,
  name : String,
  value : Int64,
) -> Result[Bool, @errors.RosError] {
  let result = match self.set_parameter(name, IntegerValue(value)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(result.successful())
}

///|
/// Set one integer parameter with the set_parameters_atomically service.
pub async fn RosParameterClient::set_integer_parameter_atomically(
  self : RosParameterClient,
  name : String,
  value : Int64,
) -> Result[(Bool, String), @errors.RosError] {
  let result = match self.set_parameter_atomically(name, IntegerValue(value)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((result.successful(), result.reason()))
}

///|
/// Get one integer parameter with the get_parameters service.
pub async fn RosParameterClient::get_integer_parameter(
  self : RosParameterClient,
  name : String,
) -> Result[Int64, @errors.RosError] {
  let value = match self.get_parameter(name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match value {
    IntegerValue(integer) => Ok(integer)
    _ =>
      Err(
        @errors.RosError::invalid_data(
          "GetParameters returned a non-integer parameter",
        ),
      )
  }
}

///|
/// Get parameter type ids with the get_parameter_types service.
pub async fn RosParameterClient::get_parameter_types(
  self : RosParameterClient,
  names : Array[String],
) -> Result[Array[Int32], @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let request = ros_parameter_encode_names_request(names)
  let response = match
    ros_parameter_call(
      self.participant,
      self.get_parameter_types_client,
      request,
      self.timeout_ms,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ros_parameter_decode_get_parameter_types_response(response, names.length())
}

///|
/// Get one parameter's rcl_interfaces type id with the get_parameter_types service.
pub async fn RosParameterClient::get_parameter_type(
  self : RosParameterClient,
  name : String,
) -> Result[Int32, @errors.RosError] {
  let types = match self.get_parameter_types([name]) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if types.length() != 1 {
    return Err(
      @errors.RosError::invalid_data(
        "GetParameterTypes returned an unexpected number of types",
      ),
    )
  }
  Ok(types[0])
}

///|
/// List parameter names and prefixes with the list_parameters service.
pub async fn RosParameterClient::list_parameters(
  self : RosParameterClient,
  prefixes : Array[String],
  depth~ : UInt64 = 0UL,
) -> Result[@rcl_interfaces.RosParameterListResult, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let request = ros_parameter_encode_list_request(prefixes, depth)
  let response = match
    ros_parameter_call(
      self.participant,
      self.list_client,
      request,
      self.timeout_ms,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ros_parameter_decode_list_parameters_response(response)
}

///|
/// Check whether the list_parameters service includes the given name.
pub async fn RosParameterClient::parameter_name_is_listed(
  self : RosParameterClient,
  expected_name : String,
) -> Result[Bool, @errors.RosError] {
  let result = match self.list_parameters([]) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for name in result.names() {
    if name == expected_name {
      return Ok(true)
    }
  }
  Ok(false)
}

///|
/// Describe parameters with the describe_parameters service.
pub async fn RosParameterClient::describe_parameters(
  self : RosParameterClient,
  names : Array[String],
) -> Result[Array[@rcl_interfaces.RosParameterDescriptor], @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let request = ros_parameter_encode_names_request(names)
  let response = match
    ros_parameter_call(
      self.participant,
      self.describe_client,
      request,
      self.timeout_ms,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ros_parameter_decode_describe_parameters_response(response, names.length())
}

///|
/// Describe one parameter with the describe_parameters service.
pub async fn RosParameterClient::describe_parameter(
  self : RosParameterClient,
  name : String,
) -> Result[@rcl_interfaces.RosParameterDescriptor, @errors.RosError] {
  let descriptors = match self.describe_parameters([name]) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if descriptors.length() != 1 {
    return Err(
      @errors.RosError::invalid_data(
        "DescribeParameters returned an unexpected number of descriptors",
      ),
    )
  }
  Ok(descriptors[0])
}

///|
/// Check whether describe_parameters returns the expected integer descriptor.
pub async fn RosParameterClient::describes_integer_parameter(
  self : RosParameterClient,
  expected_name : String,
) -> Result[Bool, @errors.RosError] {
  let descriptor = match self.describe_parameter(expected_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(
    descriptor.name() == expected_name &&
    descriptor.parameter_type() == @rcl_interfaces.ROS_PARAMETER_TYPE_INTEGER &&
    descriptor.description() == "" &&
    descriptor.additional_constraints() == "" &&
    !descriptor.read_only() &&
    !descriptor.dynamic_typing() &&
    descriptor.floating_point_range() is None &&
    descriptor.integer_range() is None,
  )
}
