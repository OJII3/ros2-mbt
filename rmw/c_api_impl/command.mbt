///|
/// Read-only view of one FFI command. The production implementation wraps the
/// C bridge accessors; tests supply an array-backed implementation.
priv trait CommandSource {
  fn op(Self) -> Int32
  fn arg(Self, Int32) -> Int64
  fn in_str(Self, Int32) -> Bytes
  fn in_bytes(Self, Int32) -> Bytes
  fn wait_sub_count(Self) -> Int32
  fn wait_sub_id(Self, Int32) -> Int64
  fn wait_guard_count(Self) -> Int32
  fn wait_guard_id(Self, Int32) -> Int64
  fn wait_service_count(Self) -> Int32
  fn wait_service_id(Self, Int32) -> Int64
  fn wait_client_count(Self) -> Int32
  fn wait_client_id(Self, Int32) -> Int64
  fn wait_event_count(Self) -> Int32
  fn wait_event_id(Self, Int32) -> Int64
}

///|
priv struct BridgeCommandSource {
  cmd : Int64
}

///|
fn BridgeCommandSource::new(cmd : Int64) -> BridgeCommandSource {
  { cmd, }
}

///|
impl CommandSource for BridgeCommandSource with fn op(self) {
  cmd_op(self.cmd)
}

///|
impl CommandSource for BridgeCommandSource with fn arg(self, index) {
  cmd_arg(self.cmd, index)
}

///|
impl CommandSource for BridgeCommandSource with fn in_str(self, slot) {
  cmd_in_str(self.cmd, slot)
}

///|
impl CommandSource for BridgeCommandSource with fn in_bytes(self, slot) {
  cmd_in_bytes(self.cmd, slot)
}

///|
impl CommandSource for BridgeCommandSource with fn wait_sub_count(self) {
  cmd_wait_sub_count(self.cmd)
}

///|
impl CommandSource for BridgeCommandSource with fn wait_sub_id(self, index) {
  cmd_wait_sub_id(self.cmd, index)
}

///|
impl CommandSource for BridgeCommandSource with fn wait_guard_count(self) {
  cmd_wait_guard_count(self.cmd)
}

///|
impl CommandSource for BridgeCommandSource with fn wait_guard_id(self, index) {
  cmd_wait_guard_id(self.cmd, index)
}

///|
impl CommandSource for BridgeCommandSource with fn wait_service_count(self) {
  cmd_wait_service_count(self.cmd)
}

///|
impl CommandSource for BridgeCommandSource with fn wait_service_id(self, index) {
  cmd_wait_service_id(self.cmd, index)
}

///|
impl CommandSource for BridgeCommandSource with fn wait_client_count(self) {
  cmd_wait_client_count(self.cmd)
}

///|
impl CommandSource for BridgeCommandSource with fn wait_client_id(self, index) {
  cmd_wait_client_id(self.cmd, index)
}

///|
impl CommandSource for BridgeCommandSource with fn wait_event_count(self) {
  cmd_wait_event_count(self.cmd)
}

///|
impl CommandSource for BridgeCommandSource with fn wait_event_id(self, index) {
  cmd_wait_event_id(self.cmd, index)
}

///|
/// Upper bound accepted by the C shim (`mbt_resolve_domain_id` in
/// `rmw/c_api_impl/shim/rmw_bridge.c`).
const MAX_DOMAIN_ID : Int64 = 232L

///|
/// Error for a command slot whose value is not part of the wire protocol.
fn invalid_command_value(name : String, raw : Int64) -> @errors.RosError {
  @errors.RosError::invalid_argument(
    "unsupported " + name + " value in RMW command: " + raw.to_string(),
  )
}

///|
/// Narrow a wire argument to the 32-bit field it feeds, rejecting values that
/// would otherwise be silently truncated.
fn narrow_int32(raw : Int64, name : String) -> Result[Int32, @errors.RosError] {
  if raw < -2_147_483_648L || raw > 2_147_483_647L {
    Err(
      @errors.RosError::invalid_argument(
        name + " is out of range in RMW command: " + raw.to_string(),
      ),
    )
  } else {
    Ok(raw.to_int())
  }
}

