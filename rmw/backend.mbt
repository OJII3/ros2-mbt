///|
/// An opaque correlation token for an in-flight RMW request.
#derive(Eq, Debug)
pub struct RequestToken {
  priv bytes : Bytes
}

///|
/// Create a request correlation token from its opaque byte representation.
pub fn RequestToken::new(bytes : Bytes) -> RequestToken {
  { bytes, }
}

///|
/// Return the opaque byte representation of a request correlation token.
pub fn RequestToken::to_bytes(self : RequestToken) -> Bytes {
  self.bytes
}

///|
/// Options for creating a publisher through a `NodeFactory`.
#derive(Eq, Debug)
pub struct PublisherOptions {
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : Qos
}

///|
/// Create publisher options.
pub fn PublisherOptions::new(
  topic_name : String,
  type_name : String,
  type_hash : String,
  qos : Qos,
) -> PublisherOptions {
  { topic_name, type_name, type_hash, qos, }
}

///|
/// Return the ROS topic name.
pub fn PublisherOptions::topic_name(self : PublisherOptions) -> String {
  self.topic_name
}

///|
/// Return the full ROS type path.
pub fn PublisherOptions::type_name(self : PublisherOptions) -> String {
  self.type_name
}

///|
/// Return the RIHS01 type hash, or an empty string when unknown.
pub fn PublisherOptions::type_hash(self : PublisherOptions) -> String {
  self.type_hash
}

///|
/// Return the publisher QoS profile.
pub fn PublisherOptions::qos(self : PublisherOptions) -> Qos {
  self.qos
}

///|
/// Options for creating a subscription through a `NodeFactory`.
#derive(Eq, Debug)
pub struct SubscriptionOptions {
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : Qos
}

///|
/// Create subscription options.
pub fn SubscriptionOptions::new(
  topic_name : String,
  type_name : String,
  type_hash : String,
  qos : Qos,
) -> SubscriptionOptions {
  { topic_name, type_name, type_hash, qos, }
}

///|
/// Return the ROS topic name.
pub fn SubscriptionOptions::topic_name(self : SubscriptionOptions) -> String {
  self.topic_name
}

///|
/// Return the full ROS type path.
pub fn SubscriptionOptions::type_name(self : SubscriptionOptions) -> String {
  self.type_name
}

///|
/// Return the RIHS01 type hash, or an empty string when unknown.
pub fn SubscriptionOptions::type_hash(self : SubscriptionOptions) -> String {
  self.type_hash
}

///|
/// Return the subscription QoS profile.
pub fn SubscriptionOptions::qos(self : SubscriptionOptions) -> Qos {
  self.qos
}

///|
/// Options for creating a service client or server through a `NodeFactory`.
#derive(Eq, Debug)
pub struct ServiceOptions {
  priv service_name : String
  priv type_name : String
  priv request_type_hash : String
  priv response_type_hash : String
  priv qos : Qos
}

///|
/// Create service options.
pub fn ServiceOptions::new(
  service_name : String,
  type_name : String,
  request_type_hash : String,
  response_type_hash : String,
  qos : Qos,
) -> ServiceOptions {
  { service_name, type_name, request_type_hash, response_type_hash, qos, }
}

///|
/// Return the ROS service name.
pub fn ServiceOptions::service_name(self : ServiceOptions) -> String {
  self.service_name
}

///|
/// Return the full ROS service type path.
pub fn ServiceOptions::type_name(self : ServiceOptions) -> String {
  self.type_name
}

///|
/// Return the RIHS01 request type hash, or an empty string when unknown.
pub fn ServiceOptions::request_type_hash(self : ServiceOptions) -> String {
  self.request_type_hash
}

///|
/// Return the RIHS01 response type hash, or an empty string when unknown.
pub fn ServiceOptions::response_type_hash(self : ServiceOptions) -> String {
  self.response_type_hash
}

///|
/// Return the service QoS profile.
pub fn ServiceOptions::qos(self : ServiceOptions) -> Qos {
  self.qos
}

///|
/// RMW-neutral factory for creating nodes from a context.
///
/// A context creates at most one node. The DDS implementation binds the
/// context's single ROS node identity to the node and rejects a second
/// `create_node` call with `InvalidState` instead of replacing the existing
/// node identity. Node creation consumes the context: the returned node owns
/// the context's resources, closing the node closes the underlying context
/// (for DDS, the `RosParticipant`), and creating a node from a closed context
/// fails with `InvalidState`.
pub(open) trait ContextFactory {
  /// Create a node with the given namespace and name.
  ///
  /// The context is consumed by this call. The returned node owns the
  /// context's resources, and closing the node may close the underlying
  /// context.
  async fn create_node(Self, String, String) -> Result[&Node, @errors.RosError]
}

///|
/// RMW-neutral factory for creating endpoints from a node.
pub(open) trait NodeFactory {
  /// Create a publisher for the given topic options.
  async fn create_publisher(Self, PublisherOptions) -> Result[
    &Publisher,
    @errors.RosError,
  ]
  /// Create a subscription for the given topic options.
  async fn create_subscription(Self, SubscriptionOptions) -> Result[
    &Subscription,
    @errors.RosError,
  ]
  /// Create a service client for the given service options.
  async fn create_client(Self, ServiceOptions) -> Result[
    &Client,
    @errors.RosError,
  ]
  /// Create a service server for the given service options.
  async fn create_service(Self, ServiceOptions) -> Result[
    &Service,
    @errors.RosError,
  ]
}
