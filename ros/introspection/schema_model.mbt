///|
/// The collection shape of a ROS message schema field.
#derive(Eq, Debug)
pub(all) enum SchemaCollection {
  Scalar
  FixedArray(Int32)
  Sequence
  BoundedSequence(Int32)
}

///|
pub extend SchemaCollection with Eq::{not_equal, equal}

///|
pub extend SchemaCollection with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Return the fixed array length, if this collection is a fixed array.
pub fn SchemaCollection::fixed_array_length(self : SchemaCollection) -> Int32? {
  match self {
    FixedArray(length) => Some(length)
    _ => None
  }
}

///|
/// Return whether this collection is a variable-length sequence.
pub fn SchemaCollection::is_sequence(self : SchemaCollection) -> Bool {
  match self {
    Sequence | BoundedSequence(_) => true
    _ => false
  }
}

///|
/// Return the maximum sequence length, if one was declared.
pub fn SchemaCollection::sequence_bound(self : SchemaCollection) -> Int32? {
  match self {
    BoundedSequence(length) => Some(length)
    _ => None
  }
}

///|
/// A field in an introspection message schema.
#derive(Eq, Debug)
pub struct SchemaField {
  priv name : String
  priv type_name : String
  priv collection : SchemaCollection
  priv string_upper_bound : Int32?
}

///|
pub extend SchemaField with Eq::{not_equal, equal}

///|
pub extend SchemaField with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Return the field name.
pub fn SchemaField::name(self : SchemaField) -> String {
  self.name
}

///|
/// Return the ROS type spelling of the field.
pub fn SchemaField::type_name(self : SchemaField) -> String {
  self.type_name
}

///|
/// Return the field collection shape.
pub fn SchemaField::collection(self : SchemaField) -> SchemaCollection {
  self.collection
}

///|
/// Return the maximum length for a bounded ROS string or wide-string field.
pub fn SchemaField::string_upper_bound(self : SchemaField) -> Int32? {
  self.string_upper_bound
}

///|
/// A message definition in an introspection schema.
#derive(Eq, Debug)
pub struct SchemaMessage {
  priv identity : @names.RosTypeIdentity
  priv fields : Array[SchemaField]
}

///|
pub extend SchemaMessage with Eq::{not_equal, equal}

///|
pub extend SchemaMessage with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Return the validated interface identity of this message.
pub fn SchemaMessage::identity(self : SchemaMessage) -> @names.RosTypeIdentity {
  self.identity
}

///|
/// Return the ROS package name.
pub fn SchemaMessage::package_name(self : SchemaMessage) -> String {
  self.identity.package_name()
}

///|
/// Return the ROS interface namespace (`msg`).
pub fn SchemaMessage::interface_namespace(self : SchemaMessage) -> String {
  self.identity.interface_namespace()
}

///|
/// Return the ROS message type name.
pub fn SchemaMessage::type_name(self : SchemaMessage) -> String {
  self.identity.type_name()
}

///|
/// Return the fields of this message.
pub fn SchemaMessage::fields(self : SchemaMessage) -> Array[SchemaField] {
  self.fields.copy()
}

///|
/// Return a read-only view of the fields of this message without copying.
pub fn SchemaMessage::fields_view(
  self : SchemaMessage,
) -> ArrayView[SchemaField] {
  self.fields
}

///|
/// A message definition and all nested definitions needed to decode it.
pub struct MessageSchema {
  priv root : SchemaMessage
  priv definitions : Array[SchemaMessage]
  priv by_identity : Map[String, SchemaMessage]
}

///|
/// Return the root message definition.
pub fn MessageSchema::root(self : MessageSchema) -> SchemaMessage {
  self.root
}

///|
/// Return all loaded message definitions.
pub fn MessageSchema::definitions(self : MessageSchema) -> Array[SchemaMessage] {
  self.definitions.copy()
}

///|
/// Find a loaded message definition by its full validated ROS identity.
pub fn MessageSchema::find(
  self : MessageSchema,
  identity : @names.RosTypeIdentity,
) -> SchemaMessage? {
  self.by_identity.get(identity.to_type_path())
}
