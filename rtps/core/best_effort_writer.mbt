///|
pub struct DataWriterState {
  priv guid_prefix : GuidPrefix
  priv vendor_id : VendorId
  priv reader_id : EntityId
  priv writer_id : EntityId
  priv reader_prefix : GuidPrefix?
  priv mut next_sequence_number : Int64
}

///|
pub(all) struct RtpsWriterStateConfig {
  guid_prefix : GuidPrefix
  vendor_id : VendorId
  reader_id : EntityId
  writer_id : EntityId
  first_sequence_number : Int64
}

///|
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
pub fn DataWriterState::next_sequence_number(self : DataWriterState) -> Int64 {
  self.next_sequence_number
}

///|
/// Skip forward to `sequence_number` for replaying retained history with gaps.
///
/// `sequence_number` must be positive and not less than the current next
/// sequence number; a backward move fails with `InvalidArgument`.
pub fn DataWriterState::set_next_sequence_number(
  self : DataWriterState,
  sequence_number : Int64,
) -> Result[Unit, @errors.RosError] {
  if sequence_number < 1L {
    return Err(
      @errors.RosError::invalid_argument(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  if sequence_number < self.next_sequence_number {
    return Err(
      @errors.RosError::invalid_argument(
        "the next sequence number must not move backwards",
      ),
    )
  }
  self.next_sequence_number = sequence_number
  Ok(())
}

///|
/// Build DATA or DATA_FRAG messages for the current sequence number.
///
/// `timestamp_ns` optionally attaches an INFO_TS with the original Unix epoch
/// write time.
pub fn DataWriterState::messages_for_write(
  self : DataWriterState,
  serialized_payload : Bytes,
  timestamp_ns? : Int64,
) -> Result[Array[Message], @errors.RosError] {
  self.messages_for_write_view(serialized_payload.exact_view(), timestamp_ns?)
}

///|
/// Build DATA or DATA_FRAG messages from a payload view without copying it.
/// The returned messages retain the view's backing bytes; a subview keeps the
/// whole backing buffer alive. Errors and timestamp behavior match
/// `messages_for_write`.
pub fn DataWriterState::messages_for_write_view(
  self : DataWriterState,
  serialized_payload : BytesView,
  timestamp_ns? : Int64,
) -> Result[Array[Message], @errors.RosError] {
  self.messages_for_write_at_view(
    self.next_sequence_number,
    serialized_payload,
    timestamp_ns?,
  )
}

///|
/// Errors and timestamp behavior match `messages_for_write`.
pub fn DataWriterState::messages_for_write_at(
  self : DataWriterState,
  sequence_number : Int64,
  serialized_payload : Bytes,
  timestamp_ns? : Int64,
) -> Result[Array[Message], @errors.RosError] {
  self.messages_for_write_at_view(
    sequence_number,
    serialized_payload.exact_view(),
    timestamp_ns?,
  )
}

///|
pub fn DataWriterState::messages_for_write_at_view(
  self : DataWriterState,
  sequence_number : Int64,
  serialized_payload : BytesView,
  timestamp_ns? : Int64,
) -> Result[Array[Message], @errors.RosError] {
  if sequence_number < 1L {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  if sequence_number == @spec.RTPS_MAX_SEQUENCE_NUMBER {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the best-effort writer sequence number space is exhausted",
      ),
    )
  }
  let data = DataSubmessage::new_view(
    self.reader_id,
    self.writer_id,
    sequence_number,
    serialized_payload,
  )
  let stamp = fn(message : Message) -> Message {
    match timestamp_ns {
      Some(timestamp_ns) => message_with_info_timestamp(message, timestamp_ns)
      None => message
    }
  }
  let messages : Array[Message] = []
  if reliable_writer_data_fits_datagram(data) {
    messages.push(
      self.message_for_reader(
        stamp(data.to_message(self.guid_prefix, self.vendor_id)),
      ),
    )
  } else {
    let fragments = match data.fragment_data(RELIABLE_WRITER_FRAGMENT_SIZE) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for fragment in fragments {
      messages.push(
        self.message_for_reader(
          stamp(fragment.to_message(self.guid_prefix, self.vendor_id)),
        ),
      )
    }
  }
  Ok(messages)
}

///|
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
  if sequence_number == @spec.RTPS_MAX_SEQUENCE_NUMBER {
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
pub fn DataWriterState::commit_write(self : DataWriterState) -> Unit {
  self.next_sequence_number += 1L
}
