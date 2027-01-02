///|
priv struct RosToMoqState {
  topic : String
  track : @protocol.TrackName
  dynamic : Bool
  queue : Array[Bytes]
  mut request_stream : @session.StreamId?
  mut publish_accepted : Bool
  mut forwarding_enabled : Bool
  mut terminal : Bool
  mut retry_after_ms : Int64
  mut republish_after_ms : Int64
  mut generation : UInt64
  mut object_failure_reported : Bool
  mut drop_reported : Bool
  mut rejected : Bool
}

///|
priv struct MoqToRosState {
  track_name : String
  track : @protocol.TrackName
  mut active : Bool
  dynamic : Bool
  queue : Array[Bytes]
  mut retry_after_ms : Int64
  mut subscribe_after_ms : Int64
  mut failure_reported : Bool
  mut drop_reported : Bool
  mut generation : UInt64
  mut rejected : Bool
}

///|
priv struct InFlightObject {
  publisher_index : Int32
  generation : UInt64
  token : @session.ObjectStreamToken
  payload : Bytes
  mut object_stream : @session.StreamId?
  mut deadline_ms : Int64
}

///|
priv enum SetupPhase {
  RosTopics
  MoqTracks
  Done
}

///|
priv enum PendingCommand {
  // (slot, ros_name, track, dynamic)
  SetupSubscription(Int32, String, @protocol.TrackName, Bool)
  // (slot, track_name, track, dynamic)
  SetupPublisher(Int32, String, @protocol.TrackName, Bool)
  // (slot, ros_name, track, publications, conflicted, next_index)
  DynamicSubscription(
    Int32,
    String,
    @protocol.TrackName,
    Array[DdsEndpointInfo],
    Map[String, Bool],
    Int32,
  )
  // (slot, track_name, track, request)
  PeerPublisherCreate(
    Int32,
    String,
    @protocol.TrackName,
    @session.InboundRequest,
  )
  // (slot, track_name, track, request, attempts)
  PeerPublisherAccept(
    Int32,
    String,
    @protocol.TrackName,
    @session.InboundRequest,
    Int32,
  )
  // (slot)
  PublishAlias(Int32, UInt64)
  // (slot, generation)
  PublishTrack(Int32, UInt64)
  // (slot, generation)
  SubscribeTrack(Int32, UInt64)
  SubscribeTracks
  // (slot, payload, stream, generation, deadline_ms)
  OpenObject(Int32, Bytes, @session.StreamId, UInt64, Int64)
  // (slot, token, payload, stream, generation)
  SendObject(
    Int32,
    @session.ObjectStreamToken,
    Bytes,
    @session.StreamId,
    UInt64,
  )
  // (request_id, topic, attempts)
  CancelRequest(@session.RequestId, String?, Int32)
  // (index, track_name, request, generation, attempts)
  AcceptReusedPublication(Int32, String, @session.InboundRequest, UInt64, Int32)
  // (request, error, attempts)
  RejectPublication(
    @session.InboundRequest,
    @protocol.RequestErrorMessage,
    Int32,
  )
  // (request_id, update, effective_forwarding, attempts)
  AcceptSubscriptionUpdate(UInt64, @session.InboundRequestUpdate, Bool, Int32)
  // (slot, generation)
  PollSubscription(Int32, UInt64)
  // (slot, generation, payloads)
  PublishToRos(Int32, UInt64, Array[Bytes])
}

///|
/// Pure bridge state machine.
///
/// The state machine owns queues, retry timers, discovery decisions, and
/// request/slot mappings. It never holds DDS or MoQ handles, never reads a
/// clock, and never sleeps; drivers feed events with explicit timestamps and
/// execute the returned commands.
struct BridgeCore {
  config : BridgeCoreConfig
  ros_to_moq : Array[RosToMoqState]
  moq_to_ros : Array[MoqToRosState]
  publish_requests : Map[UInt64, Int32]
  subscribe_requests : Map[UInt64, Int32]
  in_flight : Array[InFlightObject]
  pending_terminal_streams : Map[Int64, Bool]
  pending_commands : Map[UInt64, PendingCommand]
  pending_deadlines : Map[UInt64, Int64]
  expired_open_commands : Map[UInt64, Bool]
  mut next_command_id : UInt64
  mut next_generation : UInt64
  mut next_publisher : Int32
  reported_conflicts : Map[String, Bool]
  auto_topic_retry_after : Map[String, Int64]
  mut subscribe_tracks_active : Bool
  mut subscribe_tracks_rejected : Bool
  mut subscribe_tracks_retry_after_ms : Int64
  mut ros_to_moq_capacity_reported : Bool
  mut session_backpressured : Bool
  mut session_failed : Bool
  mut next_topic_scan_ms : Int64
  mut setup_phase : SetupPhase
  mut setup_index : Int32
  mut setup_snapshot : DdsGraphSnapshot
  mut shutting_down : Bool
  mut shutdown_deadline_ms : Int64
  mut last_now_ms : Int64
}

///|
/// Create a bridge state machine with empty queues and no active slots.
pub fn BridgeCore::new(config : BridgeCoreConfig) -> BridgeCore {
  {
    config,
    ros_to_moq: [],
    moq_to_ros: [],
    publish_requests: {},
    subscribe_requests: {},
    in_flight: [],
    pending_terminal_streams: {},
    pending_commands: {},
    pending_deadlines: {},
    expired_open_commands: {},
    next_command_id: 1UL,
    next_generation: 1UL,
    next_publisher: 0,
    reported_conflicts: {},
    auto_topic_retry_after: {},
    subscribe_tracks_active: false,
    subscribe_tracks_rejected: false,
    subscribe_tracks_retry_after_ms: 0L,
    ros_to_moq_capacity_reported: false,
    session_backpressured: false,
    session_failed: false,
    next_topic_scan_ms: 0L,
    setup_phase: Done,
    setup_index: 0,
    setup_snapshot: { publications: [], subscriptions: [], },
    shutting_down: false,
    shutdown_deadline_ms: 0L,
    last_now_ms: 0L,
  }
}

///|
/// Whether the explicit ROS topic and MoQ track setup has completed.
pub fn BridgeCore::setup_complete(self : BridgeCore) -> Bool {
  self.setup_phase is Done
}

///|
/// Whether a ROS-to-MoQ publisher can currently send queued payloads. Queues
/// for publishers without an accepted publication and request stream cannot
/// be drained by `DrainTick` and do not block shutdown.
fn ros_to_moq_is_sendable(publisher : RosToMoqState) -> Bool {
  !publisher.terminal &&
  !publisher.rejected &&
  publisher.publish_accepted &&
  publisher.forwarding_enabled &&
  publisher.request_stream is Some(_)
}

///|
fn BridgeCore::discard_unsendable_ros_queues(
  self : BridgeCore,
  out : Array[BridgeCommand],
) -> Unit {
  for publisher in self.ros_to_moq {
    if !ros_to_moq_is_sendable(publisher) && !publisher.queue.is_empty() {
      let count = publisher.queue.length()
      publisher.queue.clear()
      out.push(
        Log(
          "bridge: discarding " +
          count.to_string() +
          " unsent ROS-to-MoQ payload(s) for " +
          publisher.topic +
          " during shutdown",
        ),
      )
    }
  }
}

///|
/// Whether all sendable queued payloads have been sent and no Object stream is
/// open.
pub fn BridgeCore::is_drain_complete(self : BridgeCore) -> Bool {
  for publisher in self.ros_to_moq {
    if ros_to_moq_is_sendable(publisher) && !publisher.queue.is_empty() {
      return false
    }
  }
  for entry in self.moq_to_ros {
    if entry.active && !entry.queue.is_empty() {
      return false
    }
  }
  if !self.in_flight.is_empty() {
    return false
  }
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      OpenObject(_, _, _, _, _) => return false
      SendObject(_, _, _, _, _) => return false
      PublishToRos(_, _, _) => return false
      _ => ()
    }
  }
  true
}

///|
/// Whether shutdown draining should stop at `now_ms`: either everything is
/// drained or the bounded drain deadline has passed.
pub fn BridgeCore::drain_finished(self : BridgeCore, now_ms : Int64) -> Bool {
  self.shutting_down &&
  (self.is_drain_complete() || now_ms >= self.shutdown_deadline_ms)
}

///|
/// Earliest future timer deadline in milliseconds on the same monotonic clock
/// as input events, or `None` when no future timer is scheduled.
///
/// Only deadlines strictly after `now_ms` are reported; timers that are
/// already due are left to the caller to handle immediately. A completed
/// shutdown drain no longer reports the drain deadline, and a session that is
/// not shutting down never reports one.
pub fn BridgeCore::next_deadline_ms(
  self : BridgeCore,
  now_ms : Int64,
) -> Int64? {
  let mut next : Int64? = None
  fn consider(next : Int64?, value : Int64, now_ms : Int64) -> Int64? {
    if value <= now_ms {
      return next
    }
    match next {
      None => Some(value)
      Some(current) => if value < current { Some(value) } else { next }
    }
  }
  if self.config.all_topics {
    next = consider(next, self.next_topic_scan_ms, now_ms)
  }
  if self.shutting_down && !self.is_drain_complete() {
    next = consider(next, self.shutdown_deadline_ms, now_ms)
  }
  for publisher in self.ros_to_moq {
    if publisher.terminal {
      continue
    }
    next = consider(next, publisher.republish_after_ms, now_ms)
    if !publisher.queue.is_empty() {
      next = consider(next, publisher.retry_after_ms, now_ms)
    }
  }
  for index in 0..<self.moq_to_ros.length() {
    let entry = self.moq_to_ros[index]
    if !entry.active {
      continue
    }
    if !entry.queue.is_empty() {
      next = consider(next, entry.retry_after_ms, now_ms)
    }
    if !entry.dynamic && !subscribe_requests_has_index(self, index) {
      next = consider(next, entry.subscribe_after_ms, now_ms)
    }
  }
  if self.config.all_tracks && !self.subscribe_tracks_active {
    next = consider(next, self.subscribe_tracks_retry_after_ms, now_ms)
  }
  for in_flight in self.in_flight {
    next = consider(next, in_flight.deadline_ms, now_ms)
  }
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      OpenObject(_, _, _, _, deadline_ms) =>
        next = consider(next, deadline_ms, now_ms)
      _ => ()
    }
  }
  for (_, deadline_ms) in self.pending_deadlines.to_array() {
    next = consider(next, deadline_ms, now_ms)
  }
  next
}

///|
fn BridgeCore::alloc_command_id(self : BridgeCore) -> UInt64 {
  let id = self.next_command_id
  self.next_command_id = self.next_command_id + 1UL
  id
}

///|
fn BridgeCore::alloc_generation(self : BridgeCore) -> UInt64 {
  let id = self.next_generation
  self.next_generation = self.next_generation + 1UL
  id
}

///|
fn BridgeCore::register_pending(
  self : BridgeCore,
  id : UInt64,
  command : PendingCommand,
  deadline_ms : Int64,
) -> Unit {
  self.pending_commands.set(id, command)
  self.pending_deadlines.set(id, deadline_ms)
}

///|
fn BridgeCore::remove_pending(self : BridgeCore, id : UInt64) -> Unit {
  self.pending_commands.remove(id)
  self.pending_deadlines.remove(id)
}

///|
fn BridgeCore::abandon_pending(
  self : BridgeCore,
  id : UInt64,
  out : Array[BridgeCommand],
) -> Unit {
  if self.pending_commands.get(id) is Some(_) {
    self.remove_pending(id)
    out.push(AbandonCommand(id))
  } else {
    self.pending_deadlines.remove(id)
  }
}

///|
fn BridgeCore::take_pending(self : BridgeCore, id : UInt64) -> PendingCommand? {
  let command = self.pending_commands.get(id)
  match command {
    Some(value) => {
      self.remove_pending(id)
      Some(value)
    }
    None => None
  }
}

///|
fn BridgeCore::clear_pending_for_ros_to_moq_slot(
  self : BridgeCore,
  slot : Int32,
  out : Array[BridgeCommand],
) -> Unit {
  for (id, pending) in self.pending_commands.to_array() {
    let matches = match pending {
      PublishAlias(pending_slot, _) => pending_slot == slot
      PublishTrack(pending_slot, _) => pending_slot == slot
      OpenObject(pending_slot, _, _, _, _) => pending_slot == slot
      SendObject(pending_slot, _, _, _, _) => pending_slot == slot
      PollSubscription(pending_slot, _) => pending_slot == slot
      SetupSubscription(pending_slot, _, _, _) => pending_slot == slot
      DynamicSubscription(pending_slot, _, _, _, _, _) => pending_slot == slot
      _ => false
    }
    if matches {
      if pending is OpenObject(_, _, _, _, _) {
        self.remember_expired_open_command(id)
      }
      self.abandon_pending(id, out)
    }
  }
}

