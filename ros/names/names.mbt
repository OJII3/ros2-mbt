///|
#derive(Eq, Debug)
pub(all) enum DdsTopicKind {
  Topic
  ServiceRequest
  ServiceResponse
}

///|
pub extend DdsTopicKind with Eq::{not_equal, equal}

///|
pub extend DdsTopicKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// RIHS version prefix used by ROS 2 type-description hashes.
pub const RIHS01_PREFIX : String = "RIHS01_"

///|
/// Number of lowercase hexadecimal digits after `RIHS01_` in a type hash.
pub const TYPE_HASH_HEX_LENGTH : Int32 = 64

///|
#derive(Eq, Debug)
pub struct RosName {
  priv value : String
}

///|
pub extend RosName with Eq::{not_equal, equal}

///|
pub extend RosName with @moonbitlang/core/debug.Debug::{to_repr}

///|
fn ros_identifier_is_valid(value : String) -> Bool {
  let bytes = @utf8.encode(value)
  if bytes.length() == 0 {
    return false
  }
  for index in 0..<bytes.length() {
    let byte = bytes[index]
    let is_letter = (byte >= b'A' && byte <= b'Z') ||
      (byte >= b'a' && byte <= b'z') ||
      byte == b'_'
    let is_digit = byte >= b'0' && byte <= b'9'
    if index == 0 {
      if !is_letter {
        return false
      }
    } else if !is_letter && !is_digit {
      return false
    }
  }
  true
}

///|
fn ros_name_is_valid(value : String) -> Bool {
  let bytes = @utf8.encode(value)
  if bytes.length() == 0 {
    return false
  }
  let mut index = 0
  if bytes[0] == b'/' {
    index = 1
  }
  if index >= bytes.length() {
    return false
  }
  let mut at_token_start = true
  while index < bytes.length() {
    let byte = bytes[index]
    if byte == b'/' {
      if at_token_start {
        return false
      }
      at_token_start = true
    } else {
      let is_letter = (byte >= b'A' && byte <= b'Z') ||
        (byte >= b'a' && byte <= b'z') ||
        byte == b'_'
      let is_digit = byte >= b'0' && byte <= b'9'
      if at_token_start {
        if !is_letter {
          return false
        }
        at_token_start = false
      } else if !is_letter && !is_digit {
        return false
      }
    }
    index += 1
  }
  !at_token_start
}

///|
pub fn RosName::new(value : String) -> Result[RosName, @errors.RosError] {
  if !ros_name_is_valid(value) {
    return Err(
      @errors.RosError::invalid_argument(
        "invalid ROS name: expected '/'-separated identifiers",
      ),
    )
  }
  Ok({ value, })
}

///|
pub fn RosName::value(self : RosName) -> String {
  self.value
}

///|
pub fn RosName::is_absolute(self : RosName) -> Bool {
  self.value.has_prefix("/")
}

///|
pub fn RosName::is_hidden(self : RosName) -> Bool {
  for token in self.value.split("/").collect() {
    if token.has_prefix("_") {
      return true
    }
  }
  false
}

///|
/// Return the absolute form of the name, prefixing `/` to a relative name.
///
/// Normalization only adds the leading `/`; the tokens validated by `new` are
/// kept unchanged. Normalizing an absolute name returns it unchanged, so the
/// operation is idempotent.
pub fn RosName::normalize(self : RosName) -> RosName {
  if self.is_absolute() {
    self
  } else {
    { value: "/" + self.value, }
  }
}

///|
/// Return the DDS name for this ROS name using the prefix of `kind`.
///
/// The name is normalized to its absolute form before the prefix is applied, so
/// `chatter` and `/chatter` both map to `rt/chatter`. `dds_topic_to_ros_name`
/// inverts the `Topic` form and returns the normalized absolute name, so
/// `dds_topic_to_ros_name(name.to_dds_topic_name(Topic)) == Ok(name.normalize())`
/// for every valid `RosName`.
pub fn RosName::to_dds_topic_name(
  self : RosName,
  kind : DdsTopicKind,
) -> String {
  let prefix = match kind {
    Topic => "rt/"
    ServiceRequest => "rq/"
    ServiceResponse => "rr/"
  }
  let normalized = self.normalize()
  prefix + normalized.value()[1:].to_owned()
}

