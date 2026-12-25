///|
/// Reliable delivery, history, and QoS matching are intentionally kept
/// outside this helper. The writer only owns RTPS DATA sequence numbering.
pub struct DataWriter {
  priv socket : Udp
  priv destinations : Array[@socket.Addr]
  priv state : @core.DataWriterState
}

///|
/// `socket` is borrowed; the caller retains ownership and closes it.
/// `destinations` must contain at least one address. `reader_prefix` adds an
/// INFO_DST destination when present.
pub(all) struct RtpsWriterConfig {
  socket : Udp
  guid_prefix : @core.GuidPrefix
  vendor_id : @core.VendorId
  reader_id : @core.EntityId
  writer_id : @core.EntityId
  destinations : Array[@socket.Addr]
  reader_prefix : @core.GuidPrefix?
  first_sequence_number : Int64
}

///|
/// Create a best-effort writer for one remote RTPS reader.
pub fn DataWriter::new(
  config : RtpsWriterConfig,
) -> Result[DataWriter, @errors.RosError] {
  if config.destinations.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "an RTPS writer requires at least one destination",
      ),
    )
  }
  let state = match
    @core.DataWriterState::new({
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      reader_id: config.reader_id,
      writer_id: config.writer_id,
      first_sequence_number: config.first_sequence_number,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let state = match config.reader_prefix {
    Some(prefix) => state.with_reader_prefix(prefix)
    None => state
  }
  Ok({ socket: config.socket, destinations: config.destinations.copy(), state, })
}

///|
/// Return the sequence number that will be used by the next write.
pub fn DataWriter::next_sequence_number(self : DataWriter) -> Int64 {
  self.state.next_sequence_number()
}

///|
/// Encode a best-effort payload at an explicit sequence without mutating state.
pub fn DataWriter::prepare_write_at(
  self : DataWriter,
  sequence_number : Int64,
  serialized_payload : Bytes,
) -> Result[Array[@core.Message], @errors.RosError] {
  self.state.messages_for_write_at(sequence_number, serialized_payload)
}

///|
/// Commit a best-effort write prepared at `sequence_number`.
pub fn DataWriter::commit_prepared_write(
  self : DataWriter,
  sequence_number : Int64,
) -> Result[Unit, @errors.RosError] {
  self.state.commit_write_at(sequence_number)
}

///|
/// Attempt every prepared message/destination and return the first failure.
pub async fn DataWriter::send_prepared_write(
  self : DataWriter,
  messages : Array[@core.Message],
) -> Result[Unit, @errors.RosError] {
  let mut first_error : @errors.RosError? = None
  for message in messages {
    for destination in self.destinations {
      if send_rtps_message(self.socket, message, destination) is Err(error) {
        match first_error {
          None => first_error = Some(error)
          Some(_) => ()
        }
      }
    }
  }
  match first_error {
    Some(error) => Err(error)
    None => Ok(())
  }
}

///|
/// The sequence number is consumed after preparation succeeds and before the
/// first send attempt. Every destination and fragment is attempted even if an
/// earlier send fails, so one unreachable destination does not prevent delivery
/// to the others. If a send fails, `Err` reports the first failure and some
/// destinations or fragments may already have received the payload; a retry
/// uses a fresh sequence number.
pub async fn DataWriter::write(
  self : DataWriter,
  serialized_payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  let sequence_number = self.state.next_sequence_number()
  let messages = match
    self.state.messages_for_write_at(sequence_number, serialized_payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match self.state.commit_write_at(sequence_number) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  self.send_prepared_write(messages)
}
