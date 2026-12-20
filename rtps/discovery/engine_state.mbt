///|
priv struct DiscoveryEndpointSequence {
  endpoint_guid : @core.Guid
  mut sequence_number : Int64
}

///|
fn DiscoveryEngine::sedp_reader_index(
  self : DiscoveryEngine,
  writer_prefix : @core.GuidPrefix,
  writer_id : @core.EntityId,
) -> Result[Int32, @errors.RosError] {
  let known_participant = self.spdp.has_participant_prefix(writer_prefix)
  for index in 0..<self.sedp_readers.length() {
    let reader = self.sedp_readers[index]
    if reader.writer_prefix == writer_prefix && reader.writer_id == writer_id {
      if known_participant && reader.expires_at is Some(_) {
        self.sedp_readers[index].expires_at = None
      }
      return Ok(index)
    }
  }
  if !self.can_add_discovery_reader() && known_participant {
    let mut evicted = false
    let retained : Array[DiscoveryRemoteDataReader] = []
    for reader in self.sedp_readers {
      if !evicted && !self.spdp.has_participant_prefix(reader.writer_prefix) {
        evicted = true
        continue
      }
      retained.push(reader)
    }
    if evicted {
      self.sedp_readers = retained
    }
  }
  if !self.can_add_discovery_reader() {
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
    Some(self.current_time_ms + DISCOVERY_UNKNOWN_WRITER_FIXED_LIFETIME_MS)
  }
  self.sedp_readers.push({
    writer_prefix,
    writer_id,
    reader: @core.ReliableDataReader::new(kind.builtin_reader_id(), writer_id),
    endpoint_sequences: [],
    expires_at,
  })
  Ok(self.sedp_readers.length() - 1)
}

///|
fn DiscoveryEngine::spdp_fragment_reader_index(
  self : DiscoveryEngine,
  writer_prefix : @core.GuidPrefix,
  now_ms : Int64,
) -> Result[Int32, @errors.RosError] {
  for index in 0..<self.spdp_fragment_readers.length() {
    if self.spdp_fragment_readers[index].writer_prefix == writer_prefix {
      return Ok(index)
    }
  }
  if !self.can_add_discovery_reader() {
    return Err(
      @errors.RosError::capacity_exceeded(
        "discovery receive writer limit reached",
      ),
    )
  }
  self.spdp_fragment_readers.push({
    writer_prefix,
    writer_id: self.writer_id,
    reader: @core.ReliableDataReader::new(self.reader_id, self.writer_id),
    endpoint_sequences: [],
    expires_at: Some(now_ms + DISCOVERY_SPDP_FRAGMENT_FIXED_LIFETIME_MS),
  })
  Ok(self.spdp_fragment_readers.length() - 1)
}

///|
fn DiscoveryEngine::forget_remote_participant_reliability(
  self : DiscoveryEngine,
  participant_prefix : @core.GuidPrefix,
) -> Unit {
  self.sedp_readers = self.sedp_readers.filter(fn(reader) {
    reader.writer_prefix != participant_prefix
  })
  self.spdp_fragment_readers = self.spdp_fragment_readers.filter(fn(reader) {
    reader.writer_prefix != participant_prefix
  })
  self.sender.forget_remote_participant(participant_prefix)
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
fn DiscoveryEngine::record_spdp_writer_sequence(
  self : DiscoveryEngine,
  writer_prefix : @core.GuidPrefix,
  sequence_number : Int64,
) -> DiscoverySpdpAnnouncement {
  for entry in self.spdp_writer_sequences {
    if entry.writer_prefix == writer_prefix {
      let announcement = classify_spdp_writer_sequence(
        Some(entry.sequence_number),
        sequence_number,
      )
      if announcement is (New | Restarted) {
        entry.sequence_number = sequence_number
      }
      return announcement
    }
  }
  if self.spdp_writer_sequences.length() >= DISCOVERY_MAX_SPDP_WRITER_SEQUENCES {
    ignore(self.spdp_writer_sequences.remove(0))
  }
  self.spdp_writer_sequences.push({ writer_prefix, sequence_number, })
  New
}

///|
fn DiscoveryEngine::forget_remote_participant(
  self : DiscoveryEngine,
  participant_guid : @core.Guid,
) -> Unit {
  self.forget_remote_participant_reliability(participant_guid.prefix())
  self.spdp_writer_sequences = self.spdp_writer_sequences.filter(fn(entry) {
    entry.writer_prefix != participant_guid.prefix()
  })
}

///|
fn DiscoveryEngine::acknowledgement_destination(
  self : DiscoveryEngine,
  prefix : @core.GuidPrefix,
  source : @core.Locator,
) -> @core.Locator {
  for participant in self.spdp.participants_for_read() {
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
) -> Bool {
  if sequence_number <= self.sequence_number {
    return false
  }
  self.sequence_number = sequence_number
  true
}

///|
fn DiscoveryEngine::record_sedp_data_checked(
  self : DiscoveryEngine,
  writer_prefix : @core.GuidPrefix,
  data : @core.DataSubmessage,
  fragment_complete : Bool,
) -> Result[Bool, @errors.RosError] {
  let index = match self.sedp_reader_index(writer_prefix, data.writer_id()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader = self.sedp_readers[index].reader
  if fragment_complete {
    return Ok(true)
  }
  if reader.has_received_sequence(data.writer_sequence_number()) {
    return Ok(false)
  }
  Ok(reader.accept_data(data) is Ok(Accepted))
}

///|
fn DiscoveryEngine::advance_endpoint_sequence(
  self : DiscoveryEngine,
  writer_prefix : @core.GuidPrefix,
  data : @core.DataSubmessage,
  endpoint_guid : @core.Guid,
) -> Bool {
  let index = match self.sedp_reader_index(writer_prefix, data.writer_id()) {
    Ok(value) => value
    Err(_) => return false
  }
  let sequences = self.sedp_readers[index].endpoint_sequences
  for endpoint in sequences {
    if endpoint.endpoint_guid == endpoint_guid {
      return endpoint.advance(data.writer_sequence_number())
    }
  }
  if sequences.length() >= DISCOVERY_MAX_ENDPOINT_SEQUENCES {
    ignore(sequences.remove(0))
  }
  sequences.push({
    endpoint_guid,
    sequence_number: data.writer_sequence_number(),
  })
  true
}
