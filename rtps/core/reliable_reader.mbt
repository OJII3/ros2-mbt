///|
/// Samples larger than this byte limit are dropped before allocation, so a
/// malformed or hostile fragment cannot reserve gigabytes of memory.
pub const RELIABLE_READER_MAX_FRAGMENTED_SAMPLE_SIZE : Int32 = 64 * 1024 * 1024

///|
pub const RELIABLE_READER_MAX_FRAGMENTED_SAMPLES : Int32 = 8

///|
pub const RELIABLE_READER_MAX_FRAGMENTED_BYTES : Int32 = 64 * 1024 * 1024

///|
pub const RELIABLE_READER_MAX_FRAGMENTS_PER_SAMPLE : Int32 = 65536

///|
/// Best-effort reassembly serves SPDP discovery, which never retransmits:
/// incomplete samples are evicted oldest-first instead of being NACKed, so the
/// budget is deliberately tighter than the reliable limits above, and a single
/// sample may not exceed the whole budget. The discovery engine caps samples
/// far below this.
pub const BEST_EFFORT_READER_MAX_FRAGMENTED_SAMPLES : Int32 = 4

///|
pub const BEST_EFFORT_READER_MAX_FRAGMENTED_BYTES : Int32 = 16 * 1024 * 1024

///|
/// Number of recently received sequence numbers retained above the current
/// highest sequence for duplicate detection (the RTPS ACKNACK window width).
pub const RELIABLE_READER_RECEIVED_SEQUENCE_WINDOW : Int32 = @spec.RTPS_MAX_BITMAP_BITS

///|
pub const RELIABLE_READER_MAX_GAP_RANGES : Int32 = @spec.RTPS_MAX_BITMAP_BITS

///|
const RELIABLE_READER_MAX_RETIRED_RECEIVED_RANGES : Int32 = @spec.RTPS_MAX_BITMAP_BITS

///|
#derive(Eq, Debug)
pub(all) enum ReliableDataAcceptance {
  Accepted
  Duplicate
}

///|
pub struct ReliableFragmentedSample {
  priv reader_id : EntityId
  priv writer_id : EntityId
  priv sequence_number : Int64
  priv data_flags : Byte
  priv fragment_size : Int32
  priv sample_size : Int32
  priv mut inline_qos : Bytes
  priv payload : FixedArray[Byte]
  priv received : Array[Bool]
  priv mut received_count : Int32
}

///|
fn reliable_fragmented_sample_new(
  fragment : DataFragSubmessage,
) -> Result[ReliableFragmentedSample, @errors.RosError] {
  let sample_size = fragment.sample_size().reinterpret_as_int()
  let fragment_size = fragment.fragment_size().to_int()
  let total_fragments = (sample_size + fragment_size - 1) / fragment_size
  Ok({
    reader_id: fragment.reader_id(),
    writer_id: fragment.writer_id(),
    sequence_number: fragment.writer_sequence_number(),
    data_flags: if (fragment.flags() & DATA_FRAG_FLAG_KEY) != 0 {
      DATA_FLAG_KEY
    } else {
      DATA_FLAG_DATA
    },
    fragment_size,
    sample_size,
    inline_qos: fragment.inline_qos(),
    payload: FixedArray::make(sample_size, 0),
    received: Array::make(total_fragments, false),
    received_count: 0,
  })
}

///|
fn ReliableFragmentedSample::accept_fragment(
  self : ReliableFragmentedSample,
  fragment : DataFragSubmessage,
) -> Result[Unit, @errors.RosError] {
  if fragment.fragment_size().to_int() != self.fragment_size ||
    fragment.sample_size().reinterpret_as_int() != self.sample_size ||
    ((fragment.flags() & DATA_FRAG_FLAG_KEY) != 0) !=
    ((self.data_flags & DATA_FLAG_KEY) != 0) {
    return Err(
      @errors.RosError::protocol(
        "RTPS DATA_FRAG metadata changed within one sample",
      ),
    )
  }
  let starting = fragment.fragment_starting_number().reinterpret_as_int()
  let count = fragment.fragments_in_submessage().to_int()
  let last = starting + count - 1
  let total = self.received.length()
  let payload = fragment.serialized_payload()
  let payload_offset = (starting - 1) * self.fragment_size
  let max_payload_length = self.fragment_size * count
  if starting < 1 ||
    last > total ||
    payload.length() == 0 ||
    payload.length() > max_payload_length ||
    payload_offset + payload.length() > self.sample_size {
    return Err(
      @errors.RosError::protocol(
        "RTPS DATA_FRAG payload has an invalid fragment range",
      ),
    )
  }
  if payload.length() < max_payload_length &&
    (last != total || payload.length() != self.sample_size - payload_offset) {
    return Err(
      @errors.RosError::protocol("only the final RTPS DATA_FRAG may be short"),
    )
  }
  if self.inline_qos.length() == 0 && fragment.inline_qos().length() > 0 {
    self.inline_qos = fragment.inline_qos()
  }
  self.payload.blit_from_bytes(payload_offset, payload, 0, payload.length())
  for offset in 0..<count {
    let index = starting - 1 + offset
    if !self.received[index] {
      self.received[index] = true
      self.received_count += 1
    }
  }
  Ok(())
}

