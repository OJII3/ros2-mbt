///|
/// A ROS message's wire identity and CDR codecs.
///
/// The descriptor keeps the validated ROS interface identity, RIHS01 type
/// hash, and both standalone and stream-aligned codecs together so an endpoint
/// can advertise and serialize the same message type.
pub struct RosMessageType[T] {
  priv identity : @names.RosTypeIdentity
  priv type_hash : @names.RosTypeHash
  priv encoder : (T) -> Result[Bytes, @errors.RosError]
  priv decoder : (Bytes) -> Result[T, @errors.RosError]
  priv body_encoder : (T, @cdr.Writer) -> Result[Unit, @errors.RosError]
  priv body_decoder : (@cdr.Reader) -> Result[T, @errors.RosError]
}

///|
/// Create a message descriptor from validated identity, hash, and codecs.
pub fn[T] RosMessageType::new(
  identity : @names.RosTypeIdentity,
  type_hash : @names.RosTypeHash,
  encoder : (T) -> Result[Bytes, @errors.RosError],
  decoder : (Bytes) -> Result[T, @errors.RosError],
  write_cdr : (T, @cdr.Writer) -> Result[Unit, @errors.RosError],
  read_cdr : (@cdr.Reader) -> Result[T, @errors.RosError],
) -> RosMessageType[T] {
  {
    identity,
    type_hash,
    encoder,
    decoder,
    body_encoder: write_cdr,
    body_decoder: read_cdr,
  }
}

///|
/// Validate string metadata and create a message descriptor with complete
/// standalone and nested CDR codecs.
pub fn[T] RosMessageType::from_parts(
  package_name : String,
  interface_namespace : String,
  type_name : String,
  type_hash : String,
  encoder : (T) -> Result[Bytes, @errors.RosError],
  decoder : (Bytes) -> Result[T, @errors.RosError],
  write_cdr : (T, @cdr.Writer) -> Result[Unit, @errors.RosError],
  read_cdr : (@cdr.Reader) -> Result[T, @errors.RosError],
) -> Result[RosMessageType[T], @errors.RosError] {
  let identity = match
    @names.RosTypeIdentity::new(package_name, interface_namespace, type_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let type_hash = match @names.RosTypeHash::new(type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(
    RosMessageType::new(
      identity, type_hash, encoder, decoder, write_cdr, read_cdr,
    ),
  )
}

///|
/// Return this message type's validated ROS interface identity.
pub fn[T] RosMessageType::identity(
  self : RosMessageType[T],
) -> @names.RosTypeIdentity {
  self.identity
}

///|
/// Return this message type's validated ROS type hash.
pub fn[T] RosMessageType::hash(self : RosMessageType[T]) -> @names.RosTypeHash {
  self.type_hash
}

///|
/// Return this message type's ROS package name.
pub fn[T] RosMessageType::package_name(self : RosMessageType[T]) -> String {
  self.identity.package_name()
}

///|
/// Return this message type's interface namespace (for example `msg`).
pub fn[T] RosMessageType::interface_namespace(
  self : RosMessageType[T],
) -> String {
  self.identity.interface_namespace()
}

///|
/// Return this message type's ROS type name.
pub fn[T] RosMessageType::type_name(self : RosMessageType[T]) -> String {
  self.identity.type_name()
}

///|
/// Return this message type's RIHS01 type hash spelling.
pub fn[T] RosMessageType::type_hash(self : RosMessageType[T]) -> String {
  self.type_hash.value()
}

///|
/// Encode a message using this type's CDR codec.
pub fn[T] RosMessageType::encode(
  self : RosMessageType[T],
  message : T,
) -> Result[Bytes, @errors.RosError] {
  (self.encoder)(message)
}

///|
/// Decode a message using this type's CDR codec.
pub fn[T] RosMessageType::decode(
  self : RosMessageType[T],
  payload : Bytes,
) -> Result[T, @errors.RosError] {
  (self.decoder)(payload)
}

///|
/// Write this message's fields into an existing CDR stream.
pub fn[T] RosMessageType::write_body(
  self : RosMessageType[T],
  writer : @cdr.Writer,
  message : T,
) -> Result[Unit, @errors.RosError] {
  (self.body_encoder)(message, writer)
}

///|
/// Read this message's fields from an existing CDR stream.
pub fn[T] RosMessageType::read_body(
  self : RosMessageType[T],
  reader : @cdr.Reader,
) -> Result[T, @errors.RosError] {
  (self.body_decoder)(reader)
}
