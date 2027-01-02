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
    let previous = self.ros_to_moq[slot]
    self.debit_payloads(previous.queue.length(), payloads_bytes(previous.queue))
    self.queued_ros_sample_count -= previous.queue.length()
    if !previous.terminal &&
      self.ros_topic_slots.get(previous.topic) == Some(slot) {
      self.ros_topic_slots.remove(previous.topic)
    }
    self.ros_to_moq[slot] = entry
  } else {
    self.ros_to_moq.push(entry)
  }
  self.queued_ros_sample_count += entry.queue.length()
  if !entry.terminal {
    self.ros_topic_slots.set(entry.topic, slot)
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
    let previous = self.moq_to_ros[slot]
    self.debit_payloads(previous.queue.length(), payloads_bytes(previous.queue))
    if previous.active &&
      self.moq_to_ros_track_slots.get(previous.track_name) == Some(slot) {
      self.moq_to_ros_track_slots.remove(previous.track_name)
    }
    self.moq_to_ros[slot] = entry
  } else {
    self.moq_to_ros.push(entry)
  }
  if entry.active {
    self.moq_to_ros_track_slots.set(entry.track_name, slot)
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
      let change = insert_front_bounded_trimmed(publisher.queue, payload)
      self.apply_queue_change(change)
      self.queued_ros_sample_count += change.added_count - change.dropped_count
      if change.dropped && !publisher.drop_reported {
        publisher.drop_reported = true
        out.push(
          Log(
            "bridge: dropping the newest queued ROS-to-MoQ payload for " +
            publisher.topic,
          ),
        )
      }
      self.maybe_reset_ros_to_moq_drop_reported(slot)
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
        let change = insert_front_bounded_trimmed(entry.queue, payloads[index])
        self.apply_queue_change(change)
        if change.dropped {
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
      self.maybe_reset_moq_to_ros_drop_reported(slot)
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
      self.debit_payloads(1, in_flight.payload.length().to_int64())
      ignore(self.remove_in_flight_at(index))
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
      self.debit_payloads(1, in_flight.payload.length().to_int64())
      ignore(self.remove_in_flight_at(index))
    }
    index -= 1
  }
}

