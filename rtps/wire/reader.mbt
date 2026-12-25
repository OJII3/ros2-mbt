///|
/// Receive history covers the latest 256 sequence numbers. Fragment reassembly
/// retains at most four incomplete samples with 16 MiB of payload in total.
/// Older samples are discarded in favor of newer ones when these limits apply.
pub struct DataReader {
  priv socket : Udp
  priv state : @core.DataReaderState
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
/// Create a reader for one local reader entity and one remote writer entity.
pub fn DataReader::new(config : RtpsReaderConfig) -> DataReader {
  {
    socket: config.socket,
    state: @core.DataReaderState::new({
      reader_id: config.reader_id,
      writer_id: config.writer_id,
      writer_prefix: config.writer_prefix,
      participant_prefix: config.participant_prefix,
    }),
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
