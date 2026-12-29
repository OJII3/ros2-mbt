///|
pub struct BagTopic {
  priv name : String
  priv type_name : String
  priv type_hash : String
  priv qos_profiles : Array[String]
}

///|
priv struct BagMessageEntry {
  topic_index : Int32
  log_time_ns : UInt64
  payload_offset : Int64
  payload_length : Int32
}

///|
pub struct BagCatalog {
  priv topics : Array[BagTopic]
  priv first_log_time_ns : UInt64?
  priv messages : Array[BagMessageEntry]
  priv message_count : UInt64
  priv message_start_time_ns : UInt64?
  priv message_end_time_ns : UInt64?
  priv topic_message_counts : Array[UInt64]
}

///|
pub struct BagMessage {
  priv topic_name : String
  priv log_time_ns : UInt64
  priv payload : BytesView
}

///|
/// The selection is built once by `BagRecording::select_topics`; message
/// sources test membership against its precomputed set instead of re-scanning
/// the requested topic list for every message.
pub struct BagTopicSelection {
  priv all : Bool
  priv names : Set[String]
  priv topics : Array[BagTopic]
}

///|
pub fn BagTopicSelection::contains(
  self : BagTopicSelection,
  topic_name : String,
) -> Bool {
  self.names.contains(topic_name)
}

///|
/// Return whether the empty request selected every topic in the recording.
pub fn BagTopicSelection::is_all(self : BagTopicSelection) -> Bool {
  self.all
}

///|
pub fn BagTopicSelection::topics(self : BagTopicSelection) -> Array[BagTopic] {
  self.topics.map(fn(topic) { topic.copy() })
}

///|
pub fn BagTopicSelection::names(self : BagTopicSelection) -> Array[String] {
  self.topics.map(fn(topic) { topic.name() })
}

///|
fn min_time_optional(current : UInt64?, value : UInt64?) -> UInt64? {
  match value {
    None => current
    Some(value) =>
      match current {
        None => Some(value)
        Some(existing) => Some(if value < existing { value } else { existing })
      }
  }
}

///|
fn max_time_optional(current : UInt64?, value : UInt64?) -> UInt64? {
  match value {
    None => current
    Some(value) =>
      match current {
        None => Some(value)
        Some(existing) => Some(if value > existing { value } else { existing })
      }
  }
}

///|
fn catalog_schema_equal(a : @mcap.Schema, b : @mcap.Schema) -> Bool {
  a.id == b.id &&
  a.name == b.name &&
  a.encoding == b.encoding &&
  a.data == b.data
}

///|
fn catalog_channel_equal(a : @mcap.Channel, b : @mcap.Channel) -> Bool {
  a.id == b.id &&
  a.schema_id == b.schema_id &&
  a.topic == b.topic &&
  a.message_encoding == b.message_encoding &&
  a.metadata == b.metadata
}

