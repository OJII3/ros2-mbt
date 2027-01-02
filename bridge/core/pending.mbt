///|
fn BridgeCore::register_pending(
  self : BridgeCore,
  id : UInt64,
  command : PendingCommand,
  deadline_ms : Int64,
) -> Unit {
  self.pending_commands.set(id, command)
  self.pending_deadlines.set(id, deadline_ms)
  self.pending_index_add(id, command)
}

///|
fn BridgeCore::register_pending_without_deadline(
  self : BridgeCore,
  id : UInt64,
  command : PendingCommand,
) -> Unit {
  self.pending_commands.set(id, command)
  self.pending_index_add(id, command)
}

///|
fn BridgeCore::credit_payloads(
  self : BridgeCore,
  count : Int32,
  bytes : Int64,
) -> Unit {
  self.buffered_count_total += count.to_int64()
  self.buffered_bytes_total += bytes
}

///|
fn BridgeCore::debit_payloads(
  self : BridgeCore,
  count : Int32,
  bytes : Int64,
) -> Unit {
  self.buffered_count_total -= count.to_int64()
  self.buffered_bytes_total -= bytes
}

///|
fn pending_slot_key(slot : Int32, generation : UInt64) -> PendingSlotKey {
  { slot, generation, }
}

///|
fn increment_slot_count(
  map : Map[PendingSlotKey, Int32],
  key : PendingSlotKey,
) -> Unit {
  let count = match map.get(key) {
    Some(value) => value
    None => 0
  }
  map.set(key, count + 1)
}

///|
fn decrement_slot_count(
  map : Map[PendingSlotKey, Int32],
  key : PendingSlotKey,
) -> Unit {
  match map.get(key) {
    Some(count) if count > 1 => map.set(key, count - 1)
    Some(_) => map.remove(key)
    None => ()
  }
}

///|
fn slot_count_is_positive(
  map : Map[PendingSlotKey, Int32],
  key : PendingSlotKey,
) -> Bool {
  match map.get(key) {
    Some(count) => count > 0
    None => false
  }
}

///|
fn increment_string_count(map : Map[String, Int32], key : String) -> Unit {
  let count = match map.get(key) {
    Some(value) => value
    None => 0
  }
  map.set(key, count + 1)
}

///|
fn decrement_string_count(map : Map[String, Int32], key : String) -> Unit {
  match map.get(key) {
    Some(count) if count > 1 => map.set(key, count - 1)
    Some(_) => map.remove(key)
    None => ()
  }
}

///|
fn string_count_is_positive(map : Map[String, Int32], key : String) -> Bool {
  match map.get(key) {
    Some(count) => count > 0
    None => false
  }
}

///|
fn BridgeCore::pending_index_add(
  self : BridgeCore,
  id : UInt64,
  command : PendingCommand,
) -> Unit {
  match command {
    SetupSubscription(slot, ros_name, _, _) => {
      increment_int_count(self.pending_subscription_slots, slot)
      increment_string_count(self.pending_subscription_topics, ros_name)
    }
    SetupPublisher(slot, track_name, _, _) => {
      increment_int_count(self.pending_publisher_slots, slot)
      increment_string_count(self.pending_publisher_tracks, track_name)
    }
    DynamicSubscription(slot, ros_name, _, _, _, _) => {
      increment_int_count(self.pending_subscription_slots, slot)
      increment_string_count(self.pending_subscription_topics, ros_name)
    }
    PeerPublisherCreate(slot, track_name, _, _) => {
      increment_int_count(self.pending_publisher_slots, slot)
      increment_string_count(self.pending_publisher_tracks, track_name)
    }
    PeerPublisherAccept(slot, track_name, _, _, _) => {
      increment_int_count(self.pending_publisher_slots, slot)
      increment_string_count(self.pending_publisher_tracks, track_name)
    }
    PublishAlias(slot, generation) =>
      increment_slot_count(
        self.pending_publish_slots,
        pending_slot_key(slot, generation),
      )
    PublishTrack(slot, generation) =>
      increment_slot_count(
        self.pending_publish_slots,
        pending_slot_key(slot, generation),
      )
    SubscribeTrack(slot, generation) =>
      increment_slot_count(
        self.pending_subscribe_slots,
        pending_slot_key(slot, generation),
      )
    SubscribeTracks => self.pending_subscribe_tracks_count += 1
    OpenObject(slot, payload, _, generation, _) => {
      increment_slot_count(
        self.pending_open_slots,
        pending_slot_key(slot, generation),
      )
      self.pending_open_commands_count += 1
      self.credit_payloads(1, payload.length().to_int64())
    }
    SendObject(slot, token, payload, _, generation) => {
      increment_slot_count(
        self.pending_send_slots,
        pending_slot_key(slot, generation),
      )
      self.pending_send_count += 1
      self.pending_send_token_ids.set(token.to_uint64(), id)
      if !self.in_flight_has_token(token) {
        self.credit_payloads(1, payload.length().to_int64())
      }
    }
    PollSubscription(slot, generation) =>
      increment_slot_count(
        self.pending_poll_slots,
        pending_slot_key(slot, generation),
      )
    PublishToRos(slot, generation, payloads) => {
      increment_slot_count(
        self.pending_publish_to_ros_slots,
        pending_slot_key(slot, generation),
      )
      self.pending_publish_to_ros_count += 1
      self.credit_payloads(payloads.length(), payloads_bytes(payloads))
    }
    _ => ()
  }
}

