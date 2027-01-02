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
      local_subscribe_requests_has_index(self, index) ||
      self.has_pending_subscribe_for_slot(index, entry.generation) ||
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
  if !self.config.all_tracks || self.subscribe_tracks_active {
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
fn BridgeCore::accept_dds_sample(
  self : BridgeCore,
  slot : Int32,
  payload : Bytes,
  out : Array[BridgeCommand],
) -> Unit {
  if slot >= 0 && slot < self.ros_to_moq.length() {
    let publisher = self.ros_to_moq[slot]
    if !publisher.terminal {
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
        let change = enqueue_payload_trimmed(publisher.queue, payload)
        self.apply_queue_change(change)
        self.queued_ros_sample_count += change.added_count -
          change.dropped_count
        if change.dropped && !publisher.drop_reported {
          publisher.drop_reported = true
          out.push(
            Log(
              "bridge: dropping the oldest queued ROS-to-MoQ payload for " +
              publisher.topic,
            ),
          )
        }
      }
      self.maybe_reset_ros_to_moq_drop_reported(slot)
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
              request_stream: None,
              retry_after_ms: 0L,
              subscribe_after_ms: 0L,
              failure_reported: false,
              drop_reported: false,
              generation: 0UL,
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
