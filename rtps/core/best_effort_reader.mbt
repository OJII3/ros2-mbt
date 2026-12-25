///|
/// Sans-I/O best-effort RTPS reader state for one remote writer.
pub struct DataReaderState {
  priv reader_id : EntityId
  priv writer_id : EntityId
  priv writer_prefix : GuidPrefix?
  priv participant_prefix : GuidPrefix?
  priv state : ReliableDataReader
}

///|
/// Raw wire settings for a sans-I/O reader state.
pub(all) struct RtpsReaderStateConfig {
  reader_id : EntityId
  writer_id : EntityId
  writer_prefix : GuidPrefix?
  participant_prefix : GuidPrefix?
}

///|
/// Create a Sans-I/O reader for one local reader entity and one remote writer.
pub fn DataReaderState::new(config : RtpsReaderStateConfig) -> DataReaderState {
  {
    reader_id: config.reader_id,
    writer_id: config.writer_id,
    writer_prefix: config.writer_prefix,
    participant_prefix: config.participant_prefix,
    state: ReliableDataReader::new(config.reader_id, config.writer_id),
  }
}

///|
/// Upper bound on samples that `handle_message` may deliver for `message`.
pub fn DataReaderState::incoming_sample_upper_bound(
  self : DataReaderState,
  message : Message,
) -> Int32 {
  let submessages = message.submessages_view()
  let destinations = match destination_contexts(message) {
    Ok(value) => value
    Err(_) => return 0
  }
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !destination_matches(destinations[index], self.participant_prefix) {
      continue
    }
    let prefix_matches = match self.writer_prefix {
      Some(prefix) => message.header().guid_prefix() == prefix
      None => true
    }
    if !prefix_matches {
      continue
    }
    match submessage.id() {
      Data =>
        match DataSubmessage::from_submessage(submessage) {
          Ok(data) =>
            if (
                data.reader_id() == self.reader_id ||
                data.reader_id() == EntityId::unknown()
              ) &&
              data.writer_id() == self.writer_id {
              return 1
            }
          Err(_) => ()
        }
      DataFrag =>
        match DataFragSubmessage::from_submessage(submessage) {
          Ok(fragment) =>
            if (
                fragment.reader_id() == self.reader_id ||
                fragment.reader_id() == EntityId::unknown()
              ) &&
              fragment.writer_id() == self.writer_id {
              return 1
            }
          Err(_) => ()
        }
      _ => ()
    }
  }
  0
}

///|
/// Process one already-received RTPS message without performing I/O.
pub fn DataReaderState::handle_message(
  self : DataReaderState,
  message : Message,
) -> Result[DataSubmessage?, @errors.RosError] {
  let submessages = message.submessages_view()
  let destinations = match destination_contexts(message) {
    Ok(value) => value
    Err(_) => return Ok(None)
  }
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !destination_matches(destinations[index], self.participant_prefix) {
      continue
    }
    match submessage.id() {
      Data => {
        let data = match DataSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        let prefix_matches = match self.writer_prefix {
          Some(prefix) => message.header().guid_prefix() == prefix
          None => true
        }
        if (
            data.reader_id() != self.reader_id &&
            data.reader_id() != EntityId::unknown()
          ) ||
          data.writer_id() != self.writer_id ||
          !prefix_matches {
          continue
        }
        match self.state.accept_data(data) {
          Ok(Accepted) => {
            self.state.prune_best_effort_receive_state(
              data.writer_sequence_number(),
            )
            return Ok(Some(data))
          }
          Ok(_) => continue
          Err(_) => continue
        }
      }
      DataFrag => {
        let fragment = match DataFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        let prefix_matches = match self.writer_prefix {
          Some(prefix) => message.header().guid_prefix() == prefix
          None => true
        }
        if !prefix_matches {
          continue
        }
        let data = match self.state.accept_best_effort_fragment(fragment) {
          Ok(value) => value
          Err(_) => continue
        }
        match data {
          Some(value) => return Ok(Some(value))
          None => continue
        }
      }
      _ => continue
    }
  }
  Ok(None)
}
