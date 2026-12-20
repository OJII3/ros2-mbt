///|
/// Maximum sample size a reliable reader reassembles from DATA_FRAG.
///
/// Larger samples are dropped before allocation so a malformed or hostile
/// fragment cannot reserve gigabytes of memory.
pub const RELIABLE_READER_MAX_FRAGMENTED_SAMPLE_SIZE : Int32 = 64 * 1024 * 1024

///|
/// Maximum number of incomplete fragmented samples a reliable reader retains.
pub const RELIABLE_READER_MAX_FRAGMENTED_SAMPLES : Int32 = 8

///|
/// Maximum combined payload size of incomplete fragmented samples.
pub const RELIABLE_READER_MAX_FRAGMENTED_BYTES : Int32 = 64 * 1024 * 1024

///|
/// Maximum fragment-presence slots one sample may reserve.
pub const RELIABLE_READER_MAX_FRAGMENTS_PER_SAMPLE : Int32 = 65536

///|
/// Number of recently received sequence numbers retained above the current
/// highest sequence for duplicate detection (the RTPS ACKNACK window width).
pub const RELIABLE_READER_RECEIVED_SEQUENCE_WINDOW : Int32 = 256

///|
/// Maximum number of GAP ranges retained for relevance checks.
pub const RELIABLE_READER_MAX_GAP_RANGES : Int32 = 256

///|
/// Maximum number of retired received-sequence ranges retained after trimming
/// the duplicate window.
const RELIABLE_READER_MAX_RETIRED_RECEIVED_RANGES : Int32 = 256

///|
/// Outcome of accepting one DATA sample.
#derive(Eq, Debug)
pub(all) enum ReliableDataAcceptance {
  /// The sample is newly accepted and should be delivered.
  Accepted
  /// The sequence number was already received or declared irrelevant.
  Duplicate
}

///|
/// Minimal reliable RTPS reader state for ACKNACK generation.
///
/// UDP receive scheduling remains outside this type. The application feeds
/// decoded DATA samples to `accept_data` and a decoded HEARTBEAT to
/// `acknack_for_heartbeat`.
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
/// Reliable RTPS reader state for one remote writer.
pub struct ReliableDataReader {
  priv reader_id : EntityId
  priv writer_id : EntityId
  priv mut next_acknack_count : UInt32
  priv mut next_nackfrag_count : UInt32
  priv mut samples : Array[Int64]
  priv mut retired_received : Array[(Int64, Int64)]
  priv mut gaps : Array[GapSubmessage]
  priv mut fragments : Array[ReliableFragmentedSample]
  priv mut abandoned_fragments : Array[Int64]
  priv mut acknowledged_through : Int64
  priv mut max_received_sequence : Int64
  priv mut accepted_sample_count : Int32
}

///|
/// Create a reliable reader for one remote RTPS writer.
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
    retired_received: [],
    gaps: [],
    fragments: [],
    abandoned_fragments: [],
    acknowledged_through: 0L,
    max_received_sequence: 0L,
    accepted_sample_count: 0,
  }
}

///|
/// Return the local reader entity ID.
pub fn ReliableDataReader::reader_id(self : ReliableDataReader) -> EntityId {
  self.reader_id
}

///|
/// Return the remote writer entity ID.
pub fn ReliableDataReader::writer_id(self : ReliableDataReader) -> EntityId {
  self.writer_id
}

///|
/// Return the next ACKNACK count value.
pub fn ReliableDataReader::next_acknack_count(
  self : ReliableDataReader,
) -> UInt32 {
  self.next_acknack_count
}

///|
/// Return the next NACKFRAG count value.
pub fn ReliableDataReader::next_nackfrag_count(
  self : ReliableDataReader,
) -> UInt32 {
  self.next_nackfrag_count
}

///|
/// Return the number of DATA samples accepted so far.
pub fn ReliableDataReader::sample_count(self : ReliableDataReader) -> Int32 {
  self.accepted_sample_count
}

///|
/// Return the number of sequence numbers still retained for duplicate checks.
pub fn ReliableDataReader::retained_sample_count(
  self : ReliableDataReader,
) -> Int32 {
  self.samples.length()
}

