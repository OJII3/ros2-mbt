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
/// Build the parameter endpoint set from a current discovery graph snapshot.
fn RosParameterEndpoints::from_graph(
  graph : @discovery.DiscoveryGraph,
  get_service : @ros_types.RosService,
  get_parameter_types_service : @ros_types.RosService,
  set_service : @ros_types.RosService,
  set_atomically_service : @ros_types.RosService,
  list_service : @ros_types.RosService,
  describe_service : @ros_types.RosService,
) -> RosParameterEndpoints? {
  let get_request_subscription = find_service_request_endpoint(
    graph,
    get_service,
    Subscription,
  )
  let get_response_publication = find_service_response_endpoint(
    graph,
    get_service,
    Publication,
  )
  let get_parameter_types_request_subscription = find_service_request_endpoint(
    graph,
    get_parameter_types_service,
    Subscription,
  )
  let get_parameter_types_response_publication = find_service_response_endpoint(
    graph,
    get_parameter_types_service,
    Publication,
  )
  let set_request_subscription = find_service_request_endpoint(
    graph,
    set_service,
    Subscription,
  )
  let set_response_publication = find_service_response_endpoint(
    graph,
    set_service,
    Publication,
  )
  let set_atomically_request_subscription = find_service_request_endpoint(
    graph,
    set_atomically_service,
    Subscription,
  )
  let set_atomically_response_publication = find_service_response_endpoint(
    graph,
    set_atomically_service,
    Publication,
  )
  let list_request_subscription = find_service_request_endpoint(
    graph,
    list_service,
    Subscription,
  )
  let list_response_publication = find_service_response_endpoint(
    graph,
    list_service,
    Publication,
  )
  let describe_request_subscription = find_service_request_endpoint(
    graph,
    describe_service,
    Subscription,
  )
  let describe_response_publication = find_service_response_endpoint(
    graph,
    describe_service,
    Publication,
  )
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
      Some({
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
    _ => None
  }
}

///|
/// Discover the endpoint pairs for the six parameter services within a bounded timeout.
pub async fn RosParameterEndpoints::discover(
  participant : RosParticipant,
  get_service : @ros_types.RosService,
  get_parameter_types_service : @ros_types.RosService,
  set_service : @ros_types.RosService,
  set_atomically_service : @ros_types.RosService,
  list_service : @ros_types.RosService,
  describe_service : @ros_types.RosService,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosParameterEndpoints, String] {
  let timeout_message = "timed out waiting for ROS parameter endpoints after " +
    timeout_ms.to_string() +
    " ms"
  let graph = match
    participant.wait_for_discovery_until(
      fn(graph) {
        RosParameterEndpoints::from_graph(
          graph, get_service, get_parameter_types_service, set_service, set_atomically_service,
          list_service, describe_service,
        )
        is Some(_)
      },
      timeout_ms,
      timeout_message,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match
    RosParameterEndpoints::from_graph(
      graph, get_service, get_parameter_types_service, set_service, set_atomically_service,
      list_service, describe_service,
    ) {
    Some(endpoints) => Ok(endpoints)
    None => Err(timeout_message)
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
/// The six parameter service clients for a `RosParameterClient`.
pub(all) struct RosParameterClientConfig {
  get_client : RosServiceClient
  get_parameter_types_client : RosServiceClient
  set_client : RosServiceClient
  set_atomically_client : RosServiceClient
  list_client : RosServiceClient
  describe_client : RosServiceClient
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
/// in the final `/get_parameters`-style suffix).
pub fn RosParameterClient::new(
  config : RosParameterClientConfig,
) -> Result[RosParameterClient, String] {
  let prefix = match
    parameter_service_prefix(
      config.get_client.service().ros_name(),
      "get_parameters",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let others = [
    (config.get_parameter_types_client, "get_parameter_types"),
    (config.set_client, "set_parameters"),
    (config.set_atomically_client, "set_parameters_atomically"),
    (config.list_client, "list_parameters"),
    (config.describe_client, "describe_parameters"),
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
  }
  Ok({
    get_client: config.get_client,
    get_parameter_types_client: config.get_parameter_types_client,
    set_client: config.set_client,
    set_atomically_client: config.set_atomically_client,
    list_client: config.list_client,
    describe_client: config.describe_client,
  })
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
