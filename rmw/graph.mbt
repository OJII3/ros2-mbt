///|
/// A ROS 2 node identity (`name` and `namespace`).
#derive(Eq, Debug)
pub struct NodeInfo {
  priv name : String
  priv node_namespace : String
}

///|
/// Create a node identity.
pub fn NodeInfo::new(name : String, node_namespace : String) -> NodeInfo {
  { name, node_namespace, }
}

///|
/// Return the node name.
pub fn NodeInfo::name(self : NodeInfo) -> String {
  self.name
}

///|
/// Return the node namespace.
pub fn NodeInfo::node_namespace(self : NodeInfo) -> String {
  self.node_namespace
}

///|
/// Return the fully qualified node name.
pub fn NodeInfo::full_name(self : NodeInfo) -> String {
  if self.node_namespace == "/" {
    "/" + self.name
  } else if self.node_namespace.has_suffix("/") {
    self.node_namespace + self.name
  } else {
    self.node_namespace + "/" + self.name
  }
}

///|
/// A ROS 2 topic name and its advertised types.
#derive(Eq, Debug)
pub struct TopicInfo {
  priv name : String
  priv types : Array[String]
}

///|
/// Create topic information from a name and advertised types.
pub fn TopicInfo::new(name : String, types : Array[String]) -> TopicInfo {
  { name, types: types.copy(), }
}

///|
/// Return the topic name.
pub fn TopicInfo::name(self : TopicInfo) -> String {
  self.name
}

///|
/// Return the advertised types.
pub fn TopicInfo::types(self : TopicInfo) -> Array[String] {
  self.types.copy()
}

///|
/// A ROS 2 service name and its advertised types.
#derive(Eq, Debug)
pub struct ServiceInfo {
  priv name : String
  priv types : Array[String]
}

///|
/// Create service information from a name and advertised types.
pub fn ServiceInfo::new(name : String, types : Array[String]) -> ServiceInfo {
  { name, types: types.copy(), }
}

///|
/// Return the service name.
pub fn ServiceInfo::name(self : ServiceInfo) -> String {
  self.name
}

///|
/// Return the advertised types.
pub fn ServiceInfo::types(self : ServiceInfo) -> Array[String] {
  self.types.copy()
}

///|
/// The kind of a ROS graph endpoint.
///
/// `Publisher` and `Subscription` are used by topic endpoints. `Client` and
/// `Service` are used by service endpoints.
#derive(Eq, Debug)
pub(all) enum EndpointKind {
  Publisher
  Subscription
  Client
  Service
}

///|
fn endpoint_kind_rank(kind : EndpointKind) -> Int32 {
  match kind {
    Publisher => 0
    Subscription => 1
    Client => 2
    Service => 3
  }
}

///|
/// Metadata for one discovered ROS topic endpoint (mirrors
/// `rmw_topic_endpoint_info_t`).
#derive(Eq, Debug)
pub struct EndpointInfo {
  priv node_name : String
  priv node_namespace : String
  priv kind : EndpointKind
  priv name : String
  priv type_name : String
  priv type_hash : String
  priv qos : Qos
  priv gid : Bytes
}

///|
/// Create topic endpoint metadata.
pub fn EndpointInfo::new(
  node_name : String,
  node_namespace : String,
  kind : EndpointKind,
  name : String,
  type_name : String,
  type_hash : String,
  qos : Qos,
  gid : Bytes,
) -> EndpointInfo {
  { node_name, node_namespace, kind, name, type_name, type_hash, qos, gid, }
}

///|
/// Return the owning node name.
pub fn EndpointInfo::node_name(self : EndpointInfo) -> String {
  self.node_name
}

///|
/// Return the owning node namespace.
pub fn EndpointInfo::node_namespace(self : EndpointInfo) -> String {
  self.node_namespace
}

///|
/// Return the node identity carried by this endpoint.
pub fn EndpointInfo::node(self : EndpointInfo) -> NodeInfo {
  NodeInfo::new(self.node_name, self.node_namespace)
}

///|
/// Return the endpoint kind.
pub fn EndpointInfo::kind(self : EndpointInfo) -> EndpointKind {
  self.kind
}

///|
/// Return the ROS topic name.
pub fn EndpointInfo::name(self : EndpointInfo) -> String {
  self.name
}

///|
/// Return the ROS type name.
pub fn EndpointInfo::type_name(self : EndpointInfo) -> String {
  self.type_name
}

///|
/// Return the ROS type hash, or an empty string when unknown.
pub fn EndpointInfo::type_hash(self : EndpointInfo) -> String {
  self.type_hash
}