///|
/// Return the number of gap ranges still retained.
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
/// Return sequence numbers of incomplete fragmented samples in retained order.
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
  ranges.any(fn(range) {
    let (start, end) = range
    start <= sequence_number && sequence_number <= end
  })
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
  let mut start = start
  let mut end = end
  let merged : Array[(Int64, Int64)] = []
  let mut inserted = false
  for range in self.retired_received {
    let (range_start, range_end) = range
    if range_end < start - 1L {
      merged.push((range_start, range_end))
    } else if end < range_start - 1L {
      if !inserted {
        merged.push((start, end))
        inserted = true
      }
      merged.push((range_start, range_end))
    } else {
      if range_start < start {
        start = range_start
      }
      if range_end > end {
        end = range_end
      }
    }
  }
  if !inserted {
    merged.push((start, end))
  }
  while merged.length() > RELIABLE_READER_MAX_RETIRED_RECEIVED_RANGES {
    ignore(merged.remove(0))
  }
  self.retired_received = merged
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
  if reliable_reader_has_sequence(self.samples, sequence_number) ||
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
fn ReliableDataReader::advance_acknowledged_through(
  self : ReliableDataReader,
  sequence_number : Int64,
) -> Unit {
  if sequence_number <= self.acknowledged_through {
    return
  }
  self.acknowledged_through = sequence_number
  let retained_samples : Array[Int64] = []
  for sample_sequence_number in self.samples {
    if sample_sequence_number > sequence_number {
      retained_samples.push(sample_sequence_number)
    }
  }
  self.samples = retained_samples
  let retained_fragments : Array[ReliableFragmentedSample] = []
  for fragment in self.fragments {
    if fragment.sequence_number > sequence_number {
      retained_fragments.push(fragment)
    }
  }
  self.fragments = retained_fragments
  let retained_gaps : Array[GapSubmessage] = []
  for gap in self.gaps {
    if !reliable_reader_gap_is_covered_through(gap, sequence_number) {
      retained_gaps.push(gap)
    }
  }
  self.gaps = retained_gaps
  let retained_abandoned : Array[Int64] = []
  for abandoned in self.abandoned_fragments {
    if abandoned > sequence_number {
      retained_abandoned.push(abandoned)
    }
  }
  self.abandoned_fragments = retained_abandoned
  let retained_retired : Array[(Int64, Int64)] = []
  for range in self.retired_received {
    let (start, end) = range
    if end <= sequence_number {
      continue
    }
    if start <= sequence_number {
      retained_retired.push((sequence_number + 1L, end))
    } else {
      retained_retired.push((start, end))
    }
  }
  self.retired_received = retained_retired
}

///|
fn ReliableDataReader::record_received_sequence(
  self : ReliableDataReader,
  sequence_number : Int64,
) -> Unit {
  self.samples.push(sequence_number)
  if sequence_number > self.max_received_sequence {
    self.max_received_sequence = sequence_number
  }
  let window_start = self.received_window_start()
  if window_start > 1L {
    let retained : Array[Int64] = []
    for sample_sequence_number in self.samples {
      if sample_sequence_number >= window_start {
        retained.push(sample_sequence_number)
      } else {
        self.retire_received_range(
          sample_sequence_number, sample_sequence_number,
        )
      }
    }
    self.samples = retained
  }
  self.accepted_sample_count += 1
}

///|
/// Accept a DATA sample addressed to this reader and writer.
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
    reliable_reader_has_sequence(self.samples, sequence) ||
    reliable_reader_gap_contains_sequence(self.gaps, sequence) ||
    reliable_reader_retired_received_contains(self.retired_received, sequence) {
    return Ok(Duplicate)
  }
  self.record_received_sequence(sequence)
  Ok(Accepted)
}

///|
/// Accept a GAP addressed to this reader and writer.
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
  }
  let retained_fragments : Array[ReliableFragmentedSample] = []
  for fragment in self.fragments {
    if !gap.contains_sequence(fragment.sequence_number) {
      retained_fragments.push(fragment)
    }
  }
  self.fragments = retained_fragments
  Ok(())
}

///|
/// Accept one DATA_FRAG and return a reassembled DATA when complete.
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
  if self.has_received_sequence(fragment.writer_sequence_number()) {
    return Ok(None)
  }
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
  let index = self.fragments.search_by(fn(sample) {
    sample.sequence_number == fragment.writer_sequence_number()
  })
  let index = match index {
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
      self.fragments.length() - 1
    }
  }
  if self.fragments[index].accept_fragment(fragment) is Err(message) {
    return Err(message)
  }
  if !self.fragments[index].is_complete() {
    return Ok(None)
  }
  let sample = self.fragments.remove(index)
  let data = sample.to_data()
  self.record_received_sequence(data.writer_sequence_number())
  Ok(Some(data))
}

///|
/// FragmentNumberSet has the same 256-bit limit as SequenceNumberSet.
pub fn ReliableDataReader::nackfrags_for_heartbeat_frag(
  self : ReliableDataReader,
  heartbeat : HeartbeatFragSubmessage,
) -> Result[Array[NackFragSubmessage], @errors.RosError] {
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
    return Ok([])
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
        self.next_nackfrag_count,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    result.push(nackfrag)
    self.next_nackfrag_count += 1U
    if remaining <= 256U {
      break
    }
    bitmap_base += 256U
  }
  Ok(result)
}

