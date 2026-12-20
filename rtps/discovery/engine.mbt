///|
/// The caller owns serialization, sockets, and errors.
pub(all) struct DiscoveryOutput {
  message : @core.Message
  destination : @core.Locator
}

///|
/// Discovery changes emitted independently of a transport.
pub(all) enum DiscoveryEvent {
  Participant(SpdpParticipantData)
  Publication(SedpEndpointData)
  Subscription(SedpEndpointData)
  EndpointRemoved(SedpEndpointKind, @core.Guid)
  ParticipantRemoved(@core.Guid)
}

///|
/// Expirations precede received events.
pub(all) struct DiscoveryEffects {
  outgoing : Array[DiscoveryOutput]
  events : Array[DiscoveryEvent]
}

///|
struct DiscoveryRemoteDataReader {
  writer_prefix : @core.GuidPrefix
  writer_id : @core.EntityId
  endpoint_sequences : Array[DiscoveryEndpointSequence]
  reader : @core.ReliableDataReader
  mut expires_at : Int64?
}

///|
struct DiscoverySpdpWriterSequence {
  writer_prefix : @core.GuidPrefix
  mut sequence_number : Int64
}

///|
priv enum DiscoverySpdpAnnouncement {
  New
  Retransmitted
  Restarted
}

///|
/// Callers supply nondecreasing milliseconds and decoded messages; no socket,
/// clock, or async task is retained here.
pub struct DiscoveryEngine {
  priv participant : SpdpParticipantData
  priv reader_id : @core.EntityId
  priv writer_id : @core.EntityId
  priv sender : DiscoverySender
  priv spdp : SpdpState
  priv mut heartbeat_deadline : Int64?
  priv mut sedp_readers : Array[DiscoveryRemoteDataReader]
  priv mut spdp_fragment_readers : Array[DiscoveryRemoteDataReader]
  priv mut spdp_writer_sequences : Array[DiscoverySpdpWriterSequence]
  priv mut current_time_ms : Int64
}

///|
/// Create a discovery engine for the local participant.
pub fn DiscoveryEngine::new(
  config : DiscoveryEndpointConfig,
) -> Result[DiscoveryEngine, @errors.RosError] {
  let sender = match DiscoverySender::new(config) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let participant = config.participant.copy()
  Ok({
    participant,
    reader_id: config.reader_id,
    writer_id: config.writer_id,
    sender,
    spdp: SpdpState::new(participant),
    heartbeat_deadline: None,
    sedp_readers: [],
    spdp_fragment_readers: [],
    spdp_writer_sequences: [],
    current_time_ms: 0L,
  })
}

///|
/// Return the earliest deadline for participant expiry, fragment reassembly,
/// or SEDP heartbeat work.
pub fn DiscoveryEngine::next_deadline(self : DiscoveryEngine) -> Int64? {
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
/// Drop state whose deadline has passed at `now_ms` and emit due heartbeats.
pub fn DiscoveryEngine::advance(
  self : DiscoveryEngine,
  now_ms : Int64,
) -> DiscoveryEffects {
  self.current_time_ms = now_ms
  let expired = fn(remote : DiscoveryRemoteDataReader) {
    match remote.expires_at {
      Some(deadline) => now_ms >= deadline
      None => false
    }
  }
  self.sedp_readers = self.sedp_readers.filter(fn(remote) { !expired(remote) })
  self.spdp_fragment_readers = self.spdp_fragment_readers.filter(fn(remote) {
    !expired(remote)
  })
  let events = self.spdp
    .expire(now_ms)
    .map(fn(event) { self.map_participant_event(event) })
  let outgoing = match self.heartbeat_deadline {
    Some(deadline) if now_ms >= deadline => {
      self.heartbeat_deadline = Some(now_ms + 1000L)
      self.sender.heartbeats(self.spdp.participants_for_read())
    }
    _ => []
  }
  { outgoing, events, }
}

///|
/// Return the next SPDP sequence number without consuming it.
pub fn DiscoveryEngine::next_sequence_number(self : DiscoveryEngine) -> Int64 {
  self.sender.next_sequence_number()
}

///|
/// Build the SPDP announcement or disposal datagrams for the local participant.
pub fn DiscoveryEngine::announce_spdp(
  self : DiscoveryEngine,
  dispose : Bool,
) -> Result[Array[DiscoveryOutput], @errors.RosError] {
  self.sender.announce_spdp(dispose)
}

///|
/// Return the next SEDP sequence number for `kind` without consuming it.
pub fn DiscoveryEngine::next_sedp_sequence_number(
  self : DiscoveryEngine,
  kind : SedpEndpointKind,
) -> Int64 {
  self.sender.next_sedp_sequence_number(kind)
}

///|
/// Build the SEDP announcement or disposal datagrams for `endpoint` directed
/// at `remotes`.
pub fn DiscoveryEngine::announce_sedp(
  self : DiscoveryEngine,
  endpoint : SedpEndpointData,
  remotes : Array[SpdpParticipantData],
  dispose : Bool,
) -> Result[Array[DiscoveryOutput], @errors.RosError] {
  let result = self.sender.announce_sedp(endpoint, remotes, dispose)
  if result is Ok(_) && self.heartbeat_deadline is None {
    self.heartbeat_deadline = Some(0L)
  }
  result
}

///|
/// Return the currently known remote participants.
pub fn DiscoveryEngine::participants(
  self : DiscoveryEngine,
) -> Array[SpdpParticipantData] {
  self.spdp.participants()
}

///|
fn discovery_guid_prefix_is_unknown(prefix : @core.GuidPrefix) -> Bool {
  for byte in prefix.as_bytes() {
    if byte != 0 {
      return false
    }
  }
  true
}

///|
/// Replay existing builtin writer history to a newly discovered participant.
pub fn DiscoveryEngine::replay_sedp(
  self : DiscoveryEngine,
  remote : SpdpParticipantData,
) -> Result[Array[DiscoveryOutput], @errors.RosError] {
  self.sender.replay_sedp(remote)
}