///|
pub fn RosName::to_dds_service_request_name(self : RosName) -> String {
  self.to_dds_topic_name(ServiceRequest) + "Request"
}

///|
pub fn RosName::to_dds_service_response_name(self : RosName) -> String {
  self.to_dds_topic_name(ServiceResponse) + "Reply"
}

///|
#derive(Eq, Debug)
pub struct RosTypeIdentity {
  priv package_name : String
  priv interface_namespace : String
  priv type_name : String
}

///|
pub extend RosTypeIdentity with Eq::{not_equal, equal}

///|
pub extend RosTypeIdentity with @moonbitlang/core/debug.Debug::{to_repr}

///|
fn ros_interface_namespace_is_valid(value : String) -> Bool {
  value == "msg" || value == "srv" || value == "action"
}

///|
pub fn RosTypeIdentity::new(
  package_name : String,
  interface_namespace : String,
  type_name : String,
) -> Result[RosTypeIdentity, @errors.RosError] {
  if !ros_identifier_is_valid(package_name) {
    return Err(
      @errors.RosError::invalid_argument(
        "invalid ROS package name: " + package_name,
      ),
    )
  }
  if !ros_interface_namespace_is_valid(interface_namespace) {
    return Err(
      @errors.RosError::invalid_argument(
        "invalid ROS interface namespace: " + interface_namespace,
      ),
    )
  }
  if !ros_identifier_is_valid(type_name) {
    return Err(
      @errors.RosError::invalid_argument("invalid ROS type name: " + type_name),
    )
  }
  Ok({ package_name, interface_namespace, type_name, })
}

///|
pub fn RosTypeIdentity::parse(
  type_path : String,
) -> Result[RosTypeIdentity, @errors.RosError] {
  let parts = type_path.split("/").collect()
  if parts.length() != 3 {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS type path must contain package/namespace/type",
      ),
    )
  }
  RosTypeIdentity::new(
    parts[0].to_owned(),
    parts[1].to_owned(),
    parts[2].to_owned(),
  )
}

///|
pub fn RosTypeIdentity::resolve_reference(
  owner_package_name : String,
  owner_interface_namespace : String,
  reference : String,
) -> Result[RosTypeIdentity, @errors.RosError] {
  let reference = match RosTypeReference::parse(reference) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  reference.resolve(owner_package_name, owner_interface_namespace)
}

///|
pub fn RosTypeIdentity::package_name(self : RosTypeIdentity) -> String {
  self.package_name
}

///|
pub fn RosTypeIdentity::interface_namespace(self : RosTypeIdentity) -> String {
  self.interface_namespace
}

///|
pub fn RosTypeIdentity::type_name(self : RosTypeIdentity) -> String {
  self.type_name
}

///|
pub fn RosTypeIdentity::to_type_path(self : RosTypeIdentity) -> String {
  self.package_name + "/" + self.interface_namespace + "/" + self.type_name
}

///|
pub fn RosTypeIdentity::to_dds_type_name(self : RosTypeIdentity) -> String {
  self.package_name +
  "::" +
  self.interface_namespace +
  "::dds_::" +
  self.type_name +
  "_"
}

///|
pub fn RosTypeIdentity::with_type_name(
  self : RosTypeIdentity,
  type_name : String,
) -> Result[RosTypeIdentity, @errors.RosError] {
  RosTypeIdentity::new(self.package_name, self.interface_namespace, type_name)
}

///|
#derive(Eq, Debug)
pub struct RosTypeReference {
  priv package_name : String?
  priv interface_namespace : String?
  priv type_name : String
}

///|
pub extend RosTypeReference with Eq::{not_equal, equal}

