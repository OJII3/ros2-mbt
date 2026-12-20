///|
/// The matching remote endpoints for the six ROS 2 parameter services of
/// one node.
pub struct RosParameterEndpoints {
  priv get_request_subscription : @rtps_discovery.SedpEndpointData
  priv get_response_publication : @rtps_discovery.SedpEndpointData
  priv get_parameter_types_request_subscription : @rtps_discovery.SedpEndpointData
  priv get_parameter_types_response_publication : @rtps_discovery.SedpEndpointData
  priv set_request_subscription : @rtps_discovery.SedpEndpointData
  priv set_response_publication : @rtps_discovery.SedpEndpointData
  priv set_atomically_request_subscription : @rtps_discovery.SedpEndpointData
  priv set_atomically_response_publication : @rtps_discovery.SedpEndpointData
  priv list_request_subscription : @rtps_discovery.SedpEndpointData
  priv list_response_publication : @rtps_discovery.SedpEndpointData
  priv describe_request_subscription : @rtps_discovery.SedpEndpointData
  priv describe_response_publication : @rtps_discovery.SedpEndpointData
}

///|
priv struct RosParameterService {
  service : @ros_types.RosService
  request_type_hash : String
  response_type_hash : String
}

///|
priv struct RosParameterServices {
  get : RosParameterService
  get_parameter_types : RosParameterService
  set : RosParameterService
  set_atomically : RosParameterService
  list : RosParameterService
  describe : RosParameterService
}

///|
fn ros_parameter_service(
  prefix : String,
  suffix : String,
  type_name : String,
  request_type_hash : String,
  response_type_hash : String,
) -> Result[RosParameterService, @errors.RosError] {
  let service = match
    @ros_types.RosService::from_name(
      prefix + "/" + suffix,
      "rcl_interfaces",
      type_name,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ service, request_type_hash, response_type_hash, })
}

