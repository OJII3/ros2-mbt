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
            self.ros_to_moq[index].object_failure_reported = false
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
            self.reset_publication(index, now, BRIDGE_TOPIC_RETRY_MS, true, out)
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
      match self.local_subscribe_requests.get(request_id) {
        Some(index) => {
          remove_local_subscribe_request(self, request_id)
          out.push(
            Log(
              "bridge: MoQ subscribe request was rejected: \{error.to_repr()}",
            ),
          )
          if index >= 0 && index < self.moq_to_ros.length() {
            let entry = self.moq_to_ros[index]
            match entry.request_stream {
              Some(stream) => self.forget_pending_terminal_stream(stream)
              None => ()
            }
            entry.request_stream = None
            if !entry.dynamic && entry.active {
              entry.subscribe_after_ms = now + BRIDGE_TOPIC_RETRY_MS
            }
          }
        }
        None => ()
      }
    }
    Subscribe(LocalSubscriptionEndedNotice(request_id, stream, _)) => {
      self.forget_pending_terminal_stream(stream)
      let request_id = request_id.to_uint64()
      match self.publish_requests.get(request_id) {
        Some(index) =>
          if index >= 0 && index < self.ros_to_moq.length() {
            self.reset_publication(index, now, BRIDGE_TOPIC_RETRY_MS, true, out)
          } else {
            remove_publish_request(self, request_id)
          }
        None =>
          match self.local_subscribe_requests.get(request_id) {
            Some(index) => {
              remove_local_subscribe_request(self, request_id)
              if index >= 0 && index < self.moq_to_ros.length() {
                let entry = self.moq_to_ros[index]
                match entry.request_stream {
                  Some(existing) =>
                    self.forget_pending_terminal_stream(existing)
                  None => ()
                }
                entry.request_stream = None
                if entry.active && !entry.dynamic {
                  entry.subscribe_after_ms = now + BRIDGE_TOPIC_RETRY_MS
                }
              }
            }
            None => remove_local_subscribe_request(self, request_id)
          }
      }
    }
    SubscribeTracks(LocalSubscribeTracksEstablishedNotice(request_id)) =>
      if self.subscribe_tracks_request_id == Some(request_id.to_uint64()) {
        self.subscribe_tracks_active = true
        self.subscribe_tracks_retry_after_ms = 0L
        self.subscribe_tracks_failure_reported = false
      }
    SubscribeTracks(LocalSubscribeTracksRejectedNotice(request_id, error)) =>
      if self.subscribe_tracks_request_id == Some(request_id.to_uint64()) {
        out.push(
          Log(
            "bridge: MoQ subscribe-tracks request was rejected: \{error.to_repr()}",
          ),
        )
        match self.subscribe_tracks_stream {
          Some(stream) => self.forget_pending_terminal_stream(stream)
          None => ()
        }
        self.subscribe_tracks_request_id = None
        self.subscribe_tracks_stream = None
        self.subscribe_tracks_active = false
        self.subscribe_tracks_retry_after_ms = now + BRIDGE_TOPIC_RETRY_MS
      }
    Publish(PeerPublicationRequestedNotice(request, track, _, _)) =>
      self.handle_publication_requested(now, request, track, snapshot, out)
    Publish(PeerPublicationEndedNotice(request)) => {
      let request_id = request.request_id().to_uint64()
      match self.subscribe_requests.get(request_id) {
        Some(index) => {
          remove_subscribe_request(self, request_id)
          if index >= 0 && index < self.moq_to_ros.length() {
            let entry = self.moq_to_ros[index]
            if entry.dynamic && !subscribe_requests_has_index(self, index) {
              out.push(ClosePublisher(index))
              self.clear_pending_for_moq_to_ros_slot(index, out)
              if self.moq_to_ros_track_slots.get(entry.track_name) ==
                Some(index) {
                self.moq_to_ros_track_slots.remove(entry.track_name)
              }
              entry.active = false
              self.clear_queue_counted(entry.queue)
              entry.retry_after_ms = 0L
              entry.subscribe_after_ms = 0L
              entry.failure_reported = false
              entry.drop_reported = false
            }
          }
        }
        None => remove_subscribe_request(self, request_id)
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
    Stream(StreamSendFinishedNotice(_, Sent)) => ()
    Stream(StreamSendFinishedNotice(stream, Reset)) =>
      self.handle_stream_terminal(stream, true, now, out)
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
        None =>
          match self.local_subscribe_requests.get(request_id.to_uint64()) {
            Some(index) => {
              remove_local_subscribe_request(self, request_id.to_uint64())
              if index >= 0 && index < self.moq_to_ros.length() {
                let entry = self.moq_to_ros[index]
                match entry.request_stream {
                  Some(stream) => self.forget_pending_terminal_stream(stream)
                  None => ()
                }
                entry.request_stream = None
                if entry.active && !entry.dynamic {
                  entry.subscribe_after_ms = now + BRIDGE_RETRY_DELAY_MS
                }
              }
            }
            None => ()
          }
      }
    Lifecycle(SessionEndedNotice(end)) => {
      let error = @errors.RosError::io("MoQ session ended: \{end.to_repr()}")
      if session_end_is_terminal(end) {
        out.push(Fail(error))
      } else {
        out.push(FailSession(error))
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
            publisher.object_failure_reported = false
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
              DropPayload => {
                if !publisher.object_failure_reported {
                  publisher.object_failure_reported = true
                  out.push(
                    Log(
                      "bridge: dropped a MoQ publish operation for " +
                      publisher.topic +
                      ": " +
                      failure.message,
                    ),
                  )
                }
                publisher.republish_after_ms = now_ms + BRIDGE_TOPIC_RETRY_MS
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
            add_publish_request(self, request_id.to_uint64(), slot)
            publisher.republish_after_ms = 0L
            publisher.object_failure_reported = false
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
              DropPayload => {
                if !publisher.object_failure_reported {
                  publisher.object_failure_reported = true
                  out.push(
                    Log(
                      "bridge: dropped a MoQ publish operation for " +
                      publisher.topic +
                      ": " +
                      failure.message,
                    ),
                  )
                }
                publisher.republish_after_ms = now_ms + BRIDGE_TOPIC_RETRY_MS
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
              add_local_subscribe_request(self, request_id.to_uint64(), slot)
              entry.subscribe_after_ms = 0L
              entry.failure_reported = false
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
                DropPayload => {
                  if !entry.failure_reported {
                    entry.failure_reported = true
                    out.push(
                      Log(
                        "bridge: dropped a MoQ subscribe operation for " +
                        entry.track_name +
                        ": " +
                        failure.message,
                      ),
                    )
                  }
                  entry.subscribe_after_ms = now_ms + BRIDGE_TOPIC_RETRY_MS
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
  result : MoqResult[@session.RequestId],
  out : Array[BridgeCommand],
) -> Unit {
  let pending = match self.take_pending(command_id) {
    Some(value) => value
    None => return
  }
  match pending {
    SubscribeTracks =>
      match result {
        Completed(request_id) => {
          self.subscribe_tracks_request_id = Some(request_id.to_uint64())
          self.subscribe_tracks_stream = None
          self.subscribe_tracks_active = true
          self.subscribe_tracks_retry_after_ms = 0L
          self.subscribe_tracks_failure_reported = false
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
            DropPayload => {
              if !self.subscribe_tracks_failure_reported {
                self.subscribe_tracks_failure_reported = true
                out.push(
                  Log(
                    "bridge: dropped a MoQ subscribe-tracks request: " +
                    failure.message,
                  ),
                )
              }
              self.subscribe_tracks_retry_after_ms = now_ms +
                BRIDGE_TOPIC_RETRY_MS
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
    AcceptReusedPublication(index, track_name, request, generation, attempts) =>
      match result {
        Completed(_) =>
          if index >= 0 &&
            index < self.moq_to_ros.length() &&
            self.moq_to_ros[index].active &&
            self.moq_to_ros[index].generation == generation {
            add_subscribe_request(self, request.request_id().to_uint64(), index)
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
            DropPayload => {
              out.push(
                Log(
                  "bridge: could not accept a reused MoQ publication for " +
                  track_name +
                  ": " +
                  failure.message,
                ),
              )
              self.emit_reject_publication(
                self.last_now_ms,
                request,
                @protocol.RequestErrorMessage::internal_error(),
                out,
              )
            }
            RetryableTopic =>
              if attempts >= BRIDGE_COMMAND_MAX_RETRIES {
                out.push(
                  Log(
                    "bridge: could not accept a reused MoQ publication for " +
                    track_name +
                    ": " +
                    failure.message,
                  ),
                )
                self.emit_reject_publication(
                  self.last_now_ms,
                  request,
                  @protocol.RequestErrorMessage::internal_error(),
                  out,
                )
              } else {
                out.push(
                  Log(
                    "bridge: could not accept a reused MoQ publication for " +
                    track_name +
                    ": " +
                    failure.message,
                  ),
                )
                self.emit_accept_publication(
                  self.last_now_ms,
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
          }
        Skipped => ()
      }
    PeerPublisherAccept(slot, track_name, track, request, attempts) =>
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
              request_stream: None,
              retry_after_ms: 0L,
              subscribe_after_ms: 0L,
              failure_reported: false,
              drop_reported: false,
              generation: 0UL,
            },
            out,
          )
          add_subscribe_request(self, request.request_id().to_uint64(), slot)
        }
        Failed(failure) =>
          match failure.disposition() {
            SessionFatal => {
              out.push(ClosePublisher(slot))
              out.push(
                Log(
                  "bridge: could not accept a MoQ publication for " +
                  track_name +
                  ": " +
                  failure.message,
                ),
              )
              out.push(
                FailSession(
                  @errors.RosError::io(
                    "MoQ session failure: " + failure.message,
                  ),
                ),
              )
            }
            DropPayload => {
              out.push(ClosePublisher(slot))
              out.push(
                Log(
                  "bridge: could not accept a MoQ publication for " +
                  track_name +
                  ": " +
                  failure.message,
                ),
              )
              self.emit_reject_publication(
                self.last_now_ms,
                request,
                @protocol.RequestErrorMessage::internal_error(),
                out,
              )
            }
            RetryableTopic =>
              if attempts >= BRIDGE_COMMAND_MAX_RETRIES {
                out.push(ClosePublisher(slot))
                out.push(
                  Log(
                    "bridge: could not accept a MoQ publication for " +
                    track_name +
                    ": " +
                    failure.message,
                  ),
                )
                self.emit_reject_publication(
                  self.last_now_ms,
                  request,
                  @protocol.RequestErrorMessage::internal_error(),
                  out,
                )
              } else {
                out.push(
                  Log(
                    "bridge: could not accept a MoQ publication for " +
                    track_name +
                    ": " +
                    failure.message,
                  ),
                )
                self.emit_accept_publication(
                  self.last_now_ms,
                  request,
                  PeerPublisherAccept(
                    slot,
                    track_name,
                    track,
                    request,
                    attempts + 1,
                  ),
                  out,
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
            let change = insert_front_bounded_trimmed(
              entry.queue,
              payloads[index],
            )
            self.apply_queue_change(change)
            if change.dropped && !entry.drop_reported {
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