///|
/// Return the endpoint QoS profile.
pub fn EndpointInfo::qos(self : EndpointInfo) -> Qos {
  self.qos
}

///|
/// Return the 16-byte ROS graph GID.
pub fn EndpointInfo::gid(self : EndpointInfo) -> Bytes {
  self.gid
}

///|
/// Metadata for one discovered ROS service client or service server (mirrors
/// the service endpoint information exposed by newer ROS 2 rmw releases).
///
/// A service client has a request writer and a response reader. A service
/// server has a request reader and a response writer. The two GIDs are stored
/// in ROS reader/writer order: `reader_gid()` first and `writer_gid()` second.
#derive(Eq, Debug)
pub struct ServiceEndpointInfo {
  priv node_name : String
  priv node_namespace : String
  priv kind : EndpointKind
  priv name : String
  priv type_name : String
  priv type_hash : String
  priv reader_gid : Bytes
  priv writer_gid : Bytes
  priv qos : Qos
}

///|
/// Create service endpoint metadata.
///
/// `kind` must be `Client` or `Service`. The GID arguments are ordered as
/// `reader_gid` followed by `writer_gid` to match the ROS 2 read/write
/// endpoint convention used by this model.
pub fn ServiceEndpointInfo::new(
  node_name : String,
  node_namespace : String,
  kind : EndpointKind,
  service_name : String,
  type_name : String,
  type_hash : String,
  reader_gid : Bytes,
  writer_gid : Bytes,
  qos : Qos,
) -> ServiceEndpointInfo {
  {
    node_name,
    node_namespace,
    kind,
    name: service_name,
    type_name,
    type_hash,
    reader_gid,
    writer_gid,
    qos,
  }
}

///|
/// Return the owning node name.
pub fn ServiceEndpointInfo::node_name(self : ServiceEndpointInfo) -> String {
  self.node_name
}

///|
/// Return the owning node namespace.
pub fn ServiceEndpointInfo::node_namespace(
  self : ServiceEndpointInfo,
) -> String {
  self.node_namespace
}

///|
/// Return the node identity carried by this endpoint.
pub fn ServiceEndpointInfo::node(self : ServiceEndpointInfo) -> NodeInfo {
  NodeInfo::new(self.node_name, self.node_namespace)
}

///|
/// Return the endpoint kind (`Client` or `Service`).
pub fn ServiceEndpointInfo::kind(self : ServiceEndpointInfo) -> EndpointKind {
  self.kind
}

///|
/// Return the ROS service name.
pub fn ServiceEndpointInfo::name(self : ServiceEndpointInfo) -> String {
  self.name
}

///|
/// Return the ROS service name.
pub fn ServiceEndpointInfo::service_name(self : ServiceEndpointInfo) -> String {
  self.name
}

///|
/// Return the ROS service type path.
pub fn ServiceEndpointInfo::type_name(self : ServiceEndpointInfo) -> String {
  self.type_name
}

///|
/// Return the ROS service type hash, or an empty string when unknown.
pub fn ServiceEndpointInfo::type_hash(self : ServiceEndpointInfo) -> String {
  self.type_hash
}

///|
/// Return the GID of the service's reader endpoint.
pub fn ServiceEndpointInfo::reader_gid(self : ServiceEndpointInfo) -> Bytes {
  self.reader_gid
}

///|
/// Return the GID of the service's writer endpoint.
pub fn ServiceEndpointInfo::writer_gid(self : ServiceEndpointInfo) -> Bytes {
  self.writer_gid
}

///|
/// Return the endpoint GIDs in `[reader_gid, writer_gid]` order.
pub fn ServiceEndpointInfo::endpoint_gids(
  self : ServiceEndpointInfo,
) -> Array[Bytes] {
  [self.reader_gid, self.writer_gid]
}

///|
/// Return the endpoint QoS profile.
pub fn ServiceEndpointInfo::qos(self : ServiceEndpointInfo) -> Qos {
  self.qos
}

///|
fn node_info_equal(left : NodeInfo, right : NodeInfo) -> Bool {
  left.name == right.name && left.node_namespace == right.node_namespace
}

///|
fn sort_unique_strings(values : Array[String]) -> Array[String] {
  let unique : Array[String] = []
  for value in values {
    if !unique.contains(value) {
      unique.push(value)
    }
  }
  unique.sort_by(fn(left, right) { left.lexical_compare(right) })
  unique
}