///|
/// Event kind sent with `MBT_OP_CREATE_EVENT` (`MBT_EVENT_KIND_*`).
priv enum EventKind {
  EventPublisher
  EventSubscription
}

///|
fn EventKind::decode(raw : Int64) -> Result[EventKind, @errors.RosError] {
  if raw == EVENT_KIND_PUBLISHER.to_int64() {
    Ok(EventPublisher)
  } else if raw == EVENT_KIND_SUBSCRIPTION.to_int64() {
    Ok(EventSubscription)
  } else {
    Err(invalid_command_value("event kind", raw))
  }
}

///|
/// Event type sent with `MBT_OP_CREATE_EVENT` (`MBT_EVENT_TYPE_*`).
priv enum EventType {
  EventSubscriptionMatched
  EventPublicationMatched
}

///|
fn EventType::decode(raw : Int64) -> Result[EventType, @errors.RosError] {
  if raw == EVENT_TYPE_SUBSCRIPTION_MATCHED.to_int64() {
    Ok(EventSubscriptionMatched)
  } else if raw == EVENT_TYPE_PUBLICATION_MATCHED.to_int64() {
    Ok(EventPublicationMatched)
  } else {
    Err(invalid_command_value("event type", raw))
  }
}

///|
/// `kind` slot of `MBT_OP_TOPIC_ENDPOINTS`. The C shim sends 0 for
/// `rmw_get_publishers_info_by_topic` and 1 for
/// `rmw_get_subscriptions_info_by_topic`.
priv enum TopicEndpointKind {
  TopicEndpointPublisher
  TopicEndpointSubscription
}

///|
fn TopicEndpointKind::decode(
  raw : Int64,
) -> Result[TopicEndpointKind, @errors.RosError] {
  match raw {
    0L => Ok(TopicEndpointPublisher)
    1L => Ok(TopicEndpointSubscription)
    _ => Err(invalid_command_value("topic endpoint kind", raw))
  }
}

///|
/// `kind` slot of `MBT_OP_COUNT_ENDPOINTS`. The C shim sends 0..3 from
/// `mbt_count_endpoints`.
priv enum CountEndpointKind {
  CountPublisher
  CountSubscriber
  CountService
  CountClient
}

///|
fn CountEndpointKind::decode(
  raw : Int64,
) -> Result[CountEndpointKind, @errors.RosError] {
  match raw {
    0L => Ok(CountPublisher)
    1L => Ok(CountSubscriber)
    2L => Ok(CountService)
    3L => Ok(CountClient)
    _ => Err(invalid_command_value("count endpoint kind", raw))
  }
}

///|
/// `kind` slot of `MBT_OP_TOPICS_BY_NODE`. The C shim sends 0 for
/// `rmw_get_publisher_names_and_types_by_node` and 1 for
/// `rmw_get_subscriber_names_and_types_by_node`.
priv enum NodeTopicKind {
  NodePublisher
  NodeSubscription
}

///|
fn NodeTopicKind::decode(
  raw : Int64,
) -> Result[NodeTopicKind, @errors.RosError] {
  match raw {
    0L => Ok(NodePublisher)
    1L => Ok(NodeSubscription)
    _ => Err(invalid_command_value("node topic kind", raw))
  }
}

///|
/// `kind` slot of `MBT_OP_SERVICES_BY_NODE`. The C shim sends 0 for
/// `rmw_get_service_names_and_types_by_node` and 1 for
/// `rmw_get_client_names_and_types_by_node`.
priv enum NodeServiceKind {
  NodeService
  NodeClient
}

///|
fn NodeServiceKind::decode(
  raw : Int64,
) -> Result[NodeServiceKind, @errors.RosError] {
  match raw {
    0L => Ok(NodeService)
    1L => Ok(NodeClient)
    _ => Err(invalid_command_value("node service kind", raw))
  }
}

