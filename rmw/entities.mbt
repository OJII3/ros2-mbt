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
  priv token : Bytes
}

///|
/// Create a serialized service request.
pub fn ServiceRequest::new(payload : Bytes, token : Bytes) -> ServiceRequest {
  { payload, token, }
}

///|
/// Return the serialized request payload.
pub fn ServiceRequest::payload(self : ServiceRequest) -> Bytes {
  self.payload
}

///|
/// Return the opaque request correlation token.
pub fn ServiceRequest::token(self : ServiceRequest) -> Bytes {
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
  fn close(Self) -> Unit
}

///|
/// RMW-neutral node contract.
pub(open) trait Node {
  /// Configure the node namespace and name.
  async fn set_node_identity(Self, String, String) -> Result[
    Unit,
    @errors.RosError,
  ]
  /// Return the graph snapshot including local and remote entities.
  fn graph(Self) -> Graph
  /// Close the node and stop endpoint dispatch.
  fn close(Self) -> Unit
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
  /// Closing is idempotent. Implementations that own a registered local SEDP
  /// endpoint (the DDS factory publisher) release it; failed releases remain
  /// owned and are retried by a later `close`.
  async fn close(Self) -> Result[Unit, @errors.RosError]
}

///|
/// RMW-neutral subscription contract operating on serialized payloads.
pub(open) trait Subscription {
  /// Wait for and return one serialized CDR payload.
  ///
  /// `None` means no sample is available without blocking further (an
  /// implementation may instead return `Err` on timeout).
  async fn take(Self) -> Result[Bytes?, @errors.RosError]
  /// Return the ROS topic name.
  fn topic_name(Self) -> String
  /// Return the full ROS type path.
  fn type_name(Self) -> String
  /// Stop dispatch and release local routes.
  ///
  /// Implementations that own a registered local SEDP endpoint (the DDS
  /// factory `RmwSubscription`) also unregister it and retry failed releases on
  /// a later `close`. Low-level subscriptions created from a borrowed socket
  /// and a discovered publication (`RosSubscription` and
  /// `ReliableRosSubscription`) do not own a registered endpoint, so closing
  /// them only stops dispatch and releases their local routes. Closing is
  /// idempotent.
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
  /// Close the server and unregister its endpoints.
  async fn close(Self) -> Result[Unit, @errors.RosError]
}