///|
fn bytes_compare(left : Bytes, right : Bytes) -> Int32 {
  let common = if left.length() < right.length() {
    left.length()
  } else {
    right.length()
  }
  for index in 0..<common {
    let left_byte = left[index].to_int()
    let right_byte = right[index].to_int()
    if left_byte != right_byte {
      return if left_byte < right_byte { -1 } else { 1 }
    }
  }
  if left.length() < right.length() {
    -1
  } else if left.length() > right.length() {
    1
  } else {
    0
  }
}

///|
fn topic_endpoint_order_key(endpoint : EndpointInfo) -> String {
  endpoint.node_namespace +
  "\u{0000}" +
  endpoint.node_name +
  "\u{0000}" +
  endpoint.name
}

///|
fn service_endpoint_order_key(endpoint : ServiceEndpointInfo) -> String {
  endpoint.node_namespace +
  "\u{0000}" +
  endpoint.node_name +
  "\u{0000}" +
  endpoint.name
}

///|
fn compare_topic_endpoints(left : EndpointInfo, right : EndpointInfo) -> Int32 {
  let by_key = topic_endpoint_order_key(left).lexical_compare(
    topic_endpoint_order_key(right),
  )
  if by_key != 0 {
    return by_key
  }
  let by_kind = endpoint_kind_rank(left.kind).compare(
    endpoint_kind_rank(right.kind),
  )
  if by_kind != 0 {
    by_kind
  } else {
    bytes_compare(left.gid, right.gid)
  }
}

///|
fn compare_service_endpoints(
  left : ServiceEndpointInfo,
  right : ServiceEndpointInfo,
) -> Int32 {
  let by_key = service_endpoint_order_key(left).lexical_compare(
    service_endpoint_order_key(right),
  )
  if by_key != 0 {
    return by_key
  }
  let by_kind = endpoint_kind_rank(left.kind).compare(
    endpoint_kind_rank(right.kind),
  )
  if by_kind != 0 {
    return by_kind
  }
  let by_reader = bytes_compare(left.reader_gid, right.reader_gid)
  if by_reader != 0 {
    by_reader
  } else {
    bytes_compare(left.writer_gid, right.writer_gid)
  }
}

///|
/// A snapshot of the ROS 2 graph cache.
///
/// Topic endpoints (publishers and subscriptions) and service endpoints
/// (clients and service servers) are stored separately. All query methods
/// return deterministic, sorted snapshots; ties are broken by endpoint GID
/// bytes. Collection methods return a new graph value and never mutate an
/// existing snapshot.
pub struct Graph {
  priv nodes : Array[NodeInfo]
  priv endpoints : Array[EndpointInfo]
  priv service_endpoints : Array[ServiceEndpointInfo]
}

///|
/// Create an empty graph cache.
pub fn Graph::new() -> Graph {
  { nodes: [], endpoints: [], service_endpoints: [], }
}

///|
/// Return a new graph with the node inserted or replaced.
pub fn Graph::add_node(self : Graph, node : NodeInfo) -> Graph {
  let nodes = self.nodes.copy()
  for index in 0..<nodes.length() {
    if node_info_equal(nodes[index], node) {
      nodes[index] = node
      return {
        nodes,
        endpoints: self.endpoints,
        service_endpoints: self.service_endpoints,
      }
    }
  }
  nodes.push(node)
  {
    nodes,
    endpoints: self.endpoints,
    service_endpoints: self.service_endpoints,
  }
}

///|
/// Return a new graph without the node and every topic or service endpoint
/// owned by it.
pub fn Graph::remove_node(
  self : Graph,
  name : String,
  node_namespace : String,
) -> Graph {
  let nodes = self.nodes.filter(fn(node) {
    node.name != name || node.node_namespace != node_namespace
  })
  let endpoints = self.endpoints.filter(fn(endpoint) {
    endpoint.node_name != name || endpoint.node_namespace != node_namespace
  })
  let service_endpoints = self.service_endpoints.filter(fn(endpoint) {
    endpoint.node_name != name || endpoint.node_namespace != node_namespace
  })
  { nodes, endpoints, service_endpoints, }
}

