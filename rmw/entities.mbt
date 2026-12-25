///|
/// A serialized service request and its opaque correlation token.
///
/// The payload is the CDR-encoded request body. `token()` is an opaque
/// implementation-defined identifier that lets the same RMW implementation
/// correlate the response with the request; callers must pass it back to
/// `Service::respond` unchanged.
#derive(Eq, Debug)
pub struct ServiceRequest {
  priv payload : Bytes
  priv token : RequestToken
}

///|
/// Create a serialized service request.
pub fn ServiceRequest::new(
  payload : Bytes,
  token : RequestToken,
) -> ServiceRequest {
  { payload, token, }
}

///|
/// Return the serialized request payload.
pub fn ServiceRequest::payload(self : ServiceRequest) -> Bytes {
  self.payload
}

///|
/// Return the opaque request correlation token.
pub fn ServiceRequest::token(self : ServiceRequest) -> RequestToken {
  self.token
}

///|
/// RMW-neutral message type-support metadata contract.
///
/// MoonBit traits in this toolchain cannot be parameterized by the message
/// value type, so typed serialization remains on the concrete type descriptor
/// (for example `RosMessageType[T]::encode` and `decode`). This contract covers
/// the type metadata shared by RMW endpoints and graph information.
pub(open) trait TypeSupport {
  /// Return the full ROS type path (for example `std_msgs/msg/String`).
  fn type_path(Self) -> String
  /// Return the RIHS01 type hash spelling.
  fn type_hash(Self) -> String
}

///|
/// RMW-neutral context contract (a participant or middleware instance).
pub(open) trait Context {
  /// Return the graph snapshot including local and remote entities.
  fn graph(Self) -> Graph
  /// Close the context and release its endpoints.
  async fn close(Self) -> Result[Unit, @errors.RosError]
}

///|
/// RMW-neutral node contract.
///
/// Every node can create endpoints through `NodeFactory`, so a `&Node`
/// returned by `ContextFactory::create_node` can be used directly to create
/// publishers, subscriptions, clients, and services.
pub(open) trait Node: NodeFactory {
  /// Configure the node name and namespace.
  async fn set_node_identity(Self, node_name : String, node_namespace : String) -> Result[
    Unit,
    @errors.RosError,
  ]
  /// Return the graph snapshot including local and remote entities.
  fn graph(Self) -> Graph
  /// Close the node and stop endpoint dispatch.
  async fn close(Self) -> Result[Unit, @errors.RosError]
}

///|
/// RMW-neutral publisher contract operating on serialized payloads.
pub(open) trait Publisher {
  /// Publish one serialized CDR payload.
  async fn publish(Self, Bytes) -> Result[Unit, @errors.RosError]
  /// Return the ROS topic name.
  fn topic_name(Self) -> String
  /// Return the full ROS type path.
  fn type_name(Self) -> String
  /// Return the RIHS01 type hash, or an empty string when unknown.
  fn type_hash(Self) -> String
  /// Return the publisher's QoS profile.
  fn qos(Self) -> Qos
  /// Stop dispatch, release local routes, and unregister any local endpoint
  /// owned by the publisher.
  ///
  /// Closing is idempotent. Implementations that own a registered local
  /// endpoint release it; failed releases remain owned and are retried by a
  /// later `close`.
  async fn close(Self) -> Result[Unit, @errors.RosError]
}

///|
/// RMW-neutral subscription contract operating on serialized payloads.
pub(open) trait Subscription {
  /// Wait for and return one serialized CDR payload.
  ///
  /// The call blocks until a sample is available or the subscription closes or
  /// errors. Implementations that can report no sample without blocking may
  /// return `Ok(None)`; implementations that block until a sample arrives
  /// return `Err` when the subscription closes and never `Ok(None)` in normal
  /// operation.
  async fn take(Self) -> Result[Bytes?, @errors.RosError]
  /// Return the ROS topic name.
  fn topic_name(Self) -> String
  /// Return the full ROS type path.
  fn type_name(Self) -> String
  /// Return the RIHS01 type hash, or an empty string when unknown.
  fn type_hash(Self) -> String
  /// Return the subscription's QoS profile.
  fn qos(Self) -> Qos
  /// Stop dispatch and release local routes.
  ///
  /// Implementations that own a registered local endpoint also unregister it
  /// and retry failed releases on a later `close`. Low-level subscriptions
  /// created from a borrowed socket and a discovered publication do not own a
  /// registered endpoint, so closing them only stops dispatch and releases
  /// their local routes. Closing is idempotent.
  async fn close(Self) -> Result[Unit, @errors.RosError]
}

///|
/// RMW-neutral service client contract operating on serialized payloads.
pub(open) trait Client {
  /// Send a serialized request and wait for the serialized response.
  async fn call(Self, Bytes) -> Result[Bytes, @errors.RosError]
  /// Send a serialized request and return its correlation token.
  async fn request(Self, Bytes) -> Result[RequestToken, @errors.RosError]
  /// Wait for and return the serialized response for a request token.
  async fn receive_response(Self, RequestToken) -> Result[
    Bytes,
    @errors.RosError,
  ]
  /// Return the ROS service name.
  fn service_name(Self) -> String
  /// Return the full ROS service type path.
  fn type_name(Self) -> String
  /// Return the client's QoS profile.
  fn qos(Self) -> Qos
  /// Close the client and unregister its endpoints.
  async fn close(Self) -> Result[Unit, @errors.RosError]
}

///|
/// RMW-neutral service server contract operating on serialized payloads.
pub(open) trait Service {
  /// Take one pending serialized request without blocking.
  fn take_request(Self) -> Result[ServiceRequest?, @errors.RosError]
  /// Send a serialized response for a previously taken request.
  async fn respond(Self, ServiceRequest, Bytes) -> Result[
    Unit,
    @errors.RosError,
  ]
  /// Return the ROS service name.
  fn service_name(Self) -> String
  /// Return the full ROS service type path.
  fn type_name(Self) -> String
  /// Return the server's QoS profile.
  fn qos(Self) -> Qos
  /// Close the server and unregister its endpoints.
  async fn close(Self) -> Result[Unit, @errors.RosError]
}
