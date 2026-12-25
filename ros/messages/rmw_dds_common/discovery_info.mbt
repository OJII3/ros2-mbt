///|
/// The 16-byte ROS 2 graph-discovery GID.
#derive(Eq, Debug)
pub struct Gid {
  data : Bytes
}

///|
/// Create a ROS discovery GID. The 16-byte length is enforced when writing.
pub fn Gid::new(data : Bytes) -> Gid {
  { data, }
}

///|
/// Return the GID bytes.
pub fn Gid::data(self : Gid) -> Bytes {
  self.data
}

///|
/// Write a GID into a CDR stream.
pub fn Gid::write_cdr(
  self : Gid,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.data.length() != 16 {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS discovery GID must contain exactly 16 bytes",
      ),
    )
  }
  writer.write_byte_array(self.data)
  Ok(())
}

///|
/// Read a GID from a CDR stream.
pub fn Gid::read_cdr(reader : @cdr.Reader) -> Result[Gid, @errors.RosError] {
  let data = match reader.read_byte_array(16) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(Gid::new(data))
}

///|
/// Serialize a GID as CDR bytes.
pub fn Gid::to_cdr_bytes(self : Gid) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(12 + 16)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a GID from CDR bytes.
pub fn Gid::from_cdr_bytes(input : Bytes) -> Result[Gid, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match Gid::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(@errors.RosError::invalid_data("trailing bytes after Gid"))
  }
  Ok(value)
}

///|
/// ROS node metadata and its associated reader/writer GIDs.
#derive(Eq, Debug)
pub struct NodeEntitiesInfo {
  node_namespace : String
  node_name : String
  reader_gid_seq : Array[Gid]
  writer_gid_seq : Array[Gid]
}

///|
fn discovery_info_validate_string(
  value : String,
  label : String,
) -> Result[Unit, @errors.RosError] {
  if value.length() > 256 {
    Err(
      @errors.RosError::capacity_exceeded(
        "ROS discovery " + label + " exceeds 256 characters",
      ),
    )
  } else {
    Ok(())
  }
}

///|
/// Create node entity information. Bounded string lengths are enforced when
/// writing and reading the message.
pub fn NodeEntitiesInfo::new(
  node_namespace : String,
  node_name : String,
) -> NodeEntitiesInfo {
  { node_namespace, node_name, reader_gid_seq: [], writer_gid_seq: [], }
}

///|
/// Return a deep copy that shares no mutable GID arrays.
pub fn NodeEntitiesInfo::copy(self : NodeEntitiesInfo) -> NodeEntitiesInfo {
  {
    ..self,
    reader_gid_seq: self.reader_gid_seq.copy(),
    writer_gid_seq: self.writer_gid_seq.copy(),
  }
}

///|
/// Return the node namespace.
pub fn NodeEntitiesInfo::node_namespace(self : NodeEntitiesInfo) -> String {
  self.node_namespace
}

///|
/// Return the node name.
pub fn NodeEntitiesInfo::node_name(self : NodeEntitiesInfo) -> String {
  self.node_name
}

///|
/// Return the reader GIDs.
pub fn NodeEntitiesInfo::reader_gid_seq(self : NodeEntitiesInfo) -> Array[Gid] {
  self.reader_gid_seq.copy()
}

///|
/// Return the writer GIDs.
pub fn NodeEntitiesInfo::writer_gid_seq(self : NodeEntitiesInfo) -> Array[Gid] {
  self.writer_gid_seq.copy()
}

///|
/// Add a reader GID.
pub fn NodeEntitiesInfo::add_reader_gid(
  self : NodeEntitiesInfo,
  gid : Gid,
) -> Unit {
  self.reader_gid_seq.push(gid)
}

///|
/// Add a writer GID.
pub fn NodeEntitiesInfo::add_writer_gid(
  self : NodeEntitiesInfo,
  gid : Gid,
) -> Unit {
  self.writer_gid_seq.push(gid)
}

///|
/// Participant metadata containing all nodes owned by the participant.
#derive(Eq, Debug)
pub struct ParticipantEntitiesInfo {
  gid : Gid
  node_entities_info_seq : Array[NodeEntitiesInfo]
}

///|
pub extend Gid with Eq::{not_equal, equal}

///|
pub extend Gid with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend NodeEntitiesInfo with Eq::{not_equal, equal}

///|
pub extend NodeEntitiesInfo with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ParticipantEntitiesInfo with Eq::{not_equal, equal}

