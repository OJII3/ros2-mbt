///|
struct DiscoveryWriter {
  kind : SedpEndpointKind
  state : @core.ReliableDataWriterState
}

///|
/// I/O-free discovery transmission. Producing effects consumes sequence/count
/// values, independently of whether the caller succeeds in sending them.
/// SEDP history is transient-local: acknowledgements from one remote reader
/// never discard samples needed by other readers or late joiners.
pub struct DiscoverySender {
  priv policy : DiscoveryPolicy
  priv participant : SpdpParticipantData
  priv reader_id : @core.EntityId
  priv writer_id : @core.EntityId
  priv destination : @core.Locator
  priv mut next_sequence : Int64
  priv mut sequence_exhausted : Bool
  priv writers : Array[DiscoveryWriter]
}

///|
pub(all) struct DiscoveryEndpointConfig {
  participant : SpdpParticipantData
  reader_id : @core.EntityId
  writer_id : @core.EntityId
  destination : @core.Locator
  first_sequence_number : Int64
}

///|
pub fn DiscoverySender::new(
  config : DiscoveryEndpointConfig,
  policy~ : DiscoveryPolicy = DiscoveryPolicy::default(),
) -> Result[DiscoverySender, @errors.RosError] {
  if config.first_sequence_number < 1L {
    return Err(
      @errors.RosError::invalid_argument(
        "an SPDP sequence number must be positive",
      ),
    )
  }
  let publication = match
    DiscoveryWriter::new(Publication, config.participant, policy) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let subscription = match
    DiscoveryWriter::new(Subscription, config.participant, policy) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    policy,
    participant: config.participant.copy(),
    reader_id: config.reader_id,
    writer_id: config.writer_id,
    destination: config.destination,
    next_sequence: config.first_sequence_number,
    sequence_exhausted: false,
    writers: [publication, subscription],
  })
}

///|
/// Return the next SPDP sequence number without consuming it.
pub fn DiscoverySender::next_sequence_number(self : DiscoverySender) -> Int64 {
  self.next_sequence
}

///|
fn DiscoveryWriter::new(
  kind : SedpEndpointKind,
  participant : SpdpParticipantData,
  policy : DiscoveryPolicy,
) -> Result[DiscoveryWriter, @errors.RosError] {
  let base = @core.ReliableDataWriterStateConfig::new(
    participant.participant_guid().prefix(),
    participant.vendor_id(),
    kind.builtin_reader_id(),
    kind.builtin_writer_id(),
    1L,
  )
  let state = match
    @core.ReliableDataWriterState::new({
      ..base,
      fragment_size: policy.fragment_size,
      datagram_fit_overhead: policy.data_datagram_fit_overhead,
      history_policy: KeepAll,
      max_history_samples: policy.history_max_endpoints,
      max_history_bytes: policy.history_max_bytes,
      discard_acknowledged_history: false,
      allow_multiple_reader_prefixes: true,
      allow_unknown_reader_id: true,
      track_empty_controls: false,
      max_reader_controls: policy.max_reader_controls,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ kind, state, })
}

///|
fn DiscoverySender::existing_writer(
  self : DiscoverySender,
  kind : SedpEndpointKind,
) -> @core.ReliableDataWriterState? {
  for writer in self.writers {
    if writer.kind == kind {
      return Some(writer.state)
    }
  }
  None
}

///|
fn DiscoverySender::writer(
  self : DiscoverySender,
  kind : SedpEndpointKind,
) -> @core.ReliableDataWriterState {
  match kind {
    Publication => self.writers[0].state
    Subscription => self.writers[1].state
  }
}

///|
/// Return the next SEDP sequence number for `kind` without consuming it.
pub fn DiscoverySender::next_sedp_sequence_number(
  self : DiscoverySender,
  kind : SedpEndpointKind,
) -> Int64 {
  self.writer(kind).next_sequence_number()
}

///|
fn DiscoverySender::metatraffic_locators(
  self : DiscoverySender,
  participant : SpdpParticipantData,
) -> Array[@core.Locator] {
  let unicast = participant
    .metatraffic_unicast_locators()
    .filter(fn(locator) { locator.kind() == self.destination.kind() })
  if unicast.length() > 0 {
    unicast
  } else {
    participant
    .metatraffic_multicast_locators()
    .filter(fn(locator) { locator.kind() == self.destination.kind() })
  }
}

