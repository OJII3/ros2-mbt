///|
/// HEARTBEAT submessages are acknowledged internally. The caller receives
/// only DATA samples, so unrelated RTPS traffic can share the same socket.
pub struct ReliableDataReaderSession {
  priv socket : Udp
  priv guid_prefix : @core.GuidPrefix
  priv vendor_id : @core.VendorId
  priv destinations : Array[@socket.Addr]
  priv writer_prefix : @core.GuidPrefix
  priv state : ReliableDataReader
  priv mut pending_samples : Array[(@core.DataSubmessage, @socket.Addr)]
  priv mut pending_sample_index : Int32
  priv mut pending_heartbeats : Array[(@core.HeartbeatSubmessage, @socket.Addr)]
  priv mut pending_heartbeat_index : Int32
}

///|
/// `socket` is borrowed; the caller retains ownership and closes it.
/// `writer_prefix` filters incoming RTPS message headers and addresses
/// ACKNACK/NACK_FRAG controls. `destinations` must contain at least one
/// address for those control messages.
pub(all) struct RtpsReaderSessionConfig {
  socket : Udp
  guid_prefix : @core.GuidPrefix
  vendor_id : @core.VendorId
  reader_id : @core.EntityId
  writer_id : @core.EntityId
  writer_prefix : @core.GuidPrefix
  destinations : Array[@socket.Addr]
}

///|
/// Create a reliable reader session with explicit wire-level identity and
/// destination addresses.
pub fn ReliableDataReaderSession::new(
  config : RtpsReaderSessionConfig,
) -> Result[ReliableDataReaderSession, @errors.RosError] {
  if config.destinations.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "a reliable RTPS reader requires at least one destination",
      ),
    )
  }
  Ok({
    socket: config.socket,
    guid_prefix: config.guid_prefix,
    vendor_id: config.vendor_id,
    destinations: config.destinations.copy(),
    writer_prefix: config.writer_prefix,
    state: ReliableDataReader::new(config.reader_id, config.writer_id),
    pending_samples: [],
    pending_sample_index: 0,
    pending_heartbeats: [],
    pending_heartbeat_index: 0,
  })
}

///|
fn ReliableDataReaderSession::take_pending_sample(
  self : ReliableDataReaderSession,
) -> (@core.DataSubmessage, @socket.Addr)? {
  if self.pending_sample_index >= self.pending_samples.length() {
    return None
  }
  let result = self.pending_samples[self.pending_sample_index]
  self.pending_sample_index += 1
  if self.pending_sample_index == self.pending_samples.length() {
    self.pending_samples = []
    self.pending_sample_index = 0
  }
  Some(result)
}

///|
fn ReliableDataReaderSession::drain_pending_samples(
  self : ReliableDataReaderSession,
) -> Array[(@core.DataSubmessage, @socket.Addr)] {
  let result : Array[(@core.DataSubmessage, @socket.Addr)] = []
  if self.pending_sample_index < self.pending_samples.length() {
    for index in self.pending_sample_index..<self.pending_samples.length() {
      result.push(self.pending_samples[index])
    }
  }
  self.pending_samples = []
  self.pending_sample_index = 0
  result
}

///|
fn ReliableDataReaderSession::take_pending_heartbeat(
  self : ReliableDataReaderSession,
) -> (@core.HeartbeatSubmessage, @socket.Addr)? {
  if self.pending_heartbeat_index >= self.pending_heartbeats.length() {
    return None
  }
  let result = self.pending_heartbeats[self.pending_heartbeat_index]
  self.pending_heartbeat_index += 1
  if self.pending_heartbeat_index == self.pending_heartbeats.length() {
    self.pending_heartbeats = []
    self.pending_heartbeat_index = 0
  }
  Some(result)
}

