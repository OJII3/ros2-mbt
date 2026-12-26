///|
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
pub fn SchemaCollection::fixed_array_length(self : SchemaCollection) -> Int32? {
  match self {
    FixedArray(length) => Some(length)
    _ => None
  }
}

///|
pub fn SchemaCollection::is_sequence(self : SchemaCollection) -> Bool {
  match self {
    Sequence | BoundedSequence(_) => true
    _ => false
  }
}

///|
pub fn SchemaCollection::sequence_bound(self : SchemaCollection) -> Int32? {
  match self {
    BoundedSequence(length) => Some(length)
    _ => None
  }
}

///|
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
pub fn SchemaField::name(self : SchemaField) -> String {
  self.name
}

///|
pub fn SchemaField::type_name(self : SchemaField) -> String {
  self.type_name
}

///|
pub fn SchemaField::collection(self : SchemaField) -> SchemaCollection {
  self.collection
}

///|
pub fn SchemaField::string_upper_bound(self : SchemaField) -> Int32? {
  self.string_upper_bound
}

///|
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
pub fn SchemaMessage::fields(self : SchemaMessage) -> Array[SchemaField] {
  self.fields.copy()
}

///|
pub fn SchemaMessage::fields_view(
  self : SchemaMessage,
) -> ArrayView[SchemaField] {
  self.fields
}

///|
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