///|
fn BridgeCore::remember_expired_open_command(
  self : BridgeCore,
  id : UInt64,
) -> Unit {
  if self.expired_open_commands.to_array().length() >=
    BRIDGE_MAX_EXPIRED_OPEN_COMMANDS {
    self.expired_open_commands.clear()
  }
  self.expired_open_commands.set(id, true)
}

///|
fn BridgeCore::clear_pending_for_moq_to_ros_slot(
  self : BridgeCore,
  slot : Int32,
  out : Array[BridgeCommand],
) -> Unit {
  for (id, pending) in self.pending_commands.to_array() {
    let matches = match pending {
      SubscribeTrack(pending_slot, _) => pending_slot == slot
      PublishToRos(pending_slot, _, _) => pending_slot == slot
      AcceptReusedPublication(pending_slot, _, _, _, _) => pending_slot == slot
      SetupPublisher(pending_slot, _, _, _) => pending_slot == slot
      PeerPublisherCreate(pending_slot, _, _, _) => pending_slot == slot
      PeerPublisherAccept(pending_slot, _, _, _, _) => pending_slot == slot
      _ => false
    }
    if matches {
      self.abandon_pending(id, out)
    }
  }
}

///|
fn BridgeCore::has_pending_publish_for_slot(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
) -> Bool {
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      PublishAlias(pending_slot, pending_generation) =>
        if pending_slot == slot && pending_generation == generation {
          return true
        }
      PublishTrack(pending_slot, pending_generation) =>
        if pending_slot == slot && pending_generation == generation {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn BridgeCore::has_pending_subscribe_for_slot(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
) -> Bool {
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      SubscribeTrack(pending_slot, pending_generation) =>
        if pending_slot == slot && pending_generation == generation {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn BridgeCore::has_pending_subscribe_tracks(self : BridgeCore) -> Bool {
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      SubscribeTracks => return true
      _ => ()
    }
  }
  false
}

///|
fn BridgeCore::pending_open_count(self : BridgeCore) -> Int32 {
  let mut count = 0
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      OpenObject(_, _, _, _, _) => count += 1
      _ => ()
    }
  }
  count
}