///|
fn observe_catalog_channel(
  topics : Array[BagTopic],
  topic_indices : Map[String, Int32],
  topic_message_counts : Array[UInt64],
  channel : @mcap.Channel,
  schema : @mcap.Schema,
) -> Result[Unit, @errors.RosError] {
  if channel.message_encoding != "cdr" {
    return Err(
      @errors.RosError::unsupported(
        "ROS 2 MCAP channel \{channel.topic} uses unsupported encoding: \{channel.message_encoding}",
      ),
    )
  }
  if schema.encoding != "ros2msg" && schema.encoding != "ros2idl" {
    return Err(
      @errors.RosError::unsupported(
        "ROS 2 MCAP schema uses unsupported encoding: " + schema.encoding,
      ),
    )
  }
  if !valid_ros_message_type(schema.name) {
    return Err(
      @errors.RosError::invalid_data(
        "invalid ROS 2 message type name in MCAP: " + schema.name,
      ),
    )
  }
  let type_hash = metadata_value(channel.metadata, "topic_type_hash")
  let qos_profile = metadata_value(channel.metadata, "offered_qos_profiles")
  match topic_indices.get(channel.topic) {
    Some(index) => {
      if topics[index].type_name != schema.name {
        return Err(
          @errors.RosError::invalid_data(
            "ROS topic has more than one message type: " + channel.topic,
          ),
        )
      }
      if type_hash.length() > 0 {
        let existing_hash = topics[index].type_hash
        if existing_hash.length() > 0 && existing_hash != type_hash {
          return Err(
            @errors.RosError::invalid_data(
              "ROS topic has conflicting type hashes: " + channel.topic,
            ),
          )
        }
        if existing_hash.length() == 0 {
          topics[index] = { ..topics[index], type_hash, }
        }
      }
      if qos_profile.length() > 0 &&
        !topics[index].qos_profiles.contains(qos_profile) {
        let qos_profiles = topics[index].qos_profiles
        qos_profiles.push(qos_profile)
      }
    }
    None => {
      let qos_profiles = if qos_profile.length() > 0 {
        [qos_profile]
      } else {
        []
      }
      topic_indices.set(channel.topic, topics.length())
      topics.push({
        name: channel.topic,
        type_name: schema.name,
        type_hash,
        qos_profiles,
      })
      topic_message_counts.push(0UL)
    }
  }
  Ok(())
}

///|
fn validate_rosbag2_metadata(
  metadata : @mcap.Metadata,
) -> Result[Unit, @errors.RosError] {
  if metadata.name == "rosbag2" {
    match rosbag2_compression_mode(metadata.entries) {
      Ok(Some(mode)) =>
        if mode.length() > 0 {
          return Err(
            @errors.RosError::unsupported(
              "rosbag2 message-compressed MCAP files are not supported",
            ),
          )
        }
      Ok(None) => ()
      Err(message) => return Err(message)
    }
  }
  Ok(())
}

///|
/// Collect the ROS topics of one MCAP file and index its messages.
///
/// When `file` is provided and its summary can describe the whole data
/// section, the catalog is built from the summary and message indexes; a
/// missing or incomplete summary falls back to scanning every record.
/// Without `file`, every record is scanned sequentially.
pub async fn scan_mcap_catalog(
  reader : @mcap.Reader,
  file? : @fs.File,
) -> Result[BagCatalog, @errors.RosError] {
  match file {
    Some(file) =>
      match scan_mcap_catalog_from_summary(reader, file) {
        Ok(Some(catalog)) => return Ok(catalog)
        Ok(None) => ()
        Err(message) => return Err(message)
      }
    None => ()
  }
  if reader.profile() != "ros2" {
    return Err(@errors.RosError::unsupported("MCAP profile must be ros2"))
  }
  let topics : Array[BagTopic] = []
  let messages : Array[BagMessageEntry] = []
  let topic_indices : Map[String, Int32] = Map([])
  let topic_message_counts : Array[UInt64] = []
  let mut message_start_time_ns : UInt64? = None
  let mut message_end_time_ns : UInt64? = None
  while true {
    let record = match reader.next_record() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match record {
      None | Some(DataEnd) =>
        return Ok({
          topics,
          first_log_time_ns: message_start_time_ns,
          messages,
          message_count: messages.length().reinterpret_as_uint().to_uint64(),
          message_start_time_ns,
          message_end_time_ns,
          topic_message_counts,
        })
      Some(Schema(_)) => ()
      Some(Channel(channel)) => {
        let schema = match reader.resolve_channel(channel.id) {
          Ok((_, schema)) => schema
          Err(message) => return Err(message)
        }
        if observe_catalog_channel(
            topics, topic_indices, topic_message_counts, channel, schema,
          )
          is Err(message) {
          return Err(message)
        }
      }
      Some(Message(message)) => {
        let channel = match reader.channel(message.channel_id) {
          Some(value) => value
          None =>
            return Err(
              @errors.RosError::not_found(
                "MCAP message references an unknown channel",
              ),
            )
        }
        let topic_index = match topic_indices.get(channel.topic) {
          Some(value) => value
          None =>
            return Err(
              @errors.RosError::invalid_data(
                "MCAP message references an unindexed topic: " + channel.topic,
              ),
            )
        }
        messages.push({
          topic_index,
          log_time_ns: message.log_time_ns,
          payload_offset: message.data_offset,
          payload_length: message.data.length(),
        })
        topic_message_counts[topic_index] = topic_message_counts[topic_index] +
          1UL
        message_start_time_ns = min_time_optional(
          message_start_time_ns,
          Some(message.log_time_ns),
        )
        message_end_time_ns = max_time_optional(
          message_end_time_ns,
          Some(message.log_time_ns),
        )
      }
      Some(Metadata(metadata)) =>
        if validate_rosbag2_metadata(metadata) is Err(message) {
          return Err(message)
        }
    }
  } nobreak {
    Err(
      @errors.RosError::invalid_state("MCAP catalog scan stopped unexpectedly"),
    )
  }
}