///|
/// Return a new graph with the topic endpoint inserted or replaced.
///
/// The endpoint GID must be non-empty and `kind` must be `Publisher` or
/// `Subscription`; service endpoints must be added through
/// `add_service_endpoint`. An endpoint with the same GID replaces the existing
/// topic endpoint.
pub fn Graph::add_endpoint(
  self : Graph,
  endpoint : EndpointInfo,
) -> Result[Graph, @errors.RosError] {
  if endpoint.gid.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS topic endpoint GID must not be empty",
      ),
    )
  }
  match endpoint.kind {
    Publisher | Subscription => ()
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "a ROS topic endpoint kind must be Publisher or Subscription",
        ),
      )
  }
  let endpoints = self.endpoints.copy()
  for index in 0..<endpoints.length() {
    if endpoints[index].gid == endpoint.gid {
      endpoints[index] = endpoint
      return Ok({
        nodes: self.nodes,
        endpoints,
        service_endpoints: self.service_endpoints,
      })
    }
  }
  endpoints.push(endpoint)
  Ok({
    nodes: self.nodes,
    endpoints,
    service_endpoints: self.service_endpoints,
  })
}

///|
/// Return a new graph with the service endpoint inserted or replaced.
///
/// `kind` must be `Client` or `Service` and both reader and writer GIDs must be
/// non-empty. Every existing service endpoint sharing either the reader or
/// writer GID is replaced by the new endpoint.
pub fn Graph::add_service_endpoint(
  self : Graph,
  endpoint : ServiceEndpointInfo,
) -> Result[Graph, @errors.RosError] {
  match endpoint.kind {
    Client | Service => ()
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "a ROS service endpoint kind must be Client or Service",
        ),
      )
  }
  if endpoint.reader_gid.length() == 0 || endpoint.writer_gid.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS service endpoint requires non-empty reader and writer GIDs",
      ),
    )
  }
  let service_endpoints = self.service_endpoints.filter(fn(existing) {
    existing.reader_gid != endpoint.reader_gid &&
    existing.reader_gid != endpoint.writer_gid &&
    existing.writer_gid != endpoint.reader_gid &&
    existing.writer_gid != endpoint.writer_gid
  })
  service_endpoints.push(endpoint)
  Ok({ nodes: self.nodes, endpoints: self.endpoints, service_endpoints, })
}

///|
/// Return a new graph without topic and service endpoints carrying the given
/// GID.
pub fn Graph::remove_endpoint(self : Graph, gid : Bytes) -> Graph {
  if gid.length() == 0 {
    return self
  }
  let endpoints = self.endpoints.filter(fn(endpoint) { endpoint.gid != gid })
  let service_endpoints = self.service_endpoints.filter(fn(endpoint) {
    endpoint.reader_gid != gid && endpoint.writer_gid != gid
  })
  { nodes: self.nodes, endpoints, service_endpoints, }
}

///|
/// Return a new graph without the service endpoint carrying the given reader
/// or writer GID.
pub fn Graph::remove_service_endpoint(self : Graph, gid : Bytes) -> Graph {
  if gid.length() == 0 {
    return self
  }
  let service_endpoints = self.service_endpoints.filter(fn(endpoint) {
    endpoint.reader_gid != gid && endpoint.writer_gid != gid
  })
  { nodes: self.nodes, endpoints: self.endpoints, service_endpoints, }
}

///|
/// Return a copy of all cached topic endpoints in deterministic order.
pub fn Graph::endpoints(self : Graph) -> Array[EndpointInfo] {
  let endpoints = self.endpoints.copy()
  endpoints.sort_by(compare_topic_endpoints)
  endpoints
}

///|
/// Return a copy of all cached service endpoints in deterministic order.
pub fn Graph::service_endpoints(self : Graph) -> Array[ServiceEndpointInfo] {
  let endpoints = self.service_endpoints.copy()
  endpoints.sort_by(compare_service_endpoints)
  endpoints
}

///|
/// Return the discovered node names and namespaces.
pub fn Graph::node_names(self : Graph) -> Array[NodeInfo] {
  let nodes = self.nodes.copy()
  nodes.sort_by(fn(left, right) {
    let left_key = left.node_namespace + "\u{0000}" + left.name
    let right_key = right.node_namespace + "\u{0000}" + right.name
    left_key.lexical_compare(right_key)
  })
  nodes
}

///|
fn graph_name_and_types(
  names_source : Array[String],
  types_source : Array[(String, String)],
) -> Array[(String, Array[String])] {
  let names = sort_unique_strings(names_source)
  let result : Array[(String, Array[String])] = []
  for name in names {
    let types : Array[String] = []
    for entry in types_source {
      if entry.0 == name && entry.1 != "" {
        types.push(entry.1)
      }
    }
    result.push((name, sort_unique_strings(types)))
  }
  result
}

