///|
pub(all) struct DiscoveryOutput {
  message : @core.Message
  destination : @core.Locator
}

///|
/// Discovery outputs produced before a send failed. Callers can still deliver
/// `outputs` while reporting `error`, so one failed writer never drops the
/// messages produced by the others.
pub(all) struct DiscoverySendFailure {
  outputs : Array[DiscoveryOutput]
  error : @errors.RosError
}

///|
pub(all) enum DiscoveryEvent {
  Participant(SpdpParticipantData)
  Publication(SedpEndpointData)
  Subscription(SedpEndpointData)
  EndpointRemoved(SedpEndpointKind, @core.Guid)
  ParticipantRemoved(@core.Guid)
}

///|
/// Expirations precede received events.
///
/// `errors` records what the engine refused while still finishing the call, in
/// arrival order.
pub(all) struct DiscoveryEffects {
  outgoing : Array[DiscoveryOutput]
  events : Array[DiscoveryEvent]
  errors : Array[@errors.RosError]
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
  priv policy : DiscoveryPolicy
  priv participant : SpdpParticipantData
  priv reader_id : @core.EntityId
  priv writer_id : @core.EntityId
  priv sender : DiscoverySender
  priv mut state : DiscoveryEngineBookkeeping
}

///|
pub fn DiscoveryEngine::new(
  config : DiscoveryEndpointConfig,
  policy~ : DiscoveryPolicy = DiscoveryPolicy::default(),
) -> Result[DiscoveryEngine, @errors.RosError] {
  let sender = match DiscoverySender::new(config, policy~) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let participant = config.participant.copy()
  Ok({
    policy,
    participant,
    reader_id: config.reader_id,
    writer_id: config.writer_id,
    sender,
    state: DiscoveryEngineBookkeeping::new(SpdpState::new(participant), policy),
  })
}

///|
pub fn DiscoveryEngine::next_deadline(self : DiscoveryEngine) -> Int64? {
  self.state.next_deadline()
}

///|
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
  let mut outgoing : Array[DiscoveryOutput] = []
  let errors : Array[@errors.RosError] = []
  if result.heartbeat_due {
    match self.sender.heartbeats(self.state.spdp.participants_for_read()) {
      Ok(value) => outgoing = value
      Err(failure) => {
        outgoing = failure.outputs
        errors.push(failure.error)
      }
    }
  }
  { outgoing, events: result.events, errors, }
}

///|
/// Return the next SPDP sequence number without consuming it.
pub fn DiscoveryEngine::next_sequence_number(self : DiscoveryEngine) -> Int64 {
  self.sender.next_sequence_number()
}

///|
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
pub fn DiscoveryEngine::announce_sedp(
  self : DiscoveryEngine,
  endpoint : SedpEndpointData,
  remotes : Array[SpdpParticipantData],
  dispose : Bool,
) -> Result[Array[DiscoveryOutput], DiscoverySendFailure] {
  let result = self.sender.announce_sedp(endpoint, remotes, dispose)
  if result is Ok(_) {
    self.state = self.state.schedule_initial_heartbeat()
  }
  result
}

///|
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
pub fn DiscoveryEngine::replay_sedp(
  self : DiscoveryEngine,
  remote : SpdpParticipantData,
) -> Result[Array[DiscoveryOutput], DiscoverySendFailure] {
  self.sender.replay_sedp(remote)
}
