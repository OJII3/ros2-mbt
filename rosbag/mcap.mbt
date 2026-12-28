///|
pub struct BagTopic {
  priv name : String
  priv type_name : String
  priv type_hash : String
  priv qos_profiles : Array[String]
}

///|
/// Where one recorded message lives in its MCAP file: its topic, its log time,
/// and the byte range of its serialized payload. A scan records one entry per
/// message, so playback reads only the payloads of the topics it selects.
priv struct BagMessageEntry {
  topic_index : Int32
  log_time_ns : UInt64
  payload_offset : Int64
  payload_length : Int32
}

///|
/// The result of scanning one MCAP file: its ROS topics, the log time of its
/// first message in record order, and the location of every message payload.
pub struct BagCatalog {
  priv topics : Array[BagTopic]
  priv first_log_time_ns : UInt64?
  priv messages : Array[BagMessageEntry]
}

///|
/// One recorded message. The payload is a view of the bytes the MCAP reader
/// read for this message, so reading a message does not copy its payload.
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
/// Collect the ROS topics of one MCAP file and index its messages in one pass.
///
/// Channels are resolved through the reader's channel and schema tables, so
/// this pass keeps no lookup maps of its own, and message payloads are only
/// referenced, never copied. The returned catalog records, for every message
/// record in file order, the topic, log time, and byte range of its payload;
/// playback re-reads those ranges instead of walking the file again.
pub async fn scan_mcap_catalog(
  reader : @mcap.Reader,
) -> Result[BagCatalog, @errors.RosError] {
  if reader.profile() != "ros2" {
    return Err(@errors.RosError::unsupported("MCAP profile must be ros2"))
  }
  let topics : Array[BagTopic] = []
  let messages : Array[BagMessageEntry] = []
  let topic_indices : Map[String, Int32] = Map([])
  let mut first_log_time_ns : UInt64? = None
  while true {
    let record = match reader.next_record() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match record {
      None | Some(DataEnd) =>
        return Ok({ topics, first_log_time_ns, messages, })
      Some(Schema(_)) => ()
      Some(Channel(channel)) => {
        let schema = match reader.resolve_channel(channel.id) {
          Ok((_, schema)) => schema
          Err(message) => return Err(message)
        }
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
        let qos_profile = metadata_value(
          channel.metadata,
          "offered_qos_profiles",
        )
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
          }
        }
      }
      Some(Message(message)) => {
        if first_log_time_ns is None {
          first_log_time_ns = Some(message.log_time_ns)
        }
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
      }
      Some(Metadata(metadata)) =>
        if metadata.name == "rosbag2" {
          match rosbag2_compression_mode(metadata.entries) {
            Ok(mode) =>
              if mode.length() > 0 {
                return Err(
                  @errors.RosError::unsupported(
                    "rosbag2 message-compressed MCAP files are not supported",
                  ),
                )
              }
            Err(message) => return Err(message)
          }
        }
    }
  } nobreak {
    Err(
      @errors.RosError::invalid_state("MCAP catalog scan stopped unexpectedly"),
    )
  }
}

///|
/// Read the compression mode recorded in the `rosbag2` metadata record. A
/// missing key or record means the file declares no message compression.
fn rosbag2_compression_mode(
  entries : Array[(String, String)],
) -> Result[String, @errors.RosError] {
  let serialized = metadata_value(entries, "serialized_metadata")
  if serialized.length() == 0 {
    return Ok("")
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
    Ok(Some(mode)) => Ok(mode)
    Ok(None) => Ok("")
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
///
/// Playback walks the catalog's message index and reads each selected payload
/// with one positioned read, so it never parses the record stream a second
/// time and never reads the payload of an unselected topic.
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
/// The catalog must come from a successful `scan_mcap_catalog` of the file
/// behind `handle`, and the selection from the recording that catalog belongs
/// to.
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