///|
fn BridgeCore::pending_index_remove(
  self : BridgeCore,
  command : PendingCommand,
) -> Unit {
  match command {
    SetupSubscription(slot, ros_name, _, _) => {
      decrement_int_count(self.pending_subscription_slots, slot)
      decrement_string_count(self.pending_subscription_topics, ros_name)
    }
    SetupPublisher(slot, track_name, _, _) => {
      decrement_int_count(self.pending_publisher_slots, slot)
      decrement_string_count(self.pending_publisher_tracks, track_name)
    }
    DynamicSubscription(slot, ros_name, _, _, _, _) => {
      decrement_int_count(self.pending_subscription_slots, slot)
      decrement_string_count(self.pending_subscription_topics, ros_name)
    }
    PeerPublisherCreate(slot, track_name, _, _) => {
      decrement_int_count(self.pending_publisher_slots, slot)
      decrement_string_count(self.pending_publisher_tracks, track_name)
    }
    PeerPublisherAccept(slot, track_name, _, _, _) => {
      decrement_int_count(self.pending_publisher_slots, slot)
      decrement_string_count(self.pending_publisher_tracks, track_name)
    }
    PublishAlias(slot, generation) =>
      decrement_slot_count(
        self.pending_publish_slots,
        pending_slot_key(slot, generation),
      )
    PublishTrack(slot, generation) =>
      decrement_slot_count(
        self.pending_publish_slots,
        pending_slot_key(slot, generation),
      )
    SubscribeTrack(slot, generation) =>
      decrement_slot_count(
        self.pending_subscribe_slots,
        pending_slot_key(slot, generation),
      )
    SubscribeTracks => self.pending_subscribe_tracks_count -= 1
    OpenObject(slot, payload, _, generation, _) => {
      decrement_slot_count(
        self.pending_open_slots,
        pending_slot_key(slot, generation),
      )
      self.pending_open_commands_count -= 1
      self.debit_payloads(1, payload.length().to_int64())
    }
    SendObject(slot, token, payload, _, generation) => {
      decrement_slot_count(
        self.pending_send_slots,
        pending_slot_key(slot, generation),
      )
      self.pending_send_count -= 1
      ignore(self.pending_send_token_ids.remove(token.to_uint64()))
      if !self.in_flight_has_token(token) {
        self.debit_payloads(1, payload.length().to_int64())
      }
    }
    PollSubscription(slot, generation) =>
      decrement_slot_count(
        self.pending_poll_slots,
        pending_slot_key(slot, generation),
      )
    PublishToRos(slot, generation, payloads) => {
      decrement_slot_count(
        self.pending_publish_to_ros_slots,
        pending_slot_key(slot, generation),
      )
      self.pending_publish_to_ros_count -= 1
      self.debit_payloads(payloads.length(), payloads_bytes(payloads))
    }
    _ => ()
  }
}