///|
/// Return topic names and their advertised ROS types.
pub fn Graph::topic_names_and_types(self : Graph) -> Array[TopicInfo] {
  let names : Array[String] = []
  let types : Array[(String, String)] = []
  for endpoint in self.endpoints {
    if endpoint.kind == Publisher || endpoint.kind == Subscription {
      names.push(endpoint.name)
      types.push((endpoint.name, endpoint.type_name))
    }
  }
  let result : Array[TopicInfo] = []
  for entry in graph_name_and_types(names, types) {
    result.push(TopicInfo::new(entry.0, entry.1))
  }
  result
}

///|
/// Return service names and their advertised ROS types.
pub fn Graph::service_names_and_types(self : Graph) -> Array[ServiceInfo] {
  let names : Array[String] = []
  let types : Array[(String, String)] = []
  for endpoint in self.service_endpoints {
    if endpoint.kind == Client || endpoint.kind == Service {
      names.push(endpoint.name)
      types.push((endpoint.name, endpoint.type_name))
    }
  }
  let result : Array[ServiceInfo] = []
  for entry in graph_name_and_types(names, types) {
    result.push(ServiceInfo::new(entry.0, entry.1))
  }
  result
}

///|
fn graph_count_topic_endpoints(
  endpoints : Array[EndpointInfo],
  kind : EndpointKind,
  name : String,
) -> Int32 {
  let mut count = 0
  for endpoint in endpoints {
    if endpoint.kind == kind && endpoint.name == name {
      count += 1
    }
  }
  count
}

///|
fn graph_count_service_endpoints(
  endpoints : Array[ServiceEndpointInfo],
  kind : EndpointKind,
  name : String,
) -> Int32 {
  let mut count = 0
  for endpoint in endpoints {
    if endpoint.kind == kind && endpoint.name == name {
      count += 1
    }
  }
  count
}

///|
/// Count publishers of a topic.
pub fn Graph::count_publishers(self : Graph, topic_name : String) -> Int32 {
  graph_count_topic_endpoints(self.endpoints, Publisher, topic_name)
}

///|
/// Count subscriptions of a topic.
pub fn Graph::count_subscribers(self : Graph, topic_name : String) -> Int32 {
  graph_count_topic_endpoints(self.endpoints, Subscription, topic_name)
}

///|
/// Count clients of a service.
pub fn Graph::count_clients(self : Graph, service_name : String) -> Int32 {
  graph_count_service_endpoints(self.service_endpoints, Client, service_name)
}

///|
/// Count service servers of a service.
pub fn Graph::count_services(self : Graph, service_name : String) -> Int32 {
  graph_count_service_endpoints(self.service_endpoints, Service, service_name)
}

///|
fn graph_topic_endpoints_by_name_and_kind(
  endpoints : Array[EndpointInfo],
  name : String,
  kind : EndpointKind,
) -> Array[EndpointInfo] {
  let result = endpoints.filter(fn(endpoint) {
    endpoint.name == name && endpoint.kind == kind
  })
  result.sort_by(compare_topic_endpoints)
  result
}

///|
fn graph_service_endpoints_by_name_and_kind(
  endpoints : Array[ServiceEndpointInfo],
  name : String,
  kind : EndpointKind,
) -> Array[ServiceEndpointInfo] {
  let result = endpoints.filter(fn(endpoint) {
    endpoint.name == name && endpoint.kind == kind
  })
  result.sort_by(compare_service_endpoints)
  result
}

///|
/// Return publisher endpoint info for a topic.
pub fn Graph::publishers_info_by_topic(
  self : Graph,
  topic_name : String,
) -> Array[EndpointInfo] {
  graph_topic_endpoints_by_name_and_kind(self.endpoints, topic_name, Publisher)
}

///|
/// Return subscription endpoint info for a topic.
pub fn Graph::subscriptions_info_by_topic(
  self : Graph,
  topic_name : String,
) -> Array[EndpointInfo] {
  graph_topic_endpoints_by_name_and_kind(
    self.endpoints,
    topic_name,
    Subscription,
  )
}

///|
/// Return client endpoint info for a service.
pub fn Graph::clients_info_by_service(
  self : Graph,
  service_name : String,
) -> Array[ServiceEndpointInfo] {
  graph_service_endpoints_by_name_and_kind(
    self.service_endpoints,
    service_name,
    Client,
  )
}

///|
/// Return service-server endpoint info for a service.
pub fn Graph::services_info_by_service(
  self : Graph,
  service_name : String,
) -> Array[ServiceEndpointInfo] {
  graph_service_endpoints_by_name_and_kind(
    self.service_endpoints,
    service_name,
    Service,
  )
}