///|
pub extend RosTypeReference with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn RosTypeReference::parse(
  reference : String,
) -> Result[RosTypeReference, @errors.RosError] {
  let parts = reference.split("/").collect()
  if parts.length() == 1 && ros_identifier_is_valid(parts[0].to_owned()) {
    return Ok({
      package_name: None,
      interface_namespace: None,
      type_name: parts[0].to_owned(),
    })
  }
  if parts.length() == 2 &&
    ros_identifier_is_valid(parts[0].to_owned()) &&
    ros_identifier_is_valid(parts[1].to_owned()) {
    return Ok({
      package_name: Some(parts[0].to_owned()),
      interface_namespace: None,
      type_name: parts[1].to_owned(),
    })
  }
  if parts.length() == 3 &&
    ros_identifier_is_valid(parts[0].to_owned()) &&
    ros_interface_namespace_is_valid(parts[1].to_owned()) &&
    ros_identifier_is_valid(parts[2].to_owned()) {
    return Ok({
      package_name: Some(parts[0].to_owned()),
      interface_namespace: Some(parts[1].to_owned()),
      type_name: parts[2].to_owned(),
    })
  }
  Err(
    @errors.RosError::invalid_argument(
      "ROS message type references must be Type, package/Type, or package/namespace/Type",
    ),
  )
}

///|
/// Resolve this reference to a concrete identity within the owner's package and
/// interface namespace.
///
/// The namespace rules are:
///
/// - `package/namespace/Type` keeps its explicit namespace.
/// - `package/Type` refers to `package/msg/Type`.
/// - An unqualified `Type` stays in the owner's package:
///   - from a `msg` owner it resolves to `msg/Type`;
///   - from a `srv` owner it resolves to `msg/Type`, because ROS interfaces
///     reference messages without a namespace inside a service definition;
///   - from an `action` owner it resolves to `action/Type` when
///     `action_type_exists` reports that the action-scoped type exists, and to
///     `msg/Type` otherwise. Generated action protocol messages refer to their
///     own goal, result, and feedback types this way.
///
/// `action_type_exists` receives the unqualified type name and is only consulted
/// for unqualified references inside an `action` owner. Callers without
/// action-scoped types can pass a predicate that always returns `false`.
pub fn RosTypeReference::resolve_in_scope(
  self : RosTypeReference,
  owner_package_name : String,
  owner_interface_namespace : String,
  action_type_exists : (String) -> Bool,
) -> Result[RosTypeIdentity, @errors.RosError] {
  let package_name = match self.package_name {
    Some(value) => value
    None => owner_package_name
  }
  let interface_namespace = match
    (self.package_name, self.interface_namespace) {
    (Some(_), Some(value)) => value
    (Some(_), None) => "msg"
    (None, _) =>
      if owner_interface_namespace == "action" &&
        action_type_exists(self.type_name) {
        "action"
      } else if owner_interface_namespace == "srv" ||
        owner_interface_namespace == "action" {
        "msg"
      } else {
        owner_interface_namespace
      }
  }
  RosTypeIdentity::new(package_name, interface_namespace, self.type_name)
}

///|
/// Resolve this reference when the owner defines no action-scoped types.
///
/// Equivalent to `resolve_in_scope` with a predicate that always returns
/// `false`, so an unqualified reference from a `srv` or `action` owner resolves
/// to the owner package's `msg` namespace. Callers that resolve fields of an
/// `action` definition should use `resolve_in_scope` instead.
pub fn RosTypeReference::resolve(
  self : RosTypeReference,
  owner_package_name : String,
  owner_interface_namespace : String,
) -> Result[RosTypeIdentity, @errors.RosError] {
  self.resolve_in_scope(owner_package_name, owner_interface_namespace, fn(_) {
    false
  })
}

///|
pub fn RosTypeReference::is_qualified(self : RosTypeReference) -> Bool {
  self.package_name is Some(_)
}

///|
pub fn RosTypeReference::package_name(self : RosTypeReference) -> String? {
  self.package_name
}

///|
pub fn RosTypeReference::interface_namespace(
  self : RosTypeReference,
) -> String? {
  self.interface_namespace
}

///|
pub fn RosTypeReference::type_name(self : RosTypeReference) -> String {
  self.type_name
}

///|
#derive(Eq, Debug)
pub struct RosTypeHash {
  priv value : String
}

///|
pub extend RosTypeHash with Eq::{not_equal, equal}

