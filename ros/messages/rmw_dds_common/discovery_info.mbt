///|
/// The 16-byte ROS 2 graph-discovery GID.
#derive(Eq, Debug)
pub struct Gid {
  data : Bytes
}

///|
/// Create a ROS discovery GID.
pub fn Gid::new(data : Bytes) -> Result[Gid, @errors.RosError] {
  if data.length() != 16 {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS discovery GID must contain exactly 16 bytes",
      ),
    )
  }
  Ok({ data, })
}

///|
/// Build a ROS discovery GID from an RTPS GUID.
pub fn Gid::from_guid(guid : @rtps.Guid) -> Gid {
  Gid::new(guid.to_bytes()).unwrap()
}

///|
/// Return the GID bytes.
pub fn Gid::data(self : Gid) -> Bytes {
  self.data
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
/// Create node entity information.
pub fn NodeEntitiesInfo::new(
  node_namespace : String,
  node_name : String,
) -> Result[NodeEntitiesInfo, @errors.RosError] {
  if discovery_info_validate_string(node_namespace, "namespace") is Err(message) {
    return Err(message)
  }
  if discovery_info_validate_string(node_name, "name") is Err(message) {
    return Err(message)
  }
  Ok({ node_namespace, node_name, reader_gid_seq: [], writer_gid_seq: [], })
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
fn discovery_info_write_gid(writer : @cdr.Writer, gid : Gid) -> Unit {
  writer.write_byte_array(gid.data)
}

///|
fn discovery_info_read_gid(
  reader : @cdr.Reader,
  gid_size : Int32,
) -> Result[Gid, @errors.RosError] {
  let data = match reader.read_byte_array(gid_size) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  // Humble serialized rmw_dds_common/Gid as 24 bytes. Its DDS GUID is the
  // first 16 bytes; the remaining bytes are reserved by that version.
  Gid::new(data[0:16].to_owned())
}

///|
fn discovery_info_write_gid_sequence(
  writer : @cdr.Writer,
  gids : Array[Gid],
) -> Unit {
  writer.write_u32(gids.length().reinterpret_as_uint())
  for gid in gids {
    discovery_info_write_gid(writer, gid)
  }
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
  if length < 0 || length > reader.remaining() / gid_size {
    return Err(
      @errors.RosError::invalid_data(
        "a ROS discovery GID sequence is truncated",
      ),
    )
  }
  let result : Array[Gid] = []
  for _ in 0..<length {
    result.push(
      match discovery_info_read_gid(reader, gid_size) {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    )
  }
  Ok(result)
}

///|
fn discovery_info_write_node(
  writer : @cdr.Writer,
  node : NodeEntitiesInfo,
) -> Unit {
  writer.write_string(node.node_namespace)
  writer.write_string(node.node_name)
  discovery_info_write_gid_sequence(writer, node.reader_gid_seq)
  discovery_info_write_gid_sequence(writer, node.writer_gid_seq)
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
  let node_name = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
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
  let node = match NodeEntitiesInfo::new(node_namespace, node_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for gid in reader_gid_seq {
    node.reader_gid_seq.push(gid)
  }
  for gid in writer_gid_seq {
    node.writer_gid_seq.push(gid)
  }
  Ok(node)
}

///|
/// Serialize `NodeEntitiesInfo` as CDR little-endian.
pub fn NodeEntitiesInfo::to_cdr_bytes(self : NodeEntitiesInfo) -> Bytes {
  let writer = @cdr.Writer::new()
  discovery_info_write_node(writer, self)
  writer.to_bytes()
}

///|
/// Parse `NodeEntitiesInfo` from CDR little-endian.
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
  if !reader.remaining_is_zero_padding(4) {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after ROS NodeEntitiesInfo",
      ),
    )
  }
  Ok(node)
}

///|
/// Serialize `ParticipantEntitiesInfo` as CDR little-endian.
pub fn ParticipantEntitiesInfo::to_cdr_bytes(
  self : ParticipantEntitiesInfo,
) -> Bytes {
  let writer = @cdr.Writer::new()
  discovery_info_write_gid(writer, self.gid)
  writer.write_u32(self.node_entities_info_seq.length().reinterpret_as_uint())
  for node in self.node_entities_info_seq {
    discovery_info_write_node(writer, node)
  }
  writer.to_bytes()
}

///|
/// Parse `ParticipantEntitiesInfo` from CDR little-endian.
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
fn discovery_info_read_participant_from_cdr_bytes(
  input : Bytes,
  gid_size : Int32,
) -> Result[ParticipantEntitiesInfo, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let gid = match discovery_info_read_gid(reader, gid_size) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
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
  let result = ParticipantEntitiesInfo::new(gid)
  for _ in 0..<length {
    result.node_entities_info_seq.push(
      match discovery_info_read_node(reader, gid_size) {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    )
  }
  if !reader.remaining_is_zero_padding(4) {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after ROS ParticipantEntitiesInfo",
      ),
    )
  }
  Ok(result)
}