///|
fn ReliableFragmentedSample::is_complete(
  self : ReliableFragmentedSample,
) -> Bool {
  self.received_count == self.received.length()
}

///|
fn ReliableFragmentedSample::to_data(
  self : ReliableFragmentedSample,
) -> DataSubmessage {
  let data = DataSubmessage::new(
    self.reader_id,
    self.writer_id,
    self.sequence_number,
    Bytes::from_array(self.payload.exact_view()),
  )
  let data = if (self.data_flags & DATA_FLAG_KEY) != 0 {
    data.with_key(data.serialized_payload())
  } else {
    data
  }
  if self.inline_qos.length() == 0 {
    data
  } else {
    data.with_inline_qos(self.inline_qos)
  }
}

///|
/// Control messages a reliable reader has prepared, together with the state
/// changes that `ReliableDataReader::commit_control_plan` installs.
///
/// Planning leaves the reader unchanged, so a caller that fails to send the
/// planned messages can drop the plan and plan the same response again.
pub struct ReliableReaderControlPlan {
  priv acknacks : Array[AckNackSubmessage]
  priv nackfrags : Array[NackFragSubmessage]
  priv next_acknack_count : UInt32?
  priv next_nackfrag_count : UInt32?
  priv acknowledged_through : Int64?
}

///|
/// Planned ACKNACK messages in send order.
pub fn ReliableReaderControlPlan::acknacks(
  self : ReliableReaderControlPlan,
) -> Array[AckNackSubmessage] {
  self.acknacks.copy()
}

///|
/// Planned NACK_FRAG messages in send order.
pub fn ReliableReaderControlPlan::nackfrags(
  self : ReliableReaderControlPlan,
) -> Array[NackFragSubmessage] {
  self.nackfrags.copy()
}

///|
/// Whether the plan has no message to send, so committing it changes nothing.
pub fn ReliableReaderControlPlan::is_empty(
  self : ReliableReaderControlPlan,
) -> Bool {
  self.acknacks.length() == 0 && self.nackfrags.length() == 0
}

///|
fn empty_reliable_reader_control_plan() -> ReliableReaderControlPlan {
  {
    acknacks: [],
    nackfrags: [],
    next_acknack_count: None,
    next_nackfrag_count: None,
    acknowledged_through: None,
  }
}

///|
fn reliable_reader_acknack_plan(
  acknack : AckNackSubmessage,
  count : UInt32,
  acknowledged_through : Int64,
) -> ReliableReaderControlPlan {
  {
    acknacks: [acknack],
    nackfrags: [],
    next_acknack_count: Some(count + 1U),
    next_nackfrag_count: None,
    acknowledged_through: Some(acknowledged_through),
  }
}

///|
pub struct ReliableDataReader {
  priv reader_id : EntityId
  priv writer_id : EntityId
  priv mut next_acknack_count : UInt32
  priv mut next_nackfrag_count : UInt32
  priv samples : Array[Int64]
  priv mut sample_head : Int32
  priv retired_received : Array[(Int64, Int64)]
  priv mut gaps : Array[GapSubmessage]
  priv mut fragments : Array[ReliableFragmentedSample]
  priv mut fragment_payload_bytes : Int32
  priv abandoned_fragments : Array[Int64]
  priv mut acknowledged_through : Int64
  priv mut max_received_sequence : Int64
  priv mut accepted_sample_count : Int32
}

///|
pub fn ReliableDataReader::new(
  reader_id : EntityId,
  writer_id : EntityId,
) -> ReliableDataReader {
  {
    reader_id,
    writer_id,
    next_acknack_count: 1U,
    next_nackfrag_count: 1U,
    samples: [],
    sample_head: 0,
    retired_received: [],
    gaps: [],
    fragments: [],
    fragment_payload_bytes: 0,
    abandoned_fragments: [],
    acknowledged_through: 0L,
    max_received_sequence: 0L,
    accepted_sample_count: 0,
  }
}

///|
pub fn ReliableDataReader::reader_id(self : ReliableDataReader) -> EntityId {
  self.reader_id
}

///|
pub fn ReliableDataReader::writer_id(self : ReliableDataReader) -> EntityId {
  self.writer_id
}

///|
pub fn ReliableDataReader::next_acknack_count(
  self : ReliableDataReader,
) -> UInt32 {
  self.next_acknack_count
}

///|
pub fn ReliableDataReader::next_nackfrag_count(
  self : ReliableDataReader,
) -> UInt32 {
  self.next_nackfrag_count
}

///|
pub fn ReliableDataReader::sample_count(self : ReliableDataReader) -> Int32 {
  self.accepted_sample_count
}

///|
pub fn ReliableDataReader::retained_sample_count(
  self : ReliableDataReader,
) -> Int32 {
  self.samples.length() - self.sample_head
}

///|
pub fn ReliableDataReader::retained_gap_count(
  self : ReliableDataReader,
) -> Int32 {
  self.gaps.length()
}

///|
/// Return the highest sequence number cumulatively acknowledged or pruned.
pub fn ReliableDataReader::acknowledged_through(
  self : ReliableDataReader,
) -> Int64 {
  self.acknowledged_through
}