///|
/// Build a catalog from the MCAP summary and message indexes without scanning
/// message payloads.
///
/// Returns `Ok(None)` when the summary is absent or cannot describe the whole
/// data section, including when a Data End record, chunk coverage, or Message
/// Index coverage is missing, so the caller can fall back to
/// `scan_mcap_catalog`. Malformed summary records, chunk indexes, and
/// mismatches between summary and data records are returned as errors.
pub async fn scan_mcap_catalog_from_summary(
  reader : @mcap.Reader,
  file : @fs.File,
) -> Result[BagCatalog?, @errors.RosError] {
  if reader.profile() != "ros2" {
    return Err(@errors.RosError::unsupported("MCAP profile must be ros2"))
  }
  let summary = match @mcap.read_summary(file) {
    Ok(Some(value)) => value
    Ok(None) => return Ok(None)
    Err(message) => return Err(message)
  }
  let statistics = match summary.statistics {
    Some(value) => value
    None => return Ok(None)
  }
  let data_index = match @mcap.read_data_index(file) {
    Ok(Some(value)) => value
    Ok(None) => return Ok(None)
    Err(message) => return Err(message)
  }
  if data_index.unchunked_message_count > 0UL {
    return Ok(None)
  }
  let summary_chunks = summary.chunk_indexes
  if data_index.chunk_count != summary_chunks.length().reinterpret_as_uint() {
    return Ok(None)
  }
  if statistics.chunk_count != data_index.chunk_count {
    return Ok(None)
  }
  if statistics.schema_count.to_int() != summary.schemas.length() ||
    statistics.channel_count.reinterpret_as_int() != summary.channels.length() {
    return Ok(None)
  }
  let summary_channels = summary.channels.to_array()
  let summary_schemas = summary.schemas.to_array()
  for (_, channel) in summary_channels {
    if channel.schema_id != 0U.to_uint16() &&
      summary.schemas.get(channel.schema_id) is None {
      return Ok(None)
    }
  }
  let data_schemas = data_index.schemas.to_array()
  let data_channels = data_index.channels.to_array()
  for (id, schema) in data_schemas {
    match summary.schemas.get(id) {
      Some(existing) =>
        if !catalog_schema_equal(existing, schema) {
          return Err(
            @errors.RosError::invalid_data(
              "MCAP summary schema does not match the data section",
            ),
          )
        }
      None => return Ok(None)
    }
  }
  for (id, channel) in data_channels {
    match summary.channels.get(id) {
      Some(existing) =>
        if !catalog_channel_equal(existing, channel) {
          return Err(
            @errors.RosError::invalid_data(
              "MCAP summary channel does not match the data section",
            ),
          )
        }
      None => return Ok(None)
    }
  }
  for metadata in data_index.metadata {
    if validate_rosbag2_metadata(metadata) is Err(message) {
      return Err(message)
    }
  }
  let data_chunk_offsets : Set[Int64] = Set([])
  for entry in data_index.entries {
    match entry {
      Chunk(offset) => data_chunk_offsets.insert(offset)
      _ => ()
    }
  }
  let chunks_sorted = summary_chunks.copy()
  chunks_sorted.sort_by(fn(a, b) {
    if a.chunk_start_offset < b.chunk_start_offset {
      -1
    } else if a.chunk_start_offset > b.chunk_start_offset {
      1
    } else {
      0
    }
  })
  let chunk_data_by_offset : Map[Int64, @mcap.ChunkData] = Map([])
  for chunk in chunks_sorted {
    if !data_chunk_offsets.contains(chunk.chunk_start_offset) {
      return Ok(None)
    }
    let chunk_data = match @mcap.read_chunk_data(file, chunk) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if !chunk_data.fully_indexed {
      return Ok(None)
    }
    for schema in chunk_data.schemas {
      if schema.id != 0U.to_uint16() {
        match summary.schemas.get(schema.id) {
          Some(existing) =>
            if !catalog_schema_equal(existing, schema) {
              return Err(
                @errors.RosError::invalid_data(
                  "MCAP summary schema does not match a chunk",
                ),
              )
            }
          None => return Ok(None)
        }
      }
    }
    for channel in chunk_data.channels {
      match summary.channels.get(channel.id) {
        Some(existing) =>
          if !catalog_channel_equal(existing, channel) {
            return Err(
              @errors.RosError::invalid_data(
                "MCAP summary channel does not match a chunk",
              ),
            )
          }
        None => return Ok(None)
      }
    }
    for metadata in chunk_data.metadata {
      if validate_rosbag2_metadata(metadata) is Err(message) {
        return Err(message)
      }
    }
    chunk_data_by_offset.set(chunk.chunk_start_offset, chunk_data)
  }
  let topics : Array[BagTopic] = []
  let topic_indices : Map[String, Int32] = Map([])
  let topic_message_counts : Array[UInt64] = []
  let seen_schemas : Map[UInt16, @mcap.Schema] = Map([])
  let seen_channels : Map[UInt16, @mcap.Channel] = Map([])
  let observed_channels : Set[UInt16] = Set([])
  let observed_schemas : Set[UInt16] = Set([])
  let messages : Array[BagMessageEntry] = []
  let channel_message_counts : Map[UInt16, UInt64] = Map([])
  let mut message_start_time_ns : UInt64? = None
  let mut message_end_time_ns : UInt64? = None
  let mut total_messages = 0UL
  for entry in data_index.entries {
    match entry {
      Schema(id) =>
        if id != 0U.to_uint16() {
          let schema = match data_index.schemas.get(id) {
            Some(value) => value
            None => return Ok(None)
          }
          seen_schemas.set(schema.id, schema)
          observed_schemas.insert(schema.id)
        }
      Channel(id) => {
        let channel = match data_index.channels.get(id) {
          Some(value) => value
          None => return Ok(None)
        }
        if channel.schema_id == 0U.to_uint16() {
          return Err(
            @errors.RosError::not_found(
              "MCAP channel references a missing schema",
            ),
          )
        }
        let schema = match seen_schemas.get(channel.schema_id) {
          Some(value) => value
          None =>
            return Err(
              @errors.RosError::not_found(
                "MCAP channel references a missing schema",
              ),
            )
        }
        if observe_catalog_channel(
            topics, topic_indices, topic_message_counts, channel, schema,
          )
          is Err(message) {
          return Err(message)
        }
        seen_channels.set(channel.id, channel)
        observed_channels.insert(channel.id)
      }
      Chunk(offset) => {
        let chunk_data = match chunk_data_by_offset.get(offset) {
          Some(value) => value
          None => return Ok(None)
        }
        for record in chunk_data.entries {
          match record {
            SchemaRecord(schema) =>
              if schema.id != 0U.to_uint16() {
                seen_schemas.set(schema.id, schema)
                observed_schemas.insert(schema.id)
              }
            ChannelRecord(channel) => {
              if channel.schema_id == 0U.to_uint16() {
                return Err(
                  @errors.RosError::not_found(
                    "MCAP channel references a missing schema",
                  ),
                )
              }
              let schema = match seen_schemas.get(channel.schema_id) {
                Some(value) => value
                None =>
                  return Err(
                    @errors.RosError::not_found(
                      "MCAP channel references a missing schema",
                    ),
                  )
              }
              if observe_catalog_channel(
                  topics, topic_indices, topic_message_counts, channel, schema,
                )
                is Err(message) {
                return Err(message)
              }
              seen_channels.set(channel.id, channel)
              observed_channels.insert(channel.id)
            }
            MessageRecord(indexed) => {
              let channel = match seen_channels.get(indexed.channel_id) {
                Some(value) => value
                None =>
                  return Err(
                    @errors.RosError::not_found(
                      "MCAP message references an unknown channel",
                    ),
                  )
              }
              let topic_index = match topic_indices.get(channel.topic) {
                Some(value) => value
                None =>
                  return Err(
                    @errors.RosError::invalid_data(
                      "MCAP message references an unindexed topic: " +
                      channel.topic,
                    ),
                  )
              }
              messages.push({
                topic_index,
                log_time_ns: indexed.log_time_ns,
                payload_offset: indexed.payload_offset,
                payload_length: indexed.payload_length,
              })
              topic_message_counts[topic_index] = topic_message_counts[topic_index] +
                1UL
              total_messages += 1UL
              message_start_time_ns = min_time_optional(
                message_start_time_ns,
                Some(indexed.log_time_ns),
              )
              message_end_time_ns = max_time_optional(
                message_end_time_ns,
                Some(indexed.log_time_ns),
              )
              let count = match channel_message_counts.get(indexed.channel_id) {
                Some(value) => value
                None => 0UL
              }
              channel_message_counts.set(indexed.channel_id, count + 1UL)
            }
            MetadataRecord(_) => ()
          }
        }
      }
    }
  }
  for (id, _) in summary_channels {
    if !observed_channels.contains(id) {
      return Ok(None)
    }
  }
  for (id, _) in summary_schemas {
    if id != 0U.to_uint16() && !observed_schemas.contains(id) {
      return Ok(None)
    }
  }
  if total_messages != statistics.message_count {
    return Ok(None)
  }
  if statistics.channel_message_counts.length() > 0 {
    if statistics.channel_message_counts.length() !=
      channel_message_counts.length() {
      return Ok(None)
    }
    for (channel_id, count) in statistics.channel_message_counts.to_array() {
      match channel_message_counts.get(channel_id) {
        Some(actual) => if actual != count { return Ok(None) }
        None => return Ok(None)
      }
    }
  }
  let first_log_time_ns = if total_messages > 0UL {
    let start = match message_start_time_ns {
      Some(value) => value
      None => return Ok(None)
    }
    let end = match message_end_time_ns {
      Some(value) => value
      None => return Ok(None)
    }
    if statistics.message_start_time_ns != start ||
      statistics.message_end_time_ns != end {
      return Ok(None)
    }
    Some(statistics.message_start_time_ns)
  } else {
    if statistics.message_start_time_ns != 0UL ||
      statistics.message_end_time_ns != 0UL {
      return Ok(None)
    }
    None
  }
  Ok(
    Some({
      topics,
      first_log_time_ns,
      messages,
      message_count: total_messages,
      message_start_time_ns: match first_log_time_ns {
        Some(value) => Some(value)
        None => None
      },
      message_end_time_ns: if total_messages > 0UL {
        Some(statistics.message_end_time_ns)
      } else {
        None
      },
      topic_message_counts,
    }),
  )
}

