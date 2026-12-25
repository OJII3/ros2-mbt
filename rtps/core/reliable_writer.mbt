///|
/// Default DATA_FRAG fragment size used by reliable writers.
pub const RELIABLE_WRITER_DEFAULT_FRAGMENT_SIZE : Int32 = 1200

///|
/// Default maximum number of samples retained in a reliable writer history.
pub const RELIABLE_WRITER_DEFAULT_MAX_HISTORY_SAMPLES : Int32 = 1024

///|
/// Default maximum serialized DATA bytes retained in a reliable writer history.
pub const RELIABLE_WRITER_DEFAULT_MAX_HISTORY_BYTES : Int32 = 16 * 1024 * 1024

///|
/// Default maximum number of per-reader reliability control states.
pub const RELIABLE_WRITER_DEFAULT_MAX_READER_CONTROLS : Int32 = 256

///|
/// History capacity behavior when a new sample does not fit.
pub(all) enum ReliableWriterHistoryPolicy {
  /// Reject the write with `CapacityExceeded` without advancing the sequence.
  KeepAll
  /// Evict the oldest retained samples until the new sample fits.
  KeepLast
}

///|
/// Sans-I/O configuration for a reliable RTPS writer state.
pub(all) struct ReliableDataWriterStateConfig {
  guid_prefix : GuidPrefix
  vendor_id : VendorId
  reader_id : EntityId
  writer_id : EntityId
  first_sequence_number : Int64
  reader_prefix : GuidPrefix?
  fragment_size : Int32
  datagram_fit_overhead : Int32
  history_policy : ReliableWriterHistoryPolicy
  max_history_samples : Int32
  max_history_bytes : Int32
  discard_acknowledged_history : Bool
  allow_multiple_reader_prefixes : Bool
  allow_unknown_reader_id : Bool
  track_empty_controls : Bool
  max_reader_controls : Int32
}

///|
/// Create a configuration with standard wire defaults for one remote reader.
pub fn ReliableDataWriterStateConfig::new(
  guid_prefix : GuidPrefix,
  vendor_id : VendorId,
  reader_id : EntityId,
  writer_id : EntityId,
  first_sequence_number : Int64,
) -> ReliableDataWriterStateConfig {
  {
    guid_prefix,
    vendor_id,
    reader_id,
    writer_id,
    first_sequence_number,
    reader_prefix: None,
    fragment_size: RELIABLE_WRITER_DEFAULT_FRAGMENT_SIZE,
    datagram_fit_overhead: HEADER_LENGTH + SUBMESSAGE_HEADER_LENGTH,
    history_policy: KeepAll,
    max_history_samples: RELIABLE_WRITER_DEFAULT_MAX_HISTORY_SAMPLES,
    max_history_bytes: RELIABLE_WRITER_DEFAULT_MAX_HISTORY_BYTES,
    discard_acknowledged_history: true,
    allow_multiple_reader_prefixes: false,
    allow_unknown_reader_id: false,
    track_empty_controls: true,
    max_reader_controls: RELIABLE_WRITER_DEFAULT_MAX_READER_CONTROLS,
  }
}

///|
/// A sample prepared for a reliable write without mutating writer state.
pub struct ReliablePreparedWrite {
  priv data : DataSubmessage
  priv fragmented : Bool
  priv fragment_size : Int32
  priv fragment_count : Int32
  priv key : Guid?
  priv bytes : Int32
}

///|
/// Return the sequence number reserved by a prepared write.
pub fn ReliablePreparedWrite::sequence_number(
  self : ReliablePreparedWrite,
) -> Int64 {
  self.data.writer_sequence_number()
}

///|
/// Return the RTPS DATA submessage for a prepared write.
pub fn ReliablePreparedWrite::data(
  self : ReliablePreparedWrite,
) -> DataSubmessage {
  self.data
}

///|
/// Return the sample identity of a prepared write.
pub fn ReliablePreparedWrite::sample_identity(
  self : ReliablePreparedWrite,
  guid_prefix : GuidPrefix,
) -> Result[SampleIdentity, @errors.RosError] {
  self.data.sample_identity(guid_prefix)
}

///|
/// Return whether the prepared sample is sent as DATA_FRAG.
pub fn ReliablePreparedWrite::fragmented(self : ReliablePreparedWrite) -> Bool {
  self.fragmented
}

///|
/// Return the fragment count for a fragmented prepared sample.
pub fn ReliablePreparedWrite::fragment_count(
  self : ReliablePreparedWrite,
) -> Int32 {
  self.fragment_count
}

///|
/// Result of planning a reliable writer control response.
pub struct ReliableWriterControlPlan {
  priv handled : Bool
  priv kind : Int32
  priv control_prefix : GuidPrefix?
  priv control_reader_id : EntityId
  priv control_count : UInt32
  priv discard_before : Int64?
  priv messages : Array[Message]
}

///|
/// Return whether the plan accepted a fresh control message.
pub fn ReliableWriterControlPlan::handled(
  self : ReliableWriterControlPlan,
) -> Bool {
  self.handled
}

///|
/// Return retransmission/GAP messages produced by the control plan.
pub fn ReliableWriterControlPlan::messages(
  self : ReliableWriterControlPlan,
) -> Array[Message] {
  self.messages.copy()
}