///|
/// Selects one of the five wait arrays carried by `MBT_OP_WAIT`.
priv enum WaitListKind {
  WaitSubscriptions
  WaitGuards
  WaitServices
  WaitClients
  WaitEvents
}

///|
fn wait_list_count(source : &CommandSource, kind : WaitListKind) -> Int32 {
  match kind {
    WaitSubscriptions => source.wait_sub_count()
    WaitGuards => source.wait_guard_count()
    WaitServices => source.wait_service_count()
    WaitClients => source.wait_client_count()
    WaitEvents => source.wait_event_count()
  }
}

///|
fn wait_list_id(
  source : &CommandSource,
  kind : WaitListKind,
  index : Int32,
) -> Int64 {
  match kind {
    WaitSubscriptions => source.wait_sub_id(index)
    WaitGuards => source.wait_guard_id(index)
    WaitServices => source.wait_service_id(index)
    WaitClients => source.wait_client_id(index)
    WaitEvents => source.wait_event_id(index)
  }
}

///|
priv struct CreateNodeArgs {
  context_id : Int64
  domain_id : UInt32
  localhost_only : Bool
  name : String
  node_namespace : String
}

///|
priv struct DestroyNodeArgs {
  node_id : Int64
}

///|
priv struct CreatePublisherArgs {
  node_id : Int64
  qos : @rmw.Qos
  topic : String
  type_name : String
  type_hash : String
}

///|
priv struct DestroyPublisherArgs {
  publisher_id : Int64
}

///|
priv struct PublishArgs {
  publisher_id : Int64
  payload : Bytes
}

///|
priv struct CreateSubscriptionArgs {
  node_id : Int64
  qos : @rmw.Qos
  topic : String
  type_name : String
  type_hash : String
}

///|
priv struct DestroySubscriptionArgs {
  subscription_id : Int64
}

///|
priv struct TakeArgs {
  subscription_id : Int64
}

///|
priv struct CreateGuardArgs {
  context_id : Int64
}

///|
priv struct DestroyGuardArgs {
  guard_id : Int64
}

///|
priv struct TriggerGuardArgs {
  guard_id : Int64
}

///|
priv struct WaitArgs {
  timeout_ms : Int32
  subscriptions : Array[Int64]
  guards : Array[Int64]
  services : Array[Int64]
  clients : Array[Int64]
  events : Array[Int64]
}

///|
priv struct PublisherCountArgs {
  publisher_id : Int64
}

///|
priv struct SubscriptionCountArgs {
  subscription_id : Int64
}

///|
priv struct GraphNodeNamesArgs {
  node_id : Int64
}

///|
priv struct GraphTopicsArgs {
  node_id : Int64
}

///|
priv struct GraphServicesArgs {
  node_id : Int64
}

///|
priv struct TopicEndpointsArgs {
  node_id : Int64
  kind : TopicEndpointKind
  topic : String
}

///|
priv struct CountEndpointsArgs {
  node_id : Int64
  kind : CountEndpointKind
  name : String
}

///|
priv struct TopicsByNodeArgs {
  node_id : Int64
  kind : NodeTopicKind
  node_name : String
  node_namespace : String
}

///|
priv struct ServicesByNodeArgs {
  node_id : Int64
  kind : NodeServiceKind
  node_name : String
  node_namespace : String
}

///|
priv struct ShutdownContextArgs {
  context_id : Int64
}

///|
priv struct CreateServiceArgs {
  node_id : Int64
  qos : @rmw.Qos
  service_name : String
  type_name : String
  request_hash : String
  response_hash : String
  service_hash : String
}

///|
priv struct DestroyServiceArgs {
  service_id : Int64
}

///|
priv struct CreateClientArgs {
  node_id : Int64
  qos : @rmw.Qos
  service_name : String
  type_name : String
  request_hash : String
  response_hash : String
  service_hash : String
}

///|
priv struct DestroyClientArgs {
  client_id : Int64
}

///|
priv struct SendRequestArgs {
  client_id : Int64
  payload : Bytes
}

///|
priv struct TakeRequestArgs {
  service_id : Int64
}