///|
fn BridgeCore::remove_pending(self : BridgeCore, id : UInt64) -> Unit {
  match self.pending_commands.get(id) {
    Some(command) => self.pending_index_remove(command)
    None => ()
  }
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
  if self.expired_open_commands.get(id) is Some(_) {
    return
  }
  while self.expired_open_order.length() >= BRIDGE_MAX_EXPIRED_OPEN_COMMANDS &&
        !self.expired_open_order.is_empty() {
    let oldest = self.expired_open_order.remove(0)
    self.expired_open_commands.remove(oldest)
  }
  self.expired_open_commands.set(id, true)
  self.expired_open_order.push(id)
}

///|
fn BridgeCore::forget_expired_open_command(
  self : BridgeCore,
  id : UInt64,
) -> Unit {
  if self.expired_open_commands.get(id) is Some(_) {
    self.expired_open_commands.remove(id)
    let mut index = 0
    while index < self.expired_open_order.length() {
      if self.expired_open_order[index] == id {
        ignore(self.expired_open_order.remove(index))
        break
      }
      index += 1
    }
  }
}

///|
fn BridgeCore::remember_pending_terminal_stream(
  self : BridgeCore,
  stream : @session.StreamId,
) -> Unit {
  let key = stream.to_int64()
  if self.pending_terminal_streams.get(key) is Some(_) {
    return
  }
  while self.pending_terminal_stream_order.length() >=
        BRIDGE_MAX_PENDING_TERMINAL_STREAMS &&
        !self.pending_terminal_stream_order.is_empty() {
    let oldest = self.pending_terminal_stream_order.remove(0)
    self.pending_terminal_streams.remove(oldest)
  }
  self.pending_terminal_streams.set(key, true)
  self.pending_terminal_stream_order.push(key)
}

///|
fn BridgeCore::forget_pending_terminal_stream(
  self : BridgeCore,
  stream : @session.StreamId,
) -> Unit {
  let key = stream.to_int64()
  if self.pending_terminal_streams.get(key) is Some(_) {
    self.pending_terminal_streams.remove(key)
    let mut index = 0
    while index < self.pending_terminal_stream_order.length() {
      if self.pending_terminal_stream_order[index] == key {
        ignore(self.pending_terminal_stream_order.remove(index))
        break
      }
      index += 1
    }
  }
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
  slot_count_is_positive(
    self.pending_publish_slots,
    pending_slot_key(slot, generation),
  )
}

///|
fn BridgeCore::has_pending_subscribe_for_slot(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
) -> Bool {
  slot_count_is_positive(
    self.pending_subscribe_slots,
    pending_slot_key(slot, generation),
  )
}

///|
fn BridgeCore::has_pending_subscribe_tracks(self : BridgeCore) -> Bool {
  self.pending_subscribe_tracks_count > 0
}

///|
fn BridgeCore::pending_open_count(self : BridgeCore) -> Int32 {
  self.pending_open_commands_count
}

///|
fn BridgeCore::has_pending_open_for_slot(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
) -> Bool {
  slot_count_is_positive(
    self.pending_open_slots,
    pending_slot_key(slot, generation),
  )
}

///|
fn BridgeCore::has_pending_poll_for_slot(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
) -> Bool {
  slot_count_is_positive(
    self.pending_poll_slots,
    pending_slot_key(slot, generation),
  )
}

///|
fn BridgeCore::has_pending_publish_to_ros(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
) -> Bool {
  slot_count_is_positive(
    self.pending_publish_to_ros_slots,
    pending_slot_key(slot, generation),
  )
}

///|
fn BridgeCore::has_pending_send_for_slot(
  self : BridgeCore,
  slot : Int32,
  generation : UInt64,
) -> Bool {
  slot_count_is_positive(
    self.pending_send_slots,
    pending_slot_key(slot, generation),
  )
}

