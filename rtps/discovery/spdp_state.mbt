///|
/// I/O-free SPDP state. Times are nondecreasing milliseconds in the caller's
/// clock; finite leases expire at (and after) their absolute deadline.
pub struct SpdpState {
  priv local_participant : SpdpParticipantData
  priv participants : Array[SpdpRemoteParticipant]
}

///|
struct SpdpRemoteParticipant {
  participant : SpdpParticipantData
  deadline : Int64?
}

///|
/// Create discovery state for a local participant.
pub fn SpdpState::new(local_participant : SpdpParticipantData) -> SpdpState {
  { local_participant: local_participant.copy(), participants: [], }
}

///|
/// Return the earliest finite lease deadline in the caller's clock, if any.
pub fn SpdpState::next_deadline(self : SpdpState) -> Int64? {
  let mut earliest : Int64? = None
  for remote in self.participants {
    if remote.deadline is Some(deadline) {
      earliest = Some(
        match earliest {
          Some(previous) => previous.min(deadline)
          None => deadline
        },
      )
    }
  }
  earliest
}

///|
fn SpdpState::remove(self : SpdpState, guid : @core.Guid) -> SpdpState {
  {
    ..self,
    participants: self.participants.filter(fn(remote) {
      remote.participant.participant_guid() != guid
    }),
  }
}

///|
/// Return the state with participants whose deadlines are at or before
/// `now_ms` removed, together with their removal events.
pub fn SpdpState::expire(
  self : SpdpState,
  now_ms : Int64,
) -> (SpdpState, Array[ParticipantEvent]) {
  let events : Array[ParticipantEvent] = []
  let remaining : Array[SpdpRemoteParticipant] = []
  for remote in self.participants {
    match remote.deadline {
      Some(deadline) if deadline <= now_ms =>
        events.push(ParticipantRemoved(remote.participant.participant_guid()))
      _ => remaining.push(remote)
    }
  }
  ({ ..self, participants: remaining, }, events)
}

///|
fn SpdpState::receive_sample(
  self : SpdpState,
  data : @core.DataSubmessage,
  now_ms : Int64,
) -> (SpdpState, Array[ParticipantEvent]) {
  let status = match data.status_info() {
    Ok(value) => value
    Err(_) => return (self, [])
  }
  match status {
    Some(value) if (
        value & (@core.STATUS_INFO_DISPOSED | @core.STATUS_INFO_UNREGISTERED)
      ) !=
      0U => {
      if (data.flags() & @core.DATA_FLAG_KEY) == 0 {
        return (self, [])
      }
      match SpdpParticipantData::participant_guid_from_key_data(data) {
        Ok(guid) => (self.remove(guid), [ParticipantRemoved(guid)])
        Err(_) => (self, [])
      }
    }
    _ => {
      let participant = match
        SpdpParticipantData::from_data_submessage(
          data,
          default_domain_id=self.local_participant.domain_id(),
        ) {
        Ok(value) => value
        Err(_) => return (self, [])
      }
      if participant.domain_id() != self.local_participant.domain_id() {
        return (self, [])
      }
      if participant.participant_guid() ==
        self.local_participant.participant_guid() {
        return (self, [Participant(participant.copy())])
      }
      let seconds = participant.lease_seconds()
      let nanoseconds = participant.lease_nanoseconds()
      if !@spec.duration_is_valid(seconds, nanoseconds) {
        return (self, [])
      }
      let deadline = discovery_spdp_lease_milliseconds(participant).map(fn(
        duration,
      ) {
        now_ms + duration
      })
      let remote = SpdpRemoteParticipant::{ participant, deadline, }
      for index in 0..<self.participants.length() {
        if self.participants[index].participant.participant_guid() ==
          participant.participant_guid() {
          let participants = self.participants.copy()
          participants[index] = remote
          return ({ ..self, participants, }, [Participant(participant.copy())])
        }
      }
      let participants = self.participants.copy()
      participants.push(remote)
      ({ ..self, participants, }, [Participant(participant.copy())])
    }
  }
}

///|
fn discovery_spdp_lease_milliseconds(
  participant : SpdpParticipantData,
) -> Int64? {
  let seconds = participant.lease_seconds()
  let nanoseconds = participant.lease_nanoseconds()
  if @spec.duration_is_infinite(seconds, nanoseconds) {
    None
  } else {
    Some(@spec.duration_milliseconds(seconds, nanoseconds))
  }
}

///|
/// Events produced by participant discovery without transport dependencies.
pub(all) enum ParticipantEvent {
  Participant(SpdpParticipantData)
  ParticipantRemoved(@core.Guid)
}

///|
/// Return whether a remote participant prefix is currently under a live lease.
fn SpdpState::has_participant_prefix(
  self : SpdpState,
  prefix : @core.GuidPrefix,
) -> Bool {
  for remote in self.participants {
    if remote.participant.participant_guid().prefix() == prefix {
      return true
    }
  }
  false
}

///|
/// Return a snapshot of remote participants for locator lookup.
pub fn SpdpState::participants(self : SpdpState) -> Array[SpdpParticipantData] {
  self.participants.map(fn(remote) { remote.participant.copy() })
}

///|
fn SpdpState::participants_for_read(
  self : SpdpState,
) -> Array[SpdpParticipantData] {
  self.participants.map(fn(remote) { remote.participant })
}

///|
/// Return the updated state and events, expiring due participants before the
/// incoming sample even when the sample is malformed or refreshes a
/// participant exactly at its deadline.
pub fn SpdpState::receive(
  self : SpdpState,
  data : @core.DataSubmessage,
  now_ms : Int64,
) -> (SpdpState, Array[ParticipantEvent]) {
  let (next, events) = self.expire(now_ms)
  let (next, received) = next.receive_sample(data, now_ms)
  for event in received {
    events.push(event)
  }
  (next, events)
}
