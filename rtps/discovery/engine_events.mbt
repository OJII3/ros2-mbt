///|
fn DiscoveryEngine::dispatch_sedp_data(
  self : DiscoveryEngine,
  events : Array[DiscoveryEvent],
  writer_prefix : @core.GuidPrefix,
  kind : SedpEndpointKind,
  data : @core.DataSubmessage,
  fragment_complete : Bool,
) -> Result[Unit, @errors.RosError] {
  let accepted = match
    self.record_sedp_data_checked(writer_prefix, data, fragment_complete) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !accepted {
    return Ok(())
  }
  let status = match data.status_info() {
    Ok(value) => value
    Err(_) => return Ok(())
  }
  match status {
    Some(value) if (
        value & (@core.STATUS_INFO_DISPOSED | @core.STATUS_INFO_UNREGISTERED)
      ) !=
      0U => {
      if (data.flags() & @core.DATA_FLAG_KEY) == 0 {
        return Ok(())
      }
      match SedpEndpointData::endpoint_guid_from_key_data(data) {
        Ok(endpoint_guid) => {
          let (state, advanced) = self.state.advance_endpoint_sequence(
            writer_prefix, data, endpoint_guid,
          )
          self.state = state
          if advanced {
            events.push(EndpointRemoved(kind, endpoint_guid))
          }
        }
        Err(_) => ()
      }
    }
    _ =>
      match SedpEndpointData::from_data_submessage(kind, data) {
        Ok(endpoint) => {
          let (state, advanced) = self.state.advance_endpoint_sequence(
            writer_prefix,
            data,
            endpoint.endpoint_guid(),
          )
          self.state = state
          if !advanced {
            return Ok(())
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
  Ok(())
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
    Restarted => {
      self.state = self.state.forget_remote_participant_reliability(
        writer_prefix,
      )
      self.sender.forget_remote_participant(writer_prefix)
    }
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
          Err(failure) =>
            for output in failure.outputs {
              outgoing.push(output)
            }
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
  let (spdp, participant_events) = self.state.spdp.receive(data, now_ms)
  self.state = { ..self.state, spdp, }
  if participant_events.length() == 0 {
    return
  }
  let (state, announcement) = self.state.record_spdp_writer_sequence(
    writer_prefix,
    data.writer_sequence_number(),
  )
  self.state = state
  self.apply_spdp_announcement(writer_prefix, announcement)
  let replayed = announcement.replays_sedp()
  for event in participant_events {
    match event {
      Participant(_) =>
        self.state = self.state.mark_sedp_reader_known(writer_prefix)
      ParticipantRemoved(_) => ()
    }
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
) -> Result[Unit, @errors.RosError] {
  let (state, index) = match
    self.state.sedp_reader_index(writer_prefix, gap.writer_id()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.state = state
  ignore(self.state.sedp_readers[index].reader.accept_gap(gap))
  Ok(())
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
