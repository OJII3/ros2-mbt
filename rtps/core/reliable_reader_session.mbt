///|
/// Outcome of processing one RTPS message in the sans-I/O reliable reader
/// session state.
pub struct ReliableReaderSessionOutcome {
  priv control_messages : Array[Message]
  priv accepted_heartbeats : Array[(HeartbeatSubmessage, Locator)]
  priv error : @errors.RosError?
}

///|
/// Return the control messages generated for the processed datagram.
pub fn ReliableReaderSessionOutcome::control_messages(
  self : ReliableReaderSessionOutcome,
) -> Array[Message] {
  self.control_messages
}

///|
/// Return the HEARTBEAT submessages accepted from the processed datagram.
pub fn ReliableReaderSessionOutcome::accepted_heartbeats(
  self : ReliableReaderSessionOutcome,
) -> Array[(HeartbeatSubmessage, Locator)] {
  self.accepted_heartbeats
}

///|
/// Return the first protocol/state error raised while processing the message.
pub fn ReliableReaderSessionOutcome::error(
  self : ReliableReaderSessionOutcome,
) -> @errors.RosError? {
  self.error
}

///|
/// Sans-I/O reliable RTPS reader session state for one remote writer.
///
/// The caller owns the socket: it receives datagrams, feeds decoded messages
/// to `process_message`, sends the returned control messages to the configured
/// destinations, and drains accepted samples and heartbeats.
pub struct ReliableReaderSessionState {
  priv guid_prefix : GuidPrefix
  priv vendor_id : VendorId
  priv destinations : Array[Locator]
  priv writer_prefix : GuidPrefix
  priv state : ReliableDataReader
  priv mut pending_samples : Array[(DataSubmessage, Locator)]
  priv mut pending_sample_index : Int32
  priv mut pending_heartbeats : Array[(HeartbeatSubmessage, Locator)]
  priv mut pending_heartbeat_index : Int32
}

///|
/// Wire-level identity and destination locators for a sans-I/O reliable
/// reader session state.
pub(all) struct ReliableReaderSessionStateConfig {
  guid_prefix : GuidPrefix
  vendor_id : VendorId
  reader_id : EntityId
  writer_id : EntityId
  writer_prefix : GuidPrefix
  destinations : Array[Locator]
}