///|
/// Send already encoded reader control messages to every configured
/// destination, attempting all sends and returning the first failure.
async fn ReliableDataReaderSession::send_control_messages(
  self : ReliableDataReaderSession,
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
async fn ReliableDataReaderSession::acknowledge_heartbeat(
  self : ReliableDataReaderSession,
  heartbeat : @core.HeartbeatSubmessage,
) -> Result[Unit, @errors.RosError] {
  let acknacks = match self.state.acknacks_for_heartbeat(heartbeat) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let messages : Array[@core.Message] = []
  for acknack in acknacks {
    messages.push(
      acknack
      .to_message(self.guid_prefix, self.vendor_id)
      .with_destination_guid_prefix(self.writer_prefix),
    )
  }
  self.send_control_messages(messages)
}

///|
async fn ReliableDataReaderSession::acknowledge_heartbeat_frag(
  self : ReliableDataReaderSession,
  heartbeat : @core.HeartbeatFragSubmessage,
) -> Result[Unit, @errors.RosError] {
  let nackfrags = match self.state.nackfrags_for_heartbeat_frag(heartbeat) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let messages : Array[@core.Message] = []
  for nackfrag in nackfrags {
    messages.push(
      nackfrag
      .to_message(self.guid_prefix, self.vendor_id)
      .with_destination_guid_prefix(self.writer_prefix),
    )
  }
  self.send_control_messages(messages)
}

///|
/// Shared datagram/submessage dispatch used by all receive APIs. Accepted
/// samples are queued before any control send is attempted, so an ACK send
/// failure cannot discard an already accepted sample. Malformed submessages
/// are skipped; fatal socket/I/O errors are returned to the caller.
async fn ReliableDataReaderSession::process_message(
  self : ReliableDataReaderSession,
  message : @core.Message,
  source : @socket.Addr,
  control_writer : ReliableDataWriter?,
) -> Result[Array[(@core.HeartbeatSubmessage, @socket.Addr)], @errors.RosError] {
  let mut first_error : @errors.RosError? = None
  match control_writer {
    Some(writer) =>
      match writer.handle_control_message(message) {
        Ok(_) => ()
        Err(error) => first_error = Some(error)
      }
    None => ()
  }
  let accepted_heartbeats : Array[(@core.HeartbeatSubmessage, @socket.Addr)] = []
  let destinations = match transport_destination_contexts(message) {
    Ok(value) => value
    Err(_) => return Ok(accepted_heartbeats)
  }
  let submessages = message.submessages_view()
  let header_prefix = message.header().guid_prefix()
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !transport_destination_matches(
        destinations[index],
        Some(self.guid_prefix),
      ) {
      continue
    }
    match submessage.id() {
      Data => {
        if header_prefix != self.writer_prefix {
          continue
        }
        let data = match @core.DataSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        match self.state.accept_data(data) {
          Ok(Accepted) => self.pending_samples.push((data, source))
          Ok(Duplicate) => ()
          Err(_) => ()
        }
      }
      DataFrag => {
        if header_prefix != self.writer_prefix {
          continue
        }
        let fragment = match
          @core.DataFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        match self.state.accept_data_frag(fragment) {
          Ok(Some(data)) => self.pending_samples.push((data, source))
          Ok(None) => ()
          Err(_) => ()
        }
      }
      Gap => {
        if header_prefix != self.writer_prefix {
          continue
        }
        match @core.GapSubmessage::from_submessage(submessage) {
          Ok(gap) => ignore(self.state.accept_gap(gap))
          Err(_) => ()
        }
      }
      Heartbeat => {
        if header_prefix != self.writer_prefix {
          continue
        }
        let heartbeat = match
          @core.HeartbeatSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if (
            heartbeat.reader_id() != self.state.reader_id() &&
            heartbeat.reader_id() != @core.EntityId::unknown()
          ) ||
          heartbeat.writer_id() != self.state.writer_id() {
          continue
        }
        let ack_result = self.acknowledge_heartbeat(heartbeat)
        match ack_result {
          Ok(_) => accepted_heartbeats.push((heartbeat, source))
          Err(error) =>
            match first_error {
              None => first_error = Some(error)
              Some(_) => ()
            }
        }
      }
      HeartbeatFrag => {
        if header_prefix != self.writer_prefix {
          continue
        }
        let heartbeat = match
          @core.HeartbeatFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if (
            heartbeat.reader_id() != self.state.reader_id() &&
            heartbeat.reader_id() != @core.EntityId::unknown()
          ) ||
          heartbeat.writer_id() != self.state.writer_id() {
          continue
        }
        let ack_result = self.acknowledge_heartbeat_frag(heartbeat)
        match ack_result {
          Ok(_) => ()
          Err(error) =>
            match first_error {
              None => first_error = Some(error)
              Some(_) => ()
            }
        }
      }
      _ => ()
    }
  }
  match first_error {
    Some(error) => Err(error)
    None => Ok(accepted_heartbeats)
  }
}

