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
) -> Result[RosParameterEndpoints, @errors.RosError] {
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
    None => Err(@errors.RosError::timeout(timeout_message))
  }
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
/// The generic operations exchange `RosParameterValue` values covering all
/// parameter value variants, as well as set results, descriptors, and list
/// results. The `*_integer_*` helpers remain as thin convenience wrappers.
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
) -> Result[String, @errors.RosError] {
  let parts = ros_name.split("/").collect()
  if parts.length() < 2 || parts[parts.length() - 1] != expected_suffix {
    return Err(
      @errors.RosError::invalid_argument(
        "expected a parameter service ending in /" +
        expected_suffix +
        ", got " +
        ros_name,
      ),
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
) -> Result[RosParameterClient, @errors.RosError] {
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
      return Err(
        @errors.RosError::invalid_argument(
          "the parameter service clients belong to different nodes",
        ),
      )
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
