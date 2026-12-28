///|
fn DdsCore::local_participant_entities_info(
  self : DdsCore,
) -> Result[@rmw_dds_common.ParticipantEntitiesInfo, @errors.RosError] {
  let node_namespace = match self.ros_node_namespace {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_state(
          "the ROS node identity has not been configured",
        ),
      )
  }
  let node_name = match self.ros_node_name {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_state(
          "the ROS node identity has not been configured",
        ),
      )
  }
  let node = @rmw_dds_common.NodeEntitiesInfo::new(node_namespace, node_name)
  for endpoint in self.local_endpoints {
    if endpoint.topic_name() == @ros_discovery.ROS_DISCOVERY_INFO_TOPIC_NAME {
      continue
    }
    let gid = match @ros_discovery.gid_from_guid(endpoint.endpoint_guid()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match endpoint.kind() {
      Publication => node.add_writer_gid(gid)
      Subscription => node.add_reader_gid(gid)
    }
  }
  let participant_gid = match
    @ros_discovery.gid_from_guid(self.participant_guid()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let info = @rmw_dds_common.ParticipantEntitiesInfo::new(participant_gid)
  info.add_node(node)
  Ok(info)
}

///|
fn DdsCore::refresh_ros_graph(
  self : DdsCore,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  if self.ros_node_namespace is None || self.ros_node_name is None {
    self.latest_graph_info = None
    return Ok(())
  }
  let info = match self.local_participant_entities_info() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.latest_graph_info = Some(info.copy())
  let publication_id = match self.graph_publication_core_id {
    Some(value) => value
    None => return Ok(())
  }
  match self.find_publisher_index(publication_id) {
    Some(_) => ()
    None => return Ok(())
  }
  self.publish_ros_graph_info(info, now_ms)
}

///|
fn DdsCore::publish_ros_graph_info(
  self : DdsCore,
  info : @rmw_dds_common.ParticipantEntitiesInfo,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  self.latest_graph_info = Some(info.copy())
  let publication_id = match self.graph_publication_core_id {
    Some(value) => value
    None => return Ok(())
  }
  match self.find_publisher_index(publication_id) {
    Some(_) => ()
    None => return Ok(())
  }
  let payload = match info.to_cdr_bytes() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match self.publish_at(publication_id, payload, now_ms) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  self.emit_graph_changed()
  Ok(())
}

///|
fn DdsCore::handle_graph_subscription_sample(
  self : DdsCore,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  let info = match
    @rmw_dds_common.ParticipantEntitiesInfo::from_cdr_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.discovery_graph.ingest_ros_discovery_info(info)
  self.emit_graph_changed()
  Ok(())
}

///|
fn DdsCore::replay_pending_publishers(
  self : DdsCore,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  for index in 0..<self.publishers.length() {
    let publisher = self.publishers[index]
    self.expire_publisher_lifespan(publisher, now_ms)
    let mut has_pending = false
    for target in publisher.targets {
      if target.pending_replay {
        has_pending = true
      }
    }
    if !has_pending {
      continue
    }
    let samples = publisher.history.copy()
    let mut replayed = false
    for target in publisher.targets {
      if !target.pending_replay {
        continue
      }
      let mut target_replayed = false
      for sample in samples {
        let timestamp_ns = core_ms_to_ns(sample.write_time_ms)
        match target.writer {
          Reliable(state) => {
            if sample.sequence_number > state.next_sequence_number() {
              match state.set_next_sequence_number(sample.sequence_number) {
                Ok(value) => value
                Err(message) => return Err(message)
              }
            }
            if sample.sequence_number == state.next_sequence_number() {
              let prepared = match
                state.prepare_write_at(
                  sample.sequence_number,
                  sample.payload,
                  related_sample_identity?=sample.related_sample_identity,
                  timestamp_ns~,
                ) {
                Ok(value) => value
                Err(message) => return Err(message)
              }
              match state.commit_write(prepared) {
                Ok(_) => ()
                Err(message) => return Err(message)
              }
              let messages = match state.messages_for_prepared(prepared) {
                Ok(value) => value
                Err(message) => return Err(message)
              }
              match
                self.push_writer_messages(User, publisher.id, target, messages) {
                Ok(_) => ()
                Err(message) => return Err(message)
              }
              target_replayed = true
            }
          }
          BestEffort(state) => {
            if sample.sequence_number > state.next_sequence_number() {
              match state.set_next_sequence_number(sample.sequence_number) {
                Ok(_) => ()
                Err(message) => return Err(message)
              }
            }
            if sample.sequence_number == state.next_sequence_number() {
              let messages = match
                state.messages_for_write_at(
                  sample.sequence_number,
                  sample.payload,
                  timestamp_ns~,
                ) {
                Ok(value) => value
                Err(message) => return Err(message)
              }
              match state.commit_write_at(sample.sequence_number) {
                Ok(_) => ()
                Err(message) => return Err(message)
              }
              match
                self.push_writer_messages(User, publisher.id, target, messages) {
                Ok(_) => ()
                Err(message) => return Err(message)
              }
              target_replayed = true
            }
          }
        }
      }
      target.pending_replay = false
      if target_replayed {
        replayed = true
        match target.writer {
          Reliable(_) => {
            let next_deadline = now_ms + self.config.heartbeat_interval_ms
            match target.next_heartbeat_ms {
              Some(existing) =>
                target.next_heartbeat_ms = Some(existing.min(next_deadline))
              None => target.next_heartbeat_ms = Some(next_deadline)
            }
          }
          BestEffort(_) => ()
        }
      }
    }
    if self.graph_publication_core_id == Some(publisher.id) && replayed {
      self.emit_graph_changed()
    }
  }
  Ok(())
}

///|
fn DdsCore::reset_node_identity(self : DdsCore) -> Unit {
  self.ros_node_namespace = None
  self.ros_node_name = None
  self.latest_graph_info = None
  self.graph_publication_core_id = None
  self.graph_subscription_core_id = None
}

///|
fn DdsCore::rollback_node_identity(
  self : DdsCore,
  publication_core_id : UInt64?,
  subscription_core_id : UInt64?,
  now_ms : Int64,
) -> Unit {
  self.reset_node_identity()
  match publication_core_id {
    Some(id) => ignore(self.close_publisher(id, now_ms))
    None => ()
  }
  match subscription_core_id {
    Some(id) => ignore(self.close_subscription(id, now_ms))
    None => ()
  }
}

///|
/// Configure the local ROS node identity and register the default
/// `ros_discovery_info` graph publication and subscription endpoints.
///
/// The core supports a single node per participant: calling this again after a
/// successful configuration fails with `InvalidState`.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::set_node_identity(
  self : DdsCore,
  node_namespace : String,
  name : String,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  if self.ros_node_namespace is Some(_) || self.ros_node_name is Some(_) {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS node identity has already been configured",
      ),
    )
  }
  let probe = @rmw_dds_common.NodeEntitiesInfo::new(node_namespace, name)
  match probe.to_cdr_bytes() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let publication_entity_id = match
    @rtps_core.EntityId::new(
      b"gph",
      @ros_discovery.ROS_GRAPH_PUBLICATION_ENTITY_KIND,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let subscription_entity_id = match
    @rtps_core.EntityId::new(
      b"gph",
      @ros_discovery.ROS_GRAPH_SUBSCRIPTION_ENTITY_KIND,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let prefix = self.participant_guid().prefix()
  let publication_guid = @rtps_core.Guid::new(prefix, publication_entity_id)
  let subscription_guid = @rtps_core.Guid::new(prefix, subscription_entity_id)
  let publication = match
    @ros_discovery.ros_discovery_info_to_sedp(Publication, publication_guid) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for locator in self.user_locators {
    publication.add_unicast_locator(locator)
  }
  let subscription = match
    @ros_discovery.ros_discovery_info_to_sedp(Subscription, subscription_guid) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for locator in self.user_locators {
    subscription.add_unicast_locator(locator)
  }
  let publication_qos = match publication.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let subscription_qos = match subscription.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.ros_node_namespace = Some(node_namespace)
  self.ros_node_name = Some(name)
  let publication_core_id = match
    self.register_publisher(
      publication.topic_name(),
      publication.type_name(),
      publication_qos,
      Some(@ros_discovery.ROS_DISCOVERY_INFO_TYPE_HASH),
      publication_guid,
      false,
      publication,
      now_ms,
    ) {
    Ok(value) => value
    Err(message) => {
      self.reset_node_identity()
      return Err(message)
    }
  }
  self.graph_publication_core_id = Some(publication_core_id)
  let subscription_core_id = match
    self.register_subscription(
      subscription.topic_name(),
      subscription.type_name(),
      subscription_qos,
      Some(@ros_discovery.ROS_DISCOVERY_INFO_TYPE_HASH),
      subscription_guid,
      false,
      Graph,
      subscription,
      now_ms,
    ) {
    Ok(value) => value
    Err(message) => {
      self.rollback_node_identity(Some(publication_core_id), None, now_ms)
      return Err(message)
    }
  }
  self.graph_subscription_core_id = Some(subscription_core_id)
  self.emit_graph_changed()
  Ok(())
}
