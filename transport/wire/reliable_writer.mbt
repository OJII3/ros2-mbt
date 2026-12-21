///|
const IPV4_MTU : Int32 = 1500

///|
const IPV4_HEADER_LENGTH : Int32 = 20

///|
const UDP_HEADER_LENGTH : Int32 = 8

///|
const IPV4_UDP_PAYLOAD_BUDGET : Int32 = IPV4_MTU -
  IPV4_HEADER_LENGTH -
  UDP_HEADER_LENGTH

///|
const RTPS_INFO_DESTINATION_BODY_LENGTH : Int32 = 12

///|
const RELIABLE_WRITER_FRAGMENT_DATAGRAM_OVERHEAD : Int32 = @core.HEADER_LENGTH +
  @core.SUBMESSAGE_HEADER_LENGTH +
  @core.DATA_FRAG_FIXED_BODY_LENGTH +
  @core.SUBMESSAGE_HEADER_LENGTH +
  RTPS_INFO_DESTINATION_BODY_LENGTH

///|
const RELIABLE_WRITER_FRAGMENT_DATAGRAM_HEADROOM : Int32 = 200

///|
const RELIABLE_WRITER_DATA_DATAGRAM_OVERHEAD : Int32 = @core.HEADER_LENGTH +
  @core.SUBMESSAGE_HEADER_LENGTH

///|
/// The caller drives HEARTBEAT transmission and passes decoded ACKNACKs to
/// `handle_acknack`. This keeps scheduling and socket receive ownership in the
/// application while providing the wire-level retransmission primitive.
const RELIABLE_WRITER_FRAGMENT_SIZE : Int32 = IPV4_UDP_PAYLOAD_BUDGET -
  RELIABLE_WRITER_FRAGMENT_DATAGRAM_OVERHEAD -
  RELIABLE_WRITER_FRAGMENT_DATAGRAM_HEADROOM

///|
fn reliable_writer_data_fits_datagram(data : @core.DataSubmessage) -> Bool {
  data.to_payload_length() + RELIABLE_WRITER_DATA_DATAGRAM_OVERHEAD <=
  RELIABLE_WRITER_FRAGMENT_SIZE
}

///|
/// A reliable sample prepared against the writer state but not yet committed.
pub struct ReliableWriterPreparedWrite {
  priv inner : @core.ReliablePreparedWrite
  priv identity : @core.SampleIdentity
}

///|
/// Return the sequence number reserved by the prepared sample.
pub fn ReliableWriterPreparedWrite::sequence_number(
  self : ReliableWriterPreparedWrite,
) -> Int64 {
  self.inner.sequence_number()
}

///|
/// Return the sample identity of the prepared sample.
pub fn ReliableWriterPreparedWrite::sample_identity(
  self : ReliableWriterPreparedWrite,
) -> @core.SampleIdentity {
  self.identity
}

///|
priv enum ReliableWriterControlEvent {
  ControlAckNack(@core.AckNackSubmessage)
  ControlNackFrag(@core.NackFragSubmessage)
}

///|
/// Reliable RTPS writer I/O wrapper around the sans-I/O core state machine.
pub struct ReliableDataWriter {
  priv socket : Udp
  priv destinations : Array[@socket.Addr]
  priv reader_prefix : @core.GuidPrefix?
  priv state : @core.ReliableDataWriterState
}

///|
fn reliable_data_writer_state_config(
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  first_sequence_number : Int64,
  reader_prefix : @core.GuidPrefix?,
) -> @core.ReliableDataWriterStateConfig {
  let base = @core.ReliableDataWriterStateConfig::new(
    guid_prefix, vendor_id, reader_id, writer_id, first_sequence_number,
  )
  {
    ..base,
    reader_prefix,
    fragment_size: RELIABLE_WRITER_FRAGMENT_SIZE,
    datagram_fit_overhead: RELIABLE_WRITER_DATA_DATAGRAM_OVERHEAD,
  }
}

///|
/// Create a reliable writer whose history is retained for retransmission.
pub fn ReliableDataWriter::new(
  config : RtpsWriterConfig,
) -> Result[ReliableDataWriter, @errors.RosError] {
  if config.destinations.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "a reliable RTPS writer requires at least one destination",
      ),
    )
  }
  let reader_prefix = config.reader_prefix
  let state = match
    @core.ReliableDataWriterState::new(
      reliable_data_writer_state_config(
        config.guid_prefix,
        config.vendor_id,
        config.reader_id,
        config.writer_id,
        config.first_sequence_number,
        reader_prefix,
      ),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    socket: config.socket,
    destinations: config.destinations.copy(),
    reader_prefix,
    state,
  })
}

