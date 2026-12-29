///|
pub struct BagRecording {
  priv files : Array[BagRecordingFile]
  priv topics : Array[BagTopic]
  priv first_log_time_ns : UInt64?
  priv message_count : UInt64
  priv message_start_time_ns : UInt64?
  priv message_end_time_ns : UInt64?
  priv topic_message_counts : Array[UInt64]
}

///|
priv struct BagRecordingFile {
  path : String
  identity : BagFileIdentity
  catalog : BagCatalog
}

///|
priv struct BagFileIdentity {
  size : Int64
  mtime_sec : Int64
  mtime_ns : Int32
}

///|
priv struct BagMetadata {
  storage_identifier : String
  compression_mode : String
  relative_file_paths : Array[String]
}

///|
fn bag_io_error(context : String, err : Error) -> @errors.RosError {
  @errors.RosError::wrap(@errors.RosError::from_error(Io, err), Io, context)
}

///|
/// A bag directory must contain metadata.yaml. Its relative file paths are
/// played in the listed order. A path to one MCAP file is scanned directly.
pub async fn scan_bag(path : String) -> Result[BagRecording, @errors.RosError] {
  let paths = match bag_file_paths(path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let files : Array[BagRecordingFile] = []
  let topics : Array[BagTopic] = []
  let topic_message_counts : Array[UInt64] = []
  let mut message_count = 0UL
  let mut message_start_time_ns : UInt64? = None
  let mut message_end_time_ns : UInt64? = None
  for file_path in paths {
    let (catalog, identity) = match scan_bag_file(file_path) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for index in 0..<catalog.topics.length() {
      if merge_bag_topic(
          topics,
          topic_message_counts,
          catalog.topics[index],
          catalog.topic_message_counts[index],
        )
        is Err(message) {
        return Err(message)
      }
    }
    message_count += catalog.message_count
    message_start_time_ns = min_time_optional(
      message_start_time_ns,
      catalog.message_start_time_ns,
    )
    message_end_time_ns = max_time_optional(
      message_end_time_ns,
      catalog.message_end_time_ns,
    )
    files.push({ path: file_path, identity, catalog, })
  }
  Ok({
    files,
    topics,
    first_log_time_ns: message_start_time_ns,
    message_count,
    message_start_time_ns,
    message_end_time_ns,
    topic_message_counts,
  })
}

///|
async fn scan_bag_file(
  path : String,
) -> Result[(BagCatalog, BagFileIdentity), @errors.RosError] {
  let file = @fs.open(path, mode=ReadOnly) catch {
    err => return Err(bag_io_error("could not open MCAP file: " + path, err))
  }
  defer file.close()
  let size = file.size() catch {
    err => return Err(bag_io_error("could not stat MCAP file: " + path, err))
  }
  let mtime = file.mtime() catch {
    err => return Err(bag_io_error("could not stat MCAP file: " + path, err))
  }
  let mtime_sec = mtime.sec()
  let mtime_ns = mtime.subsec_nanos()
  let reader = match @mcap.Reader::new(file) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let catalog = match scan_mcap_catalog(reader, file~) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((catalog, { size, mtime_sec, mtime_ns, }))
}

///|
async fn bag_file_paths(
  path : String,
) -> Result[Array[String], @errors.RosError] {
  let kind = @fs.kind(path) catch {
    err => return Err(bag_io_error("could not access bag path: " + path, err))
  }
  match kind {
    Directory => bag_directory_files(path)
    _ => Ok([path])
  }
}

///|
async fn bag_directory_files(
  directory : String,
) -> Result[Array[String], @errors.RosError] {
  let metadata_path = join_bag_path(directory, "metadata.yaml")
  let metadata_text = @fs.read_text(metadata_path) catch {
    err =>
      return Err(
        bag_io_error(
          "bag directory does not contain a readable metadata.yaml: " +
          directory,
          err,
        ),
      )
  }
  let metadata = match parse_bag_metadata(metadata_text) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if metadata.storage_identifier != "mcap" {
    return Err(
      @errors.RosError::unsupported(
        "bag storage is not MCAP: " + metadata.storage_identifier,
      ),
    )
  }
  if metadata.compression_mode.length() > 0 {
    return Err(
      @errors.RosError::unsupported(
        "rosbag2-compressed bags are not supported: " + directory,
      ),
    )
  }
  if metadata.relative_file_paths.length() == 0 {
    return Err(
      @errors.RosError::not_found(
        "metadata.yaml lists no bag files: " + directory,
      ),
    )
  }
  Ok(
    metadata.relative_file_paths.map(fn(path) { join_bag_path(directory, path) }),
  )
}

///|
fn join_bag_path(directory : String, relative : String) -> String {
  if directory.has_suffix("/") {
    directory + relative
  } else {
    directory + "/" + relative
  }
}

///|
priv enum BagMetadataValue {
  Scalar(String)
  List(Array[String])
  Nested
}

///|
/// Parse the `rosbag2_bagfile_information` mapping of a rosbag2 metadata
/// document, either metadata.yaml or the YAML stored in the MCAP `rosbag2`
/// metadata record.
fn parse_bag_metadata_document(
  text : String,
) -> Result[Map[String, BagMetadataValue], @errors.RosError] {
  let entries : Map[String, BagMetadataValue] = Map([])
  let mut saw_root = false
  let mut key_indent = -1
  let mut pending_key : String? = None
  let mut pending_items : Array[String] = []
  let mut pending_nested = false
  for raw_line in text.split("\n") {
    let line = raw_line.to_owned()
    let trimmed = line.trim(chars=" \t\r")
    if trimmed.length() == 0 || trimmed.has_prefix("#") {
      continue
    }
    let indent = leading_space_count(line)
    if !saw_root {
      if indent == 0 && trimmed == "rosbag2_bagfile_information:" {
        saw_root = true
      }
      continue
    }
    if indent == 0 {
      finish_bag_metadata_entry(
        entries, pending_key, pending_items, pending_nested,
      )
      pending_key = None
      pending_items = []
      pending_nested = false
      continue
    }
    if key_indent < 0 {
      key_indent = indent
    }
    if indent == key_indent && !trimmed.has_prefix("-") {
      finish_bag_metadata_entry(
        entries, pending_key, pending_items, pending_nested,
      )
      pending_key = None
      pending_items = []
      pending_nested = false
      let (key, value) = match split_bag_metadata_entry(trimmed) {
        Ok(entry) => entry
        Err(message) => return Err(message)
      }
      match value {
        Some(value) => entries.set(key, Scalar(value))
        None => pending_key = Some(key)
      }
    } else {
      match pending_key {
        None => ()
        Some(_) =>
          if trimmed.has_prefix("-") {
            let item = trimmed.after("-").unwrap().trim(chars=" \t\r")
            pending_items.push(decode_yaml_scalar(item))
          } else {
            pending_nested = true
          }
      }
    }
  }
  finish_bag_metadata_entry(entries, pending_key, pending_items, pending_nested)
  if !saw_root {
    return Err(
      @errors.RosError::invalid_data(
        "rosbag2 metadata does not declare rosbag2_bagfile_information",
      ),
    )
  }
  Ok(entries)
}

///|
fn finish_bag_metadata_entry(
  entries : Map[String, BagMetadataValue],
  pending_key : String?,
  items : Array[String],
  nested : Bool,
) -> Unit {
  match pending_key {
    None => ()
    Some(key) =>
      if items.length() > 0 {
        entries.set(key, List(items))
      } else if nested {
        entries.set(key, Nested)
      } else {
        entries.set(key, List([]))
      }
  }
}

///|
fn split_bag_metadata_entry(
  line : StringView,
) -> Result[(String, String?), @errors.RosError] {
  let colon = match line.find(":") {
    Some(index) => index
    None =>
      return Err(
        @errors.RosError::invalid_data(
          "rosbag2 metadata line is not a key: value entry: " + line.to_owned(),
        ),
      )
  }
  let key = line.exact_view(start=0, end=colon).trim(chars=" \t\r").to_owned()
  if key.length() == 0 {
    return Err(
      @errors.RosError::invalid_data("rosbag2 metadata contains an empty key"),
    )
  }
  let raw = line
    .exact_view(start=colon + 1, end=line.length())
    .trim(chars=" \t\r")
  Ok(
    (key, if raw.length() == 0 { None } else { Some(decode_yaml_scalar(raw)) }),
  )
}

///|
fn bag_metadata_scalar(
  entries : Map[String, BagMetadataValue],
  key : String,
) -> Result[String?, @errors.RosError] {
  match entries.get(key) {
    None => Ok(None)
    Some(Scalar(value)) => Ok(Some(value))
    Some(_) =>
      Err(
        @errors.RosError::invalid_data(
          "rosbag2 metadata key " + key + " must be a scalar",
        ),
      )
  }
}

///|
fn bag_metadata_list(
  entries : Map[String, BagMetadataValue],
  key : String,
) -> Result[Array[String]?, @errors.RosError] {
  match entries.get(key) {
    None => Ok(None)
    Some(List(items)) => Ok(Some(items))
    Some(_) =>
      Err(
        @errors.RosError::invalid_data(
          "rosbag2 metadata key " + key + " must be a list",
        ),
      )
  }
}

///|
fn parse_bag_metadata(text : String) -> Result[BagMetadata, @errors.RosError] {
  let entries = match parse_bag_metadata_document(text) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let storage_identifier = match
    bag_metadata_scalar(entries, "storage_identifier") {
    Ok(Some(value)) => value
    Ok(None) =>
      return Err(
        @errors.RosError::invalid_data(
          "metadata.yaml does not declare storage_identifier",
        ),
      )
    Err(message) => return Err(message)
  }
  if storage_identifier.length() == 0 {
    return Err(
      @errors.RosError::invalid_data(
        "metadata.yaml does not declare storage_identifier",
      ),
    )
  }
  let compression_mode = match
    bag_metadata_scalar(entries, "compression_mode") {
    Ok(Some(value)) => value
    Ok(None) => ""
    Err(message) => return Err(message)
  }
  let relative_file_paths = match
    bag_metadata_list(entries, "relative_file_paths") {
    Ok(Some(items)) => items
    Ok(None) => []
    Err(message) => return Err(message)
  }
  for path in relative_file_paths {
    if path.length() == 0 {
      return Err(
        @errors.RosError::invalid_data(
          "metadata.yaml contains an empty file path",
        ),
      )
    }
  }
  Ok({ storage_identifier, compression_mode, relative_file_paths, })
}

///|
fn leading_space_count(line : StringView) -> Int32 {
  let mut count = 0
  while line.get_char(count) == Some(' ') {
    count += 1
  }
  count
}

///|
fn decode_yaml_scalar(value : StringView) -> String {
  let value = value.trim(chars=" \t\r")
  if value.length() >= 2 && value.has_prefix("'") && value.has_suffix("'") {
    return value
      .exact_view(start=1, end=value.length() - 1)
      .replace_all(old="''", new="'")
      .to_owned()
  }
  if value.length() >= 2 && value.has_prefix("\"") && value.has_suffix("\"") {
    return value
      .exact_view(start=1, end=value.length() - 1)
      .replace_all(old="\\\"", new="\"")
      .replace_all(old="\\\\", new="\\")
      .to_owned()
  }
  value.to_owned()
}

///|
fn merge_bag_topic(
  topics : Array[BagTopic],
  topic_message_counts : Array[UInt64],
  incoming : BagTopic,
  incoming_message_count : UInt64,
) -> Result[Unit, @errors.RosError] {
  match bag_topic_index(topics, incoming.name) {
    Some(index) => {
      if topics[index].type_name != incoming.type_name {
        return Err(
          @errors.RosError::invalid_data(
            "ROS topic has more than one message type: " + incoming.name,
          ),
        )
      }
      let type_hash = incoming.type_hash
      if type_hash.length() > 0 {
        let existing_hash = topics[index].type_hash
        if existing_hash.length() > 0 && existing_hash != type_hash {
          return Err(
            @errors.RosError::invalid_data(
              "ROS topic has conflicting type hashes: " + incoming.name,
            ),
          )
        }
        if existing_hash.length() == 0 {
          topics[index] = { ..topics[index], type_hash, }
        }
      }
      for qos_profile in incoming.qos_profiles {
        let qos_profiles = topics[index].qos_profiles
        if !qos_profiles.contains(qos_profile) {
          qos_profiles.push(qos_profile)
        }
      }
      topic_message_counts[index] = topic_message_counts[index] +
        incoming_message_count
    }
    None => {
      topics.push(incoming.copy())
      topic_message_counts.push(incoming_message_count)
    }
  }
  Ok(())
}

///|
pub fn BagRecording::topics(self : BagRecording) -> Array[BagTopic] {
  self.topics.map(fn(topic) { topic.copy() })
}

///|
/// Return the earliest recorded log time across the recording, if any file
/// contained messages.
pub fn BagRecording::first_log_time_ns(self : BagRecording) -> UInt64? {
  self.first_log_time_ns
}

///|
/// Number of messages across all files in the recording.
pub fn BagRecording::message_count(self : BagRecording) -> UInt64 {
  self.message_count
}

///|
/// Earliest message log time in nanoseconds across the recording, or `None`
/// when the recording contains no messages.
pub fn BagRecording::message_start_time_ns(self : BagRecording) -> UInt64? {
  self.message_start_time_ns
}

///|
/// Latest message log time in nanoseconds across the recording, or `None` when
/// the recording contains no messages.
pub fn BagRecording::message_end_time_ns(self : BagRecording) -> UInt64? {
  self.message_end_time_ns
}

///|
/// Message count for one topic, or `None` when the topic is not in the
/// recording.
pub fn BagRecording::topic_message_count(
  self : BagRecording,
  topic_name : String,
) -> UInt64? {
  match bag_topic_index(self.topics, topic_name) {
    Some(index) => Some(self.topic_message_counts[index])
    None => None
  }
}

///|
/// Message counts in recording topic order.
pub fn BagRecording::topic_message_counts(
  self : BagRecording,
) -> Array[(String, UInt64)] {
  let counts : Array[(String, UInt64)] = []
  for index in 0..<self.topics.length() {
    counts.push((self.topics[index].name, self.topic_message_counts[index]))
  }
  counts
}

///|
pub fn BagRecording::file_count(self : BagRecording) -> Int32 {
  self.files.length()
}

///|
/// An empty name list selects all topics. Unknown topic names are rejected
/// with `NotFound`; duplicate requested names are collapsed.
pub fn BagRecording::select_topics(
  self : BagRecording,
  requested : Array[String],
) -> Result[BagTopicSelection, @errors.RosError] {
  let names : Set[String] = Set([])
  if requested.length() == 0 {
    let selected : Array[BagTopic] = []
    for topic in self.topics {
      names.insert(topic.name)
      selected.push(topic.copy())
    }
    return Ok({ all: true, names, topics: selected, })
  }
  let selected : Array[BagTopic] = []
  for name in requested {
    let topic = match bag_topic_by_name(self.topics, name) {
      Some(value) => value
      None =>
        return Err(
          @errors.RosError::not_found(
            "topic is not present in the bag: " + name,
          ),
        )
    }
    if !names.contains(name) {
      names.insert(name)
      selected.push(topic.copy())
    }
  }
  Ok({ all: false, names, topics: selected, })
}

///|
/// Open a validated source for one file in recording order.
///
/// The source owns a reopened file handle and verifies that the file's size
/// and modification time still match the catalog scan. The selection must come
/// from a recording containing all of its requested topics.
pub async fn BagRecording::open_file_source(
  self : BagRecording,
  index : Int32,
  selection : BagTopicSelection,
) -> Result[McapMessageSource, @errors.RosError] {
  if index < 0 || index >= self.files.length() {
    return Err(
      @errors.RosError::invalid_argument(
        "bag file index is out of range: " + index.to_string(),
      ),
    )
  }
  for name in selection.names() {
    if bag_topic_by_name(self.topics, name) is None {
      return Err(
        @errors.RosError::not_found("topic is not present in the bag: " + name),
      )
    }
  }
  let file = self.files[index]
  open_mcap_file_source(file, selection)
}

///|
/// Open a validated streaming source across all files in recording order.
///
/// Topic validation happens once when the selection is created. Each file is
/// opened lazily as the previous file ends, and every reopened file is checked
/// against its scanned identity.
pub async fn BagRecording::open_source(
  self : BagRecording,
  requested_topics : Array[String],
) -> Result[BagMessageSource, @errors.RosError] {
  let selection = match self.select_topics(requested_topics) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.open_source_for(selection)
}

///|
pub async fn BagRecording::open_source_for(
  self : BagRecording,
  selection : BagTopicSelection,
) -> Result[BagMessageSource, @errors.RosError] {
  for name in selection.names() {
    if bag_topic_by_name(self.topics, name) is None {
      return Err(
        @errors.RosError::not_found("topic is not present in the bag: " + name),
      )
    }
  }
  let mut current : McapMessageSource? = None
  let mut next_file_index = 0
  if self.files.length() > 0 {
    let source = match self.open_file_source(0, selection) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    current = Some(source)
    next_file_index = 1
  }
  Ok({
    recording: self,
    selection,
    current,
    next_file_index,
    closed: false,
    exhausted: false,
  })
}

///|
async fn open_mcap_file_source(
  file : BagRecordingFile,
  selection : BagTopicSelection,
) -> Result[McapMessageSource, @errors.RosError] {
  let handle = @fs.open(file.path, mode=ReadOnly) catch {
    err =>
      return Err(
        bag_io_error("could not open MCAP file for playback: " + file.path, err),
      )
  }
  let mut keep_open = false
  defer (if !keep_open { handle.close() })
  let size = handle.size() catch {
    err =>
      return Err(
        bag_io_error("could not stat MCAP file for playback: " + file.path, err),
      )
  }
  let mtime = handle.mtime() catch {
    err =>
      return Err(
        bag_io_error("could not stat MCAP file for playback: " + file.path, err),
      )
  }
  let mtime_sec = mtime.sec()
  let mtime_ns = mtime.subsec_nanos()
  if size != file.identity.size ||
    mtime_sec != file.identity.mtime_sec ||
    mtime_ns != file.identity.mtime_ns {
    return Err(
      @errors.RosError::invalid_state(
        "bag file changed after catalog scan: " + file.path,
      ),
    )
  }
  let source = McapMessageSource::new(handle, file.catalog, selection)
  keep_open = true
  Ok(source)
}

///|
pub struct BagMessageSource {
  priv recording : BagRecording
  priv selection : BagTopicSelection
  priv mut current : McapMessageSource?
  priv mut next_file_index : Int32
  priv mut closed : Bool
  priv mut exhausted : Bool
}

///|
pub fn BagMessageSource::first_log_time_ns(self : BagMessageSource) -> UInt64? {
  self.recording.first_log_time_ns()
}

///|
/// Close the current file handle. Closing is idempotent.
pub fn BagMessageSource::close(self : BagMessageSource) -> Unit {
  if !self.closed {
    self.closed = true
    match self.current {
      Some(source) => source.close()
      None => ()
    }
    self.current = None
  }
}

///|
pub fn BagMessageSource::is_exhausted(self : BagMessageSource) -> Bool {
  self.exhausted
}

///|
/// Yield the next selected message in file order, advancing to the next file
/// in recording order after each file ends.
pub async fn BagMessageSource::next(
  self : BagMessageSource,
) -> Result[BagMessage?, @errors.RosError] {
  if self.exhausted {
    return Ok(None)
  }
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the bag message source is closed"),
    )
  }
  while true {
    match self.current {
      Some(source) =>
        match source.next() {
          Ok(Some(message)) => return Ok(Some(message))
          Ok(None) => {
            source.close()
            self.current = None
          }
          Err(message) => return Err(message)
        }
      None => {
        if self.next_file_index >= self.recording.files.length() {
          self.exhausted = true
          self.closed = true
          self.current = None
          return Ok(None)
        }
        let index = self.next_file_index
        self.next_file_index += 1
        let source = match
          self.recording.open_file_source(index, self.selection) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        self.current = Some(source)
      }
    }
  } nobreak {
    Err(
      @errors.RosError::invalid_state("bag message stream stopped unexpectedly"),
    )
  }
}

///|
fn bag_topic_by_name(topics : Array[BagTopic], name : String) -> BagTopic? {
  for topic in topics {
    if topic.name == name {
      return Some(topic)
    }
  }
  None
}