///|
pub extend ParticipantEntitiesInfo with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create participant entity information.
pub fn ParticipantEntitiesInfo::new(gid : Gid) -> ParticipantEntitiesInfo {
  { gid, node_entities_info_seq: [], }
}

///|
/// Return a deep copy that shares no mutable GID or node arrays.
pub fn ParticipantEntitiesInfo::copy(
  self : ParticipantEntitiesInfo,
) -> ParticipantEntitiesInfo {
  {
    ..self,
    node_entities_info_seq: self.node_entities_info_seq.map(fn(node) {
      node.copy()
    }),
  }
}

///|
/// Return the participant GID.
pub fn ParticipantEntitiesInfo::gid(self : ParticipantEntitiesInfo) -> Gid {
  self.gid
}

///|
/// Return the participant's node information.
pub fn ParticipantEntitiesInfo::node_entities_info_seq(
  self : ParticipantEntitiesInfo,
) -> Array[NodeEntitiesInfo] {
  self.node_entities_info_seq.map(fn(node) { node.copy() })
}

///|
/// Add node information to the participant.
pub fn ParticipantEntitiesInfo::add_node(
  self : ParticipantEntitiesInfo,
  node : NodeEntitiesInfo,
) -> Unit {
  self.node_entities_info_seq.push(node.copy())
}

///|
fn discovery_info_read_gid_sequence(
  reader : @cdr.Reader,
  gid_size : Int32,
) -> Result[Array[Gid], @errors.RosError] {
  let length = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if length < 0 || gid_size <= 0 || length > reader.remaining() / gid_size {
    return Err(
      @errors.RosError::invalid_data(
        "a ROS discovery GID sequence is truncated",
      ),
    )
  }
  let result : Array[Gid] = []
  for _ in 0..<length {
    let raw = match reader.read_byte_array(gid_size) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    // ROS 2 Jazzy serializes rmw_dds_common/Gid as 16 bytes, while Humble
    // serializes it as 24 bytes. In the DDS RMW implementations this project
    // interoperates with (Fast DDS, CycloneDDS), the 16-byte DDS GUID occupies
    // the first 16 bytes of that field and the trailing 8 bytes of the Humble
    // layout are unused padding. The reader consumes all `gid_size` bytes but
    // keeps only the first 16 bytes.
    result.push(Gid::new(raw[0:16].to_owned()))
  }
  Ok(result)
}

///|
fn discovery_info_write_node(
  writer : @cdr.Writer,
  node : NodeEntitiesInfo,
) -> Result[Unit, @errors.RosError] {
  if discovery_info_validate_string(node.node_namespace, "namespace")
    is Err(message) {
    return Err(message)
  }
  if discovery_info_validate_string(node.node_name, "name") is Err(message) {
    return Err(message)
  }
  writer.write_string(node.node_namespace)
  writer.write_string(node.node_name)
  writer.write_u32(node.reader_gid_seq.length().reinterpret_as_uint())
  for gid in node.reader_gid_seq {
    if gid.write_cdr(writer) is Err(message) {
      return Err(message)
    }
  }
  writer.write_u32(node.writer_gid_seq.length().reinterpret_as_uint())
  for gid in node.writer_gid_seq {
    if gid.write_cdr(writer) is Err(message) {
      return Err(message)
    }
  }
  Ok(())
}

///|
fn discovery_info_read_node(
  reader : @cdr.Reader,
  gid_size : Int32,
) -> Result[NodeEntitiesInfo, @errors.RosError] {
  let node_namespace = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if discovery_info_validate_string(node_namespace, "namespace") is Err(message) {
    return Err(message)
  }
  let node_name = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if discovery_info_validate_string(node_name, "name") is Err(message) {
    return Err(message)
  }
  let reader_gid_seq = match
    discovery_info_read_gid_sequence(reader, gid_size) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer_gid_seq = match
    discovery_info_read_gid_sequence(reader, gid_size) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ node_namespace, node_name, reader_gid_seq, writer_gid_seq, })
}

///|
/// Write `NodeEntitiesInfo` fields into a CDR stream.
pub fn NodeEntitiesInfo::write_cdr(
  self : NodeEntitiesInfo,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  discovery_info_write_node(writer, self)
}

///|
/// Read `NodeEntitiesInfo` fields from a CDR stream.
pub fn NodeEntitiesInfo::read_cdr(
  reader : @cdr.Reader,
) -> Result[NodeEntitiesInfo, @errors.RosError] {
  discovery_info_read_node(reader, 16)
}