///|
priv struct SendResponseArgs {
  service_id : Int64
  token : Bytes
  payload : Bytes
}

///|
priv struct TakeResponseArgs {
  client_id : Int64
  token : Bytes
}

///|
priv struct ClientMatchedCountArgs {
  client_id : Int64
}

///|
priv struct CreateEventArgs {
  node_id : Int64
  kind : EventKind
  entity_id : Int64
}

///|
priv struct DestroyEventArgs {
  event_id : Int64
}

///|
priv struct TakeEventArgs {
  event_id : Int64
}

///|
/// Decoded RMW command. Each variant carries the typed arguments of one
/// opcode. Opcodes the loop does not implement are rejected during decoding.
priv enum Command {
  CreateNode(CreateNodeArgs)
  DestroyNode(DestroyNodeArgs)
  CreatePublisher(CreatePublisherArgs)
  DestroyPublisher(DestroyPublisherArgs)
  Publish(PublishArgs)
  CreateSubscription(CreateSubscriptionArgs)
  DestroySubscription(DestroySubscriptionArgs)
  Take(TakeArgs)
  CreateGuard(CreateGuardArgs)
  DestroyGuard(DestroyGuardArgs)
  TriggerGuard(TriggerGuardArgs)
  Wait(WaitArgs)
  PublisherCount(PublisherCountArgs)
  SubscriptionCount(SubscriptionCountArgs)
  GraphNodeNames(GraphNodeNamesArgs)
  GraphTopics(GraphTopicsArgs)
  GraphServices(GraphServicesArgs)
  TopicEndpoints(TopicEndpointsArgs)
  CountEndpoints(CountEndpointsArgs)
  TopicsByNode(TopicsByNodeArgs)
  ServicesByNode(ServicesByNodeArgs)
  ShutdownContext(ShutdownContextArgs)
  CreateService(CreateServiceArgs)
  DestroyService(DestroyServiceArgs)
  CreateClient(CreateClientArgs)
  DestroyClient(DestroyClientArgs)
  SendRequest(SendRequestArgs)
  TakeRequest(TakeRequestArgs)
  SendResponse(SendResponseArgs)
  TakeResponse(TakeResponseArgs)
  ClientMatchedCount(ClientMatchedCountArgs)
  CreateEvent(CreateEventArgs)
  DestroyEvent(DestroyEventArgs)
  TakeEvent(TakeEventArgs)
}

///|
fn decode_string(
  source : &CommandSource,
  slot : Int32,
) -> Result[String, @errors.RosError] {
  let decoded = @utf8.decode(source.in_str(slot)) catch {
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "invalid UTF-8 in RMW command string",
        ),
      )
  }
  Ok(decoded)
}

///|
fn decode_qos(
  source : &CommandSource,
  base : Int32,
) -> Result[@rmw.Qos, @errors.RosError] {
  let avoid = source.arg(base + 11)
  if avoid != 0L && avoid != 1L {
    return Err(
      @errors.RosError::invalid_argument(
        "the QoS avoid flag must be 0 or 1 in RMW command",
      ),
    )
  }
  let reliability = match
    narrow_int32(source.arg(base), "the QoS reliability policy") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let durability = match
    narrow_int32(source.arg(base + 1), "the QoS durability policy") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let history = match
    narrow_int32(source.arg(base + 2), "the QoS history policy") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let depth = match narrow_int32(source.arg(base + 3), "the QoS depth") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let liveliness = match
    narrow_int32(source.arg(base + 8), "the QoS liveliness policy") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let fields = @c_api.QosFields::{
    reliability,
    durability,
    history,
    depth,
    deadline_sec: source.arg(base + 4).reinterpret_as_uint64(),
    deadline_nsec: source.arg(base + 5).reinterpret_as_uint64(),
    lifespan_sec: source.arg(base + 6).reinterpret_as_uint64(),
    lifespan_nsec: source.arg(base + 7).reinterpret_as_uint64(),
    liveliness,
    lease_sec: source.arg(base + 9).reinterpret_as_uint64(),
    lease_nsec: source.arg(base + 10).reinterpret_as_uint64(),
    avoid: avoid != 0L,
  }
  fields.to_qos()
}