///|
fn rosbag2_compression_mode(
  entries : Array[(String, String)],
) -> Result[String?, @errors.RosError] {
  let serialized = metadata_value(entries, "serialized_metadata")
  if serialized.length() == 0 {
    return Ok(None)
  }
  let document = match parse_bag_metadata_document(serialized) {
    Ok(value) => value
    Err(message) =>
      return Err(
        message.with_context(
          "could not parse the rosbag2 metadata stored in the MCAP file",
        ),
      )
  }
  match bag_metadata_scalar(document, "compression_mode") {
    Ok(mode) => Ok(mode)
    Err(message) => Err(message)
  }
}

///|
fn bag_topic_index(topics : Array[BagTopic], name : String) -> Int32? {
  topics.search_by(fn(topic) { topic.name == name })
}

///|
fn metadata_value(metadata : Array[(String, String)], key : String) -> String {
  for (candidate, value) in metadata {
    if candidate == key {
      return value
    }
  }
  ""
}

///|
fn valid_ros_message_type(type_name : String) -> Bool {
  match @names.RosTypeIdentity::parse(type_name) {
    Ok(identity) => identity.interface_namespace() == "msg"
    Err(_) => false
  }
}

///|
/// A streaming message source for one MCAP file, bound to a validated topic
/// selection.
///
/// Sources are created only by `BagRecording::open_file_source` or
/// `BagRecording::open_source`, which reopen the recorded path and verify its
/// recorded size and modification time. The source owns the open file handle
/// and closes it on EOF or `close`.
pub struct McapMessageSource {
  priv handle : @fs.File
  priv catalog : BagCatalog
  priv selection : BagTopicSelection
  priv mut next_index : Int32
  priv mut closed : Bool
  priv mut exhausted : Bool
  priv mut payload_bytes_read : UInt64
}