///|
/// One retained sample: the authoritative DATA representation is stored once.
priv struct ReliableWriterHistoryEntry {
  data : DataSubmessage
  fragmented : Bool
  fragment_size : Int32
  fragment_count : Int32
  key : Guid?
  bytes : Int32
}

///|
/// Per-reader reliability control state with wrap-aware last counts.
priv struct ReliableWriterReaderControl {
  mut prefix : GuidPrefix?
  reader_id : EntityId
  mut acknack_count : UInt32?
  mut nackfrag_count : UInt32?
}

///|
/// Sans-I/O reliable RTPS writer state owning sequence numbers, bounded
/// history, fragmentation metadata, retransmission generation, and per-reader
/// ACKNACK/NACK_FRAG control state.
pub struct ReliableDataWriterState {
  priv guid_prefix : GuidPrefix
  priv vendor_id : VendorId
  priv reader_id : EntityId
  priv writer_id : EntityId
  priv expected_reader_prefix : GuidPrefix?
  priv mut bound_reader_prefix : GuidPrefix?
  priv mut next_sequence_number : Int64
  priv mut sequence_exhausted : Bool
  priv mut max_committed_sequence : Int64
  priv mut next_heartbeat_count : UInt32
  priv fragment_size : Int32
  priv datagram_fit_overhead : Int32
  priv mut history_policy : ReliableWriterHistoryPolicy
  priv mut max_history_samples : Int32
  priv mut max_history_bytes : Int32
  priv discard_acknowledged_history : Bool
  priv allow_multiple_reader_prefixes : Bool
  priv allow_unknown_reader_id : Bool
  priv track_empty_controls : Bool
  priv max_reader_controls : Int32
  priv mut history : Array[ReliableWriterHistoryEntry]
  priv mut history_total_bytes : Int32
  priv keyed_history_bytes : Map[Guid, Int32]
  priv mut controls : Array[ReliableWriterReaderControl]
}

///|
/// Create a reliable writer state with validated limits.
pub fn ReliableDataWriterState::new(
  config : ReliableDataWriterStateConfig,
) -> Result[ReliableDataWriterState, @errors.RosError] {
  if config.first_sequence_number < 1L {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  if config.fragment_size <= 0 ||
    config.fragment_size > 65535 ||
    config.datagram_fit_overhead < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "reliable writer fragment size settings are invalid",
      ),
    )
  }
  if config.max_history_samples <= 0 ||
    config.max_history_bytes <= 0 ||
    config.max_reader_controls <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "reliable writer history and control limits must be positive",
      ),
    )
  }
  Ok({
    guid_prefix: config.guid_prefix,
    vendor_id: config.vendor_id,
    reader_id: config.reader_id,
    writer_id: config.writer_id,
    expected_reader_prefix: config.reader_prefix,
    bound_reader_prefix: None,
    next_sequence_number: config.first_sequence_number,
    sequence_exhausted: false,
    max_committed_sequence: config.first_sequence_number - 1L,
    next_heartbeat_count: 1U,
    fragment_size: config.fragment_size,
    datagram_fit_overhead: config.datagram_fit_overhead,
    history_policy: config.history_policy,
    max_history_samples: config.max_history_samples,
    max_history_bytes: config.max_history_bytes,
    discard_acknowledged_history: config.discard_acknowledged_history,
    allow_multiple_reader_prefixes: config.allow_multiple_reader_prefixes,
    allow_unknown_reader_id: config.allow_unknown_reader_id,
    track_empty_controls: config.track_empty_controls,
    max_reader_controls: config.max_reader_controls,
    history: [],
    history_total_bytes: 0,
    keyed_history_bytes: Map([]),
    controls: [],
  })
}

///|
/// Return the local writer GUID prefix.
pub fn ReliableDataWriterState::guid_prefix(
  self : ReliableDataWriterState,
) -> GuidPrefix {
  self.guid_prefix
}

///|
/// Return the vendor ID used in outgoing RTPS headers.
pub fn ReliableDataWriterState::vendor_id(
  self : ReliableDataWriterState,
) -> VendorId {
  self.vendor_id
}

///|
/// Return the remote reader entity ID targeted by this writer.
pub fn ReliableDataWriterState::reader_id(
  self : ReliableDataWriterState,
) -> EntityId {
  self.reader_id
}

///|
/// Return the local writer entity ID.
pub fn ReliableDataWriterState::writer_id(
  self : ReliableDataWriterState,
) -> EntityId {
  self.writer_id
}

///|
/// Return the configured remote reader GUID prefix, if any.
pub fn ReliableDataWriterState::reader_prefix(
  self : ReliableDataWriterState,
) -> GuidPrefix? {
  match self.expected_reader_prefix {
    Some(prefix) => Some(prefix)
    None => self.bound_reader_prefix
  }
}

///|
/// Return the next data sequence number.
pub fn ReliableDataWriterState::next_sequence_number(
  self : ReliableDataWriterState,
) -> Int64 {
  self.next_sequence_number
}