///|
fn DiscoverySender::data_outputs(
  self : DiscoverySender,
  messages : Array[@core.Message],
  remotes : Array[SpdpParticipantData],
) -> Array[DiscoveryOutput] {
  let outputs : Array[DiscoveryOutput] = []
  for remote in remotes {
    if remote.participant_guid() == self.participant.participant_guid() {
      continue
    }
    let locators = self.metatraffic_locators(remote)
    for destination in locators {
      for message in messages {
        outputs.push({
          message: message.with_destination_guid_prefix(
            remote.participant_guid().prefix(),
          ),
          destination,
        })
      }
    }
  }
  outputs
}

///|
/// Every call writes a new sample with a new sequence number.
pub fn DiscoverySender::announce_spdp(
  self : DiscoverySender,
  dispose : Bool,
) -> Result[Array[DiscoveryOutput], @errors.RosError] {
  if self.sequence_exhausted {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the SPDP sequence number space is exhausted",
      ),
    )
  }
  let data = if dispose {
    self.participant.to_dispose_data_submessage(
      self.reader_id,
      self.writer_id,
      self.next_sequence,
    )
  } else {
    self.participant.to_data_submessage(
      self.reader_id,
      self.writer_id,
      self.next_sequence,
    )
  }
  let messages : Array[@core.Message] = if data.to_payload_length() +
    self.policy.data_datagram_fit_overhead <=
    self.policy.fragment_size {
    [
      data.to_message(
        self.participant.participant_guid().prefix(),
        self.participant.vendor_id(),
      ),
    ]
  } else {
    let fragments = match data.fragment_data(self.policy.fragment_size) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    fragments.map(fn(fragment) {
      fragment.to_message(
        self.participant.participant_guid().prefix(),
        self.participant.vendor_id(),
      )
    })
  }
  if self.next_sequence == @rtps_contracts.RTPS_MAX_SEQUENCE_NUMBER {
    self.sequence_exhausted = true
  } else {
    self.next_sequence += 1L
  }
  let outputs : Array[DiscoveryOutput] = []
  for message in messages {
    outputs.push({ message, destination: self.destination, })
  }
  Ok(outputs)
}

///|
fn DiscoverySender::heartbeats_for_writer(
  self : DiscoverySender,
  writer : @core.ReliableDataWriterState,
  remotes : Array[SpdpParticipantData],
) -> Result[Array[DiscoveryOutput], @errors.RosError] {
  let messages = match writer.heartbeat_messages() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if messages.length() == 0 {
    return Ok([])
  }
  let outputs : Array[DiscoveryOutput] = []
  for remote in remotes {
    if remote.participant_guid() == self.participant.participant_guid() {
      continue
    }
    let destinations = self.metatraffic_locators(remote)
    for destination in destinations {
      for message in messages {
        outputs.push({
          message: message.with_destination_guid_prefix(
            remote.participant_guid().prefix(),
          ),
          destination,
        })
      }
    }
  }
  writer.commit_heartbeat()
  Ok(outputs)
}

///|
pub fn DiscoverySender::announce_sedp(
  self : DiscoverySender,
  endpoint : SedpEndpointData,
  remotes : Array[SpdpParticipantData],
  dispose : Bool,
) -> Result[Array[DiscoveryOutput], DiscoverySendFailure] {
  let kind = endpoint.kind()
  let writer = self.writer(kind)
  if writer.sequence_exhausted() {
    return Err({
      outputs: [],
      error: @errors.RosError::capacity_exceeded(
        "the SEDP sequence number space is exhausted",
      ),
    })
  }
  let sequence = writer.next_sequence_number()
  let data = if dispose {
    endpoint.to_dispose_data_submessage(
      kind.builtin_reader_id(),
      kind.builtin_writer_id(),
      sequence,
    )
  } else {
    match
      endpoint.to_data_submessage(
        kind.builtin_reader_id(),
        kind.builtin_writer_id(),
        sequence,
        vendor_id=self.participant.vendor_id(),
      ) {
      Ok(value) => value
      Err(message) => return Err({ outputs: [], error: message, })
    }
  }
  let prepared = match writer.prepare_data(data, key=endpoint.endpoint_guid()) {
    Ok(value) => value
    Err(message) => return Err({ outputs: [], error: message, })
  }
  let messages = match writer.messages_for_prepared(prepared) {
    Ok(value) => value
    Err(message) => return Err({ outputs: [], error: message, })
  }
  match writer.commit_write(prepared) {
    Ok(_) => ()
    Err(message) => return Err({ outputs: [], error: message, })
  }
  let outputs = self.data_outputs(messages, remotes)
  let heartbeats = match self.heartbeats_for_writer(writer, remotes) {
    Ok(value) => value
    Err(message) => return Err({ outputs, error: message, })
  }
  for heartbeat in heartbeats {
    outputs.push(heartbeat)
  }
  Ok(outputs)
}