///|
fn decode_create_node(
  source : &CommandSource,
) -> Result[CreateNodeArgs, @errors.RosError] {
  let context_id = source.arg(0)
  let domain_raw = source.arg(1)
  if domain_raw < 0L || domain_raw > MAX_DOMAIN_ID {
    return Err(
      @errors.RosError::invalid_argument(
        "the domain id must be between 0 and " +
        MAX_DOMAIN_ID.to_string() +
        " in RMW command",
      ),
    )
  }
  if source.arg(2) != 0L || source.arg(3) != 0L {
    return Err(
      @errors.RosError::invalid_argument(
        "reserved create node arguments must be zero in RMW command",
      ),
    )
  }
  let localhost_only = match source.arg(4) {
    0L => false
    1L => true
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "the localhost_only flag must be 0 or 1 in RMW command",
        ),
      )
  }
  let name = match decode_string(source, 0) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let node_namespace = match decode_string(source, 1) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok({
    context_id,
    domain_id: domain_raw.to_uint(),
    localhost_only,
    name,
    node_namespace,
  })
}

///|
fn decode_create_publisher(
  source : &CommandSource,
) -> Result[CreatePublisherArgs, @errors.RosError] {
  let node_id = source.arg(0)
  let qos = match decode_qos(source, 1) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let topic = match decode_string(source, 0) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let type_name = match decode_string(source, 1) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let type_hash = match decode_string(source, 2) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok({ node_id, qos, topic, type_name, type_hash, })
}

///|
fn decode_create_subscription(
  source : &CommandSource,
) -> Result[CreateSubscriptionArgs, @errors.RosError] {
  let node_id = source.arg(0)
  let qos = match decode_qos(source, 1) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let topic = match decode_string(source, 0) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let type_name = match decode_string(source, 1) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let type_hash = match decode_string(source, 2) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok({ node_id, qos, topic, type_name, type_hash, })
}

///|
/// Shared empty array for wait lists that carry no ids. `MBT_OP_WAIT` is on the
/// wakeup hot path, so lists with a zero count reuse this array instead of
/// allocating a fresh one; decoded `WaitArgs` lists are read-only.
let empty_wait_ids : Array[Int64] = []

///|
fn decode_wait_ids(
  source : &CommandSource,
  kind : WaitListKind,
) -> Result[Array[Int64], @errors.RosError] {
  let count = wait_list_count(source, kind)
  if count < 0 {
    return Err(
      @errors.RosError::invalid_argument("negative wait count in RMW command"),
    )
  }
  if count == 0 {
    return Ok(empty_wait_ids)
  }
  Ok(Array::makei(count, fn(i) { wait_list_id(source, kind, i) }))
}

///|
fn decode_wait(source : &CommandSource) -> Result[WaitArgs, @errors.RosError] {
  let sec = source.arg(0).reinterpret_as_uint64()
  let nsec = source.arg(1).reinterpret_as_uint64()
  let duration = @rmw.Duration::new(sec, nsec)
  if !duration.is_valid() {
    return Err(
      @errors.RosError::invalid_argument(
        "the wait timeout is not a valid duration in RMW command",
      ),
    )
  }
  let subscriptions = match decode_wait_ids(source, WaitSubscriptions) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let guards = match decode_wait_ids(source, WaitGuards) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let services = match decode_wait_ids(source, WaitServices) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let clients = match decode_wait_ids(source, WaitClients) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let events = match decode_wait_ids(source, WaitEvents) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok({
    timeout_ms: @c_api.wait_timeout_ms(sec, nsec),
    subscriptions,
    guards,
    services,
    clients,
    events,
  })
}

///|
fn decode_graph_query_node(
  source : &CommandSource,
) -> Result[Int64, @errors.RosError] {
  if source.arg(1) != 0L {
    return Err(invalid_command_value("graph list kind", source.arg(1)))
  }
  Ok(source.arg(0))
}

