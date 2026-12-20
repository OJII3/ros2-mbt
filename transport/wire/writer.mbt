///|
/// Reliable delivery, history, and discovery matching are intentionally kept
/// outside this helper. The writer only owns RTPS DATA sequence numbering.
pub struct DataWriter {
  priv socket : Udp
  priv destinations : Array[@socket.Addr]
  priv state : DataWriterState
}

///|
/// Sans-I/O best-effort RTPS writer state.
pub struct DataWriterState {
  priv guid_prefix : @rtps.GuidPrefix
  priv vendor_id : @rtps.VendorId
  priv reader_id : @rtps.EntityId
  priv writer_id : @rtps.EntityId
  priv reader_prefix : @rtps.GuidPrefix?
  priv mut next_sequence_number : Int64
}

///|
/// `socket` is borrowed; the caller retains ownership and closes it.
pub(all) struct RtpsWriterConfig {
  socket : Udp
  guid_prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  reader_id : @rtps.EntityId
  writer_id : @rtps.EntityId
  destination : @socket.Addr
  first_sequence_number : Int64
}

///|
/// `socket` is borrowed; the caller retains ownership and closes it.
pub(all) struct RtpsSubscriptionWriterConfig {
  socket : Udp
  guid_prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  writer_id : @rtps.EntityId
  subscription : @rtps.SedpEndpointData
  first_sequence_number : Int64
}

///|
/// RTPS writer state settings without socket I/O.
pub(all) struct RtpsWriterStateConfig {
  guid_prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  reader_id : @rtps.EntityId
  writer_id : @rtps.EntityId
  first_sequence_number : Int64
}

///|
/// Create a best-effort writer for one remote RTPS reader.
pub fn DataWriter::new(
  config : RtpsWriterConfig,
) -> Result[DataWriter, @errors.RosError] {
  let state = match
    DataWriterState::new({
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      reader_id: config.reader_id,
      writer_id: config.writer_id,
      first_sequence_number: config.first_sequence_number,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ socket: config.socket, destinations: [config.destination], state, })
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
/// Create a writer targeting a discovered SEDP subscription endpoint.
pub fn DataWriter::new_for_subscription(
  config : RtpsSubscriptionWriterConfig,
) -> Result[DataWriter, @errors.RosError] {
  let subscription = config.subscription
  if subscription.kind() != Subscription {
    return Err(
      @errors.RosError::invalid_argument(
        "a DataWriter target must be an SEDP subscription",
      ),
    )
  }
  let unicast_locators = subscription.unicast_locators()
  let locators = if unicast_locators.length() > 0 {
    unicast_locators
  } else {
    subscription.multicast_locators()
  }
  if locators.length() == 0 {
    return Err(
      @errors.RosError::not_found(
        "the discovered subscription has no UDP locators",
      ),
    )
  }
  let destinations = match udp_locator_to_addrs(locators) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer = match
    DataWriter::new({
      socket: config.socket,
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      reader_id: subscription.endpoint_guid().entity_id(),
      writer_id: config.writer_id,
      destination: destinations[0],
      first_sequence_number: config.first_sequence_number,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    ..writer,
    destinations,
    state: writer.state.with_reader_prefix(
      subscription.endpoint_guid().prefix(),
    ),
  })
}

///|
/// Configure the remote participant prefix used in INFO_DST.
pub fn DataWriterState::with_reader_prefix(
  self : DataWriterState,
  prefix : @rtps.GuidPrefix,
) -> DataWriterState {
  { ..self, reader_prefix: Some(prefix), }
}

///|
fn DataWriterState::message_for_reader(
  self : DataWriterState,
  message : @rtps.Message,
) -> @rtps.Message {
  match self.reader_prefix {
    Some(prefix) => message.with_destination_guid_prefix(prefix)
    None => message
  }
}

///|
/// Return the sequence number that will be used by the next write.
pub fn DataWriter::next_sequence_number(self : DataWriter) -> Int64 {
  self.state.next_sequence_number()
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
) -> Result[Array[@rtps.Message], @errors.RosError] {
  self.messages_for_write_at(self.next_sequence_number, serialized_payload)
}

///|
/// Encode one best-effort payload at an explicit sequence number without
/// changing the writer's sequence state.
pub fn DataWriterState::messages_for_write_at(
  self : DataWriterState,
  sequence_number : Int64,
  serialized_payload : Bytes,
) -> Result[Array[@rtps.Message], @errors.RosError] {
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
  let data = @rtps.DataSubmessage::new(
    self.reader_id,
    self.writer_id,
    sequence_number,
    serialized_payload,
  )
  let messages : Array[@rtps.Message] = []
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

///|
/// Encode a best-effort payload at an explicit sequence without mutating state.
pub fn DataWriter::prepare_write_at(
  self : DataWriter,
  sequence_number : Int64,
  serialized_payload : Bytes,
) -> Result[Array[@rtps.Message], @errors.RosError] {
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
  messages : Array[@rtps.Message],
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
