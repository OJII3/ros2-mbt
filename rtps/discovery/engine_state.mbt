///|
priv struct DiscoveryEngineBookkeeping {
  policy : DiscoveryPolicy
  spdp : SpdpState
  sedp_readers : Array[DiscoveryRemoteDataReader]
  spdp_fragment_readers : Array[DiscoveryRemoteDataReader]
  spdp_writer_sequences : Array[DiscoverySpdpWriterSequence]
  heartbeat_deadline : Int64?
  current_time_ms : Int64
}

///|
fn DiscoveryEngineBookkeeping::new(
  spdp : SpdpState,
  policy : DiscoveryPolicy,
) -> DiscoveryEngineBookkeeping {
  {
    policy,
    spdp,
    sedp_readers: [],
    spdp_fragment_readers: [],
    spdp_writer_sequences: [],
    heartbeat_deadline: None,
    current_time_ms: 0L,
  }
}

///|
priv struct DiscoveryAdvanceResult {
  state : DiscoveryEngineBookkeeping
  events : Array[DiscoveryEvent]
  heartbeat_due : Bool
}

///|
priv struct DiscoveryEndpointSequence {
  endpoint_guid : @core.Guid
  sequence_number : Int64
}

///|
fn DiscoveryEngineBookkeeping::next_deadline(
  self : DiscoveryEngineBookkeeping,
) -> Int64? {
  let mut deadline = self.spdp.next_deadline()
  for readers in [self.sedp_readers, self.spdp_fragment_readers] {
    for remote in readers {
      if remote.expires_at is Some(expiry) {
        deadline = match deadline {
          Some(previous) => Some(previous.min(expiry))
          None => Some(expiry)
        }
      }
    }
  }
  match (deadline, self.heartbeat_deadline) {
    (Some(a), Some(b)) => Some(a.min(b))
    (Some(a), None) => Some(a)
    (None, deadline) => deadline
  }
}

///|
fn DiscoveryEngineBookkeeping::schedule_initial_heartbeat(
  self : DiscoveryEngineBookkeeping,
) -> DiscoveryEngineBookkeeping {
  match self.heartbeat_deadline {
    None => { ..self, heartbeat_deadline: Some(0L), }
    Some(_) => self
  }
}

///|
fn DiscoveryEngineBookkeeping::advance(
  self : DiscoveryEngineBookkeeping,
  now_ms : Int64,
) -> DiscoveryAdvanceResult {
  let expired = fn(remote : DiscoveryRemoteDataReader) {
    match remote.expires_at {
      Some(deadline) => now_ms >= deadline
      None => false
    }
  }
  let sedp_readers = self.sedp_readers.filter(fn(remote) { !expired(remote) })
  let spdp_fragment_readers = self.spdp_fragment_readers.filter(fn(remote) {
    !expired(remote)
  })
  let (spdp, expired_events) = self.spdp.expire(now_ms)
  let mut next = {
    ..self,
    spdp,
    sedp_readers,
    spdp_fragment_readers,
    current_time_ms: now_ms,
  }
  let events : Array[DiscoveryEvent] = []
  for event in expired_events {
    match event {
      Participant(participant) => events.push(Participant(participant))
      ParticipantRemoved(guid) => {
        next = next.forget_remote_participant(guid)
        events.push(ParticipantRemoved(guid))
      }
    }
  }
  let heartbeat_due = match next.heartbeat_deadline {
    Some(deadline) if now_ms >= deadline => {
      next = {
        ..next,
        heartbeat_deadline: Some(now_ms + next.policy.heartbeat_interval_ms),
      }
      true
    }
    _ => false
  }
  { state: next, events, heartbeat_due, }
}