///|
fn ros_parameter_services(
  target : String,
) -> Result[RosParameterServices, @errors.RosError] {
  if target.length() == 0 || target[target.length() - 1] == '/' {
    return Err(
      @errors.RosError::invalid_argument(
        "a parameter target node or service prefix must be non-empty and must not end with '/'",
      ),
    )
  }
  let get = match
    ros_parameter_service(
      target, "get_parameters", "GetParameters", "RIHS01_135a9e1c3d7cebef792f6687d7ddf99949b21a0bd9a320d863a9110a3f5cf4d6",
      "RIHS01_9fa773b46e39cc5d02db6224d8fd520bb9caeeffc2b27c96c1e59431baba9f2a",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_parameter_types = match
    ros_parameter_service(
      target, "get_parameter_types", "GetParameterTypes", "RIHS01_87d7ec5ef545d4daa289d500025d31fb2437bc8b8365ca367161c4dac4be33fd",
      "RIHS01_ac1335dce67c478e669434f6ac2fbff34fcd529580f272d3006785ba8b54e47f",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let set = match
    ros_parameter_service(
      target, "set_parameters", "SetParameters", "RIHS01_130d46386b7e84ea9ecf60608a4d83cbe5e5cb7c6cc5b712b7a4e3a6c254e932",
      "RIHS01_7a0e8140a0b8d98308fa81a5403a766e610af29a239caf54b7553227906fc266",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let set_atomically = match
    ros_parameter_service(
      target, "set_parameters_atomically", "SetParametersAtomically", "RIHS01_db0bd950ed5ed867a0e90b225e44dea382d762c0762ff3e0ee842190042a59e5",
      "RIHS01_31b1a38c5b0b9d893ee24da45f69638f4561c78461d82d52750f429b534502b8",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let list = match
    ros_parameter_service(
      target, "list_parameters", "ListParameters", "RIHS01_a1b0b5d6b967a5b8ac5bc8563c3ea678f349e312a6a4967227c5a96bc5ce38df",
      "RIHS01_31b937b82de3612426be79f231e386259f97e8dc843e3f2845288b4bfa296bdd",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let describe = match
    ros_parameter_service(
      target, "describe_parameters", "DescribeParameters", "RIHS01_05dd1c2bc87dec2627105c8070d6f9725c781a4f2ab852975bf105462b82b644",
      "RIHS01_ad6747319613c6131589e062e095b469a46cc764f7d0f12a001a49e6cd893995",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ get, get_parameter_types, set, set_atomically, list, describe, })
}

///|
fn RosParameterEndpoints::from_graph(
  graph : RosDiscoveryGraph,
  services : RosParameterServices,
) -> RosParameterEndpoints? {
  let get_service = services.get.service
  let get_parameter_types_service = services.get_parameter_types.service
  let set_service = services.set.service
  let set_atomically_service = services.set_atomically.service
  let list_service = services.list.service
  let describe_service = services.describe.service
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
/// Discover the endpoint pairs for the six standard `rcl_interfaces`
/// parameter services of `target` (a fully qualified node name or parameter
/// service prefix) within a bounded timeout.
pub async fn RosParameterEndpoints::discover(
  participant : RosParticipant,
  target : String,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosParameterEndpoints, @errors.RosError] {
  let services = match ros_parameter_services(target) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let timeout_message = "timed out waiting for ROS parameter endpoints after " +
    timeout_ms.to_string() +
    " ms"
  let graph = match
    participant.wait_for_discovery_until(
      fn(graph) {
        RosParameterEndpoints::from_graph(graph, services) is Some(_)
      },
      timeout_ms,
      timeout_message,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match RosParameterEndpoints::from_graph(graph, services) {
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
///
/// Clients created by `RosParticipant::create_parameter_client` or
/// `RosNode::create_parameter_client` own their twelve local SEDP endpoints;
/// call `close` to unregister them. Clients constructed from
/// `RosParameterClientConfig` are unmanaged: `close` only stops use of this
/// parameter client and leaves the supplied service clients untouched.
pub struct RosParameterClient {
  priv get_client : RosServiceClient
  priv get_parameter_types_client : RosServiceClient
  priv set_client : RosServiceClient
  priv set_atomically_client : RosServiceClient
  priv list_client : RosServiceClient
  priv describe_client : RosServiceClient
  priv mut ownership : RosOwnedResources?
  priv mut closed : Bool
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
    ownership: None,
    closed: false,
  })
}

///|
fn RosParameterClient::ensure_open(
  self : RosParameterClient,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    Err(@errors.RosError::invalid_state("the ROS parameter client is closed"))
  } else {
    Ok(())
  }
}

///|
/// Unregister all local endpoints owned by a managed parameter client and stop
/// further use. Closing an unmanaged client only stops use of this parameter
/// client; caller-owned service clients remain untouched. The handle is marked
/// closed immediately, while failed unregister attempts remain owned and are
/// retried by a later `close`.
pub async fn RosParameterClient::close(
  self : RosParameterClient,
) -> Result[Unit, @errors.RosError] {
  if !self.closed {
    self.closed = true
    self.close_constituent_dispatch()
  }
  match self.ownership {
    Some(ownership) =>
      match ownership.close() {
        Ok(_) => {
          self.ownership = None
          Ok(())
        }
        Err(message) => Err(message)
      }
    None => Ok(())
  }
}

///|
async fn RosParameterClient::close_constituent_dispatch(
  self : RosParameterClient,
) -> Unit {
  let clients = [
    self.get_client,
    self.get_parameter_types_client,
    self.set_client,
    self.set_atomically_client,
    self.list_client,
    self.describe_client,
  ]
  for client in clients {
    ignore(client.close())
  }
}

///|
fn RosParameterClient::shutdown_with_node(self : RosParameterClient) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  let clients = [
    self.get_client,
    self.get_parameter_types_client,
    self.set_client,
    self.set_atomically_client,
    self.list_client,
    self.describe_client,
  ]
  for client in clients {
    client.shutdown_with_node()
  }
  self.ownership = None
}

///|
fn RosParameterClient::is_dispatched(self : RosParameterClient) -> Bool {
  self.get_client.is_dispatched() ||
  self.get_parameter_types_client.is_dispatched() ||
  self.set_client.is_dispatched() ||
  self.set_atomically_client.is_dispatched() ||
  self.list_client.is_dispatched() ||
  self.describe_client.is_dispatched()
}

///|
/// Process one datagram in direct-socket mode without reading the socket.
/// Dispatcher-owned parameter clients reject this public entry point.
pub async fn RosParameterClient::handle_message(
  self : RosParameterClient,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.is_dispatched() {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS parameter client is owned by an executor dispatcher",
      ),
    )
  }
  for
    client in [
      self.get_client,
      self.get_parameter_types_client,
      self.set_client,
      self.set_atomically_client,
      self.list_client,
      self.describe_client,
    ] {
    if !client.is_open() {
      continue
    }
    if client.handle_message(message, source) is Err(message) {
      return Err(message)
    }
  }
  Ok(())
}

///|
async fn RosParticipant::register_managed_parameter_service(
  self : RosParticipant,
  service : RosParameterService,
  ownership : RosOwnedResources,
) -> Result[(@core.EntityId, @core.EntityId), @errors.RosError] {
  self.register_managed_service_client(
    service.service,
    ownership,
    request_type_hash=service.request_type_hash,
    response_type_hash=service.response_type_hash,
  )
}

///|
fn RosParticipant::parameter_service_client(
  self : RosParticipant,
  service : RosParameterService,
  request_writer_id : @core.EntityId,
  request_subscription : @rtps_discovery.SedpEndpointData,
  response_reader_id : @core.EntityId,
  response_publication : @rtps_discovery.SedpEndpointData,
  dispatch : RosDispatchOwnership,
) -> Result[RosServiceClient, @errors.RosError] {
  let wire_format = self.service_wire_format_for(response_publication)
  RosServiceClient::new_with_dispatch(
    self.service_client_config(
      service.service,
      request_writer_id,
      request_subscription,
      response_reader_id,
      response_publication,
    ),
    wire_format,
    dispatch,
  )
}

///|
/// Create a managed parameter client bound to an explicit dispatch owner.
async fn RosParticipant::create_parameter_client_with_dispatch(
  self : RosParticipant,
  target : String,
  timeout_ms : Int32,
  dispatch : RosDispatchOwnership,
) -> Result[RosParameterClient, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery wait timeout must be positive",
      ),
    )
  }
  let services = match ros_parameter_services(target) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let ownership = RosOwnedResources::new(self)
  let built_clients : Array[RosServiceClient] = []
  let result = ownership.complete_or_rollback(async fn() {
    let (get_request_id, get_response_id) = match
      self.register_managed_parameter_service(services.get, ownership) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (get_types_request_id, get_types_response_id) = match
      self.register_managed_parameter_service(
        services.get_parameter_types,
        ownership,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (set_request_id, set_response_id) = match
      self.register_managed_parameter_service(services.set, ownership) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (set_atomically_request_id, set_atomically_response_id) = match
      self.register_managed_parameter_service(
        services.set_atomically,
        ownership,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (list_request_id, list_response_id) = match
      self.register_managed_parameter_service(services.list, ownership) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (describe_request_id, describe_response_id) = match
      self.register_managed_parameter_service(services.describe, ownership) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let endpoints = match
      RosParameterEndpoints::discover(self, target, timeout_ms~) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let get_client = match
      self.parameter_service_client(
        services.get,
        get_request_id,
        endpoints.get_request_subscription(),
        get_response_id,
        endpoints.get_response_publication(),
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_clients.push(get_client)
    let get_parameter_types_client = match
      self.parameter_service_client(
        services.get_parameter_types,
        get_types_request_id,
        endpoints.get_parameter_types_request_subscription(),
        get_types_response_id,
        endpoints.get_parameter_types_response_publication(),
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_clients.push(get_parameter_types_client)
    let set_client = match
      self.parameter_service_client(
        services.set,
        set_request_id,
        endpoints.set_request_subscription(),
        set_response_id,
        endpoints.set_response_publication(),
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_clients.push(set_client)
    let set_atomically_client = match
      self.parameter_service_client(
        services.set_atomically,
        set_atomically_request_id,
        endpoints.set_atomically_request_subscription(),
        set_atomically_response_id,
        endpoints.set_atomically_response_publication(),
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_clients.push(set_atomically_client)
    let list_client = match
      self.parameter_service_client(
        services.list,
        list_request_id,
        endpoints.list_request_subscription(),
        list_response_id,
        endpoints.list_response_publication(),
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_clients.push(list_client)
    let describe_client = match
      self.parameter_service_client(
        services.describe,
        describe_request_id,
        endpoints.describe_request_subscription(),
        describe_response_id,
        endpoints.describe_response_publication(),
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_clients.push(describe_client)
    let client = match
      RosParameterClient::new({
        get_client,
        get_parameter_types_client,
        set_client,
        set_atomically_client,
        list_client,
        describe_client,
      }) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    client.ownership = Some(ownership)
    Ok(client)
  })
  match result {
    Ok(client) => Ok(client)
    Err(message) => {
      for client in built_clients {
        ignore(client.close())
      }
      Err(message)
    }
  }
}

///|
/// Create a managed parameter client for the six standard parameter services
/// of `target` (a fully qualified node name or parameter service prefix).
///
/// The factory allocates all twelve local entity IDs, registers all six
/// service client endpoint pairs transactionally, discovers the remote
/// endpoints, infers the wire format, and constructs the six service clients.
/// Any failure rolls back every registered local endpoint. The returned client
/// is bound to the participant dispatcher and owns all twelve endpoints;
/// `RosParameterClient::close` unregisters them, retains failed releases for
/// retry, and stops use.
pub async fn RosParticipant::create_parameter_client(
  self : RosParticipant,
  target : String,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosParameterClient, @errors.RosError] {
  self.create_parameter_client_with_dispatch(
    target,
    timeout_ms,
    self.dispatch_ownership(),
  )
}

///|
/// Return the get_parameters request subscription.
pub fn RosParameterEndpoints::get_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.get_request_subscription
}

///|
/// Return the get_parameters response publication.
pub fn RosParameterEndpoints::get_response_publication(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.get_response_publication
}

///|
/// Return the get_parameter_types request subscription.
pub fn RosParameterEndpoints::get_parameter_types_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.get_parameter_types_request_subscription
}

///|
/// Return the get_parameter_types response publication.
pub fn RosParameterEndpoints::get_parameter_types_response_publication(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.get_parameter_types_response_publication
}

///|
/// Return the set_parameters request subscription.
pub fn RosParameterEndpoints::set_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.set_request_subscription
}

///|
/// Return the set_parameters response publication.
pub fn RosParameterEndpoints::set_response_publication(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.set_response_publication
}

///|
/// Return the set_parameters_atomically request subscription.
pub fn RosParameterEndpoints::set_atomically_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.set_atomically_request_subscription
}

///|
/// Return the set_parameters_atomically response publication.
pub fn RosParameterEndpoints::set_atomically_response_publication(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.set_atomically_response_publication
}

///|
/// Return the list_parameters request subscription.
pub fn RosParameterEndpoints::list_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.list_request_subscription
}

///|
/// Return the list_parameters response publication.
pub fn RosParameterEndpoints::list_response_publication(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.list_response_publication
}

///|
/// Return the describe_parameters request subscription.
pub fn RosParameterEndpoints::describe_request_subscription(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.describe_request_subscription
}

///|
/// Return the describe_parameters response publication.
pub fn RosParameterEndpoints::describe_response_publication(
  self : RosParameterEndpoints,
) -> @rtps_discovery.SedpEndpointData {
  self.describe_response_publication
}