///|
pub fn ReliableDataReader::incomplete_fragment_sequences(
  self : ReliableDataReader,
) -> Array[Int64] {
  self.fragments.map(fn(sample) { sample.sequence_number })
}

///|
fn ReliableDataReader::received_window_start(
  self : ReliableDataReader,
) -> Int64 {
  if self.max_received_sequence >
    RELIABLE_READER_RECEIVED_SEQUENCE_WINDOW.to_int64() {
    self.max_received_sequence -
    RELIABLE_READER_RECEIVED_SEQUENCE_WINDOW.to_int64() +
    1L
  } else {
    1L
  }
}

///|
fn reliable_reader_retired_received_contains(
  ranges : Array[(Int64, Int64)],
  sequence_number : Int64,
) -> Bool {
  for range in ranges {
    let (start, end) = range
    if start > sequence_number {
      return false
    }
    if sequence_number <= end {
      return true
    }
  }
  false
}

///|
fn ReliableDataReader::retire_received_range(
  self : ReliableDataReader,
  start : Int64,
  end : Int64,
) -> Unit {
  if end < start {
    return
  }
  let ranges = self.retired_received
  let len = ranges.length()
  let mut merge_start_index = 0
  while merge_start_index < len && ranges[merge_start_index].1 < start - 1L {
    merge_start_index += 1
  }
  let mut merged_start = start
  let mut merged_end = end
  let mut merge_end_index = merge_start_index
  while merge_end_index < len {
    let (range_start, range_end) = ranges[merge_end_index]
    if range_start > merged_end && range_start - merged_end > 1L {
      break
    }
    if range_start < merged_start {
      merged_start = range_start
    }
    if range_end > merged_end {
      merged_end = range_end
    }
    merge_end_index += 1
  }
  if merge_end_index == merge_start_index {
    ranges.insert(merge_start_index, (merged_start, merged_end))
  } else {
    ranges[merge_start_index] = (merged_start, merged_end)
    let remove_count = merge_end_index - merge_start_index - 1
    if remove_count > 0 {
      for index in merge_end_index..<len {
        ranges[index - remove_count] = ranges[index]
      }
      ranges.truncate(len - remove_count)
    }
  }
  let max_ranges = RELIABLE_READER_MAX_RETIRED_RECEIVED_RANGES
  let current_len = ranges.length()
  if current_len > max_ranges {
    let excess = current_len - max_ranges
    for index in excess..<current_len {
      ranges[index - excess] = ranges[index]
    }
    ranges.truncate(max_ranges)
  }
}

///|
/// Check received, irrelevant, or cumulatively acknowledged sequence state.
pub fn ReliableDataReader::has_received_sequence(
  self : ReliableDataReader,
  sequence_number : Int64,
) -> Bool {
  if sequence_number <= self.acknowledged_through {
    return true
  }
  if reliable_reader_has_sequence(
      self.samples,
      self.sample_head,
      sequence_number,
    ) ||
    reliable_reader_gap_contains_sequence(self.gaps, sequence_number) ||
    reliable_reader_retired_received_contains(
      self.retired_received,
      sequence_number,
    ) {
    return true
  }
  false
}

///|
fn ReliableDataReader::compact_fragments(
  self : ReliableDataReader,
  keep : Int32,
) -> Unit {
  let fragments = self.fragments
  if keep >= fragments.length() {
    return
  }
  if keep == 0 {
    self.fragments = []
    return
  }
  fragments.truncate(keep)
  fragments.release_unused(placeholder=fragments[0])
}

///|
fn ReliableDataReader::remove_fragment_at(
  self : ReliableDataReader,
  index : Int32,
) -> ReliableFragmentedSample {
  let removed = self.fragments.remove(index)
  if self.fragments.length() == 0 {
    self.fragments = []
  } else {
    self.fragments.release_unused(placeholder=self.fragments[0])
  }
  removed
}

///|
fn ReliableDataReader::compact_gaps(
  self : ReliableDataReader,
  keep : Int32,
) -> Unit {
  let gaps = self.gaps
  if keep >= gaps.length() {
    return
  }
  if keep == 0 {
    self.gaps = []
    return
  }
  gaps.truncate(keep)
  gaps.release_unused(placeholder=gaps[0])
}

///|
fn ReliableDataReader::compact_samples(self : ReliableDataReader) -> Unit {
  let head = self.sample_head
  if head <= 0 {
    return
  }
  let samples = self.samples
  let len = samples.length()
  if head >= len {
    samples.clear()
    self.sample_head = 0
    return
  }
  let live = len - head
  for index in 0..<live {
    samples[index] = samples[head + index]
  }
  samples.truncate(live)
  self.sample_head = 0
}

///|
fn ReliableDataReader::remove_sample_prefix(
  self : ReliableDataReader,
  count : Int32,
) -> Unit {
  if count <= 0 {
    return
  }
  let samples = self.samples
  let head = self.sample_head
  let live = samples.length() - head
  if count >= live {
    samples.clear()
    self.sample_head = 0
    return
  }
  self.sample_head = head + count
  if self.sample_head >= RELIABLE_READER_RECEIVED_SEQUENCE_WINDOW {
    self.compact_samples()
  }
}

