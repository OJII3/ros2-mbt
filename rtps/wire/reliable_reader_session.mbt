///|
/// HEARTBEAT submessages are acknowledged internally. The caller receives
/// only DATA samples, so unrelated RTPS traffic can share the same socket.
pub struct ReliableDataReaderSession {
  priv socket : Udp
  priv destinations : Array[@socket.Addr]
  priv state : @core.ReliableReaderSessionState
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
  let destinations : Array[@core.Locator] = []
  for destination in config.destinations {
    match ddsi_udp_locator(destination) {
      Ok(locator) => destinations.push(locator)
      Err(message) => return Err(message)
    }
  }
  let state = match
    @core.ReliableReaderSessionState::new({
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      reader_id: config.reader_id,
      writer_id: config.writer_id,
      writer_prefix: config.writer_prefix,
      destinations,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ socket: config.socket, destinations: config.destinations.copy(), state, })
}

///|
/// Convert a source locator produced by the sans-I/O state back into a socket
/// address. The state only stores locators derived from UDP/IPv4 addresses.
fn socket_addr_of_locator(locator : @core.Locator) -> @socket.Addr {
  let address = locator.address()
  let ip : UInt32 = (address[12].to_int().reinterpret_as_uint() << 24) |
    (address[13].to_int().reinterpret_as_uint() << 16) |
    (address[14].to_int().reinterpret_as_uint() << 8) |
    address[15].to_int().reinterpret_as_uint()
  udp_ipv4_addr(ip, locator.port().reinterpret_as_int())
}

///|
fn ReliableDataReaderSession::take_pending_sample(
  self : ReliableDataReaderSession,
) -> (@core.DataSubmessage, @socket.Addr)? {
  match self.state.take_pending_sample() {
    Some((data, locator)) => Some((data, socket_addr_of_locator(locator)))
    None => None
  }
}

///|
fn ReliableDataReaderSession::drain_pending_samples(
  self : ReliableDataReaderSession,
) -> Array[(@core.DataSubmessage, @socket.Addr)] {
  let result : Array[(@core.DataSubmessage, @socket.Addr)] = []
  for (data, locator) in self.state.drain_pending_samples() {
    result.push((data, socket_addr_of_locator(locator)))
  }
  result
}

///|
fn ReliableDataReaderSession::take_pending_heartbeat(
  self : ReliableDataReaderSession,
) -> (@core.HeartbeatSubmessage, @socket.Addr)? {
  match self.state.take_pending_heartbeat() {
    Some((heartbeat, locator)) =>
      Some((heartbeat, socket_addr_of_locator(locator)))
    None => None
  }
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
/// Shared datagram/submessage dispatch used by all receive APIs. Accepted
/// samples are queued by the sans-I/O state before any control send is
/// attempted, so an ACK send failure cannot discard an already accepted sample.
/// Malformed submessages are skipped; fatal socket/I/O errors are returned to
/// the caller.
async fn ReliableDataReaderSession::process_message(
  self : ReliableDataReaderSession,
  message : @core.Message,
  source : @socket.Addr,
  control_writer : ReliableDataWriter?,
) -> Result[Array[(@core.HeartbeatSubmessage, @core.Locator)], @errors.RosError] {
  let mut first_error : @errors.RosError? = None
  match control_writer {
    Some(writer) =>
      match writer.handle_control_message(message) {
        Ok(_) => ()
        Err(error) => first_error = Some(error)
      }
    None => ()
  }
  let source_locator = match ddsi_udp_locator(source) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let outcome = self.state.process_message(message, source_locator)
  match outcome.error() {
    Some(error) =>
      match first_error {
        None => first_error = Some(error)
        Some(_) => ()
      }
    None => ()
  }
  match self.send_control_messages(outcome.control_messages()) {
    Ok(_) => ()
    Err(error) =>
      match first_error {
        None => first_error = Some(error)
        Some(_) => ()
      }
  }
  match first_error {
    Some(error) => Err(error)
    None => Ok(outcome.accepted_heartbeats())
  }
}

///|
/// Upper bound on samples that `handle_message` may return for `message`,
/// including samples already retained from an earlier failed drain.
pub fn ReliableDataReaderSession::incoming_sample_upper_bound(
  self : ReliableDataReaderSession,
  message : @core.Message,
) -> Int32 {
  self.state.incoming_sample_upper_bound(message)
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
  let source_locator = match ddsi_udp_locator(source) {
    Ok(value) => value
    Err(_) => return self.drain_pending_samples()
  }
  let samples = self.state.handle_data_message_sync(message, source_locator)
  let result : Array[(@core.DataSubmessage, @socket.Addr)] = []
  for (data, locator) in samples {
    result.push((data, socket_addr_of_locator(locator)))
  }
  result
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
        let identity = match data.sample_identity(self.state.writer_prefix()) {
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
        if self.state.pending_sample_count() == 0 {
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
    for (heartbeat, locator) in heartbeats {
      self.state.push_pending_heartbeat(heartbeat, locator)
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