///|
/// Return the next data sequence number.
pub fn ReliableDataWriter::next_sequence_number(
  self : ReliableDataWriter,
) -> Int64 {
  self.state.next_sequence_number()
}

///|
/// Return the next HEARTBEAT count value.
pub fn ReliableDataWriter::next_heartbeat_count(
  self : ReliableDataWriter,
) -> UInt32 {
  self.state.next_heartbeat_count()
}

///|
/// Return the vendor ID used in outgoing RTPS message headers.
pub fn ReliableDataWriter::vendor_id(
  self : ReliableDataWriter,
) -> @core.VendorId {
  self.state.vendor_id()
}

///|
/// Return the number of samples retained for retransmission.
pub fn ReliableDataWriter::history_length(self : ReliableDataWriter) -> Int32 {
  self.state.history_length()
}

///|
/// Return the authoritative serialized DATA bytes retained in history.
pub fn ReliableDataWriter::history_bytes(self : ReliableDataWriter) -> Int32 {
  self.state.history_bytes()
}

///|
/// Change the retained history capacity and eviction policy.
pub fn ReliableDataWriter::set_history_limits(
  self : ReliableDataWriter,
  max_samples : Int32,
  max_bytes : Int32,
  policy : @core.ReliableWriterHistoryPolicy,
) -> Result[Unit, @errors.RosError] {
  self.state.set_history_limits(max_samples, max_bytes, policy~)
}

///|
/// Retain at most `max_samples`/`max_bytes` and reject overflow writes.
pub fn ReliableDataWriter::set_keep_all_history_limits(
  self : ReliableDataWriter,
  max_samples : Int32,
  max_bytes : Int32,
) -> Result[Unit, @errors.RosError] {
  self.state.set_history_limits(max_samples, max_bytes, policy=KeepAll)
}

///|
/// Retain at most `max_samples`/`max_bytes` and evict oldest entries on overflow.
pub fn ReliableDataWriter::set_keep_last_history_limits(
  self : ReliableDataWriter,
  max_samples : Int32,
  max_bytes : Int32,
) -> Result[Unit, @errors.RosError] {
  self.state.set_history_limits(max_samples, max_bytes, policy=KeepLast)
}

///|
fn ReliableDataWriter::message_for_reader(
  self : ReliableDataWriter,
  message : @core.Message,
) -> @core.Message {
  match self.reader_prefix {
    Some(prefix) => message.with_destination_guid_prefix(prefix)
    None => message
  }
}