///|
fn reliable_reader_sample_lower_bound(
  samples : Array[Int64],
  head : Int32,
  target : Int64,
) -> Int32 {
  let mut low = head
  let mut high = samples.length()
  while low < high {
    let middle = low + (high - low) / 2
    if samples[middle] < target {
      low = middle + 1
    } else {
      high = middle
    }
  }
  low
}

///|
fn reliable_reader_sample_upper_bound(
  samples : Array[Int64],
  head : Int32,
  target : Int64,
) -> Int32 {
  let mut low = head
  let mut high = samples.length()
  while low < high {
    let middle = low + (high - low) / 2
    if samples[middle] <= target {
      low = middle + 1
    } else {
      high = middle
    }
  }
  low
}

///|
fn ReliableDataReader::advance_acknowledged_through(
  self : ReliableDataReader,
  sequence_number : Int64,
) -> Unit {
  if sequence_number <= self.acknowledged_through {
    return
  }
  self.acknowledged_through = sequence_number
  let samples = self.samples
  let head = self.sample_head
  if samples.length() > head && samples[head] <= sequence_number {
    let remove_count = reliable_reader_sample_upper_bound(
        samples, head, sequence_number,
      ) -
      head
    self.remove_sample_prefix(remove_count)
  }
  let fragments = self.fragments
  if fragments.length() > 0 {
    let len = fragments.length()
    let mut write = 0
    let mut removed_bytes = 0
    for read in 0..<len {
      let fragment = fragments[read]
      if fragment.sequence_number > sequence_number {
        if write != read {
          fragments[write] = fragment
        }
        write += 1
      } else {
        removed_bytes += fragment.sample_size
      }
    }
    if write < len {
      self.compact_fragments(write)
    }
    self.fragment_payload_bytes -= removed_bytes
  }
  let gaps = self.gaps
  if gaps.length() > 0 {
    let len = gaps.length()
    let mut write = 0
    for read in 0..<len {
      let gap = gaps[read]
      if !reliable_reader_gap_is_covered_through(gap, sequence_number) {
        if write != read {
          gaps[write] = gap
        }
        write += 1
      }
    }
    if write < len {
      self.compact_gaps(write)
    }
  }
  let abandoned = self.abandoned_fragments
  if abandoned.length() > 0 {
    let len = abandoned.length()
    let mut write = 0
    for read in 0..<len {
      let value = abandoned[read]
      if value > sequence_number {
        if write != read {
          abandoned[write] = value
        }
        write += 1
      }
    }
    if write < len {
      abandoned.truncate(write)
    }
  }
  let ranges = self.retired_received
  if ranges.length() > 0 {
    let len = ranges.length()
    let mut write = 0
    for read in 0..<len {
      let (start, end) = ranges[read]
      if end <= sequence_number {
        continue
      }
      let retained = if start <= sequence_number {
        (sequence_number + 1L, end)
      } else {
        (start, end)
      }
      if write != read {
        ranges[write] = retained
      }
      write += 1
    }
    if write < len {
      ranges.truncate(write)
    }
  }
}

///|
fn ReliableDataReader::record_received_sequence(
  self : ReliableDataReader,
  sequence_number : Int64,
) -> Unit {
  let samples = self.samples
  let head = self.sample_head
  let insert_index = reliable_reader_sample_lower_bound(
    samples, head, sequence_number,
  )
  samples.insert(insert_index, sequence_number)
  if sequence_number > self.max_received_sequence {
    self.max_received_sequence = sequence_number
  }
  let window_start = self.received_window_start()
  if window_start > 1L &&
    samples.length() > head &&
    samples[head] < window_start {
    let remove_end = reliable_reader_sample_lower_bound(
      samples, head, window_start,
    )
    let remove_count = remove_end - head
    if remove_count > 0 {
      for index in head..<remove_end {
        let retired = samples[index]
        self.retire_received_range(retired, retired)
      }
      self.remove_sample_prefix(remove_count)
    }
  }
  self.accepted_sample_count += 1
}