///|
fn McapMessageSource::new(
  handle : @fs.File,
  catalog : BagCatalog,
  selection : BagTopicSelection,
) -> McapMessageSource {
  {
    handle,
    catalog,
    selection,
    next_index: 0,
    closed: false,
    exhausted: false,
    payload_bytes_read: 0UL,
  }
}

///|
/// Close the underlying MCAP file handle. Closing is idempotent.
pub fn McapMessageSource::close(self : McapMessageSource) -> Unit {
  if !self.closed {
    self.closed = true
    self.handle.close()
  }
}

///|
pub fn McapMessageSource::is_exhausted(self : McapMessageSource) -> Bool {
  self.exhausted
}

///|
/// Total payload bytes this source has read from the file. A source bound to a
/// subset of topics only reads the payloads of those topics, so the count
/// stays below the size of the file's message data.
pub fn McapMessageSource::payload_bytes_read(
  self : McapMessageSource,
) -> UInt64 {
  self.payload_bytes_read
}

///|
/// Yield the next selected message in file order. Messages on unselected
/// topics are skipped without reading their payloads, and EOF closes the file
/// handle.
pub async fn McapMessageSource::next(
  self : McapMessageSource,
) -> Result[BagMessage?, @errors.RosError] {
  if self.exhausted {
    return Ok(None)
  }
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the MCAP message source is closed"),
    )
  }
  let messages = self.catalog.messages
  let topics = self.catalog.topics
  while self.next_index < messages.length() {
    let entry = messages[self.next_index]
    self.next_index += 1
    if entry.topic_index < 0 || entry.topic_index >= topics.length() {
      return Err(
        @errors.RosError::invalid_data(
          "bag message index references an unknown topic",
        ),
      )
    }
    let topic_name = topics[entry.topic_index].name
    if !self.selection.contains(topic_name) {
      continue
    }
    let payload = self.handle
      .at(entry.payload_offset)
      .read_exactly(entry.payload_length) catch {
        UnexpectedEof =>
          return Err(
            @errors.RosError::invalid_data("truncated MCAP message payload"),
          )
        LengthLimitExceeded =>
          return Err(
            @errors.RosError::capacity_exceeded(
              "MCAP message payload exceeds the supported size limit",
            ),
          )
        err =>
          return Err(
            @errors.RosError::wrap(
              @errors.RosError::from_error(Io, err),
              Io,
              "failed to read MCAP message payload",
            ),
          )
      }
    self.payload_bytes_read += entry.payload_length
      .reinterpret_as_uint()
      .to_uint64()
    return Ok(
      Some({
        topic_name,
        log_time_ns: entry.log_time_ns,
        payload: payload.exact_view(),
      }),
    )
  }
  self.exhausted = true
  self.close()
  Ok(None)
}

