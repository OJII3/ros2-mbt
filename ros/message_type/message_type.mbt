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
  encoder : (T) -> Result[Bytes, String]
  decoder : (Bytes) -> Result[T, String]
  body_encoder : ((T, @cdr.Writer) -> Result[Unit, String])?
  body_decoder : ((@cdr.Reader) -> Result[T, String])?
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
  encoder : (T) -> Result[Bytes, String],
  decoder : (Bytes) -> Result[T, String],
  write_cdr? : (T, @cdr.Writer) -> Result[Unit, String],
  read_cdr? : (@cdr.Reader) -> Result[T, String],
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
) -> Result[Bytes, String] {
  (self.encoder)(message)
}

///|
/// Decode a message using this type's CDR codec.
pub fn[T] RosMessageType::decode(
  self : RosMessageType[T],
  payload : Bytes,
) -> Result[T, String] {
  (self.decoder)(payload)
}

///|
/// Write this message's fields into an existing CDR stream.
pub fn[T] RosMessageType::write_body(
  self : RosMessageType[T],
  writer : @cdr.Writer,
  message : T,
) -> Result[Unit, String] {
  match self.body_encoder {
    Some(encode) => encode(message, writer)
    None =>
      Err(
        "message type " +
        self.package_name +
        "/" +
        self.interface_namespace +
        "/" +
        self.type_name +
        " has no nested CDR writer",
      )
  }
}

///|
/// Read this message's fields from an existing CDR stream.
pub fn[T] RosMessageType::read_body(
  self : RosMessageType[T],
  reader : @cdr.Reader,
) -> Result[T, String] {
  match self.body_decoder {
    Some(decode) => decode(reader)
    None =>
      Err(
        "message type " +
        self.package_name +
        "/" +
        self.interface_namespace +
        "/" +
        self.type_name +
        " has no nested CDR reader",
      )
  }
}