///|
fn decode_topic_endpoints(
  source : &CommandSource,
) -> Result[TopicEndpointsArgs, @errors.RosError] {
  let node_id = source.arg(0)
  let kind = match TopicEndpointKind::decode(source.arg(1)) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let topic = match decode_string(source, 0) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok({ node_id, kind, topic, })
}

///|
fn decode_count_endpoints(
  source : &CommandSource,
) -> Result[CountEndpointsArgs, @errors.RosError] {
  let node_id = source.arg(0)
  let kind = match CountEndpointKind::decode(source.arg(1)) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let name = match decode_string(source, 0) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok({ node_id, kind, name, })
}

///|
fn decode_topics_by_node(
  source : &CommandSource,
) -> Result[TopicsByNodeArgs, @errors.RosError] {
  let node_id = source.arg(0)
  let kind = match NodeTopicKind::decode(source.arg(1)) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let node_name = match decode_string(source, 0) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let node_namespace = match decode_string(source, 1) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok({ node_id, kind, node_name, node_namespace, })
}

///|
fn decode_services_by_node(
  source : &CommandSource,
) -> Result[ServicesByNodeArgs, @errors.RosError] {
  let node_id = source.arg(0)
  let kind = match NodeServiceKind::decode(source.arg(1)) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let node_name = match decode_string(source, 0) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let node_namespace = match decode_string(source, 1) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok({ node_id, kind, node_name, node_namespace, })
}

///|
fn decode_create_service(
  source : &CommandSource,
) -> Result[CreateServiceArgs, @errors.RosError] {
  let node_id = source.arg(0)
  let qos = match decode_qos(source, 1) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let service_name = match decode_string(source, 0) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let type_name = match decode_string(source, 1) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let request_hash = match decode_string(source, 2) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let response_hash = match decode_string(source, 3) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let service_hash = match decode_string(source, 4) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok({
    node_id,
    qos,
    service_name,
    type_name,
    request_hash,
    response_hash,
    service_hash,
  })
}

///|
fn decode_create_client(
  source : &CommandSource,
) -> Result[CreateClientArgs, @errors.RosError] {
  let node_id = source.arg(0)
  let qos = match decode_qos(source, 1) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let service_name = match decode_string(source, 0) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let type_name = match decode_string(source, 1) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let request_hash = match decode_string(source, 2) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let response_hash = match decode_string(source, 3) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let service_hash = match decode_string(source, 4) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok({
    node_id,
    qos,
    service_name,
    type_name,
    request_hash,
    response_hash,
    service_hash,
  })
}

///|
fn decode_create_event(
  source : &CommandSource,
) -> Result[CreateEventArgs, @errors.RosError] {
  let node_id = source.arg(0)
  let kind = match EventKind::decode(source.arg(1)) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let entity_id = source.arg(2)
  let event_type = match EventType::decode(source.arg(3)) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let supported = match (kind, event_type) {
    (EventPublisher, EventPublicationMatched) => true
    (EventSubscription, EventSubscriptionMatched) => true
    _ => false
  }
  if !supported {
    return Err(@errors.RosError::unsupported("unsupported event type"))
  }
  Ok({ node_id, kind, entity_id, })
}

///|
fn[T] map_command(
  result : Result[T, @errors.RosError],
  wrap : (T) -> Command,
) -> Result[Command, @errors.RosError] {
  match result {
    Ok(value) => Ok(wrap(value))
    Err(error) => Err(error)
  }
}