///|
pub extend RosTypeHash with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Return whether a string has the canonical `RIHS01_` plus 64 lowercase
/// hexadecimal digits form.
pub fn ros_type_hash_is_valid(value : String) -> Bool {
  let bytes = @utf8.encode(value)
  if bytes.length() != RIHS01_PREFIX.length() + TYPE_HASH_HEX_LENGTH {
    return false
  }
  let prefix = @utf8.encode(RIHS01_PREFIX)
  for index in 0..<prefix.length() {
    if bytes[index] != prefix[index] {
      return false
    }
  }
  for index in prefix.length()..<bytes.length() {
    let byte = bytes[index]
    let is_digit = byte >= b'0' && byte <= b'9'
    let is_hex_letter = byte >= b'a' && byte <= b'f'
    if !is_digit && !is_hex_letter {
      return false
    }
  }
  true
}

///|
pub fn RosTypeHash::new(
  value : String,
) -> Result[RosTypeHash, @errors.RosError] {
  if !ros_type_hash_is_valid(value) {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS type hash must use RIHS01_ followed by 64 lowercase hex digits",
      ),
    )
  }
  Ok({ value, })
}

///|
pub fn RosTypeHash::value(self : RosTypeHash) -> String {
  self.value
}

///|
/// Convert a ROS name to its DDS name for `kind`.
///
/// The name is validated and normalized to its absolute form, so `chatter` and
/// `/chatter` map to the same DDS name. Invalid names return `InvalidArgument`.
pub fn ros_name_to_dds(
  name : String,
  kind : DdsTopicKind,
) -> Result[String, @errors.RosError] {
  let name = match RosName::new(name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(name.to_dds_topic_name(kind))
}

///|
/// Convert a ROS topic name to its DDS topic name.
///
/// The name is validated and normalized to its absolute form, so `chatter` and
/// `/chatter` both map to `rt/chatter`. Invalid names return `InvalidArgument`.
pub fn ros_topic_to_dds(name : String) -> Result[String, @errors.RosError] {
  ros_name_to_dds(name, Topic)
}

///|
pub fn ros_service_request_to_dds(
  name : String,
) -> Result[String, @errors.RosError] {
  ros_name_to_dds(name, ServiceRequest).map(fn(value) { value + "Request" })
}

///|
pub fn ros_service_response_to_dds(
  name : String,
) -> Result[String, @errors.RosError] {
  ros_name_to_dds(name, ServiceResponse).map(fn(value) { value + "Reply" })
}

///|
/// Convert an `rt/`-prefixed DDS topic name back to a ROS name.
///
/// The returned name is always absolute and equals the normalized form of the
/// ROS name that produced `dds_name` through `to_dds_topic_name(Topic)`, so the
/// conversion round-trips. A name without the `rt/` prefix, an empty topic part,
/// or an invalid identifier is rejected with `InvalidArgument`.
pub fn dds_topic_to_ros_name(
  dds_name : String,
) -> Result[RosName, @errors.RosError] {
  let prefix = "rt/"
  if !dds_name.has_prefix(prefix) || dds_name.length() <= prefix.length() {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS topic DDS name must start with rt/ and contain a topic name",
      ),
    )
  }
  RosName::new("/" + dds_name[prefix.length():].to_owned())
}

///|
pub fn ros_type_to_dds(
  package_name : String,
  interface_namespace : String,
  type_name : String,
) -> Result[String, @errors.RosError] {
  let identity = match
    RosTypeIdentity::new(package_name, interface_namespace, type_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(identity.to_dds_type_name())
}

///|
pub fn ros_type_path_to_dds(path : String) -> Result[String, @errors.RosError] {
  let identity = match RosTypeIdentity::parse(path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(identity.to_dds_type_name())
}

///|
pub fn dds_type_to_ros_type(
  dds_type_name : String,
) -> Result[RosTypeIdentity, @errors.RosError] {
  let parts = dds_type_name.split("::").collect()
  if parts.length() != 4 || parts[2] != "dds_" {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS DDS type name must use package::namespace::dds_::Type_ form",
      ),
    )
  }
  let encoded = parts[3].to_owned()
  if encoded.length() <= 1 || !encoded.has_suffix("_") {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS DDS type name must end with an underscore",
      ),
    )
  }
  RosTypeIdentity::new(
    parts[0].to_owned(),
    parts[1].to_owned(),
    encoded[0:encoded.length() - 1].to_owned(),
  )
}