///|
fn DiscoverySender::retransmit_acknack_internal(
  self : DiscoverySender,
  reader_prefix : @core.GuidPrefix,
  acknack : @core.AckNackSubmessage,
  source : @core.Locator,
  track_control : Bool,
) -> Result[Array[DiscoveryOutput], @errors.RosError] {
  let kind = match
    SedpEndpointKind::from_builtin_writer_id(acknack.writer_id()) {
    Ok(value) => value
    Err(_) => return Ok([])
  }
  if acknack.reader_id() != kind.builtin_reader_id() &&
    acknack.reader_id() != @core.EntityId::unknown() {
    return Ok([])
  }
  let writer = match self.existing_writer(kind) {
    Some(value) if value.history_length() > 0 => value
    _ => return Ok([])
  }
  let plan = match
    writer.plan_acknack(Some(reader_prefix), acknack, track_control~) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !plan.handled() {
    return Ok([])
  }
  let messages = plan.messages()
  if track_control {
    match writer.commit_control_plan(plan) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  let outputs : Array[DiscoveryOutput] = []
  for message in messages {
    outputs.push({
      message: message.with_destination_guid_prefix(reader_prefix),
      destination: source,
    })
  }
  Ok(outputs)
}

///|
/// Retransmit requested SEDP samples. Control counts are tracked only for
/// authenticated participants; unauthenticated requests still get data but
/// cannot allocate persistent per-reader control state.
pub fn DiscoverySender::retransmit_acknack(
  self : DiscoverySender,
  reader_prefix : @core.GuidPrefix,
  acknack : @core.AckNackSubmessage,
  source : @core.Locator,
) -> Result[Array[DiscoveryOutput], @errors.RosError] {
  self.retransmit_acknack_internal(reader_prefix, acknack, source, true)
}

///|
fn DiscoverySender::retransmit_acknack_from_peer(
  self : DiscoverySender,
  reader_prefix : @core.GuidPrefix,
  acknack : @core.AckNackSubmessage,
  source : @core.Locator,
  authenticated : Bool,
) -> Result[Array[DiscoveryOutput], @errors.RosError] {
  self.retransmit_acknack_internal(
    reader_prefix, acknack, source, authenticated,
  )
}

///|
fn DiscoverySender::retransmit_nackfrag_internal(
  self : DiscoverySender,
  reader_prefix : @core.GuidPrefix,
  nackfrag : @core.NackFragSubmessage,
  source : @core.Locator,
  track_control : Bool,
) -> Result[Array[DiscoveryOutput], @errors.RosError] {
  let kind = match
    SedpEndpointKind::from_builtin_writer_id(nackfrag.writer_id()) {
    Ok(value) => value
    Err(_) => return Ok([])
  }
  if nackfrag.reader_id() != kind.builtin_reader_id() &&
    nackfrag.reader_id() != @core.EntityId::unknown() {
    return Ok([])
  }
  let writer = match self.existing_writer(kind) {
    Some(value) if value.history_length() > 0 => value
    _ => return Ok([])
  }
  let plan = match
    writer.plan_nackfrag(Some(reader_prefix), nackfrag, track_control~) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !plan.handled() {
    return Ok([])
  }
  let messages = plan.messages()
  if track_control {
    match writer.commit_control_plan(plan) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  let outputs : Array[DiscoveryOutput] = []
  for message in messages {
    outputs.push({
      message: message.with_destination_guid_prefix(reader_prefix),
      destination: source,
    })
  }
  Ok(outputs)
}

///|
/// Retransmit requested SEDP fragments. Control counts are tracked only for
/// authenticated participants.
pub fn DiscoverySender::retransmit_nackfrag(
  self : DiscoverySender,
  reader_prefix : @core.GuidPrefix,
  nackfrag : @core.NackFragSubmessage,
  source : @core.Locator,
) -> Result[Array[DiscoveryOutput], @errors.RosError] {
  self.retransmit_nackfrag_internal(reader_prefix, nackfrag, source, true)
}

///|
fn DiscoverySender::retransmit_nackfrag_from_peer(
  self : DiscoverySender,
  reader_prefix : @core.GuidPrefix,
  nackfrag : @core.NackFragSubmessage,
  source : @core.Locator,
  authenticated : Bool,
) -> Result[Array[DiscoveryOutput], @errors.RosError] {
  self.retransmit_nackfrag_internal(
    reader_prefix, nackfrag, source, authenticated,
  )
}

///|
pub fn DiscoverySender::forget_remote_participant(
  self : DiscoverySender,
  prefix : @core.GuidPrefix,
) -> Unit {
  for writer in self.writers {
    writer.state.forget_reader_prefix(prefix)
  }
}

///|
pub fn sender_control_count(self : DiscoverySender) -> Int32 {
  self.writers.fold(init=0, fn(count, writer) {
    count + writer.state.reader_control_count()
  })
}

///|
pub fn sender_control_counts(
  self : DiscoverySender,
  prefix : @core.GuidPrefix,
  kind : SedpEndpointKind,
) -> (UInt32?, UInt32?)? {
  match self.existing_writer(kind) {
    Some(state) => state.reader_control_counts(Some(prefix))
    None => None
  }
}

///|
/// Re-advertise the complete retained range, including fragment counts, without
/// allocating a new sample sequence. Callers drive the periodic schedule.
pub fn DiscoverySender::heartbeats(
  self : DiscoverySender,
  remotes : Array[SpdpParticipantData],
) -> Result[Array[DiscoveryOutput], DiscoverySendFailure] {
  let outputs : Array[DiscoveryOutput] = []
  let mut first_error : @errors.RosError? = None
  for writer in self.writers {
    match self.heartbeats_for_writer(writer.state, remotes) {
      Ok(heartbeats) =>
        for heartbeat in heartbeats {
          outputs.push(heartbeat)
        }
      Err(message) =>
        match first_error {
          None => first_error = Some(message)
          Some(_) => ()
        }
    }
  }
  match first_error {
    Some(error) => Err({ outputs, error, })
    None => Ok(outputs)
  }
}

///|
/// Replay the latest sample for every endpoint without allocating sequences.
/// Acknowledging another peer never removes transient-local discovery history.
pub fn DiscoverySender::replay_sedp(
  self : DiscoverySender,
  remote : SpdpParticipantData,
) -> Result[Array[DiscoveryOutput], DiscoverySendFailure] {
  if remote.participant_guid() == self.participant.participant_guid() {
    return Ok([])
  }
  let destinations = self.metatraffic_locators(remote)
  if destinations.length() == 0 {
    return Err({
      outputs: [],
      error: @errors.RosError::not_found(
        "the remote participant has no supported metatraffic locators",
      ),
    })
  }
  let outputs : Array[DiscoveryOutput] = []
  let mut first_error : @errors.RosError? = None
  for writer in self.writers {
    match writer.state.history_messages() {
      Ok(messages) =>
        for destination in destinations {
          for message in messages {
            outputs.push({
              message: message.with_destination_guid_prefix(
                remote.participant_guid().prefix(),
              ),
              destination,
            })
          }
        }
      Err(message) =>
        match first_error {
          None => first_error = Some(message)
          Some(_) => ()
        }
    }
    match self.heartbeats_for_writer(writer.state, [remote]) {
      Ok(heartbeats) =>
        for heartbeat in heartbeats {
          outputs.push(heartbeat)
        }
      Err(message) =>
        match first_error {
          None => first_error = Some(message)
          Some(_) => ()
        }
    }
  }
  match first_error {
    Some(error) => Err({ outputs, error, })
    None => Ok(outputs)
  }
}