///|
fn BridgeCore::has_pending_open_for_slot(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
) -> Bool {
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      OpenObject(pending_slot, _, _, pending_generation, _) =>
        if pending_slot == slot && pending_generation == generation {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn BridgeCore::has_pending_poll_for_slot(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
) -> Bool {
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      PollSubscription(pending_slot, pending_generation) =>
        if pending_slot == slot && pending_generation == generation {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn BridgeCore::has_pending_publish_to_ros(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
) -> Bool {
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      PublishToRos(pending_slot, pending_generation, _) =>
        if pending_slot == slot && pending_generation == generation {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn BridgeCore::has_pending_send_for_slot(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
) -> Bool {
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      SendObject(pending_slot, _, _, _, pending_generation) =>
        if pending_slot == slot && pending_generation == generation {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn BridgeCore::slot_has_pending_subscription(
  self : BridgeCore,
  slot : Int32,
) -> Bool {
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      SetupSubscription(pending_slot, _, _, _) =>
        if pending_slot == slot {
          return true
        }
      DynamicSubscription(pending_slot, _, _, _, _, _) =>
        if pending_slot == slot {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn BridgeCore::has_pending_ros_subscription_topic(
  self : BridgeCore,
  ros_name : String,
) -> Bool {
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      SetupSubscription(_, pending_topic, _, _) =>
        if pending_topic == ros_name {
          return true
        }
      DynamicSubscription(_, pending_topic, _, _, _, _) =>
        if pending_topic == ros_name {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn BridgeCore::has_pending_publisher_for_track(
  self : BridgeCore,
  track_name : String,
) -> Bool {
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      PeerPublisherCreate(_, pending_track, _, _) =>
        if pending_track == track_name {
          return true
        }
      PeerPublisherAccept(_, pending_track, _, _, _) =>
        if pending_track == track_name {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn BridgeCore::slot_has_pending_publisher(
  self : BridgeCore,
  slot : Int32,
) -> Bool {
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      SetupPublisher(pending_slot, _, _, _) =>
        if pending_slot == slot {
          return true
        }
      PeerPublisherCreate(pending_slot, _, _, _) =>
        if pending_slot == slot {
          return true
        }
      PeerPublisherAccept(pending_slot, _, _, _, _) =>
        if pending_slot == slot {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn BridgeCore::next_ros_to_moq_slot(self : BridgeCore) -> Int32? {
  for index in 0..<self.ros_to_moq.length() {
    if self.ros_to_moq[index].terminal &&
      !self.slot_has_pending_subscription(index) {
      return Some(index)
    }
  }
  let slot = self.ros_to_moq.length()
  if slot >= BRIDGE_MAX_ROS_TO_MOQ || self.slot_has_pending_subscription(slot) {
    return None
  }
  Some(slot)
}

///|
fn BridgeCore::next_moq_to_ros_slot(self : BridgeCore) -> Int32? {
  for index in 0..<self.moq_to_ros.length() {
    if !self.moq_to_ros[index].active && !self.slot_has_pending_publisher(index) {
      return Some(index)
    }
  }
  let slot = self.moq_to_ros.length()
  if slot >= BRIDGE_MAX_MOQ_TO_ROS || self.slot_has_pending_publisher(slot) {
    return None
  }
  Some(slot)
}

///|
fn BridgeCore::store_ros_to_moq(
  self : BridgeCore,
  slot : Int32,
  entry : RosToMoqState,
  out : Array[BridgeCommand],
) -> Unit {
  self.clear_pending_for_ros_to_moq_slot(slot, out)
  entry.generation = self.alloc_generation()
  if slot < self.ros_to_moq.length() {
    self.ros_to_moq[slot] = entry
  } else {
    self.ros_to_moq.push(entry)
  }
}

///|
fn BridgeCore::store_moq_to_ros(
  self : BridgeCore,
  slot : Int32,
  entry : MoqToRosState,
  out : Array[BridgeCommand],
) -> Unit {
  self.clear_pending_for_moq_to_ros_slot(slot, out)
  entry.generation = self.alloc_generation()
  if slot < self.moq_to_ros.length() {
    self.moq_to_ros[slot] = entry
  } else {
    self.moq_to_ros.push(entry)
  }
}

///|
fn BridgeCore::requeue_ros_to_moq_payload(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
  payload : Bytes,
  out : Array[BridgeCommand],
) -> Unit {
  if slot >= 0 && slot < self.ros_to_moq.length() {
    let publisher = self.ros_to_moq[slot]
    if !publisher.terminal && publisher.generation == generation {
      let dropped = insert_front_bounded(publisher.queue, payload)
      if dropped && !publisher.drop_reported {
        publisher.drop_reported = true
        out.push(
          Log(
            "bridge: dropping the newest queued ROS-to-MoQ payload for " +
            publisher.topic,
          ),
        )
      }
    }
  }
}

///|
fn BridgeCore::requeue_if_active(
  self : BridgeCore,
  in_flight : InFlightObject,
  out : Array[BridgeCommand],
) -> Unit {
  self.requeue_ros_to_moq_payload(
    in_flight.publisher_index,
    in_flight.generation,
    in_flight.payload,
    out,
  )
}

///|
fn BridgeCore::requeue_payload_for_slot(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
  payload : Bytes,
  out : Array[BridgeCommand],
) -> Unit {
  self.requeue_ros_to_moq_payload(slot, generation, payload, out)
}

///|
fn BridgeCore::requeue_moq_to_ros_payloads(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
  payloads : Array[Bytes],
  out : Array[BridgeCommand],
) -> Unit {
  if slot >= 0 && slot < self.moq_to_ros.length() {
    let entry = self.moq_to_ros[slot]
    if entry.active && entry.generation == generation {
      let mut dropped = false
      let mut index = payloads.length() - 1
      while index >= 0 {
        if insert_front_bounded(entry.queue, payloads[index]) {
          dropped = true
        }
        index -= 1
      }
      if dropped && !entry.drop_reported {
        entry.drop_reported = true
        out.push(
          Log(
            "bridge: dropping the newest queued MoQ-to-ROS payload for " +
            entry.track_name,
          ),
        )
      }
    }
  }
}

///|
fn BridgeCore::maybe_reset_ros_to_moq_drop_reported(
  self : BridgeCore,
  slot : Int32,
) -> Unit {
  if slot >= 0 && slot < self.ros_to_moq.length() {
    let publisher = self.ros_to_moq[slot]
    if publisher.queue.is_empty() &&
      !self.publisher_has_in_flight(slot) &&
      !self.has_pending_open_for_slot(slot, publisher.generation) &&
      !self.has_pending_send_for_slot(slot, publisher.generation) {
      publisher.drop_reported = false
    }
  }
}

///|
fn BridgeCore::maybe_reset_moq_to_ros_drop_reported(
  self : BridgeCore,
  slot : Int32,
) -> Unit {
  if slot >= 0 && slot < self.moq_to_ros.length() {
    let entry = self.moq_to_ros[slot]
    if entry.queue.is_empty() &&
      !self.has_pending_publish_to_ros(slot, entry.generation) {
      entry.drop_reported = false
    }
  }
}

///|
fn BridgeCore::in_flight_has_token(
  self : BridgeCore,
  token : @session.ObjectStreamToken,
) -> Bool {
  for in_flight in self.in_flight {
    if in_flight.token == token {
      return true
    }
  }
  false
}

///|
/// Total bytes currently held in queues, in-flight Object streams, and pending
/// command payloads across both directions.
fn BridgeCore::buffered_payload_bytes(self : BridgeCore) -> Int64 {
  let mut total = 0L
  for publisher in self.ros_to_moq {
    for payload in publisher.queue {
      total += payload.length().to_int64()
    }
  }
  for entry in self.moq_to_ros {
    for payload in entry.queue {
      total += payload.length().to_int64()
    }
  }
  for in_flight in self.in_flight {
    total += in_flight.payload.length().to_int64()
  }
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      OpenObject(_, payload, _, _, _) => total += payload.length().to_int64()
      PublishToRos(_, _, payloads) =>
        for payload in payloads {
          total += payload.length().to_int64()
        }
      SendObject(_, token, payload, _, _) =>
        if !self.in_flight_has_token(token) {
          total += payload.length().to_int64()
        }
      _ => ()
    }
  }
  total
}

///|
/// Total number of payloads currently held across both directions.
fn BridgeCore::buffered_payload_count(self : BridgeCore) -> Int64 {
  let mut total = 0L
  for publisher in self.ros_to_moq {
    total += publisher.queue.length().to_int64()
  }
  for entry in self.moq_to_ros {
    total += entry.queue.length().to_int64()
  }
  total += self.in_flight.length().to_int64()
  for (_, pending) in self.pending_commands.to_array() {
    match pending {
      OpenObject(_, _, _, _, _) => total += 1L
      PublishToRos(_, _, payloads) => total += payloads.length().to_int64()
      SendObject(_, token, _, _, _) =>
        if !self.in_flight_has_token(token) {
          total += 1L
        }
      _ => ()
    }
  }
  total
}

///|
fn BridgeCore::within_global_budget(self : BridgeCore, length : Int32) -> Bool {
  self.buffered_payload_bytes() + length.to_int64() <=
  BRIDGE_GLOBAL_BYTE_LIMIT.to_int64() &&
  self.buffered_payload_count() + 1L <= BRIDGE_GLOBAL_PAYLOAD_LIMIT.to_int64()
}

///|
fn BridgeCore::remove_in_flight_for_publisher(
  self : BridgeCore,
  publisher_index : Int32,
  out : Array[BridgeCommand],
) -> Unit {
  let mut index = 0
  while index < self.in_flight.length() {
    if self.in_flight[index].publisher_index == publisher_index {
      let in_flight = self.in_flight[index]
      out.push(ReleaseObjectWriter(in_flight.token))
      ignore(self.in_flight.remove(index))
      break
    }
    index += 1
  }
}

///|
fn BridgeCore::abort_in_flight_for_publisher(
  self : BridgeCore,
  publisher_index : Int32,
  requeue : Bool,
  out : Array[BridgeCommand],
) -> Unit {
  let mut index = self.in_flight.length() - 1
  while index >= 0 {
    let in_flight = self.in_flight[index]
    if in_flight.publisher_index == publisher_index {
      out.push(
        AbortInFlightObject(in_flight.token, @protocol.stream_reset_cancelled),
      )
      if requeue {
        self.requeue_if_active(in_flight, out)
      }
      self.remove_pending_send_for_token(in_flight.token, out)
      ignore(self.in_flight.remove(index))
    }
    index -= 1
  }
}

///|
fn BridgeCore::reset_publication(
  self : BridgeCore,
  index : Int32,
  now : Int64,
  delay_ms : Int64,
  push_out : Bool,
  out : Array[BridgeCommand],
) -> Unit {
  if index < 0 || index >= self.ros_to_moq.length() {
    return
  }
  let publisher = self.ros_to_moq[index]
  if publisher.terminal {
    return
  }
  let already_idle = !publisher.publish_accepted &&
    publisher.request_stream is None &&
    publisher.republish_after_ms > 0L
  publisher.publish_accepted = false
  publisher.request_stream = None
  publisher.forwarding_enabled = true
  remove_publish_requests_for_index(self, index)
  self.abort_in_flight_for_publisher(index, true, out)
  if !already_idle || push_out {
    publisher.republish_after_ms = now + delay_ms
  }
}

///|
fn BridgeCore::emit_cancel_request(
  self : BridgeCore,
  now_ms : Int64,
  request_id : @session.RequestId,
  topic : String?,
  out : Array[BridgeCommand],
) -> Unit {
  self.emit_cancel_request_attempt(now_ms, request_id, topic, 0, out)
}

///|
fn BridgeCore::emit_cancel_request_attempt(
  self : BridgeCore,
  now_ms : Int64,
  request_id : @session.RequestId,
  topic : String?,
  attempts : Int32,
  out : Array[BridgeCommand],
) -> Unit {
  let id = self.alloc_command_id()
  self.register_pending(
    id,
    CancelRequest(request_id, topic, attempts),
    now_ms + BRIDGE_COMMAND_TIMEOUT_MS,
  )
  out.push(CancelRequest(id, request_id))
}

///|
fn BridgeCore::retire_ros_to_moq(
  self : BridgeCore,
  now_ms : Int64,
  index : Int32,
  out : Array[BridgeCommand],
) -> Unit {
  let publisher = self.ros_to_moq[index]
  out.push(CloseSubscription(index))
  self.abort_in_flight_for_publisher(index, false, out)
  self.clear_pending_for_ros_to_moq_slot(index, out)
  publisher.queue.clear()
  publisher.request_stream = None
  publisher.publish_accepted = false
  publisher.terminal = true
  publisher.retry_after_ms = 0L
  publisher.republish_after_ms = 0L
  publisher.object_failure_reported = false
  publisher.drop_reported = false
  publisher.rejected = false
  match publish_request_for_index(self, index) {
    Some(request_id) =>
      self.emit_cancel_request(
        now_ms,
        RequestId(request_id),
        Some(publisher.topic),
        out,
      )
    None => ()
  }
  remove_publish_requests_for_index(self, index)
  self.reported_conflicts.remove(publisher.topic)
  self.auto_topic_retry_after.remove(publisher.topic)
}

///|
fn BridgeCore::emit_reject_publication(
  self : BridgeCore,
  now_ms : Int64,
  request : @session.InboundRequest,
  error : @protocol.RequestErrorMessage,
  out : Array[BridgeCommand],
) -> Unit {
  self.emit_reject_publication_attempt(now_ms, request, error, 0, out)
}

///|
fn BridgeCore::emit_reject_publication_attempt(
  self : BridgeCore,
  now_ms : Int64,
  request : @session.InboundRequest,
  error : @protocol.RequestErrorMessage,
  attempts : Int32,
  out : Array[BridgeCommand],
) -> Unit {
  let id = self.alloc_command_id()
  self.register_pending(
    id,
    RejectPublication(request, error, attempts),
    now_ms + BRIDGE_COMMAND_TIMEOUT_MS,
  )
  out.push(RejectPublication(id, request, error))
}

///|
fn BridgeCore::emit_accept_publication(
  self : BridgeCore,
  now_ms : Int64,
  request : @session.InboundRequest,
  pending : PendingCommand,
  out : Array[BridgeCommand],
) -> Unit {
  let id = self.alloc_command_id()
  self.register_pending(id, pending, now_ms + BRIDGE_COMMAND_TIMEOUT_MS)
  out.push(AcceptPublication(id, request))
}

///|
fn BridgeCore::emit_accept_subscription_update(
  self : BridgeCore,
  now_ms : Int64,
  update : @session.InboundRequestUpdate,
  effective_forwarding : Bool,
  attempts : Int32,
  out : Array[BridgeCommand],
) -> Unit {
  let response = @protocol.RequestOkMessage::{
    parameters: [],
    properties: b"",
  }
  let id = self.alloc_command_id()
  self.register_pending(
    id,
    AcceptSubscriptionUpdate(
      update.request_id().to_uint64(),
      update,
      effective_forwarding,
      attempts,
    ),
    now_ms + BRIDGE_COMMAND_TIMEOUT_MS,
  )
  out.push(AcceptSubscriptionUpdate(id, update, response))
}

///|
fn BridgeCore::handle_stream_terminal(
  self : BridgeCore,
  stream : @session.StreamId,
  reset : Bool,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  let mut is_request_stream = false
  for index in 0..<self.ros_to_moq.length() {
    let publisher = self.ros_to_moq[index]
    match publisher.request_stream {
      Some(value) if value == stream => {
        is_request_stream = true
        self.reset_publication(index, now, BRIDGE_RETRY_DELAY_MS, false, out)
      }
      _ => ()
    }
  }
  let mut matched_object = false
  let mut index = 0
  while index < self.in_flight.length() {
    let in_flight = self.in_flight[index]
    match in_flight.object_stream {
      Some(value) if value == stream => {
        matched_object = true
        if reset {
          out.push(
            AbortInFlightObject(
              in_flight.token,
              @protocol.stream_reset_cancelled,
            ),
          )
          self.requeue_if_active(in_flight, out)
          self.remove_pending_send_for_token(in_flight.token, out)
        } else {
          out.push(ReleaseObjectWriter(in_flight.token))
          self.remove_pending_send_for_token(in_flight.token, out)
        }
        ignore(self.in_flight.remove(index))
        self.maybe_reset_ros_to_moq_drop_reported(in_flight.publisher_index)
        break
      }
      _ => ()
    }
    index += 1
  }
  if !is_request_stream && !matched_object {
    if self.pending_terminal_streams.to_array().length() >=
      BRIDGE_MAX_PENDING_TERMINAL_STREAMS {
      self.pending_terminal_streams.clear()
    }
    self.pending_terminal_streams.set(stream.to_int64(), true)
  }
}

///|
fn BridgeCore::handle_opened_stream(
  self : BridgeCore,
  now : Int64,
  purpose : @session.StreamPurpose,
  stream : @session.StreamId,
  out : Array[BridgeCommand],
) -> Unit {
  match purpose {
    Request(request_id) =>
      match self.publish_requests.get(request_id.to_uint64()) {
        Some(index) =>
          if index < 0 || index >= self.ros_to_moq.length() {
            out.push(
              AbortUnusedObjectStream(stream, @protocol.stream_reset_cancelled),
            )
            self.emit_cancel_request(now, request_id, None, out)
          } else {
            let publisher = self.ros_to_moq[index]
            if publisher.terminal {
              out.push(
                AbortUnusedObjectStream(
                  stream, @protocol.stream_reset_cancelled,
                ),
              )
              self.emit_cancel_request(now, request_id, None, out)
            } else if self.pending_terminal_streams.get(stream.to_int64())
              is Some(_) {
              self.pending_terminal_streams.remove(stream.to_int64())
              self.reset_publication(
                index,
                now,
                BRIDGE_RETRY_DELAY_MS,
                false,
                out,
              )
              self.emit_cancel_request(now, request_id, None, out)
            } else if publisher.request_stream is None {
              publisher.request_stream = Some(stream)
            } else {
              out.push(
                AbortUnusedObjectStream(
                  stream, @protocol.stream_reset_cancelled,
                ),
              )
            }
          }
        None => {
          out.push(
            AbortUnusedObjectStream(stream, @protocol.stream_reset_cancelled),
          )
          self.emit_cancel_request(now, request_id, None, out)
        }
      }
    Object(token) => {
      let mut matched = false
      let mut index = 0
      while index < self.in_flight.length() {
        let in_flight = self.in_flight[index]
        if in_flight.token == token {
          if in_flight.object_stream is None {
            matched = true
            if self.pending_terminal_streams.get(stream.to_int64()) is Some(_) {
              self.pending_terminal_streams.remove(stream.to_int64())
              out.push(
                AbortInFlightObject(
                  in_flight.token,
                  @protocol.stream_reset_cancelled,
                ),
              )
              self.requeue_if_active(in_flight, out)
              self.remove_pending_send_for_token(in_flight.token, out)
              self.remove_in_flight_for_publisher(
                in_flight.publisher_index,
                out,
              )
            } else {
              in_flight.object_stream = Some(stream)
              in_flight.deadline_ms = now + BRIDGE_OBJECT_TIMEOUT_MS
              let id = self.alloc_command_id()
              self.pending_commands.set(
                id,
                SendObject(
                  in_flight.publisher_index,
                  in_flight.token,
                  in_flight.payload,
                  stream,
                  in_flight.generation,
                ),
              )
              out.push(
                SendObject(id, in_flight.token, stream, in_flight.payload),
              )
            }
          }
          break
        }
        index += 1
      }
      if !matched {
        out.push(
          AbortUnusedObjectStream(stream, @protocol.stream_reset_cancelled),
        )
      }
    }
    _ => ()
  }
}

///|
fn BridgeCore::publisher_has_in_flight(
  self : BridgeCore,
  publisher_index : Int32,
) -> Bool {
  for in_flight in self.in_flight {
    if in_flight.publisher_index == publisher_index {
      return true
    }
  }
  false
}

///|
fn BridgeCore::remove_pending_send_for_token(
  self : BridgeCore,
  token : @session.ObjectStreamToken,
  out : Array[BridgeCommand],
) -> Unit {
  for (id, pending) in self.pending_commands.to_array() {
    match pending {
      SendObject(_, pending_token, _, _, _) =>
        if pending_token == token {
          self.abandon_pending(id, out)
        }
      _ => ()
    }
  }
}

///|
fn BridgeCore::publisher_ready_for_object(
  self : BridgeCore,
  index : Int32,
  now : Int64,
) -> Bool {
  let publisher = self.ros_to_moq[index]
  if publisher.terminal ||
    publisher.rejected ||
    !publisher.publish_accepted ||
    !publisher.forwarding_enabled {
    return false
  }
  if now < publisher.retry_after_ms || publisher.queue.is_empty() {
    return false
  }
  if publisher.request_stream is None {
    return false
  }
  !self.publisher_has_in_flight(index)
}

///|
fn BridgeCore::start_next_object(
  self : BridgeCore,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  let count = self.ros_to_moq.length()
  if count == 0 {
    return
  }
  while self.in_flight.length() + self.pending_open_count() <
        BRIDGE_MAX_IN_FLIGHT &&
        !self.session_backpressured &&
        !self.session_failed {
    let mut selected : Int32? = None
    for offset in 0..<count {
      let index = round_robin_index(self.next_publisher, count, offset)
      if self.publisher_ready_for_object(index, now) &&
        !self.has_pending_open_for_slot(
          index,
          self.ros_to_moq[index].generation,
        ) {
        selected = Some(index)
        break
      }
    }
    let index = match selected {
      Some(value) => value
      None => break
    }
    let publisher = self.ros_to_moq[index]
    let stream = match publisher.request_stream {
      Some(value) => value
      None => break
    }
    let payload = publisher.queue.remove(0)
    let id = self.alloc_command_id()
    self.pending_commands.set(
      id,
      OpenObject(
        index,
        payload,
        stream,
        publisher.generation,
        now + BRIDGE_OBJECT_TIMEOUT_MS,
      ),
    )
    out.push(OpenObjectGroup(id, index, stream, payload))
  }
}

///|
fn BridgeCore::enqueue_moq_to_ros(
  self : BridgeCore,
  request_id : UInt64,
  payload : Bytes,
  out : Array[BridgeCommand],
) -> Unit {
  if payload.length() == 0 {
    return
  }
  match self.subscribe_requests.get(request_id) {
    Some(index) =>
      if index >= 0 && index < self.moq_to_ros.length() {
        let entry = self.moq_to_ros[index]
        if entry.active {
          if payload.length() > BRIDGE_QUEUE_BYTE_LIMIT {
            if !entry.drop_reported {
              entry.drop_reported = true
              out.push(
                Log(
                  "bridge: dropping an oversized MoQ-to-ROS payload for " +
                  entry.track_name,
                ),
              )
            }
          } else if !self.within_global_budget(payload.length()) {
            if !entry.drop_reported {
              entry.drop_reported = true
              out.push(
                Log(
                  "bridge: dropping a MoQ-to-ROS payload for " +
                  entry.track_name +
                  ": global bridge payload budget exceeded",
                ),
              )
            }
          } else {
            let dropped = enqueue_payload(entry.queue, payload)
            if dropped && !entry.drop_reported {
              entry.drop_reported = true
              out.push(
                Log(
                  "bridge: dropping the oldest queued MoQ-to-ROS payload for " +
                  entry.track_name,
                ),
              )
            }
          }
        }
      }
    None => ()
  }
}

///|
fn BridgeCore::drain_moq_to_ros(
  self : BridgeCore,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  for index in 0..<self.moq_to_ros.length() {
    let entry = self.moq_to_ros[index]
    if !entry.active ||
      entry.queue.is_empty() ||
      now < entry.retry_after_ms ||
      self.has_pending_publish_to_ros(index, entry.generation) {
      continue
    }
    let count = if entry.queue.length() < BRIDGE_MAX_SAMPLES_PER_PUBLISHER {
      entry.queue.length()
    } else {
      BRIDGE_MAX_SAMPLES_PER_PUBLISHER
    }
    let payloads : Array[Bytes] = []
    for _ in 0..<count {
      payloads.push(entry.queue.remove(0))
    }
    let id = self.alloc_command_id()
    self.register_pending(
      id,
      PublishToRos(index, entry.generation, payloads),
      now + BRIDGE_COMMAND_TIMEOUT_MS,
    )
    out.push(PublishToRos(id, index, payloads))
  }
}

///|
fn BridgeCore::ensure_publications(
  self : BridgeCore,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  for index in 0..<self.ros_to_moq.length() {
    let publisher = self.ros_to_moq[index]
    if publisher.terminal ||
      publisher.publish_accepted ||
      publisher.request_stream is Some(_) ||
      publish_requests_has_index(self, index) ||
      self.has_pending_publish_for_slot(index, publisher.generation) ||
      publisher.rejected ||
      now < publisher.republish_after_ms {
      continue
    }
    if self.session_backpressured || self.session_failed {
      break
    }
    let id = self.alloc_command_id()
    self.register_pending(
      id,
      PublishAlias(index, publisher.generation),
      now + BRIDGE_COMMAND_TIMEOUT_MS,
    )
    out.push(AllocateTrackAlias(id, index))
  }
}

///|
fn BridgeCore::ensure_subscriptions(
  self : BridgeCore,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  for index in 0..<self.moq_to_ros.length() {
    let entry = self.moq_to_ros[index]
    if !entry.active ||
      entry.dynamic ||
      subscribe_requests_has_index(self, index) ||
      self.has_pending_subscribe_for_slot(index, entry.generation) ||
      entry.rejected ||
      now < entry.subscribe_after_ms {
      continue
    }
    if self.session_backpressured || self.session_failed {
      break
    }
    let id = self.alloc_command_id()
    self.register_pending(
      id,
      SubscribeTrack(index, entry.generation),
      now + BRIDGE_COMMAND_TIMEOUT_MS,
    )
    out.push(
      SubscribeTrack(id, index, entry.track, [
        @protocol.rendezvous_timeout_parameter(BRIDGE_RENDEZVOUS_TIMEOUT_MS),
      ]),
    )
  }
}

///|
fn BridgeCore::ensure_subscribe_tracks(
  self : BridgeCore,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  if !self.config.all_tracks ||
    self.subscribe_tracks_active ||
    self.subscribe_tracks_rejected {
    return
  }
  if now < self.subscribe_tracks_retry_after_ms ||
    self.has_pending_subscribe_tracks() {
    return
  }
  if self.session_backpressured || self.session_failed {
    return
  }
  let id = self.alloc_command_id()
  self.register_pending(id, SubscribeTracks, now + BRIDGE_COMMAND_TIMEOUT_MS)
  out.push(
    SubscribeTracks(id, track_namespace_for_field(self.config.namespace_field)),
  )
}

///|
fn BridgeCore::poll_subscriptions(
  self : BridgeCore,
  out : Array[BridgeCommand],
) -> Unit {
  for index in 0..<self.ros_to_moq.length() {
    let publisher = self.ros_to_moq[index]
    if publisher.terminal ||
      self.has_pending_poll_for_slot(index, publisher.generation) {
      continue
    }
    let id = self.alloc_command_id()
    self.register_pending(
      id,
      PollSubscription(index, publisher.generation),
      self.last_now_ms + BRIDGE_COMMAND_TIMEOUT_MS,
    )
    out.push(PollSubscription(id, index, BRIDGE_MAX_SAMPLES_PER_PUBLISHER))
  }
}

///|
fn BridgeCore::tick(
  self : BridgeCore,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  if self.shutting_down {
    self.discard_unsendable_ros_queues(out)
  }
  self.expire_objects(now, out)
  self.drain_moq_to_ros(now, out)
  self.ensure_publications(now, out)
  self.ensure_subscriptions(now, out)
  self.ensure_subscribe_tracks(now, out)
  self.start_next_object(now, out)
  if self.config.all_topics && now >= self.next_topic_scan_ms {
    self.next_topic_scan_ms = now + BRIDGE_TOPIC_SCAN_INTERVAL_MS
    out.push(ScanDdsGraph(now))
  }
}

///|
fn BridgeCore::drain_tick(
  self : BridgeCore,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  self.discard_unsendable_ros_queues(out)
  self.expire_objects(now, out)
  self.drain_moq_to_ros(now, out)
  self.start_next_object(now, out)
}

///|
fn BridgeCore::expire_objects(
  self : BridgeCore,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  for (id, deadline_ms) in self.pending_deadlines.to_array() {
    if deadline_ms <= now {
      match self.pending_commands.get(id) {
        Some(command) => {
          self.abandon_pending(id, out)
          self.on_pending_command_expired(command, now, out)
        }
        None => self.pending_deadlines.remove(id)
      }
    }
  }
  for (id, pending) in self.pending_commands.to_array() {
    match pending {
      OpenObject(slot, payload, _, generation, deadline_ms) =>
        if deadline_ms <= now {
          self.abandon_pending(id, out)
          self.remember_expired_open_command(id)
          if slot >= 0 && slot < self.ros_to_moq.length() {
            let publisher = self.ros_to_moq[slot]
            if !publisher.terminal &&
              !publisher.rejected &&
              publisher.generation == generation {
              self.requeue_ros_to_moq_payload(slot, generation, payload, out)
              publisher.retry_after_ms = now + BRIDGE_RETRY_DELAY_MS
              if !publisher.object_failure_reported {
                publisher.object_failure_reported = true
                out.push(
                  Log(
                    "bridge: timed out opening a MoQ Object stream for " +
                    publisher.topic,
                  ),
                )
              }
            }
          }
        }
      _ => ()
    }
  }
  let mut index = self.in_flight.length() - 1
  while index >= 0 {
    let in_flight = self.in_flight[index]
    if in_flight.deadline_ms <= now {
      out.push(
        AbortInFlightObject(
          in_flight.token,
          @protocol.stream_reset_internal_error,
        ),
      )
      self.requeue_if_active(in_flight, out)
      self.remove_pending_send_for_token(in_flight.token, out)
      if in_flight.publisher_index >= 0 &&
        in_flight.publisher_index < self.ros_to_moq.length() {
        let publisher = self.ros_to_moq[in_flight.publisher_index]
        if !publisher.terminal &&
          publisher.generation == in_flight.generation &&
          !publisher.object_failure_reported {
          publisher.object_failure_reported = true
          out.push(
            Log("bridge: timed out a MoQ Object stream for " + publisher.topic),
          )
        }
        if !publisher.terminal && publisher.generation == in_flight.generation {
          publisher.retry_after_ms = now + BRIDGE_RETRY_DELAY_MS
        }
      }
      ignore(self.in_flight.remove(index))
    }
    index -= 1
  }
}

///|
fn BridgeCore::on_pending_command_expired(
  self : BridgeCore,
  command : PendingCommand,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  match command {
    PublishAlias(slot, generation) =>
      if slot >= 0 &&
        slot < self.ros_to_moq.length() &&
        !self.ros_to_moq[slot].terminal &&
        !self.ros_to_moq[slot].rejected &&
        self.ros_to_moq[slot].generation == generation {
        self.ros_to_moq[slot].republish_after_ms = now + BRIDGE_RETRY_DELAY_MS
      }
    PublishTrack(slot, generation) =>
      if slot >= 0 &&
        slot < self.ros_to_moq.length() &&
        !self.ros_to_moq[slot].terminal &&
        !self.ros_to_moq[slot].rejected &&
        self.ros_to_moq[slot].generation == generation {
        self.ros_to_moq[slot].republish_after_ms = now + BRIDGE_RETRY_DELAY_MS
      }
    SubscribeTrack(slot, generation) =>
      if slot >= 0 && slot < self.moq_to_ros.length() {
        let entry = self.moq_to_ros[slot]
        if entry.active &&
          !entry.dynamic &&
          !entry.rejected &&
          entry.generation == generation {
          entry.subscribe_after_ms = now + BRIDGE_RETRY_DELAY_MS
        }
      }
    SubscribeTracks =>
      if !self.subscribe_tracks_active && !self.subscribe_tracks_rejected {
        self.subscribe_tracks_retry_after_ms = now + BRIDGE_RETRY_DELAY_MS
      }
    PublishToRos(slot, generation, payloads) =>
      if slot >= 0 && slot < self.moq_to_ros.length() {
        let entry = self.moq_to_ros[slot]
        if entry.active && entry.generation == generation {
          self.requeue_moq_to_ros_payloads(slot, generation, payloads, out)
          if !entry.rejected {
            entry.retry_after_ms = now + BRIDGE_RETRY_DELAY_MS
            if !entry.failure_reported {
              entry.failure_reported = true
              out.push(
                Log(
                  "bridge: timed out publishing a MoQ Object to ROS for " +
                  entry.track_name,
                ),
              )
            }
          }
        }
      }
    PeerPublisherAccept(slot, track_name, track, request, attempts) =>
      if attempts >= BRIDGE_COMMAND_MAX_RETRIES {
        out.push(ClosePublisher(slot))
        out.push(
          FailSession(
            @errors.RosError::io(
              "MoQ accept publication timed out repeatedly for " + track_name,
            ),
          ),
        )
      } else {
        self.emit_accept_publication(
          now,
          request,
          PeerPublisherAccept(slot, track_name, track, request, attempts + 1),
          out,
        )
      }
    CancelRequest(request_id, topic, attempts) =>
      if attempts >= BRIDGE_COMMAND_MAX_RETRIES {
        out.push(
          FailSession(
            @errors.RosError::io("MoQ cancel request timed out repeatedly"),
          ),
        )
      } else {
        self.emit_cancel_request_attempt(
          now,
          request_id,
          topic,
          attempts + 1,
          out,
        )
      }
    AcceptReusedPublication(index, track_name, request, generation, attempts) =>
      if attempts >= BRIDGE_COMMAND_MAX_RETRIES {
        out.push(
          FailSession(
            @errors.RosError::io(
              "MoQ accept publication timed out repeatedly for " + track_name,
            ),
          ),
        )
      } else {
        self.emit_accept_publication(
          now,
          request,
          AcceptReusedPublication(
            index,
            track_name,
            request,
            generation,
            attempts + 1,
          ),
          out,
        )
      }
    RejectPublication(request, error, attempts) =>
      if attempts >= BRIDGE_COMMAND_MAX_RETRIES {
        out.push(
          FailSession(
            @errors.RosError::io("MoQ reject publication timed out repeatedly"),
          ),
        )
      } else {
        self.emit_reject_publication_attempt(
          now,
          request,
          error,
          attempts + 1,
          out,
        )
      }
    AcceptSubscriptionUpdate(_, update, effective_forwarding, attempts) =>
      if attempts >= BRIDGE_COMMAND_MAX_RETRIES {
        out.push(
          FailSession(
            @errors.RosError::io(
              "MoQ subscription update response timed out repeatedly",
            ),
          ),
        )
      } else {
        self.emit_accept_subscription_update(
          now,
          update,
          effective_forwarding,
          attempts + 1,
          out,
        )
      }
    PollSubscription(_, _) => ()
    SetupSubscription(slot, ros_name, _, _) => {
      ignore(slot)
      out.push(
        Log(
          "bridge: timed out creating a ROS-to-MoQ subscription for " + ros_name,
        ),
      )
      self.advance_setup(now, out)
    }
    SetupPublisher(slot, track_name, _, _) => {
      ignore(slot)
      out.push(
        Log(
          "bridge: timed out creating a MoQ-to-ROS publisher for " + track_name,
        ),
      )
      self.advance_setup(now, out)
    }
    DynamicSubscription(slot, ros_name, _, publications, conflicted, next_index) => {
      ignore(slot)
      self.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
      out.push(
        Log(
          "bridge: timed out creating a ROS-to-MoQ subscription for " + ros_name,
        ),
      )
      self.continue_dynamic_discovery(
        now, publications, conflicted, next_index, out,
      )
    }
    PeerPublisherCreate(slot, track_name, _, request) => {
      out.push(ClosePublisher(slot))
      out.push(
        Log(
          "bridge: timed out creating a MoQ-to-ROS publisher for " + track_name,
        ),
      )
      self.emit_reject_publication(
        now,
        request,
        @protocol.RequestErrorMessage::does_not_exist(),
        out,
      )
    }
    _ => ()
  }
}

///|
fn BridgeCore::accept_dds_sample(
  self : BridgeCore,
  slot : Int32,
  payload : Bytes,
  out : Array[BridgeCommand],
) -> Unit {
  if slot >= 0 && slot < self.ros_to_moq.length() {
    let publisher = self.ros_to_moq[slot]
    if !publisher.terminal && !publisher.rejected {
      if payload.length() > BRIDGE_QUEUE_BYTE_LIMIT {
        if !publisher.drop_reported {
          publisher.drop_reported = true
          out.push(
            Log(
              "bridge: dropping an oversized ROS-to-MoQ payload for " +
              publisher.topic,
            ),
          )
        }
      } else if !self.within_global_budget(payload.length()) {
        if !publisher.drop_reported {
          publisher.drop_reported = true
          out.push(
            Log(
              "bridge: dropping a ROS-to-MoQ payload for " +
              publisher.topic +
              ": global bridge payload budget exceeded",
            ),
          )
        }
      } else {
        let dropped = enqueue_payload(publisher.queue, payload)
        if dropped && !publisher.drop_reported {
          publisher.drop_reported = true
          out.push(
            Log(
              "bridge: dropping the oldest queued ROS-to-MoQ payload for " +
              publisher.topic,
            ),
          )
        }
      }
    }
  }
}

///|
fn BridgeCore::advance_setup(
  self : BridgeCore,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  while true {
    match self.setup_phase {
      RosTopics => {
        if self.setup_index >= self.config.ros_topics.length() {
          self.setup_phase = MoqTracks
          self.setup_index = 0
          continue
        }
        let ros_name = self.config.ros_topics[self.setup_index]
        let track = match
          track_name_for_topic(self.config.namespace_field, ros_name) {
          Ok(value) => value
          Err(error) => {
            out.push(Fail(error))
            return
          }
        }
        let publication = match
          discover_publication(self.setup_snapshot.publications, ros_name) {
          Ok(value) => value
          Err(error) => {
            out.push(Fail(error))
            return
          }
        }
        let ros_topic = match
          @ros.RosTopic::from_dds(
            ros_name,
            publication.topic_name,
            publication.type_name,
          ) {
          Ok(value) => value
          Err(error) => {
            out.push(Fail(error))
            return
          }
        }
        let qos = match publication.qos {
          Ok(value) => value
          Err(error) => {
            out.push(Fail(error))
            return
          }
        }
        let type_hash = match publication.type_hash {
          Ok(value) => value
          Err(error) => {
            out.push(Fail(error))
            return
          }
        }
        let options = @rmw.SubscriptionOptions::new(
          ros_topic.ros_name(),
          ros_topic.type_identity().to_type_path(),
          type_hash,
          qos,
        )
        let slot = match self.next_ros_to_moq_slot() {
          Some(value) => value
          None => {
            out.push(
              Fail(
                @errors.RosError::capacity_exceeded(
                  "too many ROS-to-MoQ subscriptions",
                ),
              ),
            )
            return
          }
        }
        let id = self.alloc_command_id()
        self.register_pending(
          id,
          SetupSubscription(slot, ros_name, track, false),
          now + BRIDGE_COMMAND_TIMEOUT_MS,
        )
        self.setup_index += 1
        out.push(CreateSubscription(id, slot, options))
        return
      }
      MoqTracks => {
        if self.setup_index >= self.config.moq_tracks.length() {
          self.setup_phase = Done
          if self.config.all_topics {
            let snapshot = self.setup_snapshot
            self.next_topic_scan_ms = now + BRIDGE_TOPIC_SCAN_INTERVAL_MS
            self.on_graph_snapshot(now, snapshot, out)
          }
          self.setup_snapshot = { publications: [], subscriptions: [], }
          return
        }
        let track_name = self.config.moq_tracks[self.setup_index]
        let ros_name = match ros_topic_for_track(track_name) {
          Ok(value) => value
          Err(error) => {
            out.push(Fail(error))
            return
          }
        }
        let endpoint = match
          discover_topic_endpoint(self.setup_snapshot, ros_name) {
          Ok(value) => value
          Err(error) => {
            out.push(Fail(error))
            return
          }
        }
        let ros_topic = match
          @ros.RosTopic::from_dds(
            ros_name,
            endpoint.topic_name,
            endpoint.type_name,
          ) {
          Ok(value) => value
          Err(error) => {
            out.push(Fail(error))
            return
          }
        }
        let type_hash = match endpoint.type_hash {
          Ok(value) => value
          Err(error) => {
            out.push(Fail(error))
            return
          }
        }
        let qos = match endpoint.qos {
          Ok(value) => value
          Err(error) => {
            out.push(Fail(error))
            return
          }
        }
        let options = @rmw.PublisherOptions::new(
          ros_topic.ros_name(),
          ros_topic.type_identity().to_type_path(),
          type_hash,
          qos,
        )
        let slot = match self.next_moq_to_ros_slot() {
          Some(value) => value
          None => {
            out.push(
              Fail(
                @errors.RosError::capacity_exceeded(
                  "too many MoQ-to-ROS publishers",
                ),
              ),
            )
            return
          }
        }
        let id = self.alloc_command_id()
        self.register_pending(
          id,
          SetupPublisher(
            slot,
            track_name,
            @protocol.TrackName::from_utf8_field(
              self.config.namespace_field,
              track_name,
            ),
            false,
          ),
          now + BRIDGE_COMMAND_TIMEOUT_MS,
        )
        self.setup_index += 1
        out.push(CreatePublisher(id, slot, options))
        return
      }
      Done => return
    }
  }
}

///|
fn BridgeCore::continue_dynamic_discovery(
  self : BridgeCore,
  now : Int64,
  publications : Array[DdsEndpointInfo],
  conflicted : Map[String, Bool],
  start_index : Int32,
  out : Array[BridgeCommand],
) -> Unit {
  let mut index = start_index
  while index < publications.length() {
    if self.session_backpressured || self.session_failed {
      return
    }
    let publication = publications[index]
    let ros_name = match @ros.dds_topic_to_ros_name(publication.topic_name) {
      Ok(name) => name.normalize().value()
      Err(_) => {
        index += 1
        continue
      }
    }
    if conflicted.get(ros_name) is Some(_) {
      if self.reported_conflicts.get(ros_name) is None {
        self.reported_conflicts.set(ros_name, true)
        out.push(
          Log(
            "bridge: skipping ROS topic with conflicting message types: " +
            ros_name,
          ),
        )
      }
      index += 1
      continue
    }
    if self.has_pending_ros_subscription_topic(ros_name) ||
      has_ros_topic(self, ros_name) {
      index += 1
      continue
    }
    match self.auto_topic_retry_after.get(ros_name) {
      Some(retry_after) =>
        if now < retry_after {
          index += 1
          continue
        }
      None => ()
    }
    let track = match
      track_name_for_topic(self.config.namespace_field, ros_name) {
      Ok(value) => value
      Err(error) => {
        self.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
        out.push(
          Log(
            "bridge: skipping ROS topic " + ros_name + ": " + error.to_string(),
          ),
        )
        index += 1
        continue
      }
    }
    let track_name = @utf8.decode_lossy(track.name)
    if find_moq_to_ros_index(self, track_name) is Some(_) ||
      self.has_pending_publisher_for_track(track_name) {
      index += 1
      continue
    }
    let ros_topic = match
      @ros.RosTopic::from_dds(
        ros_name,
        publication.topic_name,
        publication.type_name,
      ) {
      Ok(value) => value
      Err(error) => {
        self.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
        out.push(
          Log(
            "bridge: skipping ROS topic " + ros_name + ": " + error.to_string(),
          ),
        )
        index += 1
        continue
      }
    }
    let qos = match publication.qos {
      Ok(value) => value
      Err(error) => {
        self.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
        out.push(
          Log(
            "bridge: skipping ROS topic " + ros_name + ": " + error.to_string(),
          ),
        )
        index += 1
        continue
      }
    }
    let type_hash = match publication.type_hash {
      Ok(value) => value
      Err(error) => {
        self.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
        out.push(
          Log(
            "bridge: skipping ROS topic " + ros_name + ": " + error.to_string(),
          ),
        )
        index += 1
        continue
      }
    }
    let slot = match self.next_ros_to_moq_slot() {
      Some(value) => value
      None =>
        if self.ros_to_moq.length() >= BRIDGE_MAX_ROS_TO_MOQ {
          if !self.ros_to_moq_capacity_reported {
            self.ros_to_moq_capacity_reported = true
            out.push(
              Log(
                "bridge: skipping ROS topic " +
                ros_name +
                ": too many ROS-to-MoQ subscriptions",
              ),
            )
          }
          index += 1
          continue
        } else {
          return
        }
    }
    let options = @rmw.SubscriptionOptions::new(
      ros_topic.ros_name(),
      ros_topic.type_identity().to_type_path(),
      type_hash,
      qos,
    )
    let id = self.alloc_command_id()
    self.register_pending(
      id,
      DynamicSubscription(
        slot,
        ros_name,
        track,
        publications,
        conflicted,
        index + 1,
      ),
      now + BRIDGE_COMMAND_TIMEOUT_MS,
    )
    out.push(CreateSubscription(id, slot, options))
    return
  }
}

///|
fn BridgeCore::on_graph_snapshot(
  self : BridgeCore,
  now : Int64,
  snapshot : DdsGraphSnapshot,
  out : Array[BridgeCommand],
) -> Unit {
  let types : Map[String, String] = Map([])
  let conflicted : Map[String, Bool] = Map([])
  let published : Map[String, Bool] = Map([])
  for publication in snapshot.publications {
    let ros_name = match @ros.dds_topic_to_ros_name(publication.topic_name) {
      Ok(name) => name.normalize().value()
      Err(_) => continue
    }
    published.set(ros_name, true)
    match types.get(ros_name) {
      None => types.set(ros_name, publication.type_name)
      Some(existing) =>
        if existing != publication.type_name {
          conflicted.set(ros_name, true)
        }
    }
  }
  for index in 0..<self.ros_to_moq.length() {
    let publisher = self.ros_to_moq[index]
    if publisher.dynamic &&
      !publisher.terminal &&
      published.get(publisher.topic) is None {
      self.retire_ros_to_moq(now, index, out)
    }
  }
  for (topic, _) in self.reported_conflicts.to_array() {
    if published.get(topic) is None {
      self.reported_conflicts.remove(topic)
    }
  }
  for (topic, _) in self.auto_topic_retry_after.to_array() {
    if published.get(topic) is None {
      self.auto_topic_retry_after.remove(topic)
    }
  }
  self.continue_dynamic_discovery(
    now,
    snapshot.publications,
    conflicted,
    0,
    out,
  )
}

///|
fn BridgeCore::handle_publication_requested(
  self : BridgeCore,
  now_ms : Int64,
  request : @session.InboundRequest,
  track : @protocol.TrackName,
  snapshot : DdsGraphSnapshot?,
  out : Array[BridgeCommand],
) -> Unit {
  if !track_matches_namespace(track, self.config.namespace_field) {
    self.emit_reject_publication(
      now_ms,
      request,
      @protocol.RequestErrorMessage::does_not_exist(),
      out,
    )
    return
  }
  let track_name = @utf8.decode_lossy(track.name)
  match find_moq_to_ros_index(self, track_name) {
    Some(index) => {
      self.emit_accept_publication(
        now_ms,
        request,
        AcceptReusedPublication(
          index,
          track_name,
          request,
          self.moq_to_ros[index].generation,
          0,
        ),
        out,
      )
      return
    }
    None => ()
  }
  if self.has_pending_publisher_for_track(track_name) {
    self.emit_reject_publication(
      now_ms,
      request,
      @protocol.RequestErrorMessage::does_not_exist(),
      out,
    )
    return
  }
  let ros_name = match ros_topic_for_track(track_name) {
    Ok(value) => value
    Err(error) => {
      out.push(
        Log(
          "bridge: skipping MoQ track " + track_name + ": " + error.to_string(),
        ),
      )
      self.emit_reject_publication(
        now_ms,
        request,
        @protocol.RequestErrorMessage::does_not_exist(),
        out,
      )
      return
    }
  }
  if self.has_pending_ros_subscription_topic(ros_name) ||
    has_ros_topic(self, ros_name) {
    out.push(
      Log(
        "bridge: skipping MoQ track " +
        track_name +
        ": ROS topic is already bridged ROS-to-MoQ",
      ),
    )
    self.emit_reject_publication(
      now_ms,
      request,
      @protocol.RequestErrorMessage::does_not_exist(),
      out,
    )
    return
  }
  let snapshot = match snapshot {
    Some(value) => value
    None => { publications: [], subscriptions: [], }
  }
  let endpoint = match discover_topic_endpoint(snapshot, ros_name) {
    Ok(value) => value
    Err(error) => {
      out.push(
        Log(
          "bridge: skipping MoQ track " + track_name + ": " + error.to_string(),
        ),
      )
      self.emit_reject_publication(
        now_ms,
        request,
        @protocol.RequestErrorMessage::does_not_exist(),
        out,
      )
      return
    }
  }
  let ros_topic = match
    @ros.RosTopic::from_dds(ros_name, endpoint.topic_name, endpoint.type_name) {
    Ok(value) => value
    Err(error) => {
      out.push(
        Log(
          "bridge: skipping MoQ track " + track_name + ": " + error.to_string(),
        ),
      )
      self.emit_reject_publication(
        now_ms,
        request,
        @protocol.RequestErrorMessage::does_not_exist(),
        out,
      )
      return
    }
  }
  let type_hash = match endpoint.type_hash {
    Ok(value) => value
    Err(error) => {
      out.push(
        Log(
          "bridge: skipping MoQ track " + track_name + ": " + error.to_string(),
        ),
      )
      self.emit_reject_publication(
        now_ms,
        request,
        @protocol.RequestErrorMessage::does_not_exist(),
        out,
      )
      return
    }
  }
  let qos = match endpoint.qos {
    Ok(value) => value
    Err(error) => {
      out.push(
        Log(
          "bridge: skipping MoQ track " + track_name + ": " + error.to_string(),
        ),
      )
      self.emit_reject_publication(
        now_ms,
        request,
        @protocol.RequestErrorMessage::does_not_exist(),
        out,
      )
      return
    }
  }
  let slot = match self.next_moq_to_ros_slot() {
    Some(index) => index
    None =>
      if self.moq_to_ros.length() >= BRIDGE_MAX_MOQ_TO_ROS {
        out.push(
          Log(
            "bridge: skipping MoQ track " +
            track_name +
            ": too many MoQ-to-ROS publishers",
          ),
        )
        self.emit_reject_publication(
          now_ms,
          request,
          @protocol.RequestErrorMessage::excessive_load(),
          out,
        )
        return
      } else {
        self.emit_reject_publication(
          now_ms,
          request,
          @protocol.RequestErrorMessage::does_not_exist(),
          out,
        )
        return
      }
  }
  let options = @rmw.PublisherOptions::new(
    ros_topic.ros_name(),
    ros_topic.type_identity().to_type_path(),
    type_hash,
    qos,
  )
  let id = self.alloc_command_id()
  self.register_pending(
    id,
    PeerPublisherCreate(slot, track_name, track, request),
    now_ms + BRIDGE_COMMAND_TIMEOUT_MS,
  )
  out.push(CreatePublisher(id, slot, options))
}

///|
fn request_error_is_permanent(error : @protocol.RequestErrorMessage) -> Bool {
  let code = error.code
  code == @protocol.request_error_unauthorized ||
  code == @protocol.request_error_not_supported ||
  code == @protocol.request_error_malformed_auth_token ||
  code == @protocol.request_error_does_not_exist ||
  code == @protocol.request_error_invalid_range ||
  code == @protocol.request_error_malformed_track ||
  code == @protocol.request_error_prefix_overlap ||
  code == @protocol.request_error_namespace_too_large ||
  code == @protocol.request_error_unsupported_extension ||
  code == @protocol.request_error_conflicting_filters ||
  code == @protocol.request_error_invalid_filter
}

///|
fn BridgeCore::handle_bridge_notice(
  self : BridgeCore,
  notice : @session.SessionNotice,
  snapshot : DdsGraphSnapshot?,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  match notice {
    Publish(LocalPublishAcceptedNotice(request_id, _, _)) =>
      match self.publish_requests.get(request_id.to_uint64()) {
        Some(index) =>
          if index >= 0 &&
            index < self.ros_to_moq.length() &&
            !self.ros_to_moq[index].terminal {
            self.ros_to_moq[index].publish_accepted = true
            self.ros_to_moq[index].republish_after_ms = 0L
          }
        None => ()
      }
    Publish(LocalPublishRejectedNotice(request_id, error)) =>
      match self.publish_requests.get(request_id.to_uint64()) {
        Some(index) =>
          if index >= 0 && index < self.ros_to_moq.length() {
            let publisher = self.ros_to_moq[index]
            out.push(
              Log(
                "bridge: MoQ publish rejected for " +
                publisher.topic +
                ": \{error.to_repr()}",
              ),
            )
            if request_error_is_permanent(error) {
              self.reset_publication(
                index,
                now,
                BRIDGE_TOPIC_RETRY_MS,
                true,
                out,
              )
              publisher.rejected = true
              publisher.republish_after_ms = 0L
              publisher.queue.clear()
            } else {
              self.reset_publication(
                index,
                now,
                BRIDGE_TOPIC_RETRY_MS,
                true,
                out,
              )
            }
          } else {
            out.push(
              Log(
                "bridge: MoQ publish request was rejected: \{error.to_repr()}",
              ),
            )
          }
        None =>
          out.push(
            Log("bridge: MoQ publish request was rejected: \{error.to_repr()}"),
          )
      }
    Subscribe(LocalSubscribeEstablishedNotice(_, _)) => ()
    Subscribe(LocalSubscribeRejectedNotice(request_id, error)) => {
      let request_id = request_id.to_uint64()
      match self.subscribe_requests.get(request_id) {
        Some(index) => {
          self.subscribe_requests.remove(request_id)
          out.push(
            Log(
              "bridge: MoQ subscribe request was rejected: \{error.to_repr()}",
            ),
          )
          if index >= 0 && index < self.moq_to_ros.length() {
            let entry = self.moq_to_ros[index]
            if !entry.dynamic && entry.active {
              if request_error_is_permanent(error) {
                entry.rejected = true
                entry.subscribe_after_ms = 0L
                entry.queue.clear()
              } else {
                entry.subscribe_after_ms = now + BRIDGE_TOPIC_RETRY_MS
              }
            }
          }
        }
        None => ()
      }
    }
    Subscribe(LocalSubscriptionEndedNotice(request_id, _, _)) => {
      let request_id = request_id.to_uint64()
      match self.subscribe_requests.get(request_id) {
        Some(index) => {
          self.subscribe_requests.remove(request_id)
          if index >= 0 && index < self.moq_to_ros.length() {
            let entry = self.moq_to_ros[index]
            if entry.active && !entry.dynamic {
              entry.subscribe_after_ms = now + BRIDGE_TOPIC_RETRY_MS
            }
          }
        }
        None => self.subscribe_requests.remove(request_id)
      }
    }
    SubscribeTracks(LocalSubscribeTracksEstablishedNotice(_)) => {
      self.subscribe_tracks_active = true
      self.subscribe_tracks_retry_after_ms = 0L
    }
    SubscribeTracks(LocalSubscribeTracksRejectedNotice(_, error)) => {
      out.push(
        Log(
          "bridge: MoQ subscribe-tracks request was rejected: \{error.to_repr()}",
        ),
      )
      self.subscribe_tracks_active = false
      if request_error_is_permanent(error) {
        self.subscribe_tracks_rejected = true
        self.subscribe_tracks_retry_after_ms = 0L
      } else {
        self.subscribe_tracks_retry_after_ms = now + BRIDGE_TOPIC_RETRY_MS
      }
    }
    Publish(PeerPublicationRequestedNotice(request, track, _, _)) =>
      self.handle_publication_requested(now, request, track, snapshot, out)
    Publish(PeerPublicationEndedNotice(request)) => {
      let request_id = request.request_id().to_uint64()
      match self.subscribe_requests.get(request_id) {
        Some(index) => {
          self.subscribe_requests.remove(request_id)
          if index >= 0 && index < self.moq_to_ros.length() {
            let entry = self.moq_to_ros[index]
            if entry.dynamic && !subscribe_requests_has_index(self, index) {
              out.push(ClosePublisher(index))
              self.clear_pending_for_moq_to_ros_slot(index, out)
              entry.active = false
              entry.queue.clear()
              entry.retry_after_ms = 0L
              entry.subscribe_after_ms = 0L
              entry.failure_reported = false
              entry.drop_reported = false
              entry.rejected = false
            }
          }
        }
        None => self.subscribe_requests.remove(request_id)
      }
    }
    Subscribe(
      PeerSubscriptionUpdateRequestedNotice(update, _, effective_parameters),
    ) =>
      self.emit_accept_subscription_update(
        now,
        update,
        @protocol.forward_requested(effective_parameters),
        0,
        out,
      )
    Publish(PublishStateNotifyReceivedNotice(request_id, message)) =>
      match self.publish_requests.get(request_id.to_uint64()) {
        Some(index) =>
          if index >= 0 && index < self.ros_to_moq.length() {
            match forwarding_parameter(message.parameters) {
              Some(enabled) =>
                self.ros_to_moq[index].forwarding_enabled = enabled
              None => ()
            }
          }
        None => ()
      }
    Object(ObjectReceivedNotice(request_id, _, _, _, frames)) =>
      for frame in frames {
        if object_status_is_normal(frame.status) {
          self.enqueue_moq_to_ros(request_id.to_uint64(), frame.payload, out)
        }
      }
    Datagram(ObjectDatagramReceivedNotice(request_id, _, datagram)) =>
      if object_status_is_normal(datagram.status) {
        self.enqueue_moq_to_ros(request_id.to_uint64(), datagram.payload, out)
      }
    Stream(ObjectStreamSendFinishedNotice(stream)) =>
      self.handle_stream_terminal(stream, false, now, out)
    Stream(StreamSendFinishedNotice(stream, completion)) =>
      self.handle_stream_terminal(stream, completion is Reset, now, out)
    Stream(StreamDroppedNotice(stream, _)) =>
      self.handle_stream_terminal(stream, true, now, out)
    Publish(PublishDoneNotice(request_id, _)) =>
      match self.publish_requests.get(request_id.to_uint64()) {
        Some(index) =>
          if index >= 0 && index < self.ros_to_moq.length() {
            self.reset_publication(
              index,
              now,
              BRIDGE_RETRY_DELAY_MS,
              false,
              out,
            )
          }
        None => ()
      }
    Lifecycle(SessionEndedNotice(end)) =>
      out.push(
        FailSession(@errors.RosError::io("MoQ session ended: \{end.to_repr()}")),
      )
    _ => ()
  }
}

///|
fn BridgeCore::on_dds_subscription_result(
  self : BridgeCore,
  now_ms : Int64,
  command_id : UInt64,
  result : Result[Unit, @errors.RosError],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    SetupSubscription(slot, ros_name, track, dynamic) =>
      match result {
        Ok(_) => {
          self.store_ros_to_moq(
            slot,
            {
              topic: ros_name,
              track,
              dynamic,
              queue: [],
              request_stream: None,
              publish_accepted: false,
              forwarding_enabled: true,
              terminal: false,
              retry_after_ms: 0L,
              republish_after_ms: 0L,
              generation: 0UL,
              object_failure_reported: false,
              drop_reported: false,
              rejected: false,
            },
            out,
          )
          self.advance_setup(now_ms, out)
        }
        Err(error) => out.push(Fail(error))
      }
    DynamicSubscription(
      slot,
      ros_name,
      track,
      publications,
      conflicted,
      next_index,
    ) =>
      match result {
        Ok(_) => {
          self.store_ros_to_moq(
            slot,
            {
              topic: ros_name,
              track,
              dynamic: true,
              queue: [],
              request_stream: None,
              publish_accepted: false,
              forwarding_enabled: true,
              terminal: false,
              retry_after_ms: 0L,
              republish_after_ms: 0L,
              generation: 0UL,
              object_failure_reported: false,
              drop_reported: false,
              rejected: false,
            },
            out,
          )
          self.auto_topic_retry_after.remove(ros_name)
          self.continue_dynamic_discovery(
            now_ms, publications, conflicted, next_index, out,
          )
        }
        Err(error) => {
          self.auto_topic_retry_after.set(
            ros_name,
            now_ms + BRIDGE_TOPIC_RETRY_MS,
          )
          out.push(
            Log(
              "bridge: skipping ROS topic " +
              ros_name +
              ": " +
              error.to_string(),
            ),
          )
          self.continue_dynamic_discovery(
            now_ms, publications, conflicted, next_index, out,
          )
        }
      }
    _ => ()
  }
}

///|
fn BridgeCore::on_dds_publisher_result(
  self : BridgeCore,
  now_ms : Int64,
  command_id : UInt64,
  result : Result[Unit, @errors.RosError],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    SetupPublisher(slot, track_name, track, dynamic) =>
      match result {
        Ok(_) => {
          self.store_moq_to_ros(
            slot,
            {
              track_name,
              track,
              active: true,
              dynamic,
              queue: [],
              retry_after_ms: 0L,
              subscribe_after_ms: 0L,
              failure_reported: false,
              drop_reported: false,
              generation: 0UL,
              rejected: false,
            },
            out,
          )
          self.advance_setup(now_ms, out)
        }
        Err(error) => out.push(Fail(error))
      }
    PeerPublisherCreate(slot, track_name, track, request) =>
      match result {
        Ok(_) =>
          self.emit_accept_publication(
            now_ms,
            request,
            PeerPublisherAccept(slot, track_name, track, request, 0),
            out,
          )
        Err(error) => {
          out.push(
            Log(
              "bridge: skipping MoQ track " +
              track_name +
              ": " +
              error.to_string(),
            ),
          )
          self.emit_reject_publication(
            now_ms,
            request,
            @protocol.RequestErrorMessage::does_not_exist(),
            out,
          )
        }
      }
    _ => ()
  }
}

///|
fn BridgeCore::on_poll_result(
  self : BridgeCore,
  command_id : UInt64,
  result : Result[Array[Bytes], @errors.RosError],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    PollSubscription(slot, generation) =>
      if slot >= 0 && slot < self.ros_to_moq.length() {
        let publisher = self.ros_to_moq[slot]
        if !publisher.terminal && publisher.generation == generation {
          match result {
            Ok(payloads) =>
              for payload in payloads {
                self.accept_dds_sample(slot, payload, out)
              }
            Err(error) => out.push(Fail(error))
          }
        }
      }
    _ => ()
  }
}

///|
fn BridgeCore::on_track_alias_result(
  self : BridgeCore,
  now_ms : Int64,
  command_id : UInt64,
  result : MoqResult[@session.TrackAlias],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    PublishAlias(slot, generation) =>
      if slot >= 0 &&
        slot < self.ros_to_moq.length() &&
        !self.ros_to_moq[slot].terminal &&
        self.ros_to_moq[slot].generation == generation {
        let publisher = self.ros_to_moq[slot]
        match result {
          Completed(track_alias) => {
            let id = self.alloc_command_id()
            self.register_pending(
              id,
              PublishTrack(slot, publisher.generation),
              now_ms + BRIDGE_COMMAND_TIMEOUT_MS,
            )
            out.push(PublishTrack(id, slot, publisher.track, track_alias))
          }
          Failed(failure) =>
            match failure.disposition() {
              SessionFatal =>
                out.push(
                  FailSession(
                    @errors.RosError::io(
                      "MoQ session failure: " + failure.message,
                    ),
                  ),
                )
              PermanentRejection => {
                publisher.rejected = true
                publisher.republish_after_ms = 0L
                publisher.queue.clear()
                out.push(
                  Log(
                    "bridge: permanently rejected a MoQ publish for " +
                    publisher.topic +
                    ": " +
                    failure.message,
                  ),
                )
              }
              RetryableTopic => {
                out.push(
                  Log(
                    "bridge: could not allocate a track alias for " +
                    publisher.topic +
                    ": " +
                    failure.message,
                  ),
                )
                publisher.republish_after_ms = now_ms + BRIDGE_TOPIC_RETRY_MS
              }
            }
          Skipped => ()
        }
      }
    _ => ()
  }
}

///|
fn BridgeCore::on_publish_track_result(
  self : BridgeCore,
  now_ms : Int64,
  command_id : UInt64,
  result : MoqResult[@session.RequestId],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    PublishTrack(slot, generation) =>
      if slot >= 0 &&
        slot < self.ros_to_moq.length() &&
        !self.ros_to_moq[slot].terminal &&
        self.ros_to_moq[slot].generation == generation {
        let publisher = self.ros_to_moq[slot]
        match result {
          Completed(request_id) => {
            self.publish_requests[request_id.to_uint64()] = slot
            publisher.republish_after_ms = 0L
          }
          Failed(failure) =>
            match failure.disposition() {
              SessionFatal =>
                out.push(
                  FailSession(
                    @errors.RosError::io(
                      "MoQ session failure: " + failure.message,
                    ),
                  ),
                )
              PermanentRejection => {
                publisher.rejected = true
                publisher.republish_after_ms = 0L
                publisher.queue.clear()
                out.push(
                  Log(
                    "bridge: permanently rejected a MoQ publish for " +
                    publisher.topic +
                    ": " +
                    failure.message,
                  ),
                )
              }
              RetryableTopic => {
                out.push(
                  Log(
                    "bridge: could not publish a MoQ track for " +
                    publisher.topic +
                    ": " +
                    failure.message,
                  ),
                )
                publisher.republish_after_ms = now_ms + BRIDGE_TOPIC_RETRY_MS
              }
            }
          Skipped => ()
        }
      }
    _ => ()
  }
}

///|
fn BridgeCore::on_subscribe_track_result(
  self : BridgeCore,
  now_ms : Int64,
  command_id : UInt64,
  result : MoqResult[@session.RequestId],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    SubscribeTrack(slot, generation) =>
      if slot >= 0 && slot < self.moq_to_ros.length() {
        let entry = self.moq_to_ros[slot]
        if entry.active && !entry.dynamic && entry.generation == generation {
          match result {
            Completed(request_id) => {
              self.subscribe_requests[request_id.to_uint64()] = slot
              entry.subscribe_after_ms = 0L
            }
            Failed(failure) =>
              match failure.disposition() {
                SessionFatal =>
                  out.push(
                    FailSession(
                      @errors.RosError::io(
                        "MoQ session failure: " + failure.message,
                      ),
                    ),
                  )
                PermanentRejection => {
                  entry.rejected = true
                  entry.subscribe_after_ms = 0L
                  entry.queue.clear()
                  out.push(
                    Log(
                      "bridge: permanently rejected a MoQ subscribe for " +
                      entry.track_name +
                      ": " +
                      failure.message,
                    ),
                  )
                }
                RetryableTopic => {
                  out.push(
                    Log(
                      "bridge: could not subscribe to a MoQ track for " +
                      entry.track_name +
                      ": " +
                      failure.message,
                    ),
                  )
                  entry.subscribe_after_ms = now_ms + BRIDGE_TOPIC_RETRY_MS
                }
              }
            Skipped => ()
          }
        }
      }
    _ => ()
  }
}

///|
fn BridgeCore::on_subscribe_tracks_result(
  self : BridgeCore,
  now_ms : Int64,
  command_id : UInt64,
  result : MoqResult[Unit],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    SubscribeTracks =>
      match result {
        Completed(_) => {
          self.subscribe_tracks_active = true
          self.subscribe_tracks_retry_after_ms = 0L
        }
        Failed(failure) =>
          match failure.disposition() {
            SessionFatal =>
              out.push(
                FailSession(
                  @errors.RosError::io(
                    "MoQ session failure: " + failure.message,
                  ),
                ),
              )
            PermanentRejection => {
              self.subscribe_tracks_rejected = true
              self.subscribe_tracks_retry_after_ms = 0L
              out.push(
                Log(
                  "bridge: permanently rejected a MoQ subscribe-tracks request: " +
                  failure.message,
                ),
              )
            }
            RetryableTopic => {
              out.push(
                Log(
                  "bridge: could not subscribe to MoQ tracks under the namespace: " +
                  failure.message,
                ),
              )
              self.subscribe_tracks_retry_after_ms = now_ms +
                BRIDGE_TOPIC_RETRY_MS
            }
          }
        Skipped => ()
      }
    _ => ()
  }
}

///|
fn BridgeCore::on_open_object_result(
  self : BridgeCore,
  now_ms : Int64,
  command_id : UInt64,
  result : MoqResult[@session.ObjectStreamToken],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => {
      if self.expired_open_commands.get(command_id) is Some(_) {
        self.expired_open_commands.remove(command_id)
        match result {
          Completed(token) =>
            out.push(
              AbortInFlightObject(token, @protocol.stream_reset_cancelled),
            )
          _ => ()
        }
      }
      return
    }
  }
  match pending {
    OpenObject(slot, payload, stream, generation, deadline_ms) => {
      ignore(stream)
      ignore(deadline_ms)
      let mut valid = slot >= 0 && slot < self.ros_to_moq.length()
      if valid {
        let publisher = self.ros_to_moq[slot]
        if publisher.terminal || publisher.generation != generation {
          valid = false
        }
      }
      if !valid {
        match result {
          Completed(token) =>
            out.push(
              AbortInFlightObject(token, @protocol.stream_reset_cancelled),
            )
          _ => ()
        }
        return
      }
      let publisher = self.ros_to_moq[slot]
      match result {
        Completed(token) => {
          self.in_flight.push({
            publisher_index: slot,
            generation,
            token,
            payload,
            object_stream: None,
            deadline_ms: now_ms + BRIDGE_OBJECT_TIMEOUT_MS,
          })
          self.next_publisher = round_robin_index(
            slot,
            self.ros_to_moq.length(),
            1,
          )
        }
        Failed(failure) => {
          self.requeue_ros_to_moq_payload(slot, generation, payload, out)
          match failure.disposition() {
            SessionFatal => {
              out.push(
                FailSession(
                  @errors.RosError::io(
                    "MoQ session failure: " + failure.message,
                  ),
                ),
              )
              publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
            }
            PermanentRejection => {
              publisher.rejected = true
              publisher.forwarding_enabled = false
              publisher.retry_after_ms = 0L
              publisher.queue.clear()
              if !publisher.object_failure_reported {
                publisher.object_failure_reported = true
                out.push(
                  Log(
                    "bridge: permanently rejected a MoQ Object stream for " +
                    publisher.topic +
                    ": " +
                    failure.message,
                  ),
                )
              }
            }
            RetryableTopic =>
              match failure.class {
                SubscriptionNotAccepted => {
                  publisher.forwarding_enabled = false
                  publisher.retry_after_ms = 0L
                }
                ObjectStreamNotReady =>
                  publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
                Other => {
                  if !publisher.object_failure_reported {
                    publisher.object_failure_reported = true
                    out.push(
                      Log(
                        "bridge: could not open a MoQ Object stream for " +
                        publisher.topic +
                        ": " +
                        failure.message,
                      ),
                    )
                  }
                  publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
                }
                SessionFatal | PermanentRejection => ()
              }
          }
        }
        Skipped =>
          self.requeue_ros_to_moq_payload(slot, generation, payload, out)
      }
    }
    _ => ()
  }
}

///|
fn emit_early_send_result(
  token : @session.ObjectStreamToken,
  outcome : MoqObjectSendOutcome,
  out : Array[BridgeCommand],
) -> Unit {
  match outcome {
    Sent => out.push(ReleaseObjectWriter(token))
    SendFailed(_, _) =>
      out.push(AbortInFlightObject(token, @protocol.stream_reset_cancelled))
    FinishFailed(_) =>
      out.push(AbortInFlightObject(token, @protocol.stream_reset_cancelled))
  }
}

///|
fn BridgeCore::on_send_object_result(
  self : BridgeCore,
  now_ms : Int64,
  command_id : UInt64,
  outcome : MoqObjectSendOutcome,
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    SendObject(slot, token, _payload, stream, generation) => {
      ignore(stream)
      let mut valid = slot >= 0 && slot < self.ros_to_moq.length()
      if valid {
        let publisher = self.ros_to_moq[slot]
        if publisher.terminal || publisher.generation != generation {
          valid = false
        }
      }
      if !valid {
        emit_early_send_result(token, outcome, out)
        return
      }
      let publisher = self.ros_to_moq[slot]
      let mut in_flight_index : Int32? = None
      for index in 0..<self.in_flight.length() {
        let in_flight = self.in_flight[index]
        if in_flight.token == token &&
          in_flight.publisher_index == slot &&
          in_flight.generation == generation {
          in_flight_index = Some(index)
          break
        }
      }
      let in_flight_index = match in_flight_index {
        Some(value) => value
        None => {
          emit_early_send_result(token, outcome, out)
          return
        }
      }
      match outcome {
        Sent => {
          self.in_flight[in_flight_index].deadline_ms = now_ms +
            BRIDGE_OBJECT_TIMEOUT_MS
          publisher.object_failure_reported = false
        }
        SendFailed(class, message) => {
          out.push(AbortInFlightObject(token, @protocol.stream_reset_cancelled))
          let in_flight = self.in_flight[in_flight_index]
          self.requeue_if_active(in_flight, out)
          self.remove_in_flight_for_publisher(slot, out)
          match class {
            SubscriptionNotAccepted => {
              publisher.forwarding_enabled = false
              publisher.retry_after_ms = 0L
            }
            ObjectStreamNotReady =>
              publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
            SessionFatal => {
              out.push(
                FailSession(
                  @errors.RosError::io("MoQ session failure: " + message),
                ),
              )
              publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
            }
            PermanentRejection => {
              publisher.rejected = true
              publisher.forwarding_enabled = false
              publisher.retry_after_ms = 0L
              publisher.queue.clear()
              if !publisher.object_failure_reported {
                publisher.object_failure_reported = true
                out.push(
                  Log(
                    "bridge: permanently rejected a MoQ Object for " +
                    publisher.topic +
                    ": " +
                    message,
                  ),
                )
              }
            }
            Other => {
              if !publisher.object_failure_reported {
                publisher.object_failure_reported = true
                out.push(
                  Log(
                    "bridge: could not send a MoQ Object for " +
                    publisher.topic +
                    ": " +
                    message,
                  ),
                )
              }
              publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
            }
          }
          self.maybe_reset_ros_to_moq_drop_reported(slot)
        }
        FinishFailed(message) => {
          out.push(
            AbortInFlightObject(token, @protocol.stream_reset_internal_error),
          )
          let in_flight = self.in_flight[in_flight_index]
          self.requeue_if_active(in_flight, out)
          self.remove_in_flight_for_publisher(slot, out)
          if !publisher.object_failure_reported {
            publisher.object_failure_reported = true
            out.push(
              Log(
                "bridge: could not finish a MoQ Object stream for " +
                publisher.topic +
                ": " +
                message,
              ),
            )
          }
          publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
          self.maybe_reset_ros_to_moq_drop_reported(slot)
        }
      }
    }
    _ => ()
  }
}

///|
fn BridgeCore::on_cancel_request_result(
  self : BridgeCore,
  command_id : UInt64,
  result : MoqResult[Unit],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    CancelRequest(_, topic, _) =>
      match result {
        Failed(failure) =>
          match failure.disposition() {
            SessionFatal =>
              out.push(
                FailSession(
                  @errors.RosError::io(
                    "MoQ session failure: " + failure.message,
                  ),
                ),
              )
            _ =>
              match topic {
                Some(topic) =>
                  out.push(
                    Log(
                      "bridge: could not cancel a MoQ publish request for " +
                      topic +
                      ": " +
                      failure.message,
                    ),
                  )
                None =>
                  out.push(
                    Log(
                      "bridge: could not cancel a MoQ publish request: " +
                      failure.message,
                    ),
                  )
              }
          }
        _ => ()
      }
    _ => ()
  }
}

///|
fn BridgeCore::on_publication_accept_result(
  self : BridgeCore,
  command_id : UInt64,
  result : MoqResult[Unit],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    AcceptReusedPublication(index, track_name, request, generation, _) =>
      match result {
        Completed(_) =>
          if index >= 0 &&
            index < self.moq_to_ros.length() &&
            self.moq_to_ros[index].active &&
            self.moq_to_ros[index].generation == generation {
            self.subscribe_requests[request.request_id().to_uint64()] = index
          }
        Failed(failure) =>
          match failure.disposition() {
            SessionFatal =>
              out.push(
                FailSession(
                  @errors.RosError::io(
                    "MoQ session failure: " + failure.message,
                  ),
                ),
              )
            _ =>
              out.push(
                Log(
                  "bridge: could not accept a reused MoQ publication for " +
                  track_name +
                  ": " +
                  failure.message,
                ),
              )
          }
        Skipped => ()
      }
    PeerPublisherAccept(slot, track_name, track, request, _) =>
      match result {
        Completed(_) => {
          self.store_moq_to_ros(
            slot,
            {
              track_name,
              track,
              active: true,
              dynamic: true,
              queue: [],
              retry_after_ms: 0L,
              subscribe_after_ms: 0L,
              failure_reported: false,
              drop_reported: false,
              generation: 0UL,
              rejected: false,
            },
            out,
          )
          self.subscribe_requests[request.request_id().to_uint64()] = slot
        }
        Failed(failure) => {
          out.push(ClosePublisher(slot))
          out.push(
            Log(
              "bridge: could not accept a MoQ publication for " +
              track_name +
              ": " +
              failure.message,
            ),
          )
          if failure.disposition() is SessionFatal {
            out.push(
              FailSession(
                @errors.RosError::io("MoQ session failure: " + failure.message),
              ),
            )
          }
        }
        Skipped => ()
      }
    _ => ()
  }
}

///|
fn BridgeCore::on_publication_reject_result(
  self : BridgeCore,
  command_id : UInt64,
  result : MoqResult[Unit],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    RejectPublication(_, _, _) =>
      match result {
        Failed(failure) =>
          match failure.disposition() {
            SessionFatal =>
              out.push(
                FailSession(
                  @errors.RosError::io(
                    "MoQ session failure: " + failure.message,
                  ),
                ),
              )
            _ =>
              out.push(
                Log(
                  "bridge: could not reject a MoQ publication request: " +
                  failure.message,
                ),
              )
          }
        _ => ()
      }
    _ => ()
  }
}

///|
fn BridgeCore::on_subscription_update_result(
  self : BridgeCore,
  command_id : UInt64,
  result : MoqResult[Unit],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    AcceptSubscriptionUpdate(request_id, _, effective_forwarding, _) =>
      match result {
        Completed(_) =>
          match self.publish_requests.get(request_id) {
            Some(index) =>
              if index < self.ros_to_moq.length() {
                self.ros_to_moq[index].forwarding_enabled = effective_forwarding
              }
            None => ()
          }
        Failed(failure) =>
          match failure.disposition() {
            SessionFatal =>
              out.push(
                FailSession(
                  @errors.RosError::io(
                    "MoQ session failure: " + failure.message,
                  ),
                ),
              )
            _ =>
              out.push(
                Log(
                  "bridge: could not accept a MoQ subscription update: " +
                  failure.message,
                ),
              )
          }
        Skipped => ()
      }
    _ => ()
  }
}

///|
fn BridgeCore::on_moq_to_ros_published(
  self : BridgeCore,
  now_ms : Int64,
  command_id : UInt64,
  sent : Int32,
  error : String?,
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    PublishToRos(slot, generation, payloads) =>
      if slot >= 0 && slot < self.moq_to_ros.length() {
        let entry = self.moq_to_ros[slot]
        if entry.active && entry.generation == generation {
          let total = payloads.length()
          let sent_count = if sent < 0 {
            0
          } else if sent > total {
            total
          } else {
            sent
          }
          let mut index = total - 1
          while index >= sent_count {
            if insert_front_bounded(entry.queue, payloads[index]) &&
              !entry.drop_reported {
              entry.drop_reported = true
              out.push(
                Log(
                  "bridge: dropping the newest queued MoQ-to-ROS payload for " +
                  entry.track_name,
                ),
              )
            }
            index -= 1
          }
          if sent_count > 0 {
            entry.failure_reported = false
          }
          match error {
            Some(message) => {
              if !entry.failure_reported {
                entry.failure_reported = true
                out.push(
                  Log(
                    "bridge: could not publish a MoQ Object to ROS: " + message,
                  ),
                )
              }
              entry.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
            }
            None => ()
          }
          self.maybe_reset_moq_to_ros_drop_reported(slot)
        }
      }
    _ => ()
  }
}