///|
pub fn ReliableDataReader::accept_data(
  self : ReliableDataReader,
  data : DataSubmessage,
) -> Result[ReliableDataAcceptance, @errors.RosError] {
  if data.reader_id() != self.reader_id &&
    data.reader_id() != EntityId::unknown() {
    return Err(
      @errors.RosError::protocol(
        "the DATA sample targets a different RTPS reader",
      ),
    )
  }
  if data.writer_id() != self.writer_id {
    return Err(
      @errors.RosError::protocol(
        "the DATA sample comes from a different RTPS writer",
      ),
    )
  }
  let sequence = data.writer_sequence_number()
  if !@spec.sequence_number_is_valid(sequence) {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  if sequence <= self.acknowledged_through ||
    reliable_reader_has_sequence(self.samples, self.sample_head, sequence) ||
    reliable_reader_gap_contains_sequence(self.gaps, sequence) ||
    reliable_reader_retired_received_contains(self.retired_received, sequence) {
    return Ok(Duplicate)
  }
  self.record_received_sequence(sequence)
  Ok(Accepted)
}

///|
pub fn ReliableDataReader::accept_gap(
  self : ReliableDataReader,
  gap : GapSubmessage,
) -> Result[Unit, @errors.RosError] {
  if gap.reader_id() != self.reader_id && gap.reader_id() != EntityId::unknown() {
    return Err(
      @errors.RosError::protocol("the GAP targets a different RTPS reader"),
    )
  }
  if gap.writer_id() != self.writer_id {
    return Err(
      @errors.RosError::protocol("the GAP comes from a different RTPS writer"),
    )
  }
  if reliable_reader_gap_is_covered_through(gap, self.acknowledged_through) {
    return Ok(())
  }
  self.gaps.push(gap)
  if self.gaps.length() > RELIABLE_READER_MAX_GAP_RANGES {
    ignore(self.gaps.remove(0))
    self.gaps.release_unused(placeholder=self.gaps[0])
  }
  let fragments = self.fragments
  if fragments.length() > 0 {
    let len = fragments.length()
    let mut write = 0
    let mut removed_bytes = 0
    for read in 0..<len {
      let fragment = fragments[read]
      if !gap.contains_sequence(fragment.sequence_number) {
        if write != read {
          fragments[write] = fragment
        }
        write += 1
      } else {
        removed_bytes += fragment.sample_size
      }
    }
    if write < len {
      self.compact_fragments(write)
    }
    self.fragment_payload_bytes -= removed_bytes
  }
  Ok(())
}

///|
fn ReliableDataReader::fragment_index_of(
  self : ReliableDataReader,
  sequence : Int64,
) -> Int32? {
  self.fragments.search_by(fn(sample) { sample.sequence_number == sequence })
}

///|
fn ReliableDataReader::accept_data_frag_at(
  self : ReliableDataReader,
  fragment : DataFragSubmessage,
  existing_index : Int32?,
) -> Result[DataSubmessage?, @errors.RosError] {
  let sample_size = fragment.sample_size().reinterpret_as_int()
  let fragment_size = fragment.fragment_size().to_int()
  let total_fragments = if fragment_size > 0 {
    (sample_size + fragment_size - 1) / fragment_size
  } else {
    0
  }
  if sample_size <= 0 ||
    sample_size > RELIABLE_READER_MAX_FRAGMENTED_SAMPLE_SIZE ||
    total_fragments > RELIABLE_READER_MAX_FRAGMENTS_PER_SAMPLE {
    return Ok(None)
  }
  let index = match existing_index {
    Some(value) => value
    None => {
      if self.fragments.length() >= RELIABLE_READER_MAX_FRAGMENTED_SAMPLES ||
        self.incomplete_fragment_payload_bytes() + sample_size >
        RELIABLE_READER_MAX_FRAGMENTED_BYTES {
        return Ok(None)
      }
      let sample = match reliable_fragmented_sample_new(fragment) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      self.fragments.push(sample)
      self.fragment_payload_bytes += sample_size
      self.fragments.length() - 1
    }
  }
  if self.fragments[index].accept_fragment(fragment) is Err(message) {
    return Err(message)
  }
  if !self.fragments[index].is_complete() {
    return Ok(None)
  }
  let sample = self.remove_fragment_at(index)
  self.fragment_payload_bytes -= sample.sample_size
  let data = sample.to_data()
  self.record_received_sequence(data.writer_sequence_number())
  Ok(Some(data))
}

///|
pub fn ReliableDataReader::accept_data_frag(
  self : ReliableDataReader,
  fragment : DataFragSubmessage,
) -> Result[DataSubmessage?, @errors.RosError] {
  if fragment.reader_id() != self.reader_id &&
    fragment.reader_id() != EntityId::unknown() {
    return Err(
      @errors.RosError::protocol(
        "the DATA_FRAG targets a different RTPS reader",
      ),
    )
  }
  if fragment.writer_id() != self.writer_id {
    return Err(
      @errors.RosError::protocol(
        "the DATA_FRAG comes from a different RTPS writer",
      ),
    )
  }
  let sequence = fragment.writer_sequence_number()
  if self.has_received_sequence(sequence) {
    return Ok(None)
  }
  self.accept_data_frag_at(fragment, self.fragment_index_of(sequence))
}

///|
/// Plan the NACK_FRAG responses to a HEARTBEAT_FRAG without changing reader
/// state. FragmentNumberSet has the same 256-bit limit as SequenceNumberSet,
/// so one NACK_FRAG is planned per 256-fragment window; a sample that is
/// already complete plans no message. Commit the plan with
/// `commit_control_plan` once its messages are sent.
pub fn ReliableDataReader::plan_nackfrags_for_heartbeat_frag(
  self : ReliableDataReader,
  heartbeat : HeartbeatFragSubmessage,
) -> Result[ReliableReaderControlPlan, @errors.RosError] {
  self.plan_nackfrags_for_heartbeat_frag_with_count(
    heartbeat,
    self.next_nackfrag_count,
    0,
  )
}

///|
/// `first_count` is the NACK_FRAG count of the first planned message and
/// `limit` bounds the number of planned messages; zero plans every window.
fn ReliableDataReader::plan_nackfrags_for_heartbeat_frag_with_count(
  self : ReliableDataReader,
  heartbeat : HeartbeatFragSubmessage,
  first_count : UInt32,
  limit : Int32,
) -> Result[ReliableReaderControlPlan, @errors.RosError] {
  if heartbeat.reader_id() != self.reader_id &&
    heartbeat.reader_id() != EntityId::unknown() {
    return Err(
      @errors.RosError::protocol(
        "the HEARTBEAT_FRAG targets a different RTPS reader",
      ),
    )
  }
  if heartbeat.writer_id() != self.writer_id {
    return Err(
      @errors.RosError::protocol(
        "the HEARTBEAT_FRAG comes from a different RTPS writer",
      ),
    )
  }
  if self.has_received_sequence(heartbeat.writer_sequence_number()) {
    return Ok(empty_reliable_reader_control_plan())
  }
  let mut fragmented_sample : ReliableFragmentedSample? = None
  for fragment in self.fragments {
    if fragment.sequence_number == heartbeat.writer_sequence_number() {
      fragmented_sample = Some(fragment)
      break
    }
  }
  let result : Array[NackFragSubmessage] = []
  let last_fragment = heartbeat.last_fragment_number()
  let mut bitmap_base = 1U
  let mut count = first_count
  while bitmap_base <= last_fragment {
    let remaining = last_fragment - bitmap_base + 1U
    let num_bits = @spec.nackfrag_window_bits(remaining)
    let word_count = (num_bits + 31) / 32
    let bitmap : Array[UInt32] = []
    for _ in 0..<word_count {
      bitmap.push(0U)
    }
    for offset in 0..<num_bits {
      let received = match fragmented_sample {
        Some(sample) =>
          if bitmap_base.to_uint64() <= sample.received.length().to_uint64() {
            let fragment_index = bitmap_base.reinterpret_as_int() - 1 + offset
            fragment_index < sample.received.length() &&
            sample.received[fragment_index]
          } else {
            false
          }
        None => false
      }
      if received {
        continue
      }
      let word_index = offset / 32
      let bit_index = offset % 32
      bitmap[word_index] = bitmap[word_index] | (0x80000000U >> bit_index)
    }
    let nackfrag = match
      NackFragSubmessage::new_owned(
        self.reader_id,
        self.writer_id,
        heartbeat.writer_sequence_number(),
        bitmap_base,
        num_bits.reinterpret_as_uint(),
        bitmap,
        count,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    result.push(nackfrag)
    count += 1U
    if (limit > 0 && result.length() >= limit) ||
      remaining <= @spec.RTPS_MAX_BITMAP_BITS_U32 {
      break
    }
    bitmap_base += @spec.RTPS_MAX_BITMAP_BITS_U32
  }
  Ok({
    acknacks: [],
    nackfrags: result,
    next_acknack_count: None,
    next_nackfrag_count: if result.length() > 0 {
      Some(count)
    } else {
      None
    },
    acknowledged_through: None,
  })
}

///|
/// Plan and immediately commit the NACK_FRAG responses to a HEARTBEAT_FRAG.
/// Readers whose send can fail should use `plan_nackfrags_for_heartbeat_frag`
/// and commit only after the send succeeds.
pub fn ReliableDataReader::nackfrags_for_heartbeat_frag(
  self : ReliableDataReader,
  heartbeat : HeartbeatFragSubmessage,
) -> Result[Array[NackFragSubmessage], @errors.RosError] {
  let plan = match self.plan_nackfrags_for_heartbeat_frag(heartbeat) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.commit_control_plan(plan)
  Ok(plan.nackfrags)
}

///|
/// Plan and commit the first NACK_FRAG window of a HEARTBEAT_FRAG, which is
/// the only response a single-message caller can send. The NACK_FRAG count
/// advances by exactly one.
pub fn ReliableDataReader::nackfrag_for_heartbeat_frag(
  self : ReliableDataReader,
  heartbeat : HeartbeatFragSubmessage,
) -> Result[NackFragSubmessage, @errors.RosError] {
  let plan = match
    self.plan_nackfrags_for_heartbeat_frag_with_count(
      heartbeat,
      self.next_nackfrag_count,
      1,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if plan.nackfrags.length() == 0 {
    return Err(
      @errors.RosError::protocol("the HEARTBEAT_FRAG fragment range is empty"),
    )
  }
  self.commit_control_plan(plan)
  Ok(plan.nackfrags[0])
}

///|
fn reliable_reader_has_sequence(
  samples : Array[Int64],
  head : Int32,
  sequence_number : Int64,
) -> Bool {
  let mut low = head
  let mut high = samples.length()
  while low < high {
    let middle = low + (high - low) / 2
    let value = samples[middle]
    if value == sequence_number {
      return true
    }
    if value < sequence_number {
      low = middle + 1
    } else {
      high = middle
    }
  }
  false
}

///|
fn reliable_reader_gap_is_covered_through(
  gap : GapSubmessage,
  acknowledged_through : Int64,
) -> Bool {
  let bitmap_base = gap.gap_list_base()
  let num_bits = gap.gap_list_num_bits().to_int64()
  if num_bits == 0L {
    return acknowledged_through >= bitmap_base - 1L
  }
  acknowledged_through >= bitmap_base &&
  acknowledged_through - bitmap_base >= num_bits - 1L
}

///|
fn reliable_reader_gap_contains_sequence(
  gaps : Array[GapSubmessage],
  sequence_number : Int64,
) -> Bool {
  gaps.any(fn(gap) { gap.contains_sequence(sequence_number) })
}

///|
/// Plan the ACKNACK response to a HEARTBEAT without changing reader state.
/// RTPS SequenceNumberSet carries at most 256 bits; later gaps are requested
/// after an ensuing HEARTBEAT advances the first missing sequence number.
/// A plan carries exactly one ACKNACK. Commit it with `commit_control_plan`
/// once the message is sent.
pub fn ReliableDataReader::plan_acknacks_for_heartbeat(
  self : ReliableDataReader,
  heartbeat : HeartbeatSubmessage,
) -> Result[ReliableReaderControlPlan, @errors.RosError] {
  self.plan_acknacks_for_heartbeat_with_count(
    heartbeat,
    self.next_acknack_count,
  )
}

///|
/// `count` is the ACKNACK count placed in the planned message.
fn ReliableDataReader::plan_acknacks_for_heartbeat_with_count(
  self : ReliableDataReader,
  heartbeat : HeartbeatSubmessage,
  count : UInt32,
) -> Result[ReliableReaderControlPlan, @errors.RosError] {
  let (acknack, acknowledged_through) = match
    self.acknack_response(heartbeat, count) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(reliable_reader_acknack_plan(acknack, count, acknowledged_through))
}

///|
/// Build the ACKNACK carrying `count` and the sequence bound it acknowledges
/// cumulatively.
fn ReliableDataReader::acknack_response(
  self : ReliableDataReader,
  heartbeat : HeartbeatSubmessage,
  count : UInt32,
) -> Result[(AckNackSubmessage, Int64), @errors.RosError] {
  if heartbeat.reader_id() != self.reader_id &&
    heartbeat.reader_id() != EntityId::unknown() {
    return Err(
      @errors.RosError::protocol(
        "the HEARTBEAT targets a different RTPS reader",
      ),
    )
  }
  if heartbeat.writer_id() != self.writer_id {
    return Err(
      @errors.RosError::protocol(
        "the HEARTBEAT comes from a different RTPS writer",
      ),
    )
  }
  let last_sequence_number = heartbeat.last_sequence_number()
  let mut first_missing : Int64? = None
  let mut sequence_number = heartbeat.first_sequence_number()
  while sequence_number <= last_sequence_number && first_missing is None {
    let mut covered_through = self.acknowledged_through
    for gap in self.gaps {
      if gap.gap_start() <= sequence_number &&
        sequence_number < gap.gap_list_base() {
        let end = gap.gap_list_base() - 1L
        if end > covered_through {
          covered_through = end
        }
      }
    }
    if covered_through >= sequence_number {
      if covered_through >= last_sequence_number {
        break
      }
      sequence_number = covered_through + 1L
    } else if !self.has_received_sequence(sequence_number) {
      first_missing = Some(sequence_number)
    } else if sequence_number < last_sequence_number {
      sequence_number += 1L
    } else {
      break
    }
  }
  let (bitmap_base, range) = match first_missing {
    Some(value) => {
      let remaining = last_sequence_number - value
      (
        value,
        if remaining >= (@spec.RTPS_MAX_BITMAP_BITS - 1).to_int64() {
          @spec.RTPS_MAX_BITMAP_BITS
        } else {
          remaining.to_int() + 1
        },
      )
    }
    None if last_sequence_number == @spec.RTPS_MAX_SEQUENCE_NUMBER =>
      (last_sequence_number, 1)
    None => (last_sequence_number + 1L, 0)
  }
  let word_count = (range + 31) / 32
  let bitmap : Array[UInt32] = []
  for _ in 0..<word_count {
    bitmap.push(0U)
  }
  for offset in 0..<range {
    let sequence_number = bitmap_base + offset.to_int64()
    if self.has_received_sequence(sequence_number) {
      continue
    }
    let word_index = offset / 32
    let bit_index = offset % 32
    bitmap[word_index] = bitmap[word_index] | (0x80000000U >> bit_index)
  }
  let acknack = match
    AckNackSubmessage::new_owned(
      self.reader_id,
      self.writer_id,
      bitmap_base,
      range.reinterpret_as_uint(),
      bitmap,
      count,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((acknack, bitmap_base - 1L))
}

///|
/// Plan and immediately commit the ACKNACK response to a HEARTBEAT.
/// Readers whose send can fail should use `plan_acknacks_for_heartbeat` and
/// commit only after the send succeeds.
pub fn ReliableDataReader::acknacks_for_heartbeat(
  self : ReliableDataReader,
  heartbeat : HeartbeatSubmessage,
) -> Result[Array[AckNackSubmessage], @errors.RosError] {
  let plan = match self.plan_acknacks_for_heartbeat(heartbeat) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.commit_control_plan(plan)
  Ok(plan.acknacks)
}

///|
/// Plan and commit the ACKNACK response to a HEARTBEAT. A HEARTBEAT always
/// yields exactly one ACKNACK.
pub fn ReliableDataReader::acknack_for_heartbeat(
  self : ReliableDataReader,
  heartbeat : HeartbeatSubmessage,
) -> Result[AckNackSubmessage, @errors.RosError] {
  let count = self.next_acknack_count
  let (acknack, acknowledged_through) = match
    self.acknack_response(heartbeat, count) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.commit_control_plan(
    reliable_reader_acknack_plan(acknack, count, acknowledged_through),
  )
  Ok(acknack)
}

///|
/// Apply the state changes of a planned control response: the ACKNACK and
/// NACK_FRAG counts, and the cumulatively acknowledged sequence bound.
/// Counts that are already installed or were overtaken by a newer plan are
/// ignored, so committing the same plan twice changes nothing.
pub fn ReliableDataReader::commit_control_plan(
  self : ReliableDataReader,
  plan : ReliableReaderControlPlan,
) -> Unit {
  match plan.next_acknack_count {
    Some(count) =>
      if reliable_control_count_is_new(Some(self.next_acknack_count), count) {
        self.next_acknack_count = count
      }
    None => ()
  }
  match plan.next_nackfrag_count {
    Some(count) =>
      if reliable_control_count_is_new(Some(self.next_nackfrag_count), count) {
        self.next_nackfrag_count = count
      }
    None => ()
  }
  match plan.acknowledged_through {
    Some(through) => self.advance_acknowledged_through(through)
    None => ()
  }
}

///|
pub fn ReliableDataReader::prune_best_effort_receive_state(
  self : ReliableDataReader,
  sequence : Int64,
) -> Unit {
  self.advance_acknowledged_through(sequence - 256L)
  let fragments = self.fragments
  if fragments.length() == 0 {
    return
  }
  let len = fragments.length()
  let mut write = 0
  let mut removed_bytes = 0
  for read in 0..<len {
    let sample = fragments[read]
    if !self.has_received_sequence(sample.sequence_number) {
      if write != read {
        fragments[write] = sample
      }
      write += 1
    } else {
      removed_bytes += sample.sample_size
    }
  }
  if write < len {
    self.compact_fragments(write)
  }
  self.fragment_payload_bytes -= removed_bytes
}

///|
fn ReliableDataReader::remember_abandoned_fragment(
  self : ReliableDataReader,
  sequence : Int64,
) -> Unit {
  if self.abandoned_fragments.length() >= 256 {
    ignore(self.abandoned_fragments.remove(0))
  }
  self.abandoned_fragments.push(sequence)
}

///|
pub fn ReliableDataReader::incomplete_fragment_payload_bytes(
  self : ReliableDataReader,
) -> Int32 {
  self.fragment_payload_bytes
}

///|
pub fn ReliableDataReader::accept_best_effort_fragment(
  self : ReliableDataReader,
  fragment : DataFragSubmessage,
) -> Result[DataSubmessage?, @errors.RosError] {
  let sequence = fragment.writer_sequence_number()
  if (
      fragment.reader_id() != self.reader_id &&
      fragment.reader_id() != EntityId::unknown()
    ) ||
    fragment.writer_id() != self.writer_id ||
    self.has_received_sequence(sequence) ||
    self.abandoned_fragments.contains(sequence) ||
    fragment.sample_size() >
    BEST_EFFORT_READER_MAX_FRAGMENTED_BYTES.reinterpret_as_uint() {
    return Ok(None)
  }
  let existing_index = self.fragment_index_of(sequence)
  if existing_index is None {
    let new_sample_size = fragment.sample_size().reinterpret_as_int()
    while true {
      let payload_bytes = self.fragment_payload_bytes + new_sample_size
      let mut oldest_index = 0
      for index in 1..<self.fragments.length() {
        if self.fragments[index].sequence_number <
          self.fragments[oldest_index].sequence_number {
          oldest_index = index
        }
      }
      if self.fragments.length() < BEST_EFFORT_READER_MAX_FRAGMENTED_SAMPLES &&
        payload_bytes <= BEST_EFFORT_READER_MAX_FRAGMENTED_BYTES {
        break
      }
      let oldest = self.fragments[oldest_index]
      if sequence <= oldest.sequence_number {
        return Ok(None)
      }
      self.remember_abandoned_fragment(oldest.sequence_number)
      let removed = self.remove_fragment_at(oldest_index)
      self.fragment_payload_bytes -= removed.sample_size
    }
  }
  match self.accept_data_frag_at(fragment, existing_index) {
    Ok(data) => {
      self.prune_best_effort_receive_state(sequence)
      Ok(data)
    }
    Err(message) => Err(message)
  }
}

///|
/// Incomplete payload bytes plus eight bytes per fragment-presence slot.
/// Allows callers to enforce an aggregate reassembly budget before allocation.
pub fn ReliableDataReader::fragment_receive_usage(
  self : ReliableDataReader,
) -> (Int32, Int32) {
  let mut slot_bytes = 0
  for sample in self.fragments {
    slot_bytes += sample.received.length() * 8
  }
  (self.fragments.length(), self.fragment_payload_bytes + slot_bytes)
}

///|
pub fn ReliableDataReader::has_incomplete_fragment(
  self : ReliableDataReader,
  sequence : Int64,
) -> Bool {
  self.fragments.any(fn(sample) { sample.sequence_number == sequence })
}
