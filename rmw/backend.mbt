///|
/// An opaque correlation token for an in-flight RMW request.
///
/// On the client side a token is valid until its response is consumed, the
/// request is cancelled or expires, or the client closes. On the server side
/// it is valid until the request is answered, discarded, or the server closes.
/// After that, using the token reports an error rather than delivering a
/// response.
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
/// Options for creating a DDS/ROS publisher.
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
/// Options for creating a DDS/ROS subscription.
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
/// Options for creating a DDS/ROS service client or server.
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
