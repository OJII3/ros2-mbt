///|
/// Sans-I/O best-effort RTPS writer state.
pub struct DataWriterState {
  priv guid_prefix : GuidPrefix
  priv vendor_id : VendorId
  priv reader_id : EntityId
  priv writer_id : EntityId
  priv reader_prefix : GuidPrefix?
  priv mut next_sequence_number : Int64
}

///|
/// RTPS writer state settings without socket I/O.
pub(all) struct RtpsWriterStateConfig {
  guid_prefix : GuidPrefix
  vendor_id : VendorId
  reader_id : EntityId
  writer_id : EntityId
  first_sequence_number : Int64
}

///|
/// Create a Sans-I/O best-effort writer state.
pub fn DataWriterState::new(
  config : RtpsWriterStateConfig,
) -> Result[DataWriterState, @errors.RosError] {
  if config.first_sequence_number < 1L {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  Ok({
    guid_prefix: config.guid_prefix,
    vendor_id: config.vendor_id,
    reader_id: config.reader_id,
    writer_id: config.writer_id,
    reader_prefix: None,
    next_sequence_number: config.first_sequence_number,
  })
}

///|
/// Configure the remote participant prefix used in INFO_DST.
pub fn DataWriterState::with_reader_prefix(
  self : DataWriterState,
  prefix : GuidPrefix,
) -> DataWriterState {
  { ..self, reader_prefix: Some(prefix), }
}

///|
fn DataWriterState::message_for_reader(
  self : DataWriterState,
  message : Message,
) -> Message {
  match self.reader_prefix {
    Some(prefix) => message.with_destination_guid_prefix(prefix)
    None => message
  }
}

///|
/// Return the sequence number that will be used by the next write.
pub fn DataWriterState::next_sequence_number(self : DataWriterState) -> Int64 {
  self.next_sequence_number
}

///|
/// Encode one best-effort payload at the next sequence number without I/O.
pub fn DataWriterState::messages_for_write(
  self : DataWriterState,
  serialized_payload : Bytes,
) -> Result[Array[Message], @errors.RosError] {
  self.messages_for_write_at(self.next_sequence_number, serialized_payload)
}

///|
/// Encode one best-effort payload at an explicit sequence number without
/// changing the writer's sequence state.
pub fn DataWriterState::messages_for_write_at(
  self : DataWriterState,
  sequence_number : Int64,
  serialized_payload : Bytes,
) -> Result[Array[Message], @errors.RosError] {
  if sequence_number < 1L {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  if sequence_number == 0x7FFFFFFFFFFFFFFFL {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the best-effort writer sequence number space is exhausted",
      ),
    )
  }
  let data = DataSubmessage::new(
    self.reader_id,
    self.writer_id,
    sequence_number,
    serialized_payload,
  )
  let messages : Array[Message] = []
  if reliable_writer_data_fits_datagram(data) {
    messages.push(
      self.message_for_reader(data.to_message(self.guid_prefix, self.vendor_id)),
    )
  } else {
    let fragments = match data.fragment_data(RELIABLE_WRITER_FRAGMENT_SIZE) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for fragment in fragments {
      messages.push(
        self.message_for_reader(
          fragment.to_message(self.guid_prefix, self.vendor_id),
        ),
      )
    }
  }
  Ok(messages)
}

///|
/// Advance past an explicitly sequenced write.
pub fn DataWriterState::commit_write_at(
  self : DataWriterState,
  sequence_number : Int64,
) -> Result[Unit, @errors.RosError] {
  if sequence_number != self.next_sequence_number {
    return Err(
      @errors.RosError::protocol(
        "the best-effort DATA sequence number does not match the writer state",
      ),
    )
  }
  if sequence_number == 0x7FFFFFFFFFFFFFFFL {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the best-effort writer sequence number space is exhausted",
      ),
    )
  }
  self.next_sequence_number = sequence_number + 1L
  Ok(())
}

///|
/// Mark the current sample sent and advance to the next sequence number.
pub fn DataWriterState::commit_write(self : DataWriterState) -> Unit {
  self.next_sequence_number += 1L
}