///|
/// Number of accepted samples retained in the reader until the next drain.
fn ReliableDataReaderSession::pending_sample_count(
  self : ReliableDataReaderSession,
) -> Int32 {
  let remaining = self.pending_samples.length() - self.pending_sample_index
  if remaining < 0 {
    0
  } else {
    remaining
  }
}

///|
/// Upper bound on samples that `handle_message` may return for `message`,
/// including samples already retained from an earlier failed drain.
pub fn ReliableDataReaderSession::incoming_sample_upper_bound(
  self : ReliableDataReaderSession,
  message : @core.Message,
) -> Int32 {
  let mut count = self.pending_sample_count()
  let destinations = match transport_destination_contexts(message) {
    Ok(value) => value
    Err(_) => return count
  }
  let submessages = message.submessages_view()
  let header_prefix = message.header().guid_prefix()
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !transport_destination_matches(
        destinations[index],
        Some(self.guid_prefix),
      ) {
      continue
    }
    if header_prefix != self.writer_prefix {
      continue
    }
    match submessage.id() {
      Data =>
        match @core.DataSubmessage::from_submessage(submessage) {
          Ok(data) =>
            if (
                data.reader_id() == self.state.reader_id() ||
                data.reader_id() == @core.EntityId::unknown()
              ) &&
              data.writer_id() == self.state.writer_id() {
              count += 1
            }
          Err(_) => ()
        }
      DataFrag =>
        match @core.DataFragSubmessage::from_submessage(submessage) {
          Ok(fragment) =>
            if (
                fragment.reader_id() == self.state.reader_id() ||
                fragment.reader_id() == @core.EntityId::unknown()
              ) &&
              fragment.writer_id() == self.state.writer_id() {
              count += 1
            }
          Err(_) => ()
        }
      _ => ()
    }
  }
  count
}

///|
/// Process one datagram already received by the owner of the shared socket.
/// Duplicate DATA is never yielded; accepted samples stay queued if an ACK
/// send fails.
pub async fn ReliableDataReaderSession::handle_message(
  self : ReliableDataReaderSession,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Array[(@core.DataSubmessage, @socket.Addr)], @errors.RosError] {
  match self.process_message(message, source, None) {
    Ok(_) => Ok(self.drain_pending_samples())
    Err(message) => Err(message)
  }
}

///|
/// Synchronously accept DATA/DATA_FRAG/GAP submessages from one RTPS message
/// without sending any control responses.
///
/// Used by synchronous dispatch paths that cannot await socket sends. Control
/// and heartbeat submessages are ignored here and must be handled by the async
/// handler.
pub fn ReliableDataReaderSession::handle_data_message_sync(
  self : ReliableDataReaderSession,
  message : @core.Message,
  source : @socket.Addr,
) -> Array[(@core.DataSubmessage, @socket.Addr)] {
  let destinations = match transport_destination_contexts(message) {
    Ok(value) => value
    Err(_) => return self.drain_pending_samples()
  }
  let submessages = message.submessages_view()
  let header_prefix = message.header().guid_prefix()
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !transport_destination_matches(
        destinations[index],
        Some(self.guid_prefix),
      ) {
      continue
    }
    match submessage.id() {
      Data => {
        if header_prefix != self.writer_prefix {
          continue
        }
        let data = match @core.DataSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        match self.state.accept_data(data) {
          Ok(Accepted) => self.pending_samples.push((data, source))
          Ok(Duplicate) => ()
          Err(_) => ()
        }
      }
      DataFrag => {
        if header_prefix != self.writer_prefix {
          continue
        }
        let fragment = match
          @core.DataFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        match self.state.accept_data_frag(fragment) {
          Ok(Some(data)) => self.pending_samples.push((data, source))
          Ok(None) => ()
          Err(_) => ()
        }
      }
      Gap => {
        if header_prefix != self.writer_prefix {
          continue
        }
        match @core.GapSubmessage::from_submessage(submessage) {
          Ok(gap) => ignore(self.state.accept_gap(gap))
          Err(_) => ()
        }
      }
      _ => ()
    }
  }
  self.drain_pending_samples()
}