///|
fn BagTopic::copy(self : BagTopic) -> BagTopic {
  { ..self, qos_profiles: self.qos_profiles.copy(), }
}

///|
pub fn BagCatalog::topics(self : BagCatalog) -> Array[BagTopic] {
  self.topics.map(fn(topic) { topic.copy() })
}

///|
/// Number of messages in the catalog.
pub fn BagCatalog::message_count(self : BagCatalog) -> UInt64 {
  self.message_count
}

///|
/// Earliest message log time in the catalog, or `None` when it has no messages.
pub fn BagCatalog::first_log_time_ns(self : BagCatalog) -> UInt64? {
  self.first_log_time_ns
}

///|
/// Earliest message log time in nanoseconds, or `None` when there are no
/// messages.
pub fn BagCatalog::message_start_time_ns(self : BagCatalog) -> UInt64? {
  self.message_start_time_ns
}

///|
/// Latest message log time in nanoseconds, or `None` when there are no
/// messages.
pub fn BagCatalog::message_end_time_ns(self : BagCatalog) -> UInt64? {
  self.message_end_time_ns
}

///|
/// Message count for one topic, or `None` when the topic is not in the catalog.
pub fn BagCatalog::topic_message_count(
  self : BagCatalog,
  topic_name : String,
) -> UInt64? {
  match bag_topic_index(self.topics, topic_name) {
    Some(index) => Some(self.topic_message_counts[index])
    None => None
  }
}

