///|
/// Receive history covers the latest 256 sequence numbers. Fragment reassembly
/// retains at most four incomplete samples with 16 MiB of payload in total.
/// Older samples are discarded in favor of newer ones when these limits apply.
pub struct DataReader {
  priv socket : Udp
  priv state : DataReaderState
}

///|
/// Sans-I/O best-effort RTPS reader state for one remote writer.
pub struct DataReaderState {
  priv reader_id : @core.EntityId
  priv writer_id : @core.EntityId
  priv writer_prefix : @core.GuidPrefix?
  priv participant_prefix : @core.GuidPrefix?
  priv state : ReliableDataReader
}

///|
/// Raw wire settings for one best-effort reader. `writer_prefix` filters
/// incoming GUID prefixes when present; `participant_prefix` filters INFO_DST
/// destinations when present.
pub(all) struct RtpsReaderConfig {
  socket : Udp
  reader_id : @core.EntityId
  writer_id : @core.EntityId
  writer_prefix : @core.GuidPrefix?
  participant_prefix : @core.GuidPrefix?
}

///|
/// Raw wire settings for a sans-I/O reader state.
pub(all) struct RtpsReaderStateConfig {
  reader_id : @core.EntityId
  writer_id : @core.EntityId
  writer_prefix : @core.GuidPrefix?
  participant_prefix : @core.GuidPrefix?
}

///|
/// Create a reader for one local reader entity and one remote writer entity.
pub fn DataReader::new(config : RtpsReaderConfig) -> DataReader {
  {
    socket: config.socket,
    state: DataReaderState::new({
      reader_id: config.reader_id,
      writer_id: config.writer_id,
      writer_prefix: config.writer_prefix,
      participant_prefix: config.participant_prefix,
    }),
  }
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
/// Return the local address bound to the reader's socket.
pub fn DataReader::local_addr(self : DataReader) -> @socket.Addr {
  self.socket.local_addr()
}

///|
/// Receive one sample from the configured remote writer.
pub async fn DataReader::receive(
  self : DataReader,
) -> Result[(@core.DataSubmessage, @socket.Addr), @errors.RosError] {
  while true {
    let (message, source) = match
      receive_rtps_message_skipping_malformed(self.socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match self.state.handle_message(message) {
      Ok(Some(data)) => return Ok((data, source))
      Ok(None) => continue
      Err(message) => return Err(message)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("best-effort reader stopped"))
  }
}

///|
/// Upper bound on samples that `handle_message` may deliver for `message`.
pub fn DataReader::incoming_sample_upper_bound(
  self : DataReader,
  message : @core.Message,
) -> Int32 {
  self.state.incoming_sample_upper_bound(message)
}

///|
fn DataReaderState::incoming_sample_upper_bound(
  self : DataReaderState,
  message : @core.Message,
) -> Int32 {
  let submessages = message.submessages_view()
  let destinations = match transport_destination_contexts(message) {
    Ok(value) => value
    Err(_) => return 0
  }
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !transport_destination_matches(
        destinations[index],
        self.participant_prefix,
      ) {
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
        match @core.DataSubmessage::from_submessage(submessage) {
          Ok(data) =>
            if (
                data.reader_id() == self.reader_id ||
                data.reader_id() == @core.EntityId::unknown()
              ) &&
              data.writer_id() == self.writer_id {
              return 1
            }
          Err(_) => ()
        }
      DataFrag =>
        match @core.DataFragSubmessage::from_submessage(submessage) {
          Ok(fragment) =>
            if (
                fragment.reader_id() == self.reader_id ||
                fragment.reader_id() == @core.EntityId::unknown()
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
/// Process one already-received RTPS message for this reader.
pub fn DataReader::handle_message(
  self : DataReader,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[(@core.DataSubmessage, @socket.Addr)?, @errors.RosError] {
  match self.state.handle_message(message) {
    Ok(Some(data)) => Ok(Some((data, source)))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Process one already-received RTPS message without performing I/O.
pub fn DataReaderState::handle_message(
  self : DataReaderState,
  message : @core.Message,
) -> Result[@core.DataSubmessage?, @errors.RosError] {
  let submessages = message.submessages_view()
  let destinations = match transport_destination_contexts(message) {
    Ok(value) => value
    Err(_) => return Ok(None)
  }
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !transport_destination_matches(
        destinations[index],
        self.participant_prefix,
      ) {
      continue
    }
    match submessage.id() {
      Data => {
        let data = match @core.DataSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        let prefix_matches = match self.writer_prefix {
          Some(prefix) => message.header().guid_prefix() == prefix
          None => true
        }
        if (
            data.reader_id() != self.reader_id &&
            data.reader_id() != @core.EntityId::unknown()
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
        let fragment = match
          @core.DataFragSubmessage::from_submessage(submessage) {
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
