///|
fn BridgeCore::discard_unsendable_ros_queues(
  self : BridgeCore,
  out : Array[BridgeCommand],
) -> Unit {
  for publisher in self.ros_to_moq {
    if !ros_to_moq_publisher_can_send(publisher) && !publisher.queue.is_empty() {
      let count = publisher.queue.length()
      self.queued_ros_sample_count -= count
      self.clear_queue_counted(publisher.queue)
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
    if ros_to_moq_publisher_can_send(publisher) && !publisher.queue.is_empty() {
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
  self.pending_open_commands_count == 0 &&
  self.pending_send_count == 0 &&
  self.pending_publish_to_ros_count == 0
}

///|
/// Whether any ROS-to-MoQ publisher still holds queued samples that have not
/// been handed to a MoQ Object stream yet. The driver uses this instead of
/// scanning DDS subscription handles to decide whether to poll again soon.
pub fn BridgeCore::has_queued_ros_samples(self : BridgeCore) -> Bool {
  self.queued_ros_sample_count > 0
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
    if !entry.dynamic && !local_subscribe_requests_has_index(self, index) {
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
  match publisher.request_stream {
    Some(stream) => self.forget_pending_terminal_stream(stream)
    None => ()
  }
  publisher.request_stream = None
  publisher.forwarding_enabled = true
  remove_publish_requests_for_index(self, index)
  self.abort_in_flight_for_publisher(index, true, out)
  if !already_idle || push_out {
    publisher.republish_after_ms = now + delay_ms
  }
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
  self.queued_ros_sample_count -= publisher.queue.length()
  self.clear_queue_counted(publisher.queue)
  publisher.request_stream = None
  publisher.publish_accepted = false
  publisher.terminal = true
  publisher.retry_after_ms = 0L
  publisher.republish_after_ms = 0L
  publisher.object_failure_reported = false
  publisher.drop_reported = false
  if self.ros_topic_slots.get(publisher.topic) == Some(index) {
    self.ros_topic_slots.remove(publisher.topic)
  }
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
            if !publisher.terminal && publisher.generation == generation {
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
      self.debit_payloads(1, in_flight.payload.length().to_int64())
      ignore(self.remove_in_flight_at(index))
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
        self.ros_to_moq[slot].generation == generation {
        self.ros_to_moq[slot].republish_after_ms = now + BRIDGE_RETRY_DELAY_MS
      }
    PublishTrack(slot, generation) =>
      if slot >= 0 &&
        slot < self.ros_to_moq.length() &&
        !self.ros_to_moq[slot].terminal &&
        self.ros_to_moq[slot].generation == generation {
        self.ros_to_moq[slot].republish_after_ms = now + BRIDGE_RETRY_DELAY_MS
      }
    SubscribeTrack(slot, generation) =>
      if slot >= 0 && slot < self.moq_to_ros.length() {
        let entry = self.moq_to_ros[slot]
        if entry.active && !entry.dynamic && entry.generation == generation {
          entry.subscribe_after_ms = now + BRIDGE_RETRY_DELAY_MS
        }
      }
    SubscribeTracks =>
      if !self.subscribe_tracks_active {
        self.subscribe_tracks_retry_after_ms = now + BRIDGE_RETRY_DELAY_MS
      }
    PublishToRos(slot, generation, payloads) =>
      if slot >= 0 && slot < self.moq_to_ros.length() {
        let entry = self.moq_to_ros[slot]
        if entry.active && entry.generation == generation {
          self.requeue_moq_to_ros_payloads(slot, generation, payloads, out)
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
fn BridgeCore::reset_session(
  self : BridgeCore,
  now_ms : Int64,
  out : Array[BridgeCommand],
) -> Unit {
  ignore(now_ms)
  let requeued_tokens : Map[UInt64, Bool] = Map([])
  self.expired_open_commands.clear()
  self.expired_open_order.clear()
  for in_flight in self.in_flight {
    self.requeue_if_active(in_flight, out)
    requeued_tokens.set(in_flight.token.to_uint64(), true)
  }
  for (id, pending) in self.pending_commands.to_array() {
    out.push(AbandonCommand(id))
    match pending {
      OpenObject(slot, payload, _, generation, _) => {
        self.remember_expired_open_command(id)
        self.requeue_payload_for_slot(slot, generation, payload, out)
      }
      SendObject(slot, token, payload, _, generation) =>
        if requeued_tokens.get(token.to_uint64()) is None {
          self.requeue_payload_for_slot(slot, generation, payload, out)
        }
      PublishToRos(slot, generation, payloads) =>
        self.requeue_moq_to_ros_payloads(slot, generation, payloads, out)
      _ => ()
    }
    self.remove_pending(id)
  }
  for in_flight in self.in_flight {
    self.debit_payloads(1, in_flight.payload.length().to_int64())
  }
  self.in_flight.clear()
  self.in_flight_publisher_counts.clear()
  self.pending_commands.clear()
  self.pending_deadlines.clear()
  self.pending_publish_slots.clear()
  self.pending_subscribe_slots.clear()
  self.pending_open_slots.clear()
  self.pending_poll_slots.clear()
  self.pending_publish_to_ros_slots.clear()
  self.pending_send_slots.clear()
  self.pending_subscription_slots.clear()
  self.pending_subscription_topics.clear()
  self.pending_publisher_slots.clear()
  self.pending_publisher_tracks.clear()
  self.pending_send_token_ids.clear()
  self.pending_subscribe_tracks_count = 0
  self.pending_open_commands_count = 0
  self.pending_send_count = 0
  self.pending_publish_to_ros_count = 0
  self.publish_requests.clear()
  self.publish_request_slots.clear()
  self.subscribe_requests.clear()
  self.subscribe_request_slots.clear()
  self.local_subscribe_requests.clear()
  self.local_subscribe_request_slots.clear()
  self.pending_terminal_streams.clear()
  self.pending_terminal_stream_order.clear()
  for publisher in self.ros_to_moq {
    publisher.request_stream = None
    publisher.publish_accepted = false
    publisher.forwarding_enabled = true
    publisher.retry_after_ms = 0L
    publisher.republish_after_ms = 0L
    publisher.object_failure_reported = false
    publisher.drop_reported = false
  }
  for index in 0..<self.moq_to_ros.length() {
    let entry = self.moq_to_ros[index]
    entry.request_stream = None
    if entry.dynamic {
      if entry.active {
        out.push(ClosePublisher(index))
        if self.moq_to_ros_track_slots.get(entry.track_name) == Some(index) {
          self.moq_to_ros_track_slots.remove(entry.track_name)
        }
      }
      entry.active = false
      self.clear_queue_counted(entry.queue)
      entry.subscribe_after_ms = 0L
      entry.retry_after_ms = 0L
      entry.failure_reported = false
      entry.drop_reported = false
    } else {
      entry.subscribe_after_ms = 0L
      entry.retry_after_ms = 0L
      entry.failure_reported = false
      entry.drop_reported = false
    }
  }
  self.subscribe_tracks_active = false
  self.subscribe_tracks_failure_reported = false
  self.subscribe_tracks_retry_after_ms = 0L
  self.subscribe_tracks_request_id = None
  self.subscribe_tracks_stream = None
  self.session_backpressured = false
  self.session_failed = false
  self.next_topic_scan_ms = 0L
}
