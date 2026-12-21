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
priv struct DiscoveryRemoteDataReader {
  writer_prefix : @core.GuidPrefix
  writer_id : @core.EntityId
  endpoint_sequences : Array[DiscoveryEndpointSequence]
  reader : @core.ReliableDataReader
  expires_at : Int64?
}

///|
priv struct DiscoverySpdpWriterSequence {
  writer_prefix : @core.GuidPrefix
  sequence_number : Int64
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
  priv mut state : DiscoveryEngineState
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
    state: DiscoveryEngineState::new(SpdpState::new(participant)),
  })
}

///|
/// Return the earliest deadline for participant expiry, fragment reassembly,
/// or SEDP heartbeat work.
pub fn DiscoveryEngine::next_deadline(self : DiscoveryEngine) -> Int64? {
  self.state.next_deadline()
}

///|
/// Drop state whose deadline has passed at `now_ms` and emit due heartbeats.
pub fn DiscoveryEngine::advance(
  self : DiscoveryEngine,
  now_ms : Int64,
) -> DiscoveryEffects {
  let result = self.state.advance(now_ms)
  self.state = result.state
  for event in result.events {
    match event {
      ParticipantRemoved(guid) =>
        self.sender.forget_remote_participant(guid.prefix())
      _ => ()
    }
  }
  let outgoing = if result.heartbeat_due {
    self.sender.heartbeats(self.state.spdp.participants_for_read())
  } else {
    []
  }
  { outgoing, events: result.events, }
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
  if result is Ok(_) {
    self.state = self.state.schedule_initial_heartbeat()
  }
  result
}

///|
/// Return the currently known remote participants.
pub fn DiscoveryEngine::participants(
  self : DiscoveryEngine,
) -> Array[SpdpParticipantData] {
  self.state.spdp.participants()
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
