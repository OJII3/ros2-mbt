///|
/// An opaque correlation token for an in-flight RMW request. On the client a
/// token is valid until its response is consumed, the request is cancelled or
/// expires, or the client closes; on the server until the request is answered,
/// discarded, or the server closes. An invalid token reports an error instead
/// of delivering a stale response.
#derive(Eq, Debug)
pub struct RequestToken {
  priv bytes : Bytes
}

///|
pub fn RequestToken::new(bytes : Bytes) -> RequestToken {
  { bytes, }
}

///|
pub fn RequestToken::to_bytes(self : RequestToken) -> Bytes {
  self.bytes
}

///|
#derive(Eq, Debug)
pub struct PublisherOptions {
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : Qos
}

///|
pub fn PublisherOptions::new(
  topic_name : String,
  type_name : String,
  type_hash : String,
  qos : Qos,
) -> PublisherOptions {
  { topic_name, type_name, type_hash, qos, }
}

///|
pub fn PublisherOptions::topic_name(self : PublisherOptions) -> String {
  self.topic_name
}

///|
pub fn PublisherOptions::type_name(self : PublisherOptions) -> String {
  self.type_name
}

///|
/// Return the RIHS01 type hash, or an empty string when unknown.
pub fn PublisherOptions::type_hash(self : PublisherOptions) -> String {
  self.type_hash
}

///|
pub fn PublisherOptions::qos(self : PublisherOptions) -> Qos {
  self.qos
}

///|
#derive(Eq, Debug)
pub struct SubscriptionOptions {
  priv topic_name : String
  priv type_name : String
  priv type_hash : String
  priv qos : Qos
}

///|
pub fn SubscriptionOptions::new(
  topic_name : String,
  type_name : String,
  type_hash : String,
  qos : Qos,
) -> SubscriptionOptions {
  { topic_name, type_name, type_hash, qos, }
}

///|
pub fn SubscriptionOptions::topic_name(self : SubscriptionOptions) -> String {
  self.topic_name
}

///|
pub fn SubscriptionOptions::type_name(self : SubscriptionOptions) -> String {
  self.type_name
}

///|
/// Return the RIHS01 type hash, or an empty string when unknown.
pub fn SubscriptionOptions::type_hash(self : SubscriptionOptions) -> String {
  self.type_hash
}

///|
pub fn SubscriptionOptions::qos(self : SubscriptionOptions) -> Qos {
  self.qos
}

///|
#derive(Eq, Debug)
pub struct ServiceOptions {
  priv service_name : String
  priv type_name : String
  priv request_type_hash : String
  priv response_type_hash : String
  priv service_type_hash : String
  priv qos : Qos
}

///|
pub fn ServiceOptions::new(
  service_name : String,
  type_name : String,
  request_type_hash : String,
  response_type_hash : String,
  qos : Qos,
  service_type_hash~ : String = "",
) -> ServiceOptions {
  {
    service_name,
    type_name,
    request_type_hash,
    response_type_hash,
    service_type_hash,
    qos,
  }
}

///|
pub fn ServiceOptions::service_name(self : ServiceOptions) -> String {
  self.service_name
}

///|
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
/// Return the RIHS01 service-level type hash, or an empty string when unknown.
pub fn ServiceOptions::service_type_hash(self : ServiceOptions) -> String {
  self.service_type_hash
}

///|
pub fn ServiceOptions::qos(self : ServiceOptions) -> Qos {
  self.qos
}
