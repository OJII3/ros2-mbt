///|
/// A resolved ROS message definition: its ROS type identity plus the fields in
/// declaration order.
#derive(Eq, Debug)
pub struct SchemaMessage {
  priv identity : @names.RosTypeIdentity
  priv fields : Array[@rosidl.MessageField]
}

///|
pub extend SchemaMessage with Eq::{not_equal, equal}

///|
pub extend SchemaMessage with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn SchemaMessage::identity(self : SchemaMessage) -> @names.RosTypeIdentity {
  self.identity
}

///|
pub fn SchemaMessage::package_name(self : SchemaMessage) -> String {
  self.identity.package_name()
}

///|
pub fn SchemaMessage::interface_namespace(self : SchemaMessage) -> String {
  self.identity.interface_namespace()
}

///|
pub fn SchemaMessage::type_name(self : SchemaMessage) -> String {
  self.identity.type_name()
}

///|
pub fn SchemaMessage::fields(
  self : SchemaMessage,
) -> Array[@rosidl.MessageField] {
  self.fields.copy()
}

///|
pub fn SchemaMessage::fields_view(
  self : SchemaMessage,
) -> ArrayView[@rosidl.MessageField] {
  self.fields
}

///|
/// A message and every message definition reachable from it.
pub struct MessageSchema {
  priv root : SchemaMessage
  priv definitions : Array[SchemaMessage]
  priv by_identity : Map[String, SchemaMessage]
}

///|
pub fn MessageSchema::root(self : MessageSchema) -> SchemaMessage {
  self.root
}

///|
pub fn MessageSchema::definitions(self : MessageSchema) -> Array[SchemaMessage] {
  self.definitions.copy()
}

///|
pub fn MessageSchema::find(
  self : MessageSchema,
  identity : @names.RosTypeIdentity,
) -> SchemaMessage? {
  self.by_identity.get(identity.to_type_path())
}