///|
/// Jump forward to an explicit next sequence number (for recovery/tests).
pub fn ReliableDataWriterState::set_next_sequence_number(
  self : ReliableDataWriterState,
  sequence_number : Int64,
) -> Result[Unit, @errors.RosError] {
  if sequence_number < 1L {
    return Err(
      @errors.RosError::invalid_argument(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  if sequence_number <= self.max_committed_sequence {
    return Err(
      @errors.RosError::invalid_argument(
        "the next sequence number must follow all committed samples",
      ),
    )
  }
  self.next_sequence_number = sequence_number
  self.sequence_exhausted = false
  Ok(())
}

///|
/// Return whether the sequence number space has been exhausted.
pub fn ReliableDataWriterState::sequence_exhausted(
  self : ReliableDataWriterState,
) -> Bool {
  self.sequence_exhausted
}

///|
/// Return the next HEARTBEAT count value.
pub fn ReliableDataWriterState::next_heartbeat_count(
  self : ReliableDataWriterState,
) -> UInt32 {
  self.next_heartbeat_count
}

///|
/// Return the number of samples retained for retransmission.
pub fn ReliableDataWriterState::history_length(
  self : ReliableDataWriterState,
) -> Int32 {
  self.history.length()
}

///|
/// Return the authoritative serialized DATA bytes retained in history.
pub fn ReliableDataWriterState::history_bytes(
  self : ReliableDataWriterState,
) -> Int32 {
  self.history_total_bytes
}

///|
/// Return retained history sequence numbers in ascending order.
pub fn ReliableDataWriterState::history_sequence_numbers(
  self : ReliableDataWriterState,
) -> Array[Int64] {
  self.history.map(fn(entry) { entry.data.writer_sequence_number() })
}

///|
/// Return the first history index whose sequence number is at least the target.
fn ReliableDataWriterState::history_lower_bound(
  self : ReliableDataWriterState,
  sequence_number : Int64,
) -> Int32 {
  let history = self.history
  let mut low = 0
  let mut high = history.length()
  while low < high {
    let middle = low + (high - low) / 2
    if history[middle].data.writer_sequence_number() < sequence_number {
      low = middle + 1
    } else {
      high = middle
    }
  }
  low
}

///|
fn ReliableDataWriterState::history_index_of(
  self : ReliableDataWriterState,
  sequence_number : Int64,
) -> Int32? {
  let index = self.history_lower_bound(sequence_number)
  if index < self.history.length() &&
    self.history[index].data.writer_sequence_number() == sequence_number {
    Some(index)
  } else {
    None
  }
}

///|
/// Return whether a sequence number is currently retained in history.
pub fn ReliableDataWriterState::retains_sequence(
  self : ReliableDataWriterState,
  sequence_number : Int64,
) -> Bool {
  self.history_index_of(sequence_number) is Some(_)
}

///|
/// Return the first and last retained sequence numbers, if history is non-empty.
pub fn ReliableDataWriterState::retained_sequence_bounds(
  self : ReliableDataWriterState,
) -> (Int64, Int64)? {
  if self.history.length() == 0 {
    return None
  }
  let first = self.history[0].data.writer_sequence_number()
  let last = self.history[self.history.length() - 1].data.writer_sequence_number()
  Some((first, last))
}

///|
/// Return the number of per-reader control entries.
pub fn ReliableDataWriterState::reader_control_count(
  self : ReliableDataWriterState,
) -> Int32 {
  self.controls.length()
}

///|
/// Return the last ACKNACK/NACK_FRAG counts for a control prefix, if present.
pub fn ReliableDataWriterState::reader_control_counts(
  self : ReliableDataWriterState,
  prefix : GuidPrefix?,
) -> (UInt32?, UInt32?)? {
  for control in self.controls {
    if control.prefix == prefix {
      return Some((control.acknack_count, control.nackfrag_count))
    }
  }
  None
}

///|
/// Check whether a control count is newer than the previous count, allowing
/// one monotonic wrap around the 32-bit space.
pub fn reliable_control_count_is_new(
  previous : UInt32?,
  count : UInt32,
) -> Bool {
  match previous {
    None => true
    Some(previous) => (count - previous).reinterpret_as_int() > 0
  }
}

///|
/// Change history capacity and policy without exceeding the current history.
pub fn ReliableDataWriterState::set_history_limits(
  self : ReliableDataWriterState,
  max_samples : Int32,
  max_bytes : Int32,
  policy~ : ReliableWriterHistoryPolicy,
) -> Result[Unit, @errors.RosError] {
  if max_samples <= 0 || max_bytes <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "reliable writer history limits must be positive",
      ),
    )
  }
  if self.history.length() > max_samples || self.history_bytes() > max_bytes {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the reliable writer history exceeds the requested limit",
      ),
    )
  }
  self.max_history_samples = max_samples
  self.max_history_bytes = max_bytes
  self.history_policy = policy
  Ok(())
}

///|
fn reliable_writer_data_fits_datagram_within(
  data : DataSubmessage,
  fragment_size : Int32,
  overhead : Int32,
) -> Bool {
  data.to_payload_length() + overhead <= fragment_size
}

///|
fn reliable_writer_entry_bytes(data : DataSubmessage) -> Int32 {
  data.to_payload_length()
}

///|
/// Count and byte totals after replacing an existing keyed entry.
fn ReliableDataWriterState::history_usage_without_key(
  self : ReliableDataWriterState,
  key : Guid?,
) -> (Int32, Int32) {
  match key {
    None => (self.history.length(), self.history_total_bytes)
    Some(key) =>
      match self.keyed_history_bytes.get(key) {
        Some(bytes) =>
          (self.history.length() - 1, self.history_total_bytes - bytes)
        None => (self.history.length(), self.history_total_bytes)
      }
  }
}

