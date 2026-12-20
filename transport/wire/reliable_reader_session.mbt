///|
/// HEARTBEAT submessages are acknowledged internally. The caller receives
/// only DATA samples, so unrelated RTPS traffic can share the same socket.
pub struct ReliableDataReaderSession {
  priv socket : Udp
  priv guid_prefix : @rtps.GuidPrefix
  priv vendor_id : @rtps.VendorId
  priv destinations : Array[@socket.Addr]
  priv writer_prefix : @rtps.GuidPrefix
  priv state : ReliableDataReader
  priv mut pending_samples : Array[(@rtps.DataSubmessage, @socket.Addr)]
  priv mut pending_sample_index : Int32
  priv mut pending_heartbeats : Array[(@rtps.HeartbeatSubmessage, @socket.Addr)]
  priv mut pending_heartbeat_index : Int32
}

///|
/// `socket` is borrowed; the caller retains ownership and closes it.
pub(all) struct RtpsPublicationReaderConfig {
  socket : Udp
  guid_prefix : @rtps.GuidPrefix
  vendor_id : @rtps.VendorId
  reader_id : @rtps.EntityId
  publication : @rtps.SedpEndpointData
}

///|
/// Create a reliable reader for a discovered SEDP publication.
pub fn ReliableDataReaderSession::new_for_publication(
  config : RtpsPublicationReaderConfig,
) -> Result[ReliableDataReaderSession, @errors.RosError] {
  let publication = config.publication
  if publication.kind() != Publication {
    return Err(
      @errors.RosError::invalid_argument(
        "a reliable reader target must be an SEDP publication",
      ),
    )
  }
  let unicast_locators = publication.unicast_locators()
  let locators = if unicast_locators.length() > 0 {
    unicast_locators
  } else {
    publication.multicast_locators()
  }
  if locators.length() == 0 {
    return Err(
      @errors.RosError::not_found(
        "the discovered publication has no UDP locators",
      ),
    )
  }
  let destinations = match udp_locator_to_addrs(locators) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer_id = publication.endpoint_guid().entity_id()
  Ok({
    socket: config.socket,
    guid_prefix: config.guid_prefix,
    vendor_id: config.vendor_id,
    destinations,
    writer_prefix: publication.endpoint_guid().prefix(),
    state: ReliableDataReader::new(config.reader_id, writer_id),
    pending_samples: [],
    pending_sample_index: 0,
    pending_heartbeats: [],
    pending_heartbeat_index: 0,
  })
}

///|
fn ReliableDataReaderSession::take_pending_sample(
  self : ReliableDataReaderSession,
) -> (@rtps.DataSubmessage, @socket.Addr)? {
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
) -> Array[(@rtps.DataSubmessage, @socket.Addr)] {
  let result : Array[(@rtps.DataSubmessage, @socket.Addr)] = []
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
) -> (@rtps.HeartbeatSubmessage, @socket.Addr)? {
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
async fn ReliableDataReaderSession::acknowledge_heartbeat(
  self : ReliableDataReaderSession,
  heartbeat : @rtps.HeartbeatSubmessage,
) -> Result[Unit, @errors.RosError] {
  let acknacks = match self.state.acknacks_for_heartbeat(heartbeat) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let messages : Array[@rtps.Message] = []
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
  heartbeat : @rtps.HeartbeatFragSubmessage,
) -> Result[Unit, @errors.RosError] {
  let nackfrags = match self.state.nackfrags_for_heartbeat_frag(heartbeat) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let messages : Array[@rtps.Message] = []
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
  message : @rtps.Message,
  source : @socket.Addr,
  control_writer : ReliableDataWriter?,
) -> Result[Array[(@rtps.HeartbeatSubmessage, @socket.Addr)], @errors.RosError] {
  match control_writer {
    Some(writer) => ignore(writer.handle_control_message(message))
    None => ()
  }
  let accepted_heartbeats : Array[(@rtps.HeartbeatSubmessage, @socket.Addr)] = []
  let destinations = match transport_destination_contexts(message) {
    Ok(value) => value
    Err(_) => return Ok(accepted_heartbeats)
  }
  let submessages = message.submessages()
  let header_prefix = message.header().guid_prefix()
  let mut first_error : @errors.RosError? = None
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
        let data = match @rtps.DataSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        match self.state.accept_data(data) {
          Ok(Accepted) => self.pending_samples.push((data, source))
          Ok(Duplicate | OutOfWindow) => ()
          Err(_) => ()
        }
      }
      DataFrag => {
        if header_prefix != self.writer_prefix {
          continue
        }
        let fragment = match
          @rtps.DataFragSubmessage::from_submessage(submessage) {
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
        match @rtps.GapSubmessage::from_submessage(submessage) {
          Ok(gap) => ignore(self.state.accept_gap(gap))
          Err(_) => ()
        }
      }
      Heartbeat => {
        if header_prefix != self.writer_prefix {
          continue
        }
        let heartbeat = match
          @rtps.HeartbeatSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if (
            heartbeat.reader_id() != self.state.reader_id() &&
            heartbeat.reader_id() != @rtps.EntityId::unknown()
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
          @rtps.HeartbeatFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if (
            heartbeat.reader_id() != self.state.reader_id() &&
            heartbeat.reader_id() != @rtps.EntityId::unknown()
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
/// Process one datagram already received by the owner of the shared socket.
/// Duplicate DATA is never yielded; accepted samples stay queued if an ACK
/// send fails.
pub async fn ReliableDataReaderSession::handle_message(
  self : ReliableDataReaderSession,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[Array[(@rtps.DataSubmessage, @socket.Addr)], @errors.RosError] {
  match self.process_message(message, source, None) {
    Ok(_) => Ok(self.drain_pending_samples())
    Err(message) => Err(message)
  }
}

///|
/// Returns the DATA submessage, its RTPS sample identity, and the source
/// address. When `writer` is supplied, ACKNACK/NACK_FRAG messages for that
/// writer received on the same socket are handled while waiting.
pub async fn ReliableDataReaderSession::receive_data(
  self : ReliableDataReaderSession,
  writer? : ReliableDataWriter,
) -> Result[
  (@rtps.DataSubmessage, @rtps.SampleIdentity, @socket.Addr),
  @errors.RosError,
] {
  self.receive_next_data(writer)
}

///|
async fn ReliableDataReaderSession::receive_next_data(
  self : ReliableDataReaderSession,
  control_writer : ReliableDataWriter?,
) -> Result[
  (@rtps.DataSubmessage, @rtps.SampleIdentity, @socket.Addr),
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
      Err(_) => ()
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
  request_identity : @rtps.SampleIdentity,
  writer? : ReliableDataWriter,
) -> Result[(@rtps.DataSubmessage, @socket.Addr), @errors.RosError] {
  self.receive_next_related_data(request_identity, writer)
}

///|
async fn ReliableDataReaderSession::receive_next_related_data(
  self : ReliableDataReaderSession,
  request_identity : @rtps.SampleIdentity,
  control_writer : ReliableDataWriter?,
) -> Result[(@rtps.DataSubmessage, @socket.Addr), @errors.RosError] {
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
) -> Result[(@rtps.HeartbeatSubmessage, @socket.Addr), @errors.RosError] {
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