///|
fn DiscoveryEngineBookkeeping::sedp_reader_index(
  self : DiscoveryEngineBookkeeping,
  writer_prefix : @core.GuidPrefix,
  writer_id : @core.EntityId,
) -> Result[(DiscoveryEngineBookkeeping, Int32), @errors.RosError] {
  let known_participant = self.spdp.has_participant_prefix(writer_prefix)
  for index in 0..<self.sedp_readers.length() {
    let reader = self.sedp_readers[index]
    if reader.writer_prefix == writer_prefix && reader.writer_id == writer_id {
      if known_participant && reader.expires_at is Some(_) {
        let readers = self.sedp_readers.copy()
        readers[index] = { ..reader, expires_at: None, }
        return Ok(({ ..self, sedp_readers: readers, }, index))
      }
      return Ok((self, index))
    }
  }
  let mut next = self
  if !next.can_add_discovery_reader() && known_participant {
    let retained : Array[DiscoveryRemoteDataReader] = []
    let mut evicted = false
    for reader in next.sedp_readers {
      if !evicted && !next.spdp.has_participant_prefix(reader.writer_prefix) {
        evicted = true
        continue
      }
      retained.push(reader)
    }
    if evicted {
      next = { ..next, sedp_readers: retained, }
    }
  }
  if !next.can_add_discovery_reader() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "discovery receive writer limit reached",
      ),
    )
  }
  let kind = match SedpEndpointKind::from_builtin_writer_id(writer_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let expires_at = if known_participant {
    None
  } else {
    Some(next.current_time_ms + next.policy.unknown_writer_lifetime_ms)
  }
  let readers = next.sedp_readers.copy()
  let index = readers.length()
  readers.push({
    writer_prefix,
    writer_id,
    reader: @core.ReliableDataReader::new(kind.builtin_reader_id(), writer_id),
    endpoint_sequences: [],
    expires_at,
  })
  Ok(({ ..next, sedp_readers: readers, }, index))
}

///|
fn DiscoveryEngineBookkeeping::spdp_fragment_reader_index(
  self : DiscoveryEngineBookkeeping,
  writer_prefix : @core.GuidPrefix,
  now_ms : Int64,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
) -> Result[(DiscoveryEngineBookkeeping, Int32), @errors.RosError] {
  for index in 0..<self.spdp_fragment_readers.length() {
    if self.spdp_fragment_readers[index].writer_prefix == writer_prefix {
      return Ok((self, index))
    }
  }
  if !self.can_add_discovery_reader() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "discovery receive writer limit reached",
      ),
    )
  }
  let readers = self.spdp_fragment_readers.copy()
  let index = readers.length()
  readers.push({
    writer_prefix,
    writer_id,
    reader: @core.ReliableDataReader::new(reader_id, writer_id),
    endpoint_sequences: [],
    expires_at: Some(now_ms + self.policy.spdp_fragment_lifetime_ms),
  })
  Ok(({ ..self, spdp_fragment_readers: readers, }, index))
}

///|
fn DiscoveryEngineBookkeeping::forget_remote_participant_reliability(
  self : DiscoveryEngineBookkeeping,
  participant_prefix : @core.GuidPrefix,
) -> DiscoveryEngineBookkeeping {
  {
    ..self,
    sedp_readers: self.sedp_readers.filter(fn(reader) {
      reader.writer_prefix != participant_prefix
    }),
    spdp_fragment_readers: self.spdp_fragment_readers.filter(fn(reader) {
      reader.writer_prefix != participant_prefix
    }),
  }
}

///|
fn DiscoveryEngineBookkeeping::mark_sedp_reader_known(
  self : DiscoveryEngineBookkeeping,
  writer_prefix : @core.GuidPrefix,
) -> DiscoveryEngineBookkeeping {
  let readers : Array[DiscoveryRemoteDataReader] = []
  let mut changed = false
  for reader in self.sedp_readers {
    if reader.writer_prefix == writer_prefix && reader.expires_at is Some(_) {
      readers.push({ ..reader, expires_at: None, })
      changed = true
    } else {
      readers.push(reader)
    }
  }
  if changed {
    { ..self, sedp_readers: readers, }
  } else {
    self
  }
}

///|
fn classify_spdp_writer_sequence(
  previous : Int64?,
  sequence_number : Int64,
) -> DiscoverySpdpAnnouncement {
  match previous {
    None => New
    Some(previous) =>
      if sequence_number == previous {
        Retransmitted
      } else if sequence_number < previous {
        Restarted
      } else {
        New
      }
  }
}

///|
fn DiscoverySpdpAnnouncement::replays_sedp(
  self : DiscoverySpdpAnnouncement,
) -> Bool {
  match self {
    New => false
    Retransmitted | Restarted => true
  }
}