///|
async fn ReliableDataWriter::send_messages(
  self : ReliableDataWriter,
  messages : Array[@core.Message],
) -> Result[Unit, @errors.RosError] {
  let mut first_error : @errors.RosError? = None
  for message in messages {
    let message = self.message_for_reader(message)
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
fn ReliableDataWriter::prepare_core_write(
  self : ReliableDataWriter,
  prepared : @core.ReliablePreparedWrite,
) -> Result[ReliableWriterPreparedWrite, @errors.RosError] {
  let identity = match prepared.sample_identity(self.state.guid_prefix()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ inner: prepared, identity, })
}

///|
/// Prepare a payload write at the next sequence number without mutating state.
pub fn ReliableDataWriter::prepare_write(
  self : ReliableDataWriter,
  serialized_payload : Bytes,
  related_sample_identity? : @core.SampleIdentity,
) -> Result[ReliableWriterPreparedWrite, @errors.RosError] {
  let prepared = match
    self.state.prepare_write(serialized_payload, related_sample_identity?) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.prepare_core_write(prepared)
}

///|
/// Prepare a payload write at an explicit sequence number without mutating state.
pub fn ReliableDataWriter::prepare_write_at(
  self : ReliableDataWriter,
  sequence_number : Int64,
  serialized_payload : Bytes,
  related_sample_identity? : @core.SampleIdentity,
) -> Result[ReliableWriterPreparedWrite, @errors.RosError] {
  let prepared = match
    self.state.prepare_write_at(
      sequence_number,
      serialized_payload,
      related_sample_identity?,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.prepare_core_write(prepared)
}

///|
/// Commit a prepared write into retained history.
pub fn ReliableDataWriter::commit_prepared_write(
  self : ReliableDataWriter,
  prepared : ReliableWriterPreparedWrite,
) -> Result[Unit, @errors.RosError] {
  self.state.commit_write(prepared.inner)
}

///|
/// Encode and send a prepared write to every destination.
pub async fn ReliableDataWriter::send_prepared_write(
  self : ReliableDataWriter,
  prepared : ReliableWriterPreparedWrite,
) -> Result[Unit, @errors.RosError] {
  let messages = match self.state.messages_for_prepared(prepared.inner) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.send_messages(messages)
}

///|
/// Compose a payload, commit it to history, and send it to all destinations.
///
/// Once preparation succeeds the sequence number is consumed and the complete
/// sample is retained in history before any socket I/O. Every destination and
/// fragment is attempted even if an earlier send fails, so an unreachable
/// locator does not block healthy destinations. `Err` reports the first send
/// failure; partial delivery may already have happened, and the retained sample
/// remains available for retransmission. The next write always uses a fresh
/// sequence number. Preparation failures do not advance the sequence number.
pub async fn ReliableDataWriter::write(
  self : ReliableDataWriter,
  serialized_payload : Bytes,
  related_sample_identity? : @core.SampleIdentity,
) -> Result[@core.SampleIdentity, @errors.RosError] {
  let prepared = match
    self.prepare_write(serialized_payload, related_sample_identity?) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let messages = match self.state.messages_for_prepared(prepared.inner) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match self.state.commit_write(prepared.inner) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  match self.send_messages(messages) {
    Ok(_) => Ok(prepared.identity)
    Err(error) => Err(error)
  }
}

///|
/// All destinations and fragment heartbeats are attempted even if an earlier
/// send fails; the first send error is returned without advancing the
/// heartbeat count. Accepted history is never discarded by heartbeat failure.
pub async fn ReliableDataWriter::send_heartbeat(
  self : ReliableDataWriter,
) -> Result[Unit, @errors.RosError] {
  let messages = match self.state.heartbeat_messages() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if messages.length() == 0 {
    return Ok(())
  }
  match self.send_messages(messages) {
    Ok(_) => {
      self.state.commit_heartbeat()
      Ok(())
    }
    Err(error) => Err(error)
  }
}

///|
async fn ReliableDataWriter::apply_control_plan(
  self : ReliableDataWriter,
  plan : @core.ReliableWriterControlPlan,
) -> Result[Unit, @errors.RosError] {
  if !plan.handled() {
    return Ok(())
  }
  let messages = plan.messages()
  match self.send_messages(messages) {
    Ok(_) => self.state.commit_control_plan(plan)
    Err(error) => Err(error)
  }
}

///|
/// All requested retransmissions are attempted even if an earlier send fails;
/// the first send error is returned without releasing acknowledged history or
/// consuming the control count so a retry can resend.
pub async fn ReliableDataWriter::handle_acknack(
  self : ReliableDataWriter,
  acknack : @core.AckNackSubmessage,
) -> Result[Unit, @errors.RosError] {
  let plan = match self.state.plan_acknack(None, acknack) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.apply_control_plan(plan)
}

///|
/// All requested retransmissions are attempted even if an earlier send fails;
/// the first send error is returned.
pub async fn ReliableDataWriter::handle_nackfrag(
  self : ReliableDataWriter,
  nackfrag : @core.NackFragSubmessage,
) -> Result[Unit, @errors.RosError] {
  let plan = match self.state.plan_nackfrag(None, nackfrag) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.apply_control_plan(plan)
}

///|
/// Shared datagram dispatch for receive APIs. Malformed submessages are
/// discarded and stale/spoofed controls are ignored by the core state.
async fn ReliableDataWriter::process_control_message(
  self : ReliableDataWriter,
  message : @core.Message,
  accept_acknack : Bool,
  accept_nackfrag : Bool,
) -> Result[(Bool, ReliableWriterControlEvent?), @errors.RosError] {
  let destinations = match transport_destination_contexts(message) {
    Ok(value) => value
    Err(_) => return Ok((false, None))
  }
  let submessages = message.submessages_view()
  let mut handled = false
  let mut event : ReliableWriterControlEvent? = None
  let mut first_error : @errors.RosError? = None
  let header_prefix = message.header().guid_prefix()
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !transport_destination_matches(
        destinations[index],
        Some(self.state.guid_prefix()),
      ) {
      continue
    }
    match submessage.id() {
      AckNack if accept_acknack => {
        let acknack = match
          @core.AckNackSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if acknack.writer_id() != self.state.writer_id() ||
          acknack.reader_id() != self.state.reader_id() {
          continue
        }
        let plan = match self.state.plan_acknack(Some(header_prefix), acknack) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        if !plan.handled() {
          continue
        }
        match self.apply_control_plan(plan) {
          Ok(_) => {
            handled = true
            event = Some(ControlAckNack(acknack))
          }
          Err(error) =>
            match first_error {
              None => first_error = Some(error)
              Some(_) => ()
            }
        }
      }
      NackFrag if accept_nackfrag => {
        let nackfrag = match
          @core.NackFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if nackfrag.writer_id() != self.state.writer_id() ||
          nackfrag.reader_id() != self.state.reader_id() {
          continue
        }
        let plan = match
          self.state.plan_nackfrag(Some(header_prefix), nackfrag) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        if !plan.handled() {
          continue
        }
        match self.apply_control_plan(plan) {
          Ok(_) => {
            handled = true
            event = Some(ControlNackFrag(nackfrag))
          }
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
    None => Ok((handled, event))
  }
}

///|
/// Receive one ACKNACK from the socket and retransmit its requested samples.
/// Malformed datagrams and stale controls are discarded without killing the
/// receive loop.
pub async fn ReliableDataWriter::receive_acknack(
  self : ReliableDataWriter,
) -> Result[(@core.AckNackSubmessage, @socket.Addr), @errors.RosError] {
  while true {
    let (message, source) = match
      receive_rtps_message_skipping_malformed(self.socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match self.process_control_message(message, true, false) {
      Ok((true, Some(ControlAckNack(acknack)))) => return Ok((acknack, source))
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("reliable writer stopped"))
  }
}

///|
/// Receive one NACK_FRAG and retransmit its requested fragments.
pub async fn ReliableDataWriter::receive_nackfrag(
  self : ReliableDataWriter,
) -> Result[(@core.NackFragSubmessage, @socket.Addr), @errors.RosError] {
  while true {
    let (message, source) = match
      receive_rtps_message_skipping_malformed(self.socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match self.process_control_message(message, false, true) {
      Ok((true, Some(ControlNackFrag(nackfrag)))) =>
        return Ok((nackfrag, source))
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("reliable writer stopped"))
  }
}

///|
/// Receive either reliable-reader control message and retransmit its requests.
///
/// This is useful for an application task that shares one socket with the
/// writer: a fragmented sample may require both ACKNACK and NACK_FRAG handling.
pub async fn ReliableDataWriter::receive_control(
  self : ReliableDataWriter,
) -> Result[Unit, @errors.RosError] {
  while true {
    let (message, _) = match
      receive_rtps_message_skipping_malformed(self.socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match self.process_control_message(message, true, true) {
      Ok((true, _)) => return Ok(())
      Ok((false, _)) => ()
      Err(message) => return Err(message)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("reliable writer stopped"))
  }
}

///|
/// Return whether `message` contains control traffic matching this writer.
/// Used to reserve queued-control capacity before mutating writer state.
pub fn ReliableDataWriter::has_incoming_control_message(
  self : ReliableDataWriter,
  message : @core.Message,
) -> Bool {
  let destinations = match transport_destination_contexts(message) {
    Ok(value) => value
    Err(_) => return false
  }
  let submessages = message.submessages_view()
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !transport_destination_matches(
        destinations[index],
        Some(self.state.guid_prefix()),
      ) {
      continue
    }
    match submessage.id() {
      AckNack =>
        match @core.AckNackSubmessage::from_submessage(submessage) {
          Ok(acknack) =>
            if acknack.writer_id() == self.state.writer_id() &&
              acknack.reader_id() == self.state.reader_id() {
              return true
            }
          Err(_) => ()
        }
      NackFrag =>
        match @core.NackFragSubmessage::from_submessage(submessage) {
          Ok(nackfrag) =>
            if nackfrag.writer_id() == self.state.writer_id() &&
              nackfrag.reader_id() == self.state.reader_id() {
              return true
            }
          Err(_) => ()
        }
      _ => ()
    }
  }
  false
}

///|
/// Handle one control datagram when the caller owns socket dispatch.
pub async fn ReliableDataWriter::handle_control_message(
  self : ReliableDataWriter,
  message : @core.Message,
) -> Result[Bool, @errors.RosError] {
  let (handled, _) = match self.process_control_message(message, true, true) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(handled)
}
