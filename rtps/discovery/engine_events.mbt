///|
fn DiscoveryEngine::dispatch_sedp_data(
  self : DiscoveryEngine,
  events : Array[DiscoveryEvent],
  writer_prefix : @core.GuidPrefix,
  kind : SedpEndpointKind,
  data : @core.DataSubmessage,
  fragment_complete : Bool,
) -> Unit {
  if !self.record_sedp_data(writer_prefix, data, fragment_complete) {
    return
  }
  let status = match data.status_info() {
    Ok(value) => value
    Err(_) => return
  }
  match status {
    Some(value) if (
        value & (@core.STATUS_INFO_DISPOSED | @core.STATUS_INFO_UNREGISTERED)
      ) !=
      0U => {
      if (data.flags() & @core.DATA_FLAG_KEY) == 0 {
        return
      }
      match SedpEndpointData::endpoint_guid_from_key_data(data) {
        Ok(endpoint_guid) =>
          if self.advance_endpoint_sequence(writer_prefix, data, endpoint_guid) {
            events.push(EndpointRemoved(kind, endpoint_guid))
          }
        Err(_) => ()
      }
    }
    _ =>
      match SedpEndpointData::from_data_submessage(kind, data) {
        Ok(endpoint) => {
          if !self.advance_endpoint_sequence(
              writer_prefix,
              data,
              endpoint.endpoint_guid(),
            ) {
            return
          }
          events.push(
            match kind {
              Publication => Publication(endpoint)
              Subscription => Subscription(endpoint)
            },
          )
        }
        Err(_) => ()
      }
  }
}

///|
fn DiscoveryEngine::apply_spdp_announcement(
  self : DiscoveryEngine,
  writer_prefix : @core.GuidPrefix,
  announcement : DiscoverySpdpAnnouncement,
) -> Unit {
  match announcement {
    New => ()
    Retransmitted => self.sender.forget_remote_participant(writer_prefix)
    Restarted => self.forget_remote_participant_reliability(writer_prefix)
  }
}

///|
fn DiscoveryEngine::replay_participant_sedp(
  self : DiscoveryEngine,
  outgoing : Array[DiscoveryOutput],
  writer_prefix : @core.GuidPrefix,
  event : ParticipantEvent,
) -> Unit {
  match event {
    Participant(participant) =>
      if participant.participant_guid().prefix() == writer_prefix {
        match self.replay_sedp(participant) {
          Ok(outputs) =>
            for output in outputs {
              outgoing.push(output)
            }
          Err(_) => ()
        }
      }
    ParticipantRemoved(_) => ()
  }
}

///|
fn DiscoveryEngine::dispatch_spdp_data(
  self : DiscoveryEngine,
  events : Array[DiscoveryEvent],
  outgoing : Array[DiscoveryOutput],
  writer_prefix : @core.GuidPrefix,
  data : @core.DataSubmessage,
  now_ms : Int64,
) -> Unit {
  let participant_events = self.spdp.receive(data, now_ms)
  if participant_events.length() == 0 {
    return
  }
  let announcement = self.record_spdp_writer_sequence(
    writer_prefix,
    data.writer_sequence_number(),
  )
  self.apply_spdp_announcement(writer_prefix, announcement)
  let replayed = announcement.replays_sedp()
  for event in participant_events {
    if replayed {
      self.replay_participant_sedp(outgoing, writer_prefix, event)
    }
    events.push(self.map_participant_event(event))
  }
}

///|
fn DiscoveryEngine::record_sedp_gap(
  self : DiscoveryEngine,
  writer_prefix : @core.GuidPrefix,
  gap : @core.GapSubmessage,
) -> Unit {
  let index = match self.sedp_reader_index(writer_prefix, gap.writer_id()) {
    Ok(value) => value
    Err(_) => return
  }
  ignore(self.sedp_readers[index].reader.accept_gap(gap))
}

///|
fn DiscoveryEngine::map_participant_event(
  self : DiscoveryEngine,
  event : ParticipantEvent,
) -> DiscoveryEvent {
  match event {
    Participant(participant) => Participant(participant)
    ParticipantRemoved(guid) => {
      self.forget_remote_participant(guid)
      ParticipantRemoved(guid)
    }
  }
}
