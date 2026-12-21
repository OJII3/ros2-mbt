///|
/// The four-byte entity identifier within an RTPS GUID.
#derive(Eq, Debug)
pub struct EntityId {
  key : Bytes
  kind : Byte
}

///|
/// A complete RTPS GUID.
#derive(Eq, Debug)
pub struct Guid {
  prefix : GuidPrefix
  entity_id : EntityId
}

///|
pub extend EntityId with Eq::{not_equal, equal}

///|
pub impl Hash for EntityId with fn hash(self : EntityId) -> Int32 {
  Hash::hash(self.key) * 31 + self.kind.to_int()
}

///|
pub impl Hash for EntityId with fn hash_combine(
  self : EntityId,
  hasher : Hasher,
) -> Unit {
  hasher.combine_bytes(self.key)
  hasher.combine_byte(self.kind)
}

///|
pub extend EntityId with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Guid with Eq::{not_equal, equal}

///|
pub impl Hash for Guid with fn hash(self : Guid) -> Int32 {
  Hash::hash(self.prefix) * 31 + Hash::hash(self.entity_id)
}

///|
pub impl Hash for Guid with fn hash_combine(self : Guid, hasher : Hasher) -> Unit {
  hasher.combine(self.prefix)
  hasher.combine(self.entity_id)
}

///|
pub extend Guid with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create an entity identifier from its three-byte key and kind byte.
pub fn EntityId::new(
  key : Bytes,
  kind : Byte,
) -> Result[EntityId, @errors.RosError] {
  if key.length() != 3 {
    Err(
      @errors.RosError::protocol(
        "an RTPS entity key must contain exactly 3 bytes",
      ),
    )
  } else {
    Ok({ key, kind, })
  }
}

///|
/// Return the RTPS wildcard entity ID used by multicast HEARTBEAT messages.
pub fn EntityId::unknown() -> EntityId {
  EntityId::new(b"\x00\x00\x00", 0).unwrap()
}

///|
/// Return the three-byte entity key.
pub fn EntityId::key(self : EntityId) -> Bytes {
  self.key
}

///|
/// Return the entity kind byte.
pub fn EntityId::kind(self : EntityId) -> Byte {
  self.kind
}

///|
/// Serialize an entity identifier.
pub fn EntityId::to_bytes(self : EntityId) -> Bytes {
  let bytes = FixedArray::make(4, b'\x00')
  bytes.blit_from_bytes(0, self.key, 0, 3)
  bytes[3] = self.kind
  Bytes::from_array(bytes.unsafe_view(start=0, end=4))
}

///|
fn EntityId::write_to(self : EntityId, buffer : @buffer.Buffer) -> Unit {
  buffer.write_bytesview(self.key)
  buffer.write_byte(self.kind)
}

///|
/// Parse an entity identifier.
pub fn EntityId::from_bytes(
  input : Bytes,
) -> Result[EntityId, @errors.RosError] {
  if input.length() != 4 {
    return Err(
      @errors.RosError::protocol("an RTPS entity identifier is 4 bytes"),
    )
  }
  EntityId::new(bytes_from(input, 0, 3), input[3])
}

///|
fn EntityId::from_bytes_at(
  input : Bytes,
  offset : Int32,
) -> Result[EntityId, @errors.RosError] {
  EntityId::new(bytes_from(input, offset, 3), input[offset + 3])
}

///|
/// Create a GUID from a participant prefix and entity identifier.
pub fn Guid::new(prefix : GuidPrefix, entity_id : EntityId) -> Guid {
  { prefix, entity_id, }
}

///|
/// Return the participant prefix of a GUID.
pub fn Guid::prefix(self : Guid) -> GuidPrefix {
  self.prefix
}

///|
/// Return the entity identifier of a GUID.
pub fn Guid::entity_id(self : Guid) -> EntityId {
  self.entity_id
}

///|
/// Serialize a GUID as prefix followed by entity identifier.
pub fn Guid::to_bytes(self : Guid) -> Bytes {
  let buffer = @buffer.Buffer(capacity=16)
  buffer.write_bytesview(self.prefix.as_bytes())
  self.entity_id.write_to(buffer)
  buffer.to_bytes()
}

///|
/// Parse a 16-byte GUID.
pub fn Guid::from_bytes(input : Bytes) -> Result[Guid, @errors.RosError] {
  if input.length() != 16 {
    return Err(@errors.RosError::protocol("an RTPS GUID is 16 bytes"))
  }
  let prefix = match GuidPrefix::new(bytes_from(input, 0, 12)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let entity_id = match EntityId::from_bytes(bytes_from(input, 12, 4)) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(Guid::new(prefix, entity_id))
}