///|
/// Build one NACK_FRAG for the first window of a HEARTBEAT_FRAG range.
pub fn ReliableDataReader::nackfrag_for_heartbeat_frag(
  self : ReliableDataReader,
  heartbeat : HeartbeatFragSubmessage,
) -> Result[NackFragSubmessage, @errors.RosError] {
  let nackfrags = match self.nackfrags_for_heartbeat_frag(heartbeat) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if nackfrags.length() == 0 {
    return Err(
      @errors.RosError::protocol("the HEARTBEAT_FRAG fragment range is empty"),
    )
  }
  if nackfrags.length() > 1 {
    self.next_nackfrag_count -= (nackfrags.length() - 1).reinterpret_as_uint()
  }
  Ok(nackfrags[0])
}

///|
fn reliable_reader_has_sequence(
  samples : Array[Int64],
  sequence_number : Int64,
) -> Bool {
  samples.contains(sequence_number)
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
/// RTPS SequenceNumberSet carries at most 256 bits; later gaps are requested
/// after an ensuing HEARTBEAT advances the first missing sequence number.
pub fn ReliableDataReader::acknacks_for_heartbeat(
  self : ReliableDataReader,
  heartbeat : HeartbeatSubmessage,
) -> Result[Array[AckNackSubmessage], @errors.RosError] {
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
      (value, if remaining >= 255L { 256 } else { remaining.to_int() + 1 })
    }
    None if last_sequence_number == 0x7FFFFFFFFFFFFFFFL =>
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
      self.next_acknack_count,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.next_acknack_count += 1U
  self.advance_acknowledged_through(bitmap_base - 1L)
  Ok([acknack])
}

///|
/// Build one ACKNACK for the first window of a HEARTBEAT range.
pub fn ReliableDataReader::acknack_for_heartbeat(
  self : ReliableDataReader,
  heartbeat : HeartbeatSubmessage,
) -> Result[AckNackSubmessage, @errors.RosError] {
  let acknacks = match self.acknacks_for_heartbeat(heartbeat) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if acknacks.length() == 0 {
    return Err(
      @errors.RosError::protocol("the HEARTBEAT sequence range is empty"),
    )
  }
  Ok(acknacks[0])
}

///|
/// Best-effort sends no ACKNACK, so advance the shared reader state's cumulative
/// cutoff locally. Release an incomplete sample once DATA completes it as well.
pub fn ReliableDataReader::prune_best_effort_receive_state(
  self : ReliableDataReader,
  sequence : Int64,
) -> Unit {
  self.advance_acknowledged_through(sequence - 256L)
  let retained : Array[ReliableFragmentedSample] = []
  for sample in self.fragments {
    if !self.has_received_sequence(sample.sequence_number) {
      retained.push(sample)
    }
  }
  self.fragments = retained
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
/// Return the payload bytes reserved by incomplete fragmented samples.
pub fn ReliableDataReader::incomplete_fragment_payload_bytes(
  self : ReliableDataReader,
) -> Int32 {
  let mut bytes = 0
  for sample in self.fragments {
    bytes += sample.sample_size
  }
  bytes
}

///|
/// Reject oversized samples before allocating and evict the oldest incomplete
/// samples when the count or payload budget is exhausted.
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
    fragment.sample_size() > 16U * 1024U * 1024U {
    return Ok(None)
  }
  let mut already_pending = false
  for sample in self.fragments {
    if sample.sequence_number == sequence {
      already_pending = true
      break
    }
  }
  if !already_pending {
    while true {
      let mut payload_bytes = fragment.sample_size().reinterpret_as_int()
      let mut oldest_index = 0
      for index in 0..<self.fragments.length() {
        let sample = self.fragments[index]
        payload_bytes += sample.sample_size
        if sample.sequence_number < self.fragments[oldest_index].sequence_number {
          oldest_index = index
        }
      }
      if self.fragments.length() < 4 && payload_bytes <= 16 * 1024 * 1024 {
        break
      }
      let oldest = self.fragments[oldest_index]
      if sequence <= oldest.sequence_number {
        return Ok(None)
      }
      self.remember_abandoned_fragment(oldest.sequence_number)
      let retained : Array[ReliableFragmentedSample] = []
      for sample in self.fragments {
        if sample.sequence_number != oldest.sequence_number {
          retained.push(sample)
        }
      }
      self.fragments = retained
    }
  }
  match self.accept_data_frag(fragment) {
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
  let mut bytes = 0
  for sample in self.fragments {
    bytes += sample.sample_size + sample.received.length() * 8
  }
  (self.fragments.length(), bytes)
}

///|
/// Return whether a fragmented sample with `sequence` is still awaiting
/// missing fragments.
pub fn ReliableDataReader::has_incomplete_fragment(
  self : ReliableDataReader,
  sequence : Int64,
) -> Bool {
  self.fragments.any(fn(sample) { sample.sequence_number == sequence })
}
