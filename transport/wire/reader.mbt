///|
/// A minimal best-effort RTPS DataReader for one discovered publication.
///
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
  priv reader_id : @rtps.EntityId
  priv writer_id : @rtps.EntityId
  priv writer_prefix : @rtps.GuidPrefix?
  priv participant_prefix : @rtps.GuidPrefix?
  priv state : ReliableDataReader
}

///|
/// Create a reader for one local reader entity and one remote writer entity.
pub fn DataReader::new(
  socket : Udp,
  reader_id : @rtps.EntityId,
  writer_id : @rtps.EntityId,
) -> DataReader {
  { socket, state: DataReaderState::new(reader_id, writer_id), }
}

///|
/// Create a Sans-I/O reader for one local reader entity and one remote writer.
pub fn DataReaderState::new(
  reader_id : @rtps.EntityId,
  writer_id : @rtps.EntityId,
) -> DataReaderState {
  {
    reader_id,
    writer_id,
    writer_prefix: None,
    participant_prefix: None,
    state: ReliableDataReader::new(reader_id, writer_id),
  }
}

///|
/// Create a reader targeting a discovered SEDP publication endpoint.
///
/// When `participant_prefix` is supplied, INFO_DST submessages addressed to
/// another participant are filtered out.
pub fn DataReader::new_for_publication(
  socket : Udp,
  reader_id : @rtps.EntityId,
  publication : @rtps.SedpEndpointData,
  participant_prefix? : @rtps.GuidPrefix,
) -> Result[DataReader, @errors.RosError] {
  match
    DataReaderState::new_for_publication(
      reader_id,
      publication,
      participant_prefix?,
    ) {
    Ok(state) => Ok({ socket, state, })
    Err(message) => Err(message)
  }
}

///|
/// Create a Sans-I/O reader targeting a discovered SEDP publication endpoint.
pub fn DataReaderState::new_for_publication(
  reader_id : @rtps.EntityId,
  publication : @rtps.SedpEndpointData,
  participant_prefix? : @rtps.GuidPrefix,
) -> Result[DataReaderState, @errors.RosError] {
  if publication.kind() != Publication {
    return Err(
      @errors.RosError::invalid_argument(
        "a DataReader target must be an SEDP publication",
      ),
    )
  }
  Ok({
    ..DataReaderState::new(reader_id, publication.endpoint_guid().entity_id()),
    writer_prefix: Some(publication.endpoint_guid().prefix()),
    participant_prefix,
  })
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
) -> Result[(@rtps.DataSubmessage, @socket.Addr), @errors.RosError] {
  while true {
    let (message, source) = match receive_rtps_message(self.socket) {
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
/// Process one already-received RTPS message for this reader.
pub fn DataReader::handle_message(
  self : DataReader,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[(@rtps.DataSubmessage, @socket.Addr)?, @errors.RosError] {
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
  message : @rtps.Message,
) -> Result[@rtps.DataSubmessage?, @errors.RosError] {
  let submessages = message.submessages()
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
        let data = match @rtps.DataSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        let prefix_matches = match self.writer_prefix {
          Some(prefix) => message.header().guid_prefix() == prefix
          None => true
        }
        if (
            data.reader_id() != self.reader_id &&
            data.reader_id() != @rtps.EntityId::unknown()
          ) ||
          data.writer_id() != self.writer_id ||
          !prefix_matches {
          continue
        }
        if self.state.has_received_sequence(data.writer_sequence_number()) {
          continue
        }
        match self.state.accept_data(data) {
          Ok(_) => {
            self.state.prune_best_effort_receive_state(
              data.writer_sequence_number(),
            )
            return Ok(Some(data))
          }
          Err(_) => continue
        }
      }
      DataFrag => {
        let fragment = match
          @rtps.DataFragSubmessage::from_submessage(submessage) {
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
