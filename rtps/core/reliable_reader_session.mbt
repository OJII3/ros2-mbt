///|
pub struct ReliableReaderSessionOutcome {
  priv control_messages : Array[Message]
  priv accepted_heartbeats : Array[(HeartbeatSubmessage, Locator)]
  priv error : @errors.RosError?
}

///|
pub fn ReliableReaderSessionOutcome::control_messages(
  self : ReliableReaderSessionOutcome,
) -> Array[Message] {
  self.control_messages
}

///|
pub fn ReliableReaderSessionOutcome::accepted_heartbeats(
  self : ReliableReaderSessionOutcome,
) -> Array[(HeartbeatSubmessage, Locator)] {
  self.accepted_heartbeats
}

///|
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
/// destinations, and drains accepted samples and heartbeats. `plan_message`
/// plus `commit_plan` is the same pipeline with the reader's control counts
/// and acknowledged bound applied only after the caller sent the messages.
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
pub(all) struct ReliableReaderSessionStateConfig {
  guid_prefix : GuidPrefix
  vendor_id : VendorId
  reader_id : EntityId
  writer_id : EntityId
  writer_prefix : GuidPrefix
  destinations : Array[Locator]
}

///|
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
pub fn ReliableReaderSessionState::guid_prefix(
  self : ReliableReaderSessionState,
) -> GuidPrefix {
  self.guid_prefix
}

///|
pub fn ReliableReaderSessionState::vendor_id(
  self : ReliableReaderSessionState,
) -> VendorId {
  self.vendor_id
}

///|
pub fn ReliableReaderSessionState::writer_prefix(
  self : ReliableReaderSessionState,
) -> GuidPrefix {
  self.writer_prefix
}

///|
pub fn ReliableReaderSessionState::destinations(
  self : ReliableReaderSessionState,
) -> Array[Locator] {
  self.destinations.copy()
}

///|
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
pub fn ReliableReaderSessionState::push_pending_heartbeat(
  self : ReliableReaderSessionState,
  heartbeat : HeartbeatSubmessage,
  source : Locator,
) -> Unit {
  self.pending_heartbeats.push((heartbeat, source))
}

///|
/// Accept one decoded DATA, DATA_FRAG or GAP submessage into the session state.
/// DATA and DATA_FRAG are queued on acceptance; GAP only updates the receive
/// state. Heartbeat kinds are ignored here because `process_message` turns them
/// into control messages.
fn ReliableReaderSessionState::accept_sample_submessage(
  self : ReliableReaderSessionState,
  decoded : DecodedReaderSubmessage,
  source : Locator,
) -> Unit {
  match decoded {
    DecodedData(data) =>
      match self.state.accept_data(data) {
        Ok(Accepted) => self.pending_samples.push((data, source))
        Ok(Duplicate) => ()
        Err(_) => ()
      }
    DecodedDataFrag(fragment) =>
      match self.state.accept_data_frag(fragment) {
        Ok(Some(data)) => self.pending_samples.push((data, source))
        Ok(None) => ()
        Err(_) => ()
      }
    DecodedGap(gap) => ignore(self.state.accept_gap(gap))
    DecodedHeartbeat(_) | DecodedHeartbeatFrag(_) => ()
  }
}

///|
/// A response to one RTPS message that has not been committed yet: the
/// control messages to send, the heartbeats that were accepted, and the reader
/// state changes that `ReliableReaderSessionState::commit_plan` installs.
///
/// Accepted samples are already queued when the plan is built. A plan that is
/// never committed leaves the reader able to plan the same control messages
/// again, so a caller that fails to send can drop the plan.
pub struct ReliableReaderSessionPlan {
  priv control_messages : Array[Message]
  priv accepted_heartbeats : Array[(HeartbeatSubmessage, Locator)]
  priv error : @errors.RosError?
  priv controls : Array[ReliableReaderControlPlan]
}

///|
pub fn ReliableReaderSessionPlan::control_messages(
  self : ReliableReaderSessionPlan,
) -> Array[Message] {
  self.control_messages
}

///|
pub fn ReliableReaderSessionPlan::accepted_heartbeats(
  self : ReliableReaderSessionPlan,
) -> Array[(HeartbeatSubmessage, Locator)] {
  self.accepted_heartbeats
}

///|
pub fn ReliableReaderSessionPlan::error(
  self : ReliableReaderSessionPlan,
) -> @errors.RosError? {
  self.error
}

///|
/// Plan the ACKNACK response for one addressed HEARTBEAT and record it as
/// accepted. `next_acknack_count` is the count to place in the message so that
/// several HEARTBEATs in one message get increasing counts before any plan is
/// committed; the returned count is the one the following plan uses.
fn ReliableReaderSessionState::plan_heartbeat_response(
  self : ReliableReaderSessionState,
  heartbeat : HeartbeatSubmessage,
  source : Locator,
  next_acknack_count : UInt32,
  control_messages : Array[Message],
  accepted_heartbeats : Array[(HeartbeatSubmessage, Locator)],
  controls : Array[ReliableReaderControlPlan],
  errors : Array[@errors.RosError],
) -> UInt32 {
  let plan = match
    self.state.plan_acknacks_for_heartbeat_with_count(
      heartbeat, next_acknack_count,
    ) {
    Ok(value) => value
    Err(error) => {
      errors.push(error)
      return next_acknack_count
    }
  }
  for acknack in plan.acknacks() {
    control_messages.push(
      acknack
      .to_message(self.guid_prefix, self.vendor_id)
      .with_destination_guid_prefix(self.writer_prefix),
    )
  }
  accepted_heartbeats.push((heartbeat, source))
  controls.push(plan)
  match plan.next_acknack_count {
    Some(count) => count
    None => next_acknack_count
  }
}

