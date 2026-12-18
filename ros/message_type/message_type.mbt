///|
/// A ROS message's wire identity and CDR codecs.
///
/// The descriptor keeps the ROS interface name, RIHS01 type hash, and codecs
/// together so an endpoint can advertise and serialize the same message type.
pub struct RosMessageType[T] {
  package_name : String
  interface_namespace : String
  type_name : String
  type_hash : String
  encoder : (T) -> Result[Bytes, @errors.RosError]
  decoder : (Bytes) -> Result[T, @errors.RosError]
  body_encoder : ((T, @cdr.Writer) -> Result[Unit, @errors.RosError])?
  body_decoder : ((@cdr.Reader) -> Result[T, @errors.RosError])?
}

///|
/// Create a message type descriptor.
///
/// When `write_cdr` and `read_cdr` are supplied, the descriptor can also
/// serialize and parse a message body at the current position of a shared
/// CDR stream, preserving field alignment for nested messages.
pub fn[T] RosMessageType::new(
  package_name : String,
  interface_namespace : String,
  type_name : String,
  type_hash : String,
  encoder : (T) -> Result[Bytes, @errors.RosError],
  decoder : (Bytes) -> Result[T, @errors.RosError],
  write_cdr? : (T, @cdr.Writer) -> Result[Unit, @errors.RosError],
  read_cdr? : (@cdr.Reader) -> Result[T, @errors.RosError],
) -> RosMessageType[T] {
  {
    package_name,
    interface_namespace,
    type_name,
    type_hash,
    encoder,
    decoder,
    body_encoder: write_cdr,
    body_decoder: read_cdr,
  }
}

///|
/// Return this message type's ROS package name.
pub fn[T] RosMessageType::package_name(self : RosMessageType[T]) -> String {
  self.package_name
}

///|
/// Return this message type's interface namespace (for example `msg`).
pub fn[T] RosMessageType::interface_namespace(
  self : RosMessageType[T],
) -> String {
  self.interface_namespace
}

///|
/// Return this message type's ROS type name.
pub fn[T] RosMessageType::type_name(self : RosMessageType[T]) -> String {
  self.type_name
}

///|
/// Return this message type's RIHS01 type hash.
pub fn[T] RosMessageType::type_hash(self : RosMessageType[T]) -> String {
  self.type_hash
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
  match self.body_encoder {
    Some(encode) => encode(message, writer)
    None =>
      Err(
        @errors.RosError::unsupported(
          "message type " +
          self.package_name +
          "/" +
          self.interface_namespace +
          "/" +
          self.type_name +
          " has no nested CDR writer",
        ),
      )
  }
}

///|
/// Read this message's fields from an existing CDR stream.
pub fn[T] RosMessageType::read_body(
  self : RosMessageType[T],
  reader : @cdr.Reader,
) -> Result[T, @errors.RosError] {
  match self.body_decoder {
    Some(decode) => decode(reader)
    None =>
      Err(
        @errors.RosError::unsupported(
          "message type " +
          self.package_name +
          "/" +
          self.interface_namespace +
          "/" +
          self.type_name +
          " has no nested CDR reader",
        ),
      )
  }
}
