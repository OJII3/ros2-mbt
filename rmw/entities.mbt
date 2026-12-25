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
/// RMW-neutral publisher contract operating on serialized payloads.
pub(open) trait Publisher {
  /// Enqueue one serialized CDR payload without waiting for I/O.
  fn publish(Self, Bytes) -> Result[Unit, @errors.RosError]
  /// Return the ROS topic name.
  fn topic_name(Self) -> String
  /// Return the full ROS type path.
  fn type_name(Self) -> String
  /// Return the RIHS01 type hash, or an empty string when unknown.
  fn type_hash(Self) -> String
  /// Return the publisher's QoS profile.
  fn qos(Self) -> Qos
  /// Close the publisher without waiting for I/O. Closing is idempotent.
  fn close(Self) -> Result[Unit, @errors.RosError]
}

///|
/// RMW-neutral subscription contract operating on serialized payloads.
pub(open) trait Subscription {
  /// Return one buffered serialized CDR payload without blocking.
  ///
  /// `Ok(None)` means no sample is currently available. Waiting belongs to the
  /// runtime layer, not to the RMW contract.
  fn take_now(Self) -> Result[Bytes?, @errors.RosError]
  /// Return the ROS topic name.
  fn topic_name(Self) -> String
  /// Return the full ROS type path.
  fn type_name(Self) -> String
  /// Return the RIHS01 type hash, or an empty string when unknown.
  fn type_hash(Self) -> String
  /// Return the subscription's QoS profile.
  fn qos(Self) -> Qos
  /// Close the subscription without waiting for I/O. Closing is idempotent.
  fn close(Self) -> Result[Unit, @errors.RosError]
}

///|
/// RMW-neutral service client contract operating on serialized payloads.
pub(open) trait Client {
  /// Enqueue a serialized request and return its correlation token.
  fn request(Self, Bytes) -> Result[RequestToken, @errors.RosError]
  /// Return a buffered response for a request token without blocking.
  fn try_receive_response(Self, RequestToken) -> Result[
    Bytes?,
    @errors.RosError,
  ]
  /// Return the ROS service name.
  fn service_name(Self) -> String
  /// Return the full ROS service type path.
  fn type_name(Self) -> String
  /// Return the client's QoS profile.
  fn qos(Self) -> Qos
  /// Close the client without waiting for I/O. Closing is idempotent.
  fn close(Self) -> Result[Unit, @errors.RosError]
}

///|
/// RMW-neutral service server contract operating on serialized payloads.
pub(open) trait Service {
  /// Take one pending serialized request without blocking.
  fn take_request_now(Self) -> Result[ServiceRequest?, @errors.RosError]
  /// Enqueue a serialized response for a previously taken request.
  fn respond(Self, ServiceRequest, Bytes) -> Result[
    Unit,
    @errors.RosError,
  ]
  /// Return the ROS service name.
  fn service_name(Self) -> String
  /// Return the full ROS service type path.
  fn type_name(Self) -> String
  /// Return the server's QoS profile.
  fn qos(Self) -> Qos
  /// Close the server without waiting for I/O. Closing is idempotent.
  fn close(Self) -> Result[Unit, @errors.RosError]
}