///|
/// Plan the NACK_FRAG responses for one addressed HEARTBEAT_FRAG.
fn ReliableReaderSessionState::plan_heartbeat_frag_response(
  self : ReliableReaderSessionState,
  heartbeat : HeartbeatFragSubmessage,
  next_nackfrag_count : UInt32,
  control_messages : Array[Message],
  controls : Array[ReliableReaderControlPlan],
  errors : Array[@errors.RosError],
) -> UInt32 {
  let plan = match
    self.state.plan_nackfrags_for_heartbeat_frag_with_count(
      heartbeat, next_nackfrag_count, 0,
    ) {
    Ok(value) => value
    Err(error) => {
      errors.push(error)
      return next_nackfrag_count
    }
  }
  for nackfrag in plan.nackfrags() {
    control_messages.push(
      nackfrag
      .to_message(self.guid_prefix, self.vendor_id)
      .with_destination_guid_prefix(self.writer_prefix),
    )
  }
  controls.push(plan)
  match plan.next_nackfrag_count {
    Some(count) => count
    None => next_nackfrag_count
  }
}

///|
/// Build the response to one RTPS message without committing the reader state
/// changes of its control messages. Accepted samples are queued while the plan
/// is built, so a send failure cannot discard an already accepted sample.
/// Submessages that are malformed or addressed to another destination, writer
/// prefix, reader or writer are skipped; protocol/state errors are reported
/// through `ReliableReaderSessionPlan::error` after all submessages are
/// processed.
pub fn ReliableReaderSessionState::plan_message(
  self : ReliableReaderSessionState,
  message : Message,
  source : Locator,
) -> ReliableReaderSessionPlan {
  let control_messages : Array[Message] = []
  let accepted_heartbeats : Array[(HeartbeatSubmessage, Locator)] = []
  let errors : Array[@errors.RosError] = []
  let controls : Array[ReliableReaderControlPlan] = []
  let mut next_acknack_count = self.state.next_acknack_count()
  let mut next_nackfrag_count = self.state.next_nackfrag_count()
  dispatch_reader_submessages(
    message,
    Some(self.guid_prefix),
    Some(self.writer_prefix),
    self.state.reader_id(),
    self.state.writer_id(),
    fn(decoded) {
      match decoded {
        DecodedHeartbeat(heartbeat) =>
          next_acknack_count = self.plan_heartbeat_response(
            heartbeat, source, next_acknack_count, control_messages, accepted_heartbeats,
            controls, errors,
          )
        DecodedHeartbeatFrag(heartbeat) =>
          next_nackfrag_count = self.plan_heartbeat_frag_response(
            heartbeat, next_nackfrag_count, control_messages, controls, errors,
          )
        _ => self.accept_sample_submessage(decoded, source)
      }
      false
    },
  )
  let error = if errors.length() > 0 { Some(errors[0]) } else { None }
  { control_messages, accepted_heartbeats, error, controls, }
}

///|
/// Install the reader state changes of a plan. Call it only after every
/// control message of the plan was sent; an uncommitted plan leaves the reader
/// unchanged, and committing the same plan twice changes nothing.
pub fn ReliableReaderSessionState::commit_plan(
  self : ReliableReaderSessionState,
  plan : ReliableReaderSessionPlan,
) -> Unit {
  for control in plan.controls {
    self.state.commit_control_plan(control)
  }
}

///|
/// Plan the response to one RTPS message and commit it immediately.
/// Callers whose send can fail should use `plan_message` and call
/// `commit_plan` only after the control messages were sent.
pub fn ReliableReaderSessionState::process_message(
  self : ReliableReaderSessionState,
  message : Message,
  source : Locator,
) -> ReliableReaderSessionOutcome {
  let plan = self.plan_message(message, source)
  self.commit_plan(plan)
  {
    control_messages: plan.control_messages,
    accepted_heartbeats: plan.accepted_heartbeats,
    error: plan.error,
  }
}

///|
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
/// including samples already retained from an earlier failed drain. Every
/// addressed DATA and DATA_FRAG is counted whether or not acceptance would
/// later reject it as a duplicate or an incomplete fragment, so the bound never
/// underestimates; control submessages yield no samples and are not counted.
pub fn ReliableReaderSessionState::incoming_sample_upper_bound(
  self : ReliableReaderSessionState,
  message : Message,
) -> Int32 {
  let mut count = self.pending_sample_count()
  dispatch_reader_submessages(
    message,
    Some(self.guid_prefix),
    Some(self.writer_prefix),
    self.state.reader_id(),
    self.state.writer_id(),
    fn(decoded) {
      match decoded {
        DecodedData(_) | DecodedDataFrag(_) => count += 1
        _ => ()
      }
      false
    },
  )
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
  dispatch_reader_submessages(
    message,
    Some(self.guid_prefix),
    Some(self.writer_prefix),
    self.state.reader_id(),
    self.state.writer_id(),
    fn(decoded) {
      self.accept_sample_submessage(decoded, source)
      false
    },
  )
  self.drain_pending_samples()
}

///|
pub fn ReliableReaderSessionState::sample_count(
  self : ReliableReaderSessionState,
) -> Int32 {
  self.state.sample_count()
}

///|
pub fn ReliableReaderSessionState::retained_sample_count(
  self : ReliableReaderSessionState,
) -> Int32 {
  self.state.retained_sample_count()
}