///|
/// Message counts in catalog topic order.
pub fn BagCatalog::topic_message_counts(
  self : BagCatalog,
) -> Array[(String, UInt64)] {
  let counts : Array[(String, UInt64)] = []
  for index in 0..<self.topics.length() {
    counts.push((self.topics[index].name, self.topic_message_counts[index]))
  }
  counts
}

///|
pub fn BagTopic::name(self : BagTopic) -> String {
  self.name
}

///|
/// ROS message type path, for example `std_msgs/msg/String`.
pub fn BagTopic::type_name(self : BagTopic) -> String {
  self.type_name
}

///|
/// Return the RIHS01 type hash when the recording provided one.
pub fn BagTopic::type_hash(self : BagTopic) -> String {
  self.type_hash
}

///|
/// Recorded QoS profiles as their original YAML strings.
pub fn BagTopic::qos_profiles(self : BagTopic) -> Array[String] {
  self.qos_profiles.copy()
}

///|
pub fn BagMessage::topic_name(self : BagMessage) -> String {
  self.topic_name
}

///|
/// Recording log timestamp in nanoseconds.
pub fn BagMessage::log_time_ns(self : BagMessage) -> UInt64 {
  self.log_time_ns
}

///|
/// Raw serialized CDR payload. The payload is copied out of the bytes read for
/// this message; use `BagMessage::payload_view` to read it without copying.
pub fn BagMessage::payload(self : BagMessage) -> Bytes {
  self.payload.to_owned()
}

///|
/// Raw serialized CDR payload without copying. The view keeps the bytes read
/// for this message alive, so a long-lived view also keeps that payload in
/// memory.
pub fn BagMessage::payload_view(self : BagMessage) -> BytesView {
  self.payload
}