///|
fn BridgeCore::reset_session(
  self : BridgeCore,
  now_ms : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  ignore(now_ms)
  let requeued_tokens : Map[UInt64, Bool] = Map([])
  for in_flight in self.in_flight {
    self.requeue_if_active(in_flight, out)
    requeued_tokens.set(in_flight.token.to_uint64(), true)
  }
  for (id, pending) in self.pending_commands.to_array() {
    out.push(AbandonCommand(id))
    match pending {
      OpenObject(slot, payload, _, generation, _) =>
        self.requeue_payload_for_slot(slot, generation, payload, out)
      SendObject(slot, token, payload, _, generation) =>
        if requeued_tokens.get(token.to_uint64()) is None {
          self.requeue_payload_for_slot(slot, generation, payload, out)
        }
      PublishToRos(slot, generation, payloads) =>
        self.requeue_moq_to_ros_payloads(slot, generation, payloads, out)
      _ => ()
    }
  }
  self.in_flight.clear()
  self.pending_commands.clear()
  self.pending_deadlines.clear()
  self.expired_open_commands.clear()
  self.publish_requests.clear()
  self.subscribe_requests.clear()
  self.pending_terminal_streams.clear()
  for publisher in self.ros_to_moq {
    publisher.request_stream = None
    publisher.publish_accepted = false
    publisher.forwarding_enabled = true
    publisher.retry_after_ms = 0L
    publisher.republish_after_ms = 0L
    publisher.object_failure_reported = false
    publisher.drop_reported = false
    publisher.rejected = false
  }
  for index in 0..<self.moq_to_ros.length() {
    let entry = self.moq_to_ros[index]
    if entry.dynamic {
      if entry.active {
        out.push(ClosePublisher(index))
      }
      entry.active = false
      entry.queue.clear()
      entry.subscribe_after_ms = 0L
      entry.retry_after_ms = 0L
      entry.failure_reported = false
      entry.drop_reported = false
      entry.rejected = false
    } else {
      entry.subscribe_after_ms = 0L
      entry.retry_after_ms = 0L
      entry.failure_reported = false
      entry.drop_reported = false
      entry.rejected = false
    }
  }
  self.subscribe_tracks_active = false
  self.subscribe_tracks_rejected = false
  self.subscribe_tracks_retry_after_ms = 0L
  self.session_backpressured = false
  self.session_failed = false
  self.next_topic_scan_ms = 0L
}