///|
/// Serialize `NodeEntitiesInfo` as CDR little-endian.
pub fn NodeEntitiesInfo::to_cdr_bytes(
  self : NodeEntitiesInfo,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(
    36 +
    (5 + self.node_namespace.length() * 3) +
    (5 + self.node_name.length() * 3),
  )
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse `NodeEntitiesInfo` from CDR little-endian.
///
/// Jazzy serializes GIDs as 16 bytes and Humble as 24 bytes. Reading is
/// backward compatible with both: try 16 bytes first and fall back to 24
/// bytes only when the 16-byte parse fails. Writing always emits the canonical
/// 16-byte GID, so peers never receive the 24-byte Humble layout from us.
pub fn NodeEntitiesInfo::from_cdr_bytes(
  input : Bytes,
) -> Result[NodeEntitiesInfo, @errors.RosError] {
  match discovery_info_read_node_from_cdr_bytes(input, 16) {
    Ok(node) => Ok(node)
    Err(message) =>
      match discovery_info_read_node_from_cdr_bytes(input, 24) {
        Ok(node) => Ok(node)
        Err(_) => Err(message)
      }
  }
}

///|
fn discovery_info_read_node_from_cdr_bytes(
  input : Bytes,
  gid_size : Int32,
) -> Result[NodeEntitiesInfo, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let node = match discovery_info_read_node(reader, gid_size) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if reader.remaining() != 0 {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after ROS NodeEntitiesInfo",
      ),
    )
  }
  Ok(node)
}

///|
/// Write `ParticipantEntitiesInfo` fields into a CDR stream.
pub fn ParticipantEntitiesInfo::write_cdr(
  self : ParticipantEntitiesInfo,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.gid.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.write_u32(self.node_entities_info_seq.length().reinterpret_as_uint())
  for node in self.node_entities_info_seq {
    if discovery_info_write_node(writer, node) is Err(message) {
      return Err(message)
    }
  }
  Ok(())
}

///|
/// Read `ParticipantEntitiesInfo` fields from a CDR stream.
pub fn ParticipantEntitiesInfo::read_cdr(
  reader : @cdr.Reader,
) -> Result[ParticipantEntitiesInfo, @errors.RosError] {
  discovery_info_read_participant(reader, 16)
}

///|
/// Serialize `ParticipantEntitiesInfo` as CDR little-endian.
pub fn ParticipantEntitiesInfo::to_cdr_bytes(
  self : ParticipantEntitiesInfo,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse `ParticipantEntitiesInfo` from CDR little-endian.
///
/// Jazzy serializes GIDs as 16 bytes and Humble as 24 bytes. Reading is
/// backward compatible with both: try 16 bytes first and fall back to 24
/// bytes only when the 16-byte parse fails. Writing always emits the canonical
/// 16-byte GID, so peers never receive the 24-byte Humble layout from us.
pub fn ParticipantEntitiesInfo::from_cdr_bytes(
  input : Bytes,
) -> Result[ParticipantEntitiesInfo, @errors.RosError] {
  match discovery_info_read_participant_from_cdr_bytes(input, 16) {
    Ok(info) => Ok(info)
    Err(message) =>
      match discovery_info_read_participant_from_cdr_bytes(input, 24) {
        Ok(info) => Ok(info)
        Err(_) => Err(message)
      }
  }
}

///|
fn discovery_info_read_participant(
  reader : @cdr.Reader,
  gid_size : Int32,
) -> Result[ParticipantEntitiesInfo, @errors.RosError] {
  // In the DDS RMW implementations this project interoperates with (Fast DDS,
  // CycloneDDS), Humble's 24-byte GID field carries the 16-byte DDS GUID in
  // its first 16 bytes followed by 8 unused padding bytes; Jazzy uses 16
  // bytes. Keep the GUID prefix regardless of layout.
  let raw_gid = match reader.read_byte_array(gid_size) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let gid = Gid::new(raw_gid[0:16].to_owned())
  let length = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if length < 0 || length > reader.remaining() {
    return Err(
      @errors.RosError::invalid_data(
        "a ROS discovery node sequence is truncated",
      ),
    )
  }
  let nodes : Array[NodeEntitiesInfo] = []
  for _ in 0..<length {
    nodes.push(
      match discovery_info_read_node(reader, gid_size) {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    )
  }
  Ok({ gid, node_entities_info_seq: nodes, })
}

///|
fn discovery_info_read_participant_from_cdr_bytes(
  input : Bytes,
  gid_size : Int32,
) -> Result[ParticipantEntitiesInfo, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match discovery_info_read_participant(reader, gid_size) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if reader.remaining() != 0 {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after ROS ParticipantEntitiesInfo",
      ),
    )
  }
  Ok(value)
}