///|
fn BridgeCore::slot_has_pending_subscription(
  self : BridgeCore,
  slot : Int32,
) -> Bool {
  int_count_is_positive(self.pending_subscription_slots, slot)
}

///|
fn BridgeCore::has_pending_ros_subscription_topic(
  self : BridgeCore,
  ros_name : String,
) -> Bool {
  string_count_is_positive(self.pending_subscription_topics, ros_name)
}

///|
fn BridgeCore::has_pending_publisher_for_track(
  self : BridgeCore,
  track_name : String,
) -> Bool {
  string_count_is_positive(self.pending_publisher_tracks, track_name)
}

///|
fn BridgeCore::slot_has_pending_publisher(
  self : BridgeCore,
  slot : Int32,
) -> Bool {
  int_count_is_positive(self.pending_publisher_slots, slot)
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
fn BridgeCore::apply_queue_change(
  self : BridgeCore,
  change : QueueChange,
) -> Unit {
  self.buffered_count_total += change.added_count.to_int64() -
    change.dropped_count.to_int64()
  self.buffered_bytes_total += change.added_bytes - change.dropped_bytes
}

///|
fn BridgeCore::clear_queue_counted(
  self : BridgeCore,
  queue : Array[Bytes],
) -> Unit {
  if !queue.is_empty() {
    self.debit_payloads(queue.length(), payloads_bytes(queue))
    queue.clear()
  }
}

///|
fn BridgeCore::buffered_payload_bytes(self : BridgeCore) -> Int64 {
  self.buffered_bytes_total
}

///|
fn BridgeCore::scan_buffered_payload_bytes(self : BridgeCore) -> Int64 {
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
fn BridgeCore::buffered_payload_count(self : BridgeCore) -> Int64 {
  self.buffered_count_total
}

///|
fn BridgeCore::scan_buffered_payload_count(self : BridgeCore) -> Int64 {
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
  self.buffered_bytes_total + length.to_int64() <=
  BRIDGE_GLOBAL_BYTE_LIMIT.to_int64() &&
  self.buffered_count_total + 1L <= BRIDGE_GLOBAL_PAYLOAD_LIMIT.to_int64()
}

///|
fn BridgeCore::remove_pending_send_for_token(
  self : BridgeCore,
  token : @session.ObjectStreamToken,
  out : Array[BridgeCommand],
) -> Unit {
  match self.pending_send_token_ids.get(token.to_uint64()) {
    Some(id) => self.abandon_pending(id, out)
    None => ()
  }
}

///|
fn slot_maps_equal(
  actual : Map[PendingSlotKey, Int32],
  expected : Map[PendingSlotKey, Int32],
) -> Bool {
  let actual_entries = actual.to_array()
  let expected_entries = expected.to_array()
  if actual_entries.length() != expected_entries.length() {
    return false
  }
  for (key, count) in actual_entries {
    match expected.get(key) {
      Some(other) => if other != count { return false }
      None => return false
    }
  }
  true
}

///|
fn int_maps_equal(
  actual : Map[Int32, Int32],
  expected : Map[Int32, Int32],
) -> Bool {
  let actual_entries = actual.to_array()
  let expected_entries = expected.to_array()
  if actual_entries.length() != expected_entries.length() {
    return false
  }
  for (key, count) in actual_entries {
    match expected.get(key) {
      Some(other) => if other != count { return false }
      None => return false
    }
  }
  true
}

///|
fn string_maps_equal(
  actual : Map[String, Int32],
  expected : Map[String, Int32],
) -> Bool {
  let actual_entries = actual.to_array()
  let expected_entries = expected.to_array()
  if actual_entries.length() != expected_entries.length() {
    return false
  }
  for (key, count) in actual_entries {
    match expected.get(key) {
      Some(other) => if other != count { return false }
      None => return false
    }
  }
  true
}

///|
fn uint64_maps_equal(
  actual : Map[UInt64, UInt64],
  expected : Map[UInt64, UInt64],
) -> Bool {
  let actual_entries = actual.to_array()
  let expected_entries = expected.to_array()
  if actual_entries.length() != expected_entries.length() {
    return false
  }
  for (key, value) in actual_entries {
    match expected.get(key) {
      Some(other) => if other != value { return false }
      None => return false
    }
  }
  true
}

///|
fn BridgeCore::expired_order_matches(self : BridgeCore) -> Bool {
  if self.expired_open_order.length() !=
    self.expired_open_commands.to_array().length() {
    return false
  }
  for id in self.expired_open_order {
    if self.expired_open_commands.get(id) is None {
      return false
    }
  }
  for (id, _) in self.expired_open_commands.to_array() {
    let mut found = false
    for candidate in self.expired_open_order {
      if candidate == id {
        found = true
        break
      }
    }
    if !found {
      return false
    }
  }
  true
}

///|
fn BridgeCore::terminal_order_matches(self : BridgeCore) -> Bool {
  if self.pending_terminal_stream_order.length() !=
    self.pending_terminal_streams.to_array().length() {
    return false
  }
  for key in self.pending_terminal_stream_order {
    if self.pending_terminal_streams.get(key) is None {
      return false
    }
  }
  for (key, _) in self.pending_terminal_streams.to_array() {
    let mut found = false
    for candidate in self.pending_terminal_stream_order {
      if candidate == key {
        found = true
        break
      }
    }
    if !found {
      return false
    }
  }
  true
}

///|
/// Compare the incremental pending-command indexes, payload counters, bounded
/// tracking orders, and request-slot indexes against full scans of the state.
/// Returns one message per inconsistency; an empty array means the state is
/// internally consistent.
pub fn BridgeCore::invariant_violations(self : BridgeCore) -> Array[String] {
  let violations : Array[String] = []
  let expected_publish_slots : Map[PendingSlotKey, Int32] = Map([])
  let expected_subscribe_slots : Map[PendingSlotKey, Int32] = Map([])
  let expected_open_slots : Map[PendingSlotKey, Int32] = Map([])
  let expected_poll_slots : Map[PendingSlotKey, Int32] = Map([])
  let expected_publish_to_ros_slots : Map[PendingSlotKey, Int32] = Map([])
  let expected_send_slots : Map[PendingSlotKey, Int32] = Map([])
  let expected_subscription_slots : Map[Int32, Int32] = Map([])
  let expected_subscription_topics : Map[String, Int32] = Map([])
  let expected_publisher_slots : Map[Int32, Int32] = Map([])
  let expected_publisher_tracks : Map[String, Int32] = Map([])
  let expected_send_tokens : Map[UInt64, UInt64] = Map([])
  let mut expected_subscribe_tracks = 0
  let mut expected_open = 0
  let mut expected_send = 0
  let mut expected_publish_to_ros = 0
  for (id, command) in self.pending_commands.to_array() {
    match command {
      SetupSubscription(slot, ros_name, _, _) => {
        increment_int_count(expected_subscription_slots, slot)
        increment_string_count(expected_subscription_topics, ros_name)
      }
      SetupPublisher(slot, track_name, _, _) => {
        increment_int_count(expected_publisher_slots, slot)
        increment_string_count(expected_publisher_tracks, track_name)
      }
      DynamicSubscription(slot, ros_name, _, _, _, _) => {
        increment_int_count(expected_subscription_slots, slot)
        increment_string_count(expected_subscription_topics, ros_name)
      }
      PeerPublisherCreate(slot, track_name, _, _) => {
        increment_int_count(expected_publisher_slots, slot)
        increment_string_count(expected_publisher_tracks, track_name)
      }
      PeerPublisherAccept(slot, track_name, _, _, _) => {
        increment_int_count(expected_publisher_slots, slot)
        increment_string_count(expected_publisher_tracks, track_name)
      }
      PublishAlias(slot, generation) =>
        increment_slot_count(
          expected_publish_slots,
          pending_slot_key(slot, generation),
        )
      PublishTrack(slot, generation) =>
        increment_slot_count(
          expected_publish_slots,
          pending_slot_key(slot, generation),
        )
      SubscribeTrack(slot, generation) =>
        increment_slot_count(
          expected_subscribe_slots,
          pending_slot_key(slot, generation),
        )
      SubscribeTracks => expected_subscribe_tracks += 1
      OpenObject(slot, _, _, generation, _) => {
        increment_slot_count(
          expected_open_slots,
          pending_slot_key(slot, generation),
        )
        expected_open += 1
      }
      SendObject(slot, token, _, _, generation) => {
        increment_slot_count(
          expected_send_slots,
          pending_slot_key(slot, generation),
        )
        expected_send += 1
        expected_send_tokens.set(token.to_uint64(), id)
      }
      PollSubscription(slot, generation) =>
        increment_slot_count(
          expected_poll_slots,
          pending_slot_key(slot, generation),
        )
      PublishToRos(slot, generation, _) => {
        increment_slot_count(
          expected_publish_to_ros_slots,
          pending_slot_key(slot, generation),
        )
        expected_publish_to_ros += 1
      }
      _ => ()
    }
  }
  if !slot_maps_equal(self.pending_publish_slots, expected_publish_slots) {
    violations.push("pending publish slot index mismatch")
  }
  if !slot_maps_equal(self.pending_subscribe_slots, expected_subscribe_slots) {
    violations.push("pending subscribe slot index mismatch")
  }
  if !slot_maps_equal(self.pending_open_slots, expected_open_slots) {
    violations.push("pending open slot index mismatch")
  }
  if !slot_maps_equal(self.pending_poll_slots, expected_poll_slots) {
    violations.push("pending poll slot index mismatch")
  }
  if !slot_maps_equal(
      self.pending_publish_to_ros_slots,
      expected_publish_to_ros_slots,
    ) {
    violations.push("pending publish-to-ros slot index mismatch")
  }
  if !slot_maps_equal(self.pending_send_slots, expected_send_slots) {
    violations.push("pending send slot index mismatch")
  }
  if !int_maps_equal(
      self.pending_subscription_slots,
      expected_subscription_slots,
    ) {
    violations.push("pending subscription slot index mismatch")
  }
  if !string_maps_equal(
      self.pending_subscription_topics,
      expected_subscription_topics,
    ) {
    violations.push("pending subscription topic index mismatch")
  }
  if !int_maps_equal(self.pending_publisher_slots, expected_publisher_slots) {
    violations.push("pending publisher slot index mismatch")
  }
  if !string_maps_equal(
      self.pending_publisher_tracks,
      expected_publisher_tracks,
    ) {
    violations.push("pending publisher track index mismatch")
  }
  if !uint64_maps_equal(self.pending_send_token_ids, expected_send_tokens) {
    violations.push("pending send token index mismatch")
  }
  if self.pending_subscribe_tracks_count != expected_subscribe_tracks {
    violations.push("pending subscribe-tracks count mismatch")
  }
  if self.pending_open_commands_count != expected_open {
    violations.push("pending open command count mismatch")
  }
  if self.pending_send_count != expected_send {
    violations.push("pending send command count mismatch")
  }
  if self.pending_publish_to_ros_count != expected_publish_to_ros {
    violations.push("pending publish-to-ros command count mismatch")
  }
  let scanned_bytes = self.scan_buffered_payload_bytes()
  if self.buffered_payload_bytes() != scanned_bytes {
    violations.push(
      "buffered payload byte counter mismatch: counter=" +
      self.buffered_payload_bytes().to_string() +
      " scan=" +
      scanned_bytes.to_string(),
    )
  }
  let scanned_count = self.scan_buffered_payload_count()
  if self.buffered_payload_count() != scanned_count {
    violations.push(
      "buffered payload count counter mismatch: counter=" +
      self.buffered_payload_count().to_string() +
      " scan=" +
      scanned_count.to_string(),
    )
  }
  let mut expected_queued_ros = 0
  for publisher in self.ros_to_moq {
    if !publisher.terminal {
      expected_queued_ros += publisher.queue.length()
    }
  }
  if self.queued_ros_sample_count != expected_queued_ros {
    violations.push(
      "queued ROS sample count mismatch: counter=" +
      self.queued_ros_sample_count.to_string() +
      " scan=" +
      expected_queued_ros.to_string(),
    )
  }
  let expected_in_flight_counts : Map[Int32, Int32] = Map([])
  for in_flight in self.in_flight {
    increment_int_count(expected_in_flight_counts, in_flight.publisher_index)
  }
  if !int_maps_equal(self.in_flight_publisher_counts, expected_in_flight_counts) {
    violations.push("in-flight publisher count index mismatch")
  }
  let expected_ros_topic_slots : Map[String, Int32] = Map([])
  for index in 0..<self.ros_to_moq.length() {
    let publisher = self.ros_to_moq[index]
    if !publisher.terminal &&
      expected_ros_topic_slots.get(publisher.topic) is None {
      expected_ros_topic_slots.set(publisher.topic, index)
    }
  }
  if !string_maps_equal(self.ros_topic_slots, expected_ros_topic_slots) {
    violations.push("ROS topic slot index mismatch")
  }
  let expected_track_slots : Map[String, Int32] = Map([])
  for index in 0..<self.moq_to_ros.length() {
    let entry = self.moq_to_ros[index]
    if entry.active && expected_track_slots.get(entry.track_name) is None {
      expected_track_slots.set(entry.track_name, index)
    }
  }
  if !string_maps_equal(self.moq_to_ros_track_slots, expected_track_slots) {
    violations.push("MoQ track slot index mismatch")
  }
  for (id, _) in self.pending_deadlines.to_array() {
    if self.pending_commands.get(id) is None {
      violations.push(
        "pending deadline without pending command: " + id.to_string(),
      )
    }
  }
  if !self.expired_order_matches() {
    violations.push("expired open command FIFO order mismatch")
  }
  if !self.terminal_order_matches() {
    violations.push("pending terminal stream FIFO order mismatch")
  }
  let expected_publish_requests : Map[Int32, Int32] = Map([])
  for (_, index) in self.publish_requests.to_array() {
    increment_int_count(expected_publish_requests, index)
  }
  if !int_maps_equal(self.publish_request_slots, expected_publish_requests) {
    violations.push("publish request slot index mismatch")
  }
  let expected_subscribe_requests : Map[Int32, Int32] = Map([])
  for (_, index) in self.subscribe_requests.to_array() {
    increment_int_count(expected_subscribe_requests, index)
  }
  if !int_maps_equal(self.subscribe_request_slots, expected_subscribe_requests) {
    violations.push("subscribe request slot index mismatch")
  }
  let expected_local_subscribe_requests : Map[Int32, Int32] = Map([])
  for (_, index) in self.local_subscribe_requests.to_array() {
    increment_int_count(expected_local_subscribe_requests, index)
  }
  if !int_maps_equal(
      self.local_subscribe_request_slots,
      expected_local_subscribe_requests,
    ) {
    violations.push("local subscribe request slot index mismatch")
  }
  for (request_id, _) in self.local_subscribe_requests.to_array() {
    if self.subscribe_requests.get(request_id) is Some(_) {
      violations.push(
        "request id mapped as both local subscribe and peer publication: " +
        request_id.to_string(),
      )
    }
  }
  for index in 0..<self.ros_to_moq.length() {
    let publisher = self.ros_to_moq[index]
    if publisher.request_stream is Some(_) &&
      !publish_requests_has_index(self, index) {
      violations.push(
        "publisher request stream without publish request: " + index.to_string(),
      )
    }
  }
  for index in 0..<self.moq_to_ros.length() {
    let entry = self.moq_to_ros[index]
    if entry.request_stream is Some(_) {
      if !local_subscribe_requests_has_index(self, index) {
        violations.push(
          "MoQ-to-ROS request stream without local subscribe request: " +
          index.to_string(),
        )
      }
      if !entry.active || entry.dynamic {
        violations.push(
          "MoQ-to-ROS request stream on inactive or dynamic slot: " +
          index.to_string(),
        )
      }
    }
  }
  if self.subscribe_tracks_stream is Some(_) &&
    self.subscribe_tracks_request_id is None {
    violations.push("subscribe-tracks stream without request id")
  }
  violations
}