///|
fn DiscoveryEngineBookkeeping::record_spdp_writer_sequence(
  self : DiscoveryEngineBookkeeping,
  writer_prefix : @core.GuidPrefix,
  sequence_number : Int64,
) -> (DiscoveryEngineBookkeeping, DiscoverySpdpAnnouncement) {
  for index in 0..<self.spdp_writer_sequences.length() {
    let entry = self.spdp_writer_sequences[index]
    if entry.writer_prefix == writer_prefix {
      let announcement = classify_spdp_writer_sequence(
        Some(entry.sequence_number),
        sequence_number,
      )
      if announcement is (New | Restarted) {
        let sequences = self.spdp_writer_sequences.copy()
        sequences[index] = { ..entry, sequence_number, }
        return ({ ..self, spdp_writer_sequences: sequences, }, announcement)
      }
      return (self, announcement)
    }
  }
  let sequences = self.spdp_writer_sequences.copy()
  if sequences.length() >= self.policy.max_spdp_writer_sequences {
    ignore(sequences.remove(0))
  }
  sequences.push({ writer_prefix, sequence_number, })
  ({ ..self, spdp_writer_sequences: sequences, }, New)
}

///|
fn DiscoveryEngineBookkeeping::forget_remote_participant(
  self : DiscoveryEngineBookkeeping,
  participant_guid : @core.Guid,
) -> DiscoveryEngineBookkeeping {
  let next = self.forget_remote_participant_reliability(
    participant_guid.prefix(),
  )
  {
    ..next,
    spdp_writer_sequences: next.spdp_writer_sequences.filter(fn(entry) {
      entry.writer_prefix != participant_guid.prefix()
    }),
  }
}

///|
fn DiscoveryEngine::forget_remote_participant(
  self : DiscoveryEngine,
  participant_guid : @core.Guid,
) -> Unit {
  self.state = self.state.forget_remote_participant(participant_guid)
  self.sender.forget_remote_participant(participant_guid.prefix())
}

///|
fn DiscoveryEngine::acknowledgement_destination(
  self : DiscoveryEngine,
  prefix : @core.GuidPrefix,
  source : @core.Locator,
) -> @core.Locator {
  for participant in self.state.spdp.participants_for_read() {
    if participant.participant_guid().prefix() == prefix {
      for locator in participant.metatraffic_unicast_locators() {
        if locator.kind() == self.sender.destination.kind() {
          return locator
        }
      }
    }
  }
  source
}

///|
fn DiscoveryEndpointSequence::advance(
  self : DiscoveryEndpointSequence,
  sequence_number : Int64,
) -> (DiscoveryEndpointSequence, Bool) {
  if sequence_number <= self.sequence_number {
    (self, false)
  } else {
    ({ ..self, sequence_number, }, true)
  }
}

///|
fn DiscoveryEngine::record_sedp_data_checked(
  self : DiscoveryEngine,
  writer_prefix : @core.GuidPrefix,
  data : @core.DataSubmessage,
  fragment_complete : Bool,
) -> Result[Bool, @errors.RosError] {
  let (state, index) = match
    self.state.sedp_reader_index(writer_prefix, data.writer_id()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.state = state
  let reader = self.state.sedp_readers[index].reader
  if fragment_complete {
    return Ok(true)
  }
  if reader.has_received_sequence(data.writer_sequence_number()) {
    return Ok(false)
  }
  Ok(reader.accept_data(data) is Ok(Accepted))
}

///|
fn DiscoveryEngineBookkeeping::advance_endpoint_sequence(
  self : DiscoveryEngineBookkeeping,
  writer_prefix : @core.GuidPrefix,
  data : @core.DataSubmessage,
  endpoint_guid : @core.Guid,
) -> (DiscoveryEngineBookkeeping, Bool) {
  let (state, index) = match
    self.sedp_reader_index(writer_prefix, data.writer_id()) {
    Ok(value) => value
    Err(_) => return (self, false)
  }
  let reader = state.sedp_readers[index]
  let sequences = reader.endpoint_sequences
  for sequence_index in 0..<sequences.length() {
    let endpoint = sequences[sequence_index]
    if endpoint.endpoint_guid == endpoint_guid {
      let (updated, advanced) = endpoint.advance(data.writer_sequence_number())
      if !advanced {
        return (state, false)
      }
      let updated_sequences = sequences.copy()
      updated_sequences[sequence_index] = updated
      let readers = state.sedp_readers.copy()
      readers[index] = { ..reader, endpoint_sequences: updated_sequences, }
      return ({ ..state, sedp_readers: readers, }, true)
    }
  }
  let updated_sequences = sequences.copy()
  if updated_sequences.length() >= state.policy.max_endpoint_sequences {
    ignore(updated_sequences.remove(0))
  }
  updated_sequences.push({
    endpoint_guid,
    sequence_number: data.writer_sequence_number(),
  })
  let readers = state.sedp_readers.copy()
  readers[index] = { ..reader, endpoint_sequences: updated_sequences, }
  ({ ..state, sedp_readers: readers, }, true)
}
