///|
/// The matching remote endpoints for the six ROS 2 parameter services of
/// one node.
pub struct RosParameterEndpoints {
  priv get_request_subscription : @rtps.SedpEndpointData
  priv get_response_publication : @rtps.SedpEndpointData
  priv get_parameter_types_request_subscription : @rtps.SedpEndpointData
  priv get_parameter_types_response_publication : @rtps.SedpEndpointData
  priv set_request_subscription : @rtps.SedpEndpointData
  priv set_response_publication : @rtps.SedpEndpointData
  priv set_atomically_request_subscription : @rtps.SedpEndpointData
  priv set_atomically_response_publication : @rtps.SedpEndpointData
  priv list_request_subscription : @rtps.SedpEndpointData
  priv list_response_publication : @rtps.SedpEndpointData
  priv describe_request_subscription : @rtps.SedpEndpointData
  priv describe_response_publication : @rtps.SedpEndpointData
}

///|
/// Discover the endpoint pairs for the six parameter services from SEDP traffic.
pub async fn RosParameterEndpoints::discover(
  participant : RosParticipant,
  get_service : @ros_types.RosService,
  get_parameter_types_service : @ros_types.RosService,
  set_service : @ros_types.RosService,
  set_atomically_service : @ros_types.RosService,
  list_service : @ros_types.RosService,
  describe_service : @ros_types.RosService,
) -> Result[RosParameterEndpoints, String] {
  let mut get_request_subscription : @rtps.SedpEndpointData? = None
  let mut get_response_publication : @rtps.SedpEndpointData? = None
  let mut get_parameter_types_request_subscription : @rtps.SedpEndpointData? = None
  let mut get_parameter_types_response_publication : @rtps.SedpEndpointData? = None
  let mut set_request_subscription : @rtps.SedpEndpointData? = None
  let mut set_response_publication : @rtps.SedpEndpointData? = None
  let mut set_atomically_request_subscription : @rtps.SedpEndpointData? = None
  let mut set_atomically_response_publication : @rtps.SedpEndpointData? = None
  let mut list_request_subscription : @rtps.SedpEndpointData? = None
  let mut list_response_publication : @rtps.SedpEndpointData? = None
  let mut describe_request_subscription : @rtps.SedpEndpointData? = None
  let mut describe_response_publication : @rtps.SedpEndpointData? = None
  while get_request_subscription is None ||
        get_response_publication is None ||
        get_parameter_types_request_subscription is None ||
        get_parameter_types_response_publication is None ||
        set_request_subscription is None ||
        set_response_publication is None ||
        set_atomically_request_subscription is None ||
        set_atomically_response_publication is None ||
        list_request_subscription is None ||
        list_response_publication is None ||
        describe_request_subscription is None ||
        describe_response_publication is None {
    match participant.receive_discovery_once() {
      Ok((_, Publication(publication))) =>
        if publication.topic_name() == get_service.dds_response_name() &&
          publication.type_name() == get_service.dds_response_type_name() {
          get_response_publication = Some(publication)
        } else if publication.topic_name() ==
          get_parameter_types_service.dds_response_name() &&
          publication.type_name() ==
          get_parameter_types_service.dds_response_type_name() {
          get_parameter_types_response_publication = Some(publication)
        } else if publication.topic_name() == set_service.dds_response_name() &&
          publication.type_name() == set_service.dds_response_type_name() {
          set_response_publication = Some(publication)
        } else if publication.topic_name() ==
          set_atomically_service.dds_response_name() &&
          publication.type_name() ==
          set_atomically_service.dds_response_type_name() {
          set_atomically_response_publication = Some(publication)
        } else if publication.topic_name() == list_service.dds_response_name() &&
          publication.type_name() == list_service.dds_response_type_name() {
          list_response_publication = Some(publication)
        } else if publication.topic_name() ==
          describe_service.dds_response_name() &&
          publication.type_name() == describe_service.dds_response_type_name() {
          describe_response_publication = Some(publication)
        }
      Ok((_, Subscription(subscription))) =>
        if subscription.topic_name() == get_service.dds_request_name() &&
          subscription.type_name() == get_service.dds_request_type_name() {
          get_request_subscription = Some(subscription)
        } else if subscription.topic_name() ==
          get_parameter_types_service.dds_request_name() &&
          subscription.type_name() ==
          get_parameter_types_service.dds_request_type_name() {
          get_parameter_types_request_subscription = Some(subscription)
        } else if subscription.topic_name() == set_service.dds_request_name() &&
          subscription.type_name() == set_service.dds_request_type_name() {
          set_request_subscription = Some(subscription)
        } else if subscription.topic_name() ==
          set_atomically_service.dds_request_name() &&
          subscription.type_name() ==
          set_atomically_service.dds_request_type_name() {
          set_atomically_request_subscription = Some(subscription)
        } else if subscription.topic_name() == list_service.dds_request_name() &&
          subscription.type_name() == list_service.dds_request_type_name() {
          list_request_subscription = Some(subscription)
        } else if subscription.topic_name() ==
          describe_service.dds_request_name() &&
          subscription.type_name() == describe_service.dds_request_type_name() {
          describe_request_subscription = Some(subscription)
        }
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  match
    (
      get_request_subscription, get_response_publication, set_request_subscription,
      set_response_publication, list_request_subscription, list_response_publication,
      get_parameter_types_request_subscription, get_parameter_types_response_publication,
      set_atomically_request_subscription, set_atomically_response_publication, describe_request_subscription,
      describe_response_publication,
    ) {
    (
      Some(get_request_subscription),
      Some(get_response_publication),
      Some(set_request_subscription),
      Some(set_response_publication),
      Some(list_request_subscription),
      Some(list_response_publication),
      Some(get_parameter_types_request_subscription),
      Some(get_parameter_types_response_publication),
      Some(set_atomically_request_subscription),
      Some(set_atomically_response_publication),
      Some(describe_request_subscription),
      Some(describe_response_publication),
    ) =>
      Ok({
        get_request_subscription,
        get_response_publication,
        get_parameter_types_request_subscription,
        get_parameter_types_response_publication,
        set_request_subscription,
        set_response_publication,
        set_atomically_request_subscription,
        set_atomically_response_publication,
        list_request_subscription,
        list_response_publication,
        describe_request_subscription,
        describe_response_publication,
      })
    _ => Err("discovery ended without matching ROS parameter services")
  }
}

///|
/// Set one integer parameter with the set_parameters service.
pub async fn RosParameterClient::set_integer_parameter(
  self : RosParameterClient,
  name : String,
  value : Int64,
) -> Result[Bool, String] {
  let writer = @cdr.Writer::new()
  writer.write_u32(1U)
  write_integer_parameter(writer, name, value)
  let identity = match self.set_client.request(writer.to_bytes()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (payload, _) = match self.set_client.receive_response(identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result_count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if result_count != 1 {
    return Err("SetParameters returned an unexpected number of results")
  }
  let successful = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match reader.read_string() {
    Ok(_) => Ok(successful)
    Err(message) => Err(message)
  }
}

///|
/// Set one integer parameter with the set_parameters_atomically service.
pub async fn RosParameterClient::set_integer_parameter_atomically(
  self : RosParameterClient,
  name : String,
  value : Int64,
) -> Result[(Bool, String), String] {
  let writer = @cdr.Writer::new()
  writer.write_u32(1U)
  write_integer_parameter(writer, name, value)
  let identity = match self.set_atomically_client.request(writer.to_bytes()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (payload, _) = match
    self.set_atomically_client.receive_response(identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let successful = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match reader.read_string() {
    Ok(reason) => Ok((successful, reason))
    Err(message) => Err(message)
  }
}

///|
fn write_integer_parameter(
  writer : @cdr.Writer,
  name : String,
  value : Int64,
) -> Unit {
  writer.write_string(name)
  writer.write_u8(2)
  writer.write_bool(false)
  writer.write_i64(value)
  writer.write_f64(0.0)
  writer.write_string("")
  writer.write_u32(0U)
  writer.write_u32(0U)
  writer.write_u32(0U)
  writer.write_u32(0U)
  writer.write_u32(0U)
}

///|
/// Get one integer parameter with the get_parameters service.
pub async fn RosParameterClient::get_integer_parameter(
  self : RosParameterClient,
  name : String,
) -> Result[Int64, String] {
  let writer = @cdr.Writer::new()
  writer.write_u32(1U)
  writer.write_string(name)
  let identity = match self.get_client.request(writer.to_bytes()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (payload, _) = match self.get_client.receive_response(identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value_count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if value_count != 1 {
    return Err("GetParameters returned an unexpected number of values")
  }
  let parameter_type = match reader.read_u8() {
    Ok(value) => value.to_int()
    Err(message) => return Err(message)
  }
  if reader.read_bool() is Err(message) {
    return Err(message)
  }
  let parameter_value = match reader.read_i64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if parameter_type != 2 {
    return Err("GetParameters returned a non-integer parameter")
  }
  Ok(parameter_value)
}

///|
/// Get one parameter's rcl_interfaces type id with the get_parameter_types service.
pub async fn RosParameterClient::get_parameter_type(
  self : RosParameterClient,
  name : String,
) -> Result[Int32, String] {
  let writer = @cdr.Writer::new()
  writer.write_u32(1U)
  writer.write_string(name)
  let identity = match
    self.get_parameter_types_client.request(writer.to_bytes()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (payload, _) = match
    self.get_parameter_types_client.receive_response(identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let type_count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if type_count != 1 {
    return Err("GetParameterTypes returned an unexpected number of types")
  }
  match reader.read_u8() {
    Ok(value) => Ok(value.to_int())
    Err(message) => Err(message)
  }
}

///|
/// Check whether the list_parameters service includes the given name.
pub async fn RosParameterClient::parameter_name_is_listed(
  self : RosParameterClient,
  expected_name : String,
) -> Result[Bool, String] {
  let writer = @cdr.Writer::new()
  writer.write_u32(0U)
  writer.write_u64(0UL)
  let identity = match self.list_client.request(writer.to_bytes()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (payload, _) = match self.list_client.receive_response(identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let name_count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if name_count < 0 || name_count > reader.remaining() / 4 {
    return Err("invalid ListParameters names sequence length")
  }
  let mut found = false
  for _ in 0..<name_count {
    let name = match reader.read_string() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if name == expected_name {
      found = true
    }
  }
  let prefix_count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if prefix_count < 0 || prefix_count > reader.remaining() / 4 {
    return Err("invalid ListParameters prefixes sequence length")
  }
  for _ in 0..<prefix_count {
    if reader.read_string() is Err(message) {
      return Err(message)
    }
  }
  Ok(found)
}

///|
/// Check whether describe_parameters returns the expected integer descriptor.
pub async fn RosParameterClient::describes_integer_parameter(
  self : RosParameterClient,
  expected_name : String,
) -> Result[Bool, String] {
  let writer = @cdr.Writer::new()
  writer.write_u32(1U)
  writer.write_string(expected_name)
  let identity = match self.describe_client.request(writer.to_bytes()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (payload, _) = match self.describe_client.receive_response(identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let descriptor_count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if descriptor_count != 1 {
    return Err(
      "DescribeParameters returned an unexpected number of descriptors",
    )
  }
  let name = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let parameter_type = match reader.read_u8() {
    Ok(value) => value.to_int()
    Err(message) => return Err(message)
  }
  let description = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let constraints = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let read_only = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let dynamic_typing = match reader.read_bool() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let floating_range_count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  let integer_range_count = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  Ok(
    name == expected_name &&
    parameter_type == 2 &&
    description == "" &&
    constraints == "" &&
    !read_only &&
    !dynamic_typing &&
    floating_range_count == 0 &&
    integer_range_count == 0,
  )
}

///|
/// A ROS 2 parameter client composed from the six `rcl_interfaces`
/// parameter service clients of one node.
///
/// The operations work on raw `rcl_interfaces` CDR payloads, like
/// `RosActionClient`: integer parameters are covered directly, other
/// parameter value types are not yet exposed.
pub struct RosParameterClient {
  priv get_client : RosServiceClient
  priv get_parameter_types_client : RosServiceClient
  priv set_client : RosServiceClient
  priv set_atomically_client : RosServiceClient
  priv list_client : RosServiceClient
  priv describe_client : RosServiceClient
}

///|
fn parameter_service_prefix(
  ros_name : String,
  expected_suffix : String,
) -> Result[String, String] {
  let parts = ros_name.split("/").collect()
  if parts.length() < 2 || parts[parts.length() - 1] != expected_suffix {
    return Err(
      "expected a parameter service ending in /" +
      expected_suffix +
      ", got " +
      ros_name,
    )
  }
  Ok(parts[:parts.length() - 1].join("/"))
}

///|
/// Combine the six parameter service clients of one ROS 2 node.
///
/// All clients must belong to the same node (the service names differ only
/// in the final `/get_parameters`-style suffix) and use the same socket
/// mode.
pub fn RosParameterClient::new(
  get_client : RosServiceClient,
  get_parameter_types_client : RosServiceClient,
  set_client : RosServiceClient,
  set_atomically_client : RosServiceClient,
  list_client : RosServiceClient,
  describe_client : RosServiceClient,
) -> Result[RosParameterClient, String] {
  let prefix = match
    parameter_service_prefix(get_client.service().ros_name(), "get_parameters") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let others = [
    (get_parameter_types_client, "get_parameter_types"),
    (set_client, "set_parameters"),
    (set_atomically_client, "set_parameters_atomically"),
    (list_client, "list_parameters"),
    (describe_client, "describe_parameters"),
  ]
  for (client, suffix) in others {
    let other_prefix = match
      parameter_service_prefix(client.service().ros_name(), suffix) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if other_prefix != prefix {
      return Err("the parameter service clients belong to different nodes")
    }
    if client.uses_shared_socket() != get_client.uses_shared_socket() {
      return Err("the parameter service clients must use the same socket mode")
    }
  }
  Ok({
    get_client,
    get_parameter_types_client,
    set_client,
    set_atomically_client,
    list_client,
    describe_client,
  })
}

///|
/// Close the parameter service clients.
///
/// With a shared socket all clients own the same user socket, so it is
/// closed once.
pub fn RosParameterClient::close(self : RosParameterClient) -> Unit {
  if self.get_client.uses_shared_socket() {
    self.get_client.close()
  } else {
    self.get_client.close()
    self.get_parameter_types_client.close()
    self.set_client.close()
    self.set_atomically_client.close()
    self.list_client.close()
    self.describe_client.close()
  }
}

///|
/// Return the get_parameters request subscription.
pub fn RosParameterEndpoints::get_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.get_request_subscription
}

///|
/// Return the get_parameters response publication.
pub fn RosParameterEndpoints::get_response_publication(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.get_response_publication
}

///|
/// Return the get_parameter_types request subscription.
pub fn RosParameterEndpoints::get_parameter_types_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.get_parameter_types_request_subscription
}

///|
/// Return the get_parameter_types response publication.
pub fn RosParameterEndpoints::get_parameter_types_response_publication(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.get_parameter_types_response_publication
}

///|
/// Return the set_parameters request subscription.
pub fn RosParameterEndpoints::set_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.set_request_subscription
}

///|
/// Return the set_parameters response publication.
pub fn RosParameterEndpoints::set_response_publication(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.set_response_publication
}

///|
/// Return the set_parameters_atomically request subscription.
pub fn RosParameterEndpoints::set_atomically_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.set_atomically_request_subscription
}

///|
/// Return the set_parameters_atomically response publication.
pub fn RosParameterEndpoints::set_atomically_response_publication(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.set_atomically_response_publication
}

///|
/// Return the list_parameters request subscription.
pub fn RosParameterEndpoints::list_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.list_request_subscription
}

///|
/// Return the list_parameters response publication.
pub fn RosParameterEndpoints::list_response_publication(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.list_response_publication
}

///|
/// Return the describe_parameters request subscription.
pub fn RosParameterEndpoints::describe_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.describe_request_subscription
}

///|
/// Return the describe_parameters response publication.
pub fn RosParameterEndpoints::describe_response_publication(
  self : RosParameterEndpoints,
) -> @rtps.SedpEndpointData {
  self.describe_response_publication
}