///|
fn ReliableDataWriterState::prepare_data_internal(
  self : ReliableDataWriterState,
  data : DataSubmessage,
  key : Guid?,
) -> Result[ReliablePreparedWrite, @errors.RosError] {
  if self.sequence_exhausted {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the reliable writer sequence number space is exhausted",
      ),
    )
  }
  let sequence_number = data.writer_sequence_number()
  if sequence_number != self.next_sequence_number {
    return Err(
      @errors.RosError::protocol(
        "the prepared DATA sequence number does not match the writer state",
      ),
    )
  }
  if data.writer_id() != self.writer_id ||
    (
      data.reader_id() != self.reader_id &&
      data.reader_id() != EntityId::unknown()
    ) {
    return Err(
      @errors.RosError::protocol(
        "the prepared DATA targets a different RTPS endpoint",
      ),
    )
  }
  let bytes = reliable_writer_entry_bytes(data)
  let fragmented = !reliable_writer_data_fits_datagram_within(
    data,
    self.fragment_size,
    self.datagram_fit_overhead,
  )
  let fragment_count = if fragmented {
    let payload_length = data.serialized_payload().length()
    if payload_length <= 0 {
      return Err(
        @errors.RosError::invalid_argument(
          "cannot fragment an empty RTPS DATA payload",
        ),
      )
    }
    let count = (payload_length + self.fragment_size - 1) / self.fragment_size
    if count > 65535 {
      return Err(
        @errors.RosError::capacity_exceeded(
          "an RTPS DATA sample has too many fragments",
        ),
      )
    }
    count
  } else {
    0
  }
  if bytes > self.max_history_bytes {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the reliable writer history byte limit is exceeded",
      ),
    )
  }
  let (retained_count, retained_bytes) = self.history_usage_without_key(key)
  match self.history_policy {
    KeepAll =>
      if retained_count + 1 > self.max_history_samples ||
        retained_bytes + bytes > self.max_history_bytes {
        return Err(
          @errors.RosError::capacity_exceeded(
            "the reliable writer history limit is exceeded",
          ),
        )
      }
    KeepLast => ()
  }
  Ok({
    data,
    fragmented,
    fragment_size: self.fragment_size,
    fragment_count,
    key,
    bytes,
  })
}

///|
/// Prepare a payload write at the next sequence number without mutating state.
pub fn ReliableDataWriterState::prepare_write(
  self : ReliableDataWriterState,
  serialized_payload : Bytes,
  related_sample_identity? : SampleIdentity,
) -> Result[ReliablePreparedWrite, @errors.RosError] {
  self.prepare_write_at(
    self.next_sequence_number,
    serialized_payload,
    related_sample_identity?,
  )
}