///|
/// Create a reliable reader session state with explicit identity and
/// destination locators.
pub fn ReliableReaderSessionState::new(
  config : ReliableReaderSessionStateConfig,
) -> Result[ReliableReaderSessionState, @errors.RosError] {
  if config.destinations.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "a reliable RTPS reader requires at least one destination",
      ),
    )
  }
  Ok({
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
/// Return the local participant GUID prefix.
pub fn ReliableReaderSessionState::guid_prefix(
  self : ReliableReaderSessionState,
) -> GuidPrefix {
  self.guid_prefix
}

///|
/// Return the vendor ID used in outgoing RTPS headers.
pub fn ReliableReaderSessionState::vendor_id(
  self : ReliableReaderSessionState,
) -> VendorId {
  self.vendor_id
}

///|
/// Return the remote writer GUID prefix accepted by this session.
pub fn ReliableReaderSessionState::writer_prefix(
  self : ReliableReaderSessionState,
) -> GuidPrefix {
  self.writer_prefix
}

///|
/// Return the destination locators for generated control messages.
pub fn ReliableReaderSessionState::destinations(
  self : ReliableReaderSessionState,
) -> Array[Locator] {
  self.destinations.copy()
}

///|
/// Take the next accepted sample and its source locator, if any.
pub fn ReliableReaderSessionState::take_pending_sample(
  self : ReliableReaderSessionState,
) -> (DataSubmessage, Locator)? {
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
/// Drain every accepted sample retained by the session and its source locator.
pub fn ReliableReaderSessionState::drain_pending_samples(
  self : ReliableReaderSessionState,
) -> Array[(DataSubmessage, Locator)] {
  let result : Array[(DataSubmessage, Locator)] = []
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
/// Take the next accepted HEARTBEAT and its source locator, if any.
pub fn ReliableReaderSessionState::take_pending_heartbeat(
  self : ReliableReaderSessionState,
) -> (HeartbeatSubmessage, Locator)? {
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
/// Retain an accepted HEARTBEAT for `take_pending_heartbeat`.
pub fn ReliableReaderSessionState::push_pending_heartbeat(
  self : ReliableReaderSessionState,
  heartbeat : HeartbeatSubmessage,
  source : Locator,
) -> Unit {
  self.pending_heartbeats.push((heartbeat, source))
}

///|
/// Process one RTPS message and generate any reader control messages.
///
/// Accepted samples are queued before control messages are sent by the caller,
/// so a send failure cannot discard an already accepted sample. Malformed
/// submessages are skipped; protocol/state errors are reported through
/// `ReliableReaderSessionOutcome::error` after all submessages are processed.
pub fn ReliableReaderSessionState::process_message(
  self : ReliableReaderSessionState,
  message : Message,
  source : Locator,
) -> ReliableReaderSessionOutcome {
  let control_messages : Array[Message] = []
  let accepted_heartbeats : Array[(HeartbeatSubmessage, Locator)] = []
  let mut first_error : @errors.RosError? = None
  let destinations = match destination_contexts(message) {
    Ok(value) => value
    Err(_) => return { control_messages, accepted_heartbeats, error: None, }
  }
  let submessages = message.submessages_view()
  let header_prefix = message.header().guid_prefix()
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !destination_matches(destinations[index], Some(self.guid_prefix)) {
      continue
    }
    match submessage.id() {
      Data => {
        if header_prefix != self.writer_prefix {
          continue
        }
        let data = match DataSubmessage::from_submessage(submessage) {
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
        let fragment = match DataFragSubmessage::from_submessage(submessage) {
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
        match GapSubmessage::from_submessage(submessage) {
          Ok(gap) => ignore(self.state.accept_gap(gap))
          Err(_) => ()
        }
      }
      Heartbeat => {
        if header_prefix != self.writer_prefix {
          continue
        }
        let heartbeat = match HeartbeatSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if (
            heartbeat.reader_id() != self.state.reader_id() &&
            heartbeat.reader_id() != EntityId::unknown()
          ) ||
          heartbeat.writer_id() != self.state.writer_id() {
          continue
        }
        match self.state.acknacks_for_heartbeat(heartbeat) {
          Ok(acknacks) => {
            for acknack in acknacks {
              control_messages.push(
                acknack
                .to_message(self.guid_prefix, self.vendor_id)
                .with_destination_guid_prefix(self.writer_prefix),
              )
            }
            accepted_heartbeats.push((heartbeat, source))
          }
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
          HeartbeatFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if (
            heartbeat.reader_id() != self.state.reader_id() &&
            heartbeat.reader_id() != EntityId::unknown()
          ) ||
          heartbeat.writer_id() != self.state.writer_id() {
          continue
        }
        match self.state.nackfrags_for_heartbeat_frag(heartbeat) {
          Ok(nackfrags) =>
            for nackfrag in nackfrags {
              control_messages.push(
                nackfrag
                .to_message(self.guid_prefix, self.vendor_id)
                .with_destination_guid_prefix(self.writer_prefix),
              )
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
  { control_messages, accepted_heartbeats, error: first_error, }
}

///|
/// Number of accepted samples retained in the reader until the next drain.
pub fn ReliableReaderSessionState::pending_sample_count(
  self : ReliableReaderSessionState,
) -> Int32 {
  let remaining = self.pending_samples.length() - self.pending_sample_index
  if remaining < 0 {
    0
  } else {
    remaining
  }
}

///|
/// Upper bound on samples that `process_message` may yield for `message`,
/// including samples already retained from an earlier failed drain.
pub fn ReliableReaderSessionState::incoming_sample_upper_bound(
  self : ReliableReaderSessionState,
  message : Message,
) -> Int32 {
  let mut count = self.pending_sample_count()
  let destinations = match destination_contexts(message) {
    Ok(value) => value
    Err(_) => return count
  }
  let submessages = message.submessages_view()
  let header_prefix = message.header().guid_prefix()
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !destination_matches(destinations[index], Some(self.guid_prefix)) {
      continue
    }
    if header_prefix != self.writer_prefix {
      continue
    }
    match submessage.id() {
      Data =>
        match DataSubmessage::from_submessage(submessage) {
          Ok(data) =>
            if (
                data.reader_id() == self.state.reader_id() ||
                data.reader_id() == EntityId::unknown()
              ) &&
              data.writer_id() == self.state.writer_id() {
              count += 1
            }
          Err(_) => ()
        }
      DataFrag =>
        match DataFragSubmessage::from_submessage(submessage) {
          Ok(fragment) =>
            if (
                fragment.reader_id() == self.state.reader_id() ||
                fragment.reader_id() == EntityId::unknown()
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
/// Synchronously accept DATA/DATA_FRAG/GAP submessages from one RTPS message
/// without generating control responses.
pub fn ReliableReaderSessionState::handle_data_message_sync(
  self : ReliableReaderSessionState,
  message : Message,
  source : Locator,
) -> Array[(DataSubmessage, Locator)] {
  let destinations = match destination_contexts(message) {
    Ok(value) => value
    Err(_) => return self.drain_pending_samples()
  }
  let submessages = message.submessages_view()
  let header_prefix = message.header().guid_prefix()
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !destination_matches(destinations[index], Some(self.guid_prefix)) {
      continue
    }
    match submessage.id() {
      Data => {
        if header_prefix != self.writer_prefix {
          continue
        }
        let data = match DataSubmessage::from_submessage(submessage) {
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
        let fragment = match DataFragSubmessage::from_submessage(submessage) {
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
        match GapSubmessage::from_submessage(submessage) {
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
/// Return the number of samples accepted by the reader session.
pub fn ReliableReaderSessionState::sample_count(
  self : ReliableReaderSessionState,
) -> Int32 {
  self.state.sample_count()
}

///|
/// Return the number of sequence numbers still retained for duplicate checks.
pub fn ReliableReaderSessionState::retained_sample_count(
  self : ReliableReaderSessionState,
) -> Int32 {
  self.state.retained_sample_count()
}