///|
/// Returns the DATA submessage, its RTPS sample identity, and the source
/// address. When `writer` is supplied, ACKNACK/NACK_FRAG messages for that
/// writer received on the same socket are handled while waiting.
pub async fn ReliableDataReaderSession::receive_data(
  self : ReliableDataReaderSession,
  writer? : ReliableDataWriter,
) -> Result[
  (@core.DataSubmessage, @core.SampleIdentity, @socket.Addr),
  @errors.RosError,
] {
  self.receive_next_data(writer)
}

///|
async fn ReliableDataReaderSession::receive_next_data(
  self : ReliableDataReaderSession,
  control_writer : ReliableDataWriter?,
) -> Result[
  (@core.DataSubmessage, @core.SampleIdentity, @socket.Addr),
  @errors.RosError,
] {
  while true {
    match self.take_pending_sample() {
      Some((data, source)) => {
        let identity = match data.sample_identity(self.writer_prefix) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        return Ok((data, identity, source))
      }
      None => ()
    }
    let (message, source) = match
      receive_rtps_message_skipping_malformed(self.socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match self.process_message(message, source, control_writer) {
      Ok(_) => ()
      Err(message) =>
        if self.pending_sample_count() == 0 {
          return Err(message)
        }
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("reliable reader stopped"))
  }
}

///|
/// When `writer` is supplied, ACKNACK/NACK_FRAG messages for that writer
/// received on the same socket are handled while waiting.
pub async fn ReliableDataReaderSession::receive_related_data(
  self : ReliableDataReaderSession,
  request_identity : @core.SampleIdentity,
  writer? : ReliableDataWriter,
) -> Result[(@core.DataSubmessage, @socket.Addr), @errors.RosError] {
  self.receive_next_related_data(request_identity, writer)
}

///|
async fn ReliableDataReaderSession::receive_next_related_data(
  self : ReliableDataReaderSession,
  request_identity : @core.SampleIdentity,
  control_writer : ReliableDataWriter?,
) -> Result[(@core.DataSubmessage, @socket.Addr), @errors.RosError] {
  while true {
    let (data, _, source) = match self.receive_next_data(control_writer) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let related = match data.related_sample_identity() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match related {
      Some(identity) if identity == request_identity =>
        return Ok((data, source))
      _ => ()
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("reliable related-data reader stopped"))
  }
}

///|
/// Receive a HEARTBEAT, acknowledge it, and return it to the caller.
pub async fn ReliableDataReaderSession::receive_heartbeat(
  self : ReliableDataReaderSession,
) -> Result[(@core.HeartbeatSubmessage, @socket.Addr), @errors.RosError] {
  while true {
    match self.take_pending_heartbeat() {
      Some(value) => return Ok(value)
      None => ()
    }
    let (message, source) = match
      receive_rtps_message_skipping_malformed(self.socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let heartbeats = match self.process_message(message, source, None) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for heartbeat in heartbeats {
      self.pending_heartbeats.push(heartbeat)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("reliable reader stopped"))
  }
}

///|
/// Return the number of samples accepted by the reader session.
pub fn ReliableDataReaderSession::sample_count(
  self : ReliableDataReaderSession,
) -> Int32 {
  self.state.sample_count()
}

///|
/// Return the number of sequence numbers still retained for duplicate checks.
pub fn ReliableDataReaderSession::retained_sample_count(
  self : ReliableDataReaderSession,
) -> Int32 {
  self.state.retained_sample_count()
}