///|
fn Command::decode(
  source : &CommandSource,
) -> Result[Command, @errors.RosError] {
  let op = source.op()
  match op {
    OP_CREATE_NODE =>
      map_command(decode_create_node(source), fn(args) { CreateNode(args) })
    OP_DESTROY_NODE => Ok(DestroyNode({ node_id: source.arg(0), }))
    OP_CREATE_PUBLISHER =>
      map_command(decode_create_publisher(source), fn(args) {
        CreatePublisher(args)
      })
    OP_DESTROY_PUBLISHER =>
      Ok(DestroyPublisher({ publisher_id: source.arg(0), }))
    OP_PUBLISH =>
      Ok(Publish({ publisher_id: source.arg(0), payload: source.in_bytes(0), }))
    OP_CREATE_SUBSCRIPTION =>
      map_command(decode_create_subscription(source), fn(args) {
        CreateSubscription(args)
      })
    OP_DESTROY_SUBSCRIPTION =>
      Ok(DestroySubscription({ subscription_id: source.arg(0), }))
    OP_TAKE => Ok(Take({ subscription_id: source.arg(0), }))
    OP_CREATE_GUARD => Ok(CreateGuard({ context_id: source.arg(0), }))
    OP_DESTROY_GUARD => Ok(DestroyGuard({ guard_id: source.arg(0), }))
    OP_TRIGGER_GUARD => Ok(TriggerGuard({ guard_id: source.arg(0), }))
    OP_WAIT => map_command(decode_wait(source), fn(args) { Wait(args) })
    OP_PUBLISHER_COUNT => Ok(PublisherCount({ publisher_id: source.arg(0), }))
    OP_SUBSCRIPTION_COUNT =>
      Ok(SubscriptionCount({ subscription_id: source.arg(0), }))
    OP_GRAPH_NODE_NAMES =>
      map_command(decode_graph_query_node(source), fn(node_id) {
        GraphNodeNames({ node_id, })
      })
    OP_GRAPH_TOPICS =>
      map_command(decode_graph_query_node(source), fn(node_id) {
        GraphTopics({ node_id, })
      })
    OP_GRAPH_SERVICES =>
      map_command(decode_graph_query_node(source), fn(node_id) {
        GraphServices({ node_id, })
      })
    OP_TOPIC_ENDPOINTS =>
      map_command(decode_topic_endpoints(source), fn(args) {
        TopicEndpoints(args)
      })
    OP_COUNT_ENDPOINTS =>
      map_command(decode_count_endpoints(source), fn(args) {
        CountEndpoints(args)
      })
    OP_TOPICS_BY_NODE =>
      map_command(decode_topics_by_node(source), fn(args) { TopicsByNode(args) })
    OP_SERVICES_BY_NODE =>
      map_command(decode_services_by_node(source), fn(args) {
        ServicesByNode(args)
      })
    OP_SHUTDOWN_CONTEXT => Ok(ShutdownContext({ context_id: source.arg(0), }))
    OP_CREATE_SERVICE =>
      map_command(decode_create_service(source), fn(args) {
        CreateService(args)
      })
    OP_DESTROY_SERVICE => Ok(DestroyService({ service_id: source.arg(0), }))
    OP_CREATE_CLIENT =>
      map_command(decode_create_client(source), fn(args) { CreateClient(args) })
    OP_DESTROY_CLIENT => Ok(DestroyClient({ client_id: source.arg(0), }))
    OP_SEND_REQUEST =>
      Ok(
        SendRequest({ client_id: source.arg(0), payload: source.in_bytes(0), }),
      )
    OP_TAKE_REQUEST => Ok(TakeRequest({ service_id: source.arg(0), }))
    OP_SEND_RESPONSE =>
      Ok(
        SendResponse({
          service_id: source.arg(0),
          token: source.in_bytes(0),
          payload: source.in_bytes(1),
        }),
      )
    OP_TAKE_RESPONSE =>
      Ok(TakeResponse({ client_id: source.arg(0), token: source.in_bytes(0), }))
    OP_CLIENT_MATCHED_COUNT =>
      Ok(ClientMatchedCount({ client_id: source.arg(0), }))
    OP_CREATE_EVENT =>
      map_command(decode_create_event(source), fn(args) { CreateEvent(args) })
    OP_DESTROY_EVENT => Ok(DestroyEvent({ event_id: source.arg(0), }))
    OP_TAKE_EVENT => Ok(TakeEvent({ event_id: source.arg(0), }))
    _ => Err(@errors.RosError::unsupported("unsupported RMW command"))
  }
}