///|
fn BridgeCore::handle_stream_terminal(
  self : BridgeCore,
  stream : @session.StreamId,
  reset : Bool,
  now : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  let mut matched_request = false
  for index in 0..<self.ros_to_moq.length() {
    let publisher = self.ros_to_moq[index]
    match publisher.request_stream {
      Some(value) if value == stream => {
        matched_request = true
        let request_id = publish_request_for_index(self, index)
        let topic = publisher.topic
        self.reset_publication(index, now, BRIDGE_RETRY_DELAY_MS, false, out)
        if reset {
          match request_id {
            Some(id) =>
              self.emit_cancel_request(now, RequestId(id), Some(topic), out)
            None => ()
          }
        }
      }
      _ => ()
    }
  }
  for index in 0..<self.moq_to_ros.length() {
    let entry = self.moq_to_ros[index]
    match entry.request_stream {
      Some(value) if value == stream => {
        matched_request = true
        let request_ids : Array[UInt64] = []
        for (request_id, mapped) in self.local_subscribe_requests.to_array() {
          if mapped == index {
            request_ids.push(request_id)
          }
        }
        remove_local_subscribe_requests_for_index(self, index)
        entry.request_stream = None
        if entry.active && !entry.dynamic {
          entry.subscribe_after_ms = now + BRIDGE_TOPIC_RETRY_MS
        }
        if reset {
          for request_id in request_ids {
            self.emit_cancel_request(now, RequestId(request_id), None, out)
          }
        }
      }
      _ => ()
    }
  }
  match self.subscribe_tracks_stream {
    Some(value) if value == stream => {
      matched_request = true
      let request_id = self.subscribe_tracks_request_id
      self.subscribe_tracks_request_id = None
      self.subscribe_tracks_stream = None
      self.subscribe_tracks_active = false
      self.subscribe_tracks_retry_after_ms = now + BRIDGE_TOPIC_RETRY_MS
      if reset {
        match request_id {
          Some(id) => self.emit_cancel_request(now, RequestId(id), None, out)
          None => ()
        }
      }
    }
    _ => ()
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
        self.debit_payloads(1, in_flight.payload.length().to_int64())
        ignore(self.remove_in_flight_at(index))
        self.maybe_reset_ros_to_moq_drop_reported(in_flight.publisher_index)
        break
      }
      _ => ()
    }
    index += 1
  }
  if !matched_request && !matched_object {
    self.remember_pending_terminal_stream(stream)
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
              match publisher.request_stream {
                Some(existing) if existing != stream => {
                  self.forget_pending_terminal_stream(stream)
                  out.push(
                    AbortUnusedObjectStream(
                      stream, @protocol.stream_reset_cancelled,
                    ),
                  )
                }
                _ => {
                  self.forget_pending_terminal_stream(stream)
                  self.reset_publication(
                    index,
                    now,
                    BRIDGE_RETRY_DELAY_MS,
                    false,
                    out,
                  )
                  self.emit_cancel_request(now, request_id, None, out)
                }
              }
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
        None =>
          match self.local_subscribe_requests.get(request_id.to_uint64()) {
            Some(index) =>
              if index < 0 || index >= self.moq_to_ros.length() {
                remove_local_subscribe_request(self, request_id.to_uint64())
                out.push(
                  AbortUnusedObjectStream(
                    stream, @protocol.stream_reset_cancelled,
                  ),
                )
                self.emit_cancel_request(now, request_id, None, out)
              } else {
                let entry = self.moq_to_ros[index]
                if !entry.active || entry.dynamic {
                  remove_local_subscribe_request(self, request_id.to_uint64())
                  out.push(
                    AbortUnusedObjectStream(
                      stream, @protocol.stream_reset_cancelled,
                    ),
                  )
                  self.emit_cancel_request(now, request_id, None, out)
                } else if self.pending_terminal_streams.get(stream.to_int64())
                  is Some(_) {
                  match entry.request_stream {
                    Some(existing) if existing != stream => {
                      self.forget_pending_terminal_stream(stream)
                      out.push(
                        AbortUnusedObjectStream(
                          stream, @protocol.stream_reset_cancelled,
                        ),
                      )
                    }
                    _ => {
                      self.forget_pending_terminal_stream(stream)
                      remove_local_subscribe_request(
                        self,
                        request_id.to_uint64(),
                      )
                      match entry.request_stream {
                        Some(existing) =>
                          self.forget_pending_terminal_stream(existing)
                        None => ()
                      }
                      entry.request_stream = None
                      entry.subscribe_after_ms = now + BRIDGE_TOPIC_RETRY_MS
                      self.emit_cancel_request(now, request_id, None, out)
                    }
                  }
                } else if entry.request_stream is None {
                  entry.request_stream = Some(stream)
                } else {
                  out.push(
                    AbortUnusedObjectStream(
                      stream, @protocol.stream_reset_cancelled,
                    ),
                  )
                }
              }
            None =>
              if self.subscribe_tracks_request_id ==
                Some(request_id.to_uint64()) {
                if self.pending_terminal_streams.get(stream.to_int64())
                  is Some(_) {
                  match self.subscribe_tracks_stream {
                    Some(existing) if existing != stream => {
                      self.forget_pending_terminal_stream(stream)
                      out.push(
                        AbortUnusedObjectStream(
                          stream, @protocol.stream_reset_cancelled,
                        ),
                      )
                    }
                    _ => {
                      self.forget_pending_terminal_stream(stream)
                      self.subscribe_tracks_request_id = None
                      self.subscribe_tracks_stream = None
                      self.subscribe_tracks_active = false
                      self.subscribe_tracks_retry_after_ms = now +
                        BRIDGE_TOPIC_RETRY_MS
                      self.emit_cancel_request(now, request_id, None, out)
                    }
                  }
                } else if self.subscribe_tracks_stream is None {
                  self.subscribe_tracks_stream = Some(stream)
                } else {
                  out.push(
                    AbortUnusedObjectStream(
                      stream, @protocol.stream_reset_cancelled,
                    ),
                  )
                }
              } else {
                out.push(
                  AbortUnusedObjectStream(
                    stream, @protocol.stream_reset_cancelled,
                  ),
                )
                self.emit_cancel_request(now, request_id, None, out)
              }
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
              self.forget_pending_terminal_stream(stream)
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
              self.register_pending_without_deadline(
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
  int_count_is_positive(self.in_flight_publisher_counts, publisher_index)
}

///|
fn BridgeCore::add_in_flight(
  self : BridgeCore,
  in_flight : InFlightObject,
) -> Unit {
  self.in_flight.push(in_flight)
  increment_int_count(
    self.in_flight_publisher_counts,
    in_flight.publisher_index,
  )
}

///|
fn BridgeCore::remove_in_flight_at(
  self : BridgeCore,
  index : Int32,
) -> InFlightObject {
  let removed = self.in_flight.remove(index)
  decrement_int_count(self.in_flight_publisher_counts, removed.publisher_index)
  removed
}

///|
fn BridgeCore::publisher_ready_for_object(
  self : BridgeCore,
  index : Int32,
  now : Int64,
) -> Bool {
  let publisher = self.ros_to_moq[index]
  if publisher.terminal ||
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
    self.queued_ros_sample_count -= 1
    self.debit_payloads(1, payload.length().to_int64())
    let id = self.alloc_command_id()
    self.register_pending_without_deadline(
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
  match subscribe_request_index(self, request_id) {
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
            let change = enqueue_payload_trimmed(entry.queue, payload)
            self.apply_queue_change(change)
            if change.dropped && !entry.drop_reported {
              entry.drop_reported = true
              out.push(
                Log(
                  "bridge: dropping the oldest queued MoQ-to-ROS payload for " +
                  entry.track_name,
                ),
              )
            }
          }
          self.maybe_reset_moq_to_ros_drop_reported(index)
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
    self.debit_payloads(payloads.length(), payloads_bytes(payloads))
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
        self.forget_expired_open_command(command_id)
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
          self.add_in_flight({
            publisher_index: slot,
            generation,
            token,
            payload,
            object_stream: None,
            deadline_ms: now_ms + BRIDGE_OBJECT_TIMEOUT_MS,
          })
          self.credit_payloads(1, payload.length().to_int64())
          self.next_publisher = round_robin_index(
            slot,
            self.ros_to_moq.length(),
            1,
          )
        }
        Failed(failure) => {
          let disposition = failure.disposition()
          if disposition is DropPayload {
            ()
          } else {
            self.requeue_ros_to_moq_payload(slot, generation, payload, out)
          }
          match disposition {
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
            DropPayload => {
              if !publisher.object_failure_reported {
                publisher.object_failure_reported = true
                out.push(
                  Log(
                    "bridge: dropped a ROS-to-MoQ payload for " +
                    publisher.topic +
                    ": " +
                    failure.message,
                  ),
                )
              }
              publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
            }
            RetryableTopic =>
              match failure.class {
                SubscriptionNotAccepted => {
                  if !publisher.object_failure_reported {
                    publisher.object_failure_reported = true
                    out.push(
                      Log(
                        "bridge: MoQ subscription was not accepted for " +
                        publisher.topic +
                        "; republishing",
                      ),
                    )
                  }
                  self.reset_publication(
                    slot,
                    now_ms,
                    BRIDGE_TOPIC_RETRY_MS,
                    true,
                    out,
                  )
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
                SessionFatal | LocalPayload => ()
              }
          }
          self.maybe_reset_ros_to_moq_drop_reported(slot)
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
    FinishFailed(_, _) =>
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
          let disposition = class.disposition()
          let in_flight = self.in_flight[in_flight_index]
          if disposition is DropPayload {
            ()
          } else {
            self.requeue_if_active(in_flight, out)
          }
          self.remove_in_flight_for_publisher(slot, out)
          match disposition {
            SessionFatal => {
              out.push(
                FailSession(
                  @errors.RosError::io("MoQ session failure: " + message),
                ),
              )
              publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
            }
            DropPayload => {
              if !publisher.object_failure_reported {
                publisher.object_failure_reported = true
                out.push(
                  Log(
                    "bridge: dropped a ROS-to-MoQ payload for " +
                    publisher.topic +
                    ": " +
                    message,
                  ),
                )
              }
              publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
            }
            RetryableTopic =>
              match class {
                SubscriptionNotAccepted => {
                  if !publisher.object_failure_reported {
                    publisher.object_failure_reported = true
                    out.push(
                      Log(
                        "bridge: MoQ subscription was not accepted for " +
                        publisher.topic +
                        "; republishing",
                      ),
                    )
                  }
                  self.reset_publication(
                    slot,
                    now_ms,
                    BRIDGE_TOPIC_RETRY_MS,
                    true,
                    out,
                  )
                }
                ObjectStreamNotReady =>
                  publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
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
                _ => ()
              }
          }
          self.maybe_reset_ros_to_moq_drop_reported(slot)
        }
        FinishFailed(class, message) => {
          out.push(
            AbortInFlightObject(token, @protocol.stream_reset_internal_error),
          )
          let disposition = class.disposition()
          let in_flight = self.in_flight[in_flight_index]
          if disposition is DropPayload {
            ()
          } else {
            self.requeue_if_active(in_flight, out)
          }
          self.remove_in_flight_for_publisher(slot, out)
          match disposition {
            SessionFatal => {
              out.push(
                FailSession(
                  @errors.RosError::io("MoQ session failure: " + message),
                ),
              )
              publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
            }
            DropPayload => {
              if !publisher.object_failure_reported {
                publisher.object_failure_reported = true
                out.push(
                  Log(
                    "bridge: dropped a ROS-to-MoQ payload for " +
                    publisher.topic +
                    ": " +
                    message,
                  ),
                )
              }
              publisher.retry_after_ms = now_ms + BRIDGE_RETRY_DELAY_MS
            }
            RetryableTopic => {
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
            }
          }
          self.maybe_reset_ros_to_moq_drop_reported(slot)
        }
      }
    }
    _ => ()
  }
}