///|
/// Prepare a payload write at an explicit sequence number without mutating state.
pub fn ReliableDataWriterState::prepare_write_at(
  self : ReliableDataWriterState,
  sequence_number : Int64,
  serialized_payload : Bytes,
  related_sample_identity? : SampleIdentity,
) -> Result[ReliablePreparedWrite, @errors.RosError] {
  if sequence_number < 1L {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  let data = DataSubmessage::new(
    self.reader_id,
    self.writer_id,
    sequence_number,
    serialized_payload,
  )
  let data = match related_sample_identity {
    Some(identity) => data.with_related_sample_identity(identity)
    None => data
  }
  self.prepare_data_internal(data, None)
}

///|
/// Prepare an already constructed DATA submessage at the next sequence number.
/// The optional key replaces any previously retained sample with the same key.
pub fn ReliableDataWriterState::prepare_data(
  self : ReliableDataWriterState,
  data : DataSubmessage,
  key? : Guid,
) -> Result[ReliablePreparedWrite, @errors.RosError] {
  let key = match key {
    Some(value) => Some(value)
    None => None
  }
  self.prepare_data_internal(data, key)
}

///|
fn ReliableDataWriterState::compact_history(
  self : ReliableDataWriterState,
  keep : Int32,
) -> Unit {
  let history = self.history
  if keep >= history.length() {
    return
  }
  if keep == 0 {
    self.history = []
    return
  }
  history.truncate(keep)
  history.release_unused(placeholder=history[0])
}

///|
fn ReliableDataWriterState::evict_key(
  self : ReliableDataWriterState,
  key : Guid?,
) -> Unit {
  match key {
    Some(key) => {
      let history = self.history
      let len = history.length()
      let mut write = 0
      let mut removed_bytes = 0
      for read in 0..<len {
        let entry = history[read]
        let remove = match entry.key {
          Some(entry_key) => entry_key == key
          None => false
        }
        if remove {
          removed_bytes += entry.bytes
        } else {
          if write != read {
            history[write] = entry
          }
          write += 1
        }
      }
      if write < len {
        self.compact_history(write)
      }
      if removed_bytes > 0 {
        self.history_total_bytes -= removed_bytes
        self.keyed_history_bytes.remove(key)
      }
    }
    None => ()
  }
}

///|
/// Commit a previously prepared write: retain it in history and advance the
/// owned sequence number. Capacity failures leave history and sequence intact.
pub fn ReliableDataWriterState::commit_write(
  self : ReliableDataWriterState,
  prepared : ReliablePreparedWrite,
) -> Result[Unit, @errors.RosError] {
  if self.sequence_exhausted {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the reliable writer sequence number space is exhausted",
      ),
    )
  }
  let sequence_number = prepared.sequence_number()
  if sequence_number != self.next_sequence_number {
    return Err(
      @errors.RosError::protocol(
        "the prepared DATA sequence number does not match the writer state",
      ),
    )
  }
  let bytes = prepared.bytes
  let existing_key = prepared.key
  let (retained_count, retained_bytes) = self.history_usage_without_key(
    existing_key,
  )
  match self.history_policy {
    KeepAll =>
      if retained_count + 1 > self.max_history_samples ||
        retained_bytes + bytes > self.max_history_bytes {
        return Err(
          @errors.RosError::capacity_exceeded(
            "the reliable writer history limit is exceeded",
          ),
        )
      }
    KeepLast =>
      if bytes > self.max_history_bytes || self.max_history_samples <= 0 {
        return Err(
          @errors.RosError::capacity_exceeded(
            "the reliable writer history byte limit is exceeded",
          ),
        )
      }
  }
  self.evict_key(existing_key)
  if self.history_policy is KeepLast {
    let history = self.history
    let len = history.length()
    let mut remove_count = 0
    let mut removed_bytes = 0
    while remove_count < len &&
          (
            len - remove_count + 1 > self.max_history_samples ||
            self.history_total_bytes - removed_bytes + bytes >
            self.max_history_bytes
          ) {
      let entry = history[remove_count]
      removed_bytes += entry.bytes
      match entry.key {
        Some(entry_key) => self.keyed_history_bytes.remove(entry_key)
        None => ()
      }
      remove_count += 1
    }
    if remove_count > 0 {
      for index in remove_count..<len {
        history[index - remove_count] = history[index]
      }
      self.compact_history(len - remove_count)
      self.history_total_bytes -= removed_bytes
    }
  }
  self.history.push({
    data: prepared.data,
    fragmented: prepared.fragmented,
    fragment_size: prepared.fragment_size,
    fragment_count: prepared.fragment_count,
    key: prepared.key,
    bytes,
  })
  self.history_total_bytes += bytes
  match prepared.key {
    Some(key) => self.keyed_history_bytes.set(key, bytes)
    None => ()
  }
  self.max_committed_sequence = sequence_number
  if sequence_number == 0x7FFFFFFFFFFFFFFFL {
    self.sequence_exhausted = true
  } else {
    self.next_sequence_number = sequence_number + 1L
  }
  Ok(())
}