///|
/// Process one input event and return the commands the driver must execute.
pub fn BridgeCore::handle(
  self : BridgeCore,
  input : BridgeInput,
) -> Array[BridgeCommand] {
  let out : Array[BridgeCommand] = []
  match input {
    Start(now_ms, snapshot) => {
      self.last_now_ms = now_ms
      self.setup_snapshot = snapshot
      self.setup_phase = RosTopics
      self.setup_index = 0
      self.advance_setup(now_ms, out)
    }
    DdsGraphSnapshot(now_ms, snapshot) => {
      self.last_now_ms = now_ms
      self.on_graph_snapshot(now_ms, snapshot, out)
    }
    DdsSubscriptionResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_dds_subscription_result(now_ms, command_id, result, out)
    }
    DdsPublisherResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_dds_publisher_result(now_ms, command_id, result, out)
    }
    SubscriptionPolled(command_id, result) =>
      self.on_poll_result(command_id, result, out)
    MoqNotice(now_ms, notice, snapshot) => {
      self.last_now_ms = now_ms
      self.handle_bridge_notice(notice, snapshot, now_ms, out)
    }
    MoqStreamOpened(now_ms, purpose, stream) => {
      self.last_now_ms = now_ms
      self.handle_opened_stream(now_ms, purpose, stream, out)
    }
    MoqStatus(backpressured, failed) => {
      self.session_backpressured = backpressured
      self.session_failed = failed
    }
    TrackAliasResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_track_alias_result(now_ms, command_id, result, out)
    }
    PublishTrackResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_publish_track_result(now_ms, command_id, result, out)
    }
    SubscribeTrackResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_subscribe_track_result(now_ms, command_id, result, out)
    }
    SubscribeTracksResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_subscribe_tracks_result(now_ms, command_id, result, out)
    }
    ObjectGroupOpened(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_open_object_result(now_ms, command_id, result, out)
    }
    ObjectSendResult(now_ms, command_id, outcome) => {
      self.last_now_ms = now_ms
      self.on_send_object_result(now_ms, command_id, outcome, out)
    }
    RequestCancelResult(command_id, result) =>
      self.on_cancel_request_result(command_id, result, out)
    PublicationAcceptResult(command_id, result) =>
      self.on_publication_accept_result(command_id, result, out)
    PublicationRejectResult(command_id, result) =>
      self.on_publication_reject_result(command_id, result, out)
    SubscriptionUpdateAcceptResult(command_id, result) =>
      self.on_subscription_update_result(command_id, result, out)
    UnusedObjectStreamAborted(result) =>
      match result {
        Failed(failure) =>
          match failure.disposition() {
            SessionFatal =>
              out.push(
                FailSession(
                  @errors.RosError::io(
                    "MoQ session failure: " + failure.message,
                  ),
                ),
              )
            _ =>
              out.push(
                Log(
                  "bridge: could not abort an unused MoQ Object stream: " +
                  failure.message,
                ),
              )
          }
        _ => ()
      }
    MoqToRosPublished(now_ms, command_id, sent, error) => {
      self.last_now_ms = now_ms
      self.on_moq_to_ros_published(now_ms, command_id, sent, error, out)
    }
    PollSubscriptions => self.poll_subscriptions(out)
    Tick(now_ms) => {
      self.last_now_ms = now_ms
      self.tick(now_ms, out)
    }
    SessionReset(now_ms) => {
      self.last_now_ms = now_ms
      self.reset_session(now_ms, out)
    }
    DrainTick(now_ms) => {
      self.last_now_ms = now_ms
      self.drain_tick(now_ms, out)
    }
    ShutdownRequested(now_ms) => {
      self.last_now_ms = now_ms
      self.shutting_down = true
      self.shutdown_deadline_ms = now_ms + BRIDGE_SHUTDOWN_DRAIN_MS
      self.discard_unsendable_ros_queues(out)
    }
  }
  out
}