///|
fn ReliableDataWriterState::fragment_message_for_entry(
  self : ReliableDataWriterState,
  entry : ReliableWriterHistoryEntry,
  fragment_number : Int32,
) -> Result[Message, @errors.RosError] {
  let data = entry.data
  let payload = data.serialized_payload()
  let offset = (fragment_number - 1) * entry.fragment_size
  let length = (payload.length() - offset).min(entry.fragment_size)
  if fragment_number < 1 ||
    offset < 0 ||
    length <= 0 ||
    offset + length > payload.length() {
    return Err(
      @errors.RosError::protocol("invalid reliable writer fragment number"),
    )
  }
  let fragment = match
    DataFragSubmessage::new(
      data.reader_id(),
      data.writer_id(),
      data.writer_sequence_number(),
      fragment_number.reinterpret_as_uint(),
      1U.to_uint16(),
      entry.fragment_size.to_uint16(),
      payload.length().reinterpret_as_uint(),
      payload[offset:offset + length].to_owned(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let fragment = if (data.flags() & DATA_FLAG_KEY) != 0 {
    fragment.with_key_flag()
  } else {
    fragment
  }
  let fragment = if fragment_number == 1 && data.inline_qos().length() > 0 {
    fragment.with_inline_qos(data.inline_qos())
  } else {
    fragment
  }
  Ok(fragment.to_message(self.guid_prefix, self.vendor_id))
}

///|
fn ReliableDataWriterState::entry_messages(
  self : ReliableDataWriterState,
  entry : ReliableWriterHistoryEntry,
) -> Result[Array[Message], @errors.RosError] {
  let messages : Array[Message] = []
  if !entry.fragmented {
    messages.push(entry.data.to_message(self.guid_prefix, self.vendor_id))
    return Ok(messages)
  }
  for fragment_number in 1..<=entry.fragment_count {
    let message = match
      self.fragment_message_for_entry(entry, fragment_number) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    messages.push(message)
  }
  Ok(messages)
}

///|
/// Encode the DATA or DATA_FRAG messages for a prepared write without I/O.
pub fn ReliableDataWriterState::messages_for_prepared(
  self : ReliableDataWriterState,
  prepared : ReliablePreparedWrite,
) -> Result[Array[Message], @errors.RosError] {
  self.entry_messages({
    data: prepared.data,
    fragmented: prepared.fragmented,
    fragment_size: prepared.fragment_size,
    fragment_count: prepared.fragment_count,
    key: prepared.key,
    bytes: prepared.bytes,
  })
}

///|
/// Encode all retained history samples as DATA/DATA_FRAG messages.
pub fn ReliableDataWriterState::history_messages(
  self : ReliableDataWriterState,
) -> Result[Array[Message], @errors.RosError] {
  let messages : Array[Message] = []
  for entry in self.history {
    let entry_messages = match self.entry_messages(entry) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for message in entry_messages {
      messages.push(message)
    }
  }
  Ok(messages)
}

///|
fn ReliableDataWriterState::gap_for_missing_sequence(
  self : ReliableDataWriterState,
  sequence_number : Int64,
) -> Result[GapSubmessage, @errors.RosError] {
  let index = self.history_lower_bound(sequence_number)
  let mut start = if index > 0 {
    self.history[index - 1].data.writer_sequence_number() + 1L
  } else {
    1L
  }
  let greater_index = if index < self.history.length() &&
    self.history[index].data.writer_sequence_number() == sequence_number {
    index + 1
  } else {
    index
  }
  let mut end = if greater_index < self.history.length() {
    self.history[greater_index].data.writer_sequence_number()
  } else {
    self.next_sequence_number
  }
  if end < start {
    end = start
  }
  if end <= sequence_number {
    if sequence_number < 0x7FFFFFFFFFFFFFFFL {
      end = sequence_number + 1L
    } else if start <= sequence_number {
      end = sequence_number
    }
  }
  if start < 1L {
    start = 1L
  }
  if end < start {
    return Err(
      @errors.RosError::protocol(
        "cannot construct a GAP for the requested sequence range",
      ),
    )
  }
  GapSubmessage::new(self.reader_id, self.writer_id, start, end, 0U, [])
}

///|
/// Return heartbeat messages (GAPs for compacted intervals, HEARTBEAT, and
/// HEARTBEAT_FRAG) using the current heartbeat count without advancing it.
pub fn ReliableDataWriterState::heartbeat_messages(
  self : ReliableDataWriterState,
) -> Result[Array[Message], @errors.RosError] {
  let messages : Array[Message] = []
  if self.history.length() == 0 {
    return Ok(messages)
  }
  let first_sequence = self.history[0].data.writer_sequence_number()
  let last_sequence = self.history[self.history.length() - 1].data.writer_sequence_number()
  let mut previous = first_sequence
  for entry in self.history {
    let sequence = entry.data.writer_sequence_number()
    if sequence - previous > 1L {
      let gap = match
        GapSubmessage::new(
          self.reader_id,
          self.writer_id,
          previous + 1L,
          sequence,
          0U,
          [],
        ) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      messages.push(gap.to_message(self.guid_prefix, self.vendor_id))
    }
    previous = sequence
  }
  let heartbeat = match
    HeartbeatSubmessage::new(
      self.reader_id,
      self.writer_id,
      first_sequence,
      last_sequence,
      self.next_heartbeat_count,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  messages.push(heartbeat.to_message(self.guid_prefix, self.vendor_id))
  for entry in self.history {
    if !entry.fragmented {
      continue
    }
    let heartbeat_frag = match
      HeartbeatFragSubmessage::new(
        self.reader_id,
        self.writer_id,
        entry.data.writer_sequence_number(),
        entry.fragment_count.reinterpret_as_uint(),
        self.next_heartbeat_count,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    messages.push(heartbeat_frag.to_message(self.guid_prefix, self.vendor_id))
  }
  Ok(messages)
}

///|
/// Advance the HEARTBEAT count after heartbeat messages were accepted for send.
pub fn ReliableDataWriterState::commit_heartbeat(
  self : ReliableDataWriterState,
) -> Unit {
  self.next_heartbeat_count += 1U
}

///|
fn ReliableDataWriterState::ignored_control_plan(
  self : ReliableDataWriterState,
  kind : Int32,
) -> ReliableWriterControlPlan {
  {
    handled: false,
    kind,
    control_prefix: None,
    control_reader_id: self.reader_id,
    control_count: 0U,
    discard_before: None,
    messages: [],
  }
}

///|
priv enum ReliableControlPrefixResolution {
  Resolved(GuidPrefix?)
  Ignored
}

///|
/// Resolve and validate the remote reader prefix for a control message.
/// Unexpected sources resolve to `Ignored` and must not allocate control state.
fn ReliableDataWriterState::resolve_control_prefix(
  self : ReliableDataWriterState,
  message_prefix : GuidPrefix?,
) -> ReliableControlPrefixResolution {
  match self.expected_reader_prefix {
    Some(expected) =>
      match message_prefix {
        Some(prefix) if prefix != expected => Ignored
        _ => Resolved(Some(expected))
      }
    None =>
      if self.allow_multiple_reader_prefixes {
        Resolved(message_prefix)
      } else {
        match message_prefix {
          Some(prefix) =>
            match self.bound_reader_prefix {
              Some(bound) if bound != prefix => Ignored
              _ => Resolved(Some(prefix))
            }
          None => Resolved(self.bound_reader_prefix)
        }
      }
  }
}

///|
fn ReliableDataWriterState::validate_control_target(
  self : ReliableDataWriterState,
  reader_id : EntityId,
  writer_id : EntityId,
) -> Result[EntityId, @errors.RosError] {
  if writer_id != self.writer_id {
    return Err(
      @errors.RosError::protocol(
        "the control message targets a different RTPS writer",
      ),
    )
  }
  if reader_id == self.reader_id {
    return Ok(reader_id)
  }
  if self.allow_unknown_reader_id && reader_id == EntityId::unknown() {
    return Ok(self.reader_id)
  }
  Err(
    @errors.RosError::protocol(
      "the control message targets a different RTPS reader",
    ),
  )
}

///|
fn ReliableDataWriterState::find_control_index(
  self : ReliableDataWriterState,
  prefix : GuidPrefix?,
  reader_id : EntityId,
) -> Int32? {
  for index in 0..<self.controls.length() {
    let control = self.controls[index]
    let prefix_matches = control.prefix == prefix ||
      (
        !self.allow_multiple_reader_prefixes &&
        control.prefix is None &&
        prefix is Some(_)
      )
    if prefix_matches && control.reader_id == reader_id {
      return Some(index)
    }
  }
  None
}

///|
fn ReliableDataWriterState::control_count_is_new(
  self : ReliableDataWriterState,
  prefix : GuidPrefix?,
  reader_id : EntityId,
  is_acknack : Bool,
  count : UInt32,
) -> Bool {
  match self.find_control_index(prefix, reader_id) {
    Some(index) => {
      let control = self.controls[index]
      let previous = if is_acknack {
        control.acknack_count
      } else {
        control.nackfrag_count
      }
      reliable_control_count_is_new(previous, count)
    }
    None => true
  }
}

///|
fn ReliableDataWriterState::ensure_plan_capacity(
  self : ReliableDataWriterState,
  prefix : GuidPrefix?,
  reader_id : EntityId,
) -> Result[Unit, @errors.RosError] {
  match self.find_control_index(prefix, reader_id) {
    Some(_) => Ok(())
    None =>
      if self.controls.length() >= self.max_reader_controls {
        Err(
          @errors.RosError::capacity_exceeded(
            "the reliable writer reader control limit is reached",
          ),
        )
      } else {
        Ok(())
      }
  }
}

///|
/// Validate an ACKNACK, update no state, and build retransmission/GAP messages.
/// The caller sends the plan messages and then calls `commit_control_plan`;
/// keeping the plan uncommitted on send failure preserves retry semantics.
pub fn ReliableDataWriterState::plan_acknack(
  self : ReliableDataWriterState,
  message_prefix : GuidPrefix?,
  acknack : AckNackSubmessage,
  track_control~ : Bool = true,
) -> Result[ReliableWriterControlPlan, @errors.RosError] {
  let normalized_reader = match
    self.validate_control_target(acknack.reader_id(), acknack.writer_id()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let control_prefix = match self.resolve_control_prefix(message_prefix) {
    Resolved(value) => value
    Ignored => return Ok(self.ignored_control_plan(0))
  }
  let bitmap = acknack.bitmap()
  let num_bits = acknack.num_bits().reinterpret_as_int()
  let mut has_committed_request = false
  for offset in 0..<num_bits {
    if !bitmap_contains(bitmap, offset) {
      continue
    }
    if acknack.bitmap_base() > 0x7FFFFFFFFFFFFFFFL - offset.to_int64() {
      continue
    }
    let sequence = acknack.bitmap_base() + offset.to_int64()
    if sequence >= 1L && sequence <= self.max_committed_sequence {
      has_committed_request = true
      break
    }
  }
  if !self.track_empty_controls && !has_committed_request {
    return Ok(self.ignored_control_plan(0))
  }
  let discard_before = if acknack.bitmap_base() < 0L {
    None
  } else {
    Some(
      if acknack.bitmap_base() > self.next_sequence_number {
        self.next_sequence_number
      } else {
        acknack.bitmap_base()
      },
    )
  }
  if acknack.bitmap_base() > self.next_sequence_number {
    return Ok(self.ignored_control_plan(0))
  }
  if track_control {
    if !self.control_count_is_new(
        control_prefix,
        normalized_reader,
        true,
        acknack.count(),
      ) {
      return Ok(self.ignored_control_plan(0))
    }
    match self.ensure_plan_capacity(control_prefix, normalized_reader) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  let messages : Array[Message] = []
  for offset in 0..<num_bits {
    if !bitmap_contains(bitmap, offset) {
      continue
    }
    if acknack.bitmap_base() > 0x7FFFFFFFFFFFFFFFL - offset.to_int64() {
      continue
    }
    let sequence = acknack.bitmap_base() + offset.to_int64()
    if sequence < 1L {
      continue
    }
    let entry_index = self.history_index_of(sequence)
    match entry_index {
      Some(index) => {
        let entry_messages = match self.entry_messages(self.history[index]) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        for message in entry_messages {
          messages.push(message)
        }
      }
      None =>
        if sequence <= self.max_committed_sequence {
          let gap = match self.gap_for_missing_sequence(sequence) {
            Ok(value) => value
            Err(message) => return Err(message)
          }
          messages.push(gap.to_message(self.guid_prefix, self.vendor_id))
        }
    }
  }
  Ok({
    handled: true,
    kind: 0,
    control_prefix,
    control_reader_id: normalized_reader,
    control_count: acknack.count(),
    discard_before,
    messages,
  })
}

///|
/// Validate a NACK_FRAG, update no state, and build requested fragment/GAP
/// messages. Commit with `commit_control_plan` after a successful send.
pub fn ReliableDataWriterState::plan_nackfrag(
  self : ReliableDataWriterState,
  message_prefix : GuidPrefix?,
  nackfrag : NackFragSubmessage,
  track_control~ : Bool = true,
) -> Result[ReliableWriterControlPlan, @errors.RosError] {
  let normalized_reader = match
    self.validate_control_target(nackfrag.reader_id(), nackfrag.writer_id()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let control_prefix = match self.resolve_control_prefix(message_prefix) {
    Resolved(value) => value
    Ignored => return Ok(self.ignored_control_plan(1))
  }
  let bitmap = nackfrag.bitmap()
  let has_any_bit = bitmap.any(fn(word) { word != 0U })
  if !has_any_bit {
    if !self.track_empty_controls {
      return Ok(self.ignored_control_plan(1))
    }
  }
  let sequence = nackfrag.writer_sequence_number()
  let committed = sequence >= 1L && sequence <= self.max_committed_sequence
  if !committed && !self.track_empty_controls {
    return Ok(self.ignored_control_plan(1))
  }
  if track_control {
    if !self.control_count_is_new(
        control_prefix,
        normalized_reader,
        false,
        nackfrag.count(),
      ) {
      return Ok(self.ignored_control_plan(1))
    }
    match self.ensure_plan_capacity(control_prefix, normalized_reader) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  let messages : Array[Message] = []
  let entry_index = self.history_index_of(sequence)
  let mut found = false
  match entry_index {
    Some(index) => {
      found = true
      let entry = self.history[index]
      if entry.fragmented {
        let num_bits = nackfrag.num_bits().reinterpret_as_int()
        for offset in 0..<num_bits {
          if !bitmap_contains(bitmap, offset) {
            continue
          }
          let number = nackfrag.bitmap_base().to_uint64() + offset.to_uint64()
          if number < 1UL || number > entry.fragment_count.to_uint64() {
            continue
          }
          let message = match
            self.fragment_message_for_entry(entry, number.to_int()) {
            Ok(value) => value
            Err(message) => return Err(message)
          }
          messages.push(message)
        }
      }
    }
    None => ()
  }
  if !found && committed {
    let gap = match self.gap_for_missing_sequence(sequence) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    messages.push(gap.to_message(self.guid_prefix, self.vendor_id))
  }
  Ok({
    handled: true,
    kind: 1,
    control_prefix,
    control_reader_id: normalized_reader,
    control_count: nackfrag.count(),
    discard_before: None,
    messages,
  })
}

///|
/// Commit a control plan after its outgoing messages were sent (or after a
/// discovery sender enqueued its effects). Stale or ignored plans are no-ops.
pub fn ReliableDataWriterState::commit_control_plan(
  self : ReliableDataWriterState,
  plan : ReliableWriterControlPlan,
) -> Result[Unit, @errors.RosError] {
  if !plan.handled {
    return Ok(())
  }
  let prefix = match self.resolve_control_prefix(plan.control_prefix) {
    Resolved(value) => value
    Ignored => return Ok(())
  }
  if !self.control_count_is_new(
      prefix,
      plan.control_reader_id,
      plan.kind == 0,
      plan.control_count,
    ) {
    return Ok(())
  }
  if !self.allow_multiple_reader_prefixes && self.bound_reader_prefix is None {
    self.bound_reader_prefix = prefix
  }
  let index = match self.find_control_index(prefix, plan.control_reader_id) {
    Some(index) => {
      if !self.allow_multiple_reader_prefixes &&
        self.controls[index].prefix is None &&
        prefix is Some(_) {
        self.controls[index].prefix = prefix
      }
      index
    }
    None => {
      if self.controls.length() >= self.max_reader_controls {
        return Err(
          @errors.RosError::capacity_exceeded(
            "the reliable writer reader control limit is reached",
          ),
        )
      }
      self.controls.push({
        prefix,
        reader_id: plan.control_reader_id,
        acknack_count: None,
        nackfrag_count: None,
      })
      self.controls.length() - 1
    }
  }
  let control = self.controls[index]
  if plan.kind == 0 {
    control.acknack_count = Some(plan.control_count)
  } else {
    control.nackfrag_count = Some(plan.control_count)
  }
  match plan.discard_before {
    Some(discard_before) =>
      if self.discard_acknowledged_history {
        let history = self.history
        let len = history.length()
        let mut write = 0
        let mut removed_bytes = 0
        for read in 0..<len {
          let entry = history[read]
          if entry.data.writer_sequence_number() >= discard_before {
            if write != read {
              history[write] = entry
            }
            write += 1
          } else {
            removed_bytes += entry.bytes
            match entry.key {
              Some(key) => self.keyed_history_bytes.remove(key)
              None => ()
            }
          }
        }
        if write < len {
          self.compact_history(write)
        }
        self.history_total_bytes -= removed_bytes
      }
    None => ()
  }
  Ok(())
}

///|
/// Remove reliability control state associated with a remote participant.
pub fn ReliableDataWriterState::forget_reader_prefix(
  self : ReliableDataWriterState,
  prefix : GuidPrefix,
) -> Unit {
  self.controls = self.controls.filter(fn(control) {
    match control.prefix {
      Some(control_prefix) => control_prefix != prefix
      None => true
    }
  })
  match self.bound_reader_prefix {
    Some(bound) if bound == prefix => self.bound_reader_prefix = None
    _ => ()
  }
}
