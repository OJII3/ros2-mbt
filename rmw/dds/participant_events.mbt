///|
priv struct ReplayedSedpEntry {
  participant_guid : @core.Guid
  metadata : Bytes
}

///|
/// Discovery processing state for one participant: replayed SEDP metadata and
/// ROS graph-discovery reconcile/refresh coordination.
priv struct ParticipantDiscoveryState {
  mut replayed_sedp : Array[ReplayedSedpEntry]
  mut fail_next_sedp_replay : Bool
}

///|
fn ParticipantDiscoveryState::new() -> ParticipantDiscoveryState {
  { replayed_sedp: [], fail_next_sedp_replay: false, }
}

///|
fn ParticipantDiscoveryState::mark_sedp_replayed(
  self : ParticipantDiscoveryState,
  participant_guid : @core.Guid,
  metadata : Bytes,
) -> Unit {
  match
    self.replayed_sedp.search_by(fn(entry) {
      entry.participant_guid == participant_guid
    }) {
    Some(index) => self.replayed_sedp[index] = { participant_guid, metadata, }
    None => self.replayed_sedp.push({ participant_guid, metadata, })
  }
}

///|
fn ParticipantDiscoveryState::forget_replayed_sedp(
  self : ParticipantDiscoveryState,
  participant_guid : @core.Guid,
) -> Unit {
  self.replayed_sedp = self.replayed_sedp.filter(fn(entry) {
    entry.participant_guid != participant_guid
  })
}

///|
async fn reconcile_ros_discovery_endpoints(
  discovery : @discovery.DiscoveryService,
  ros_graph : RosGraph,
  endpoints : LocalEndpointRegistry,
  socket : @wire.Udp,
  participant_guid : @core.Guid,
  vendor_id : @core.VendorId,
) -> Result[Unit, @errors.RosError] {
  let graph = RosDiscoveryGraph::from_parts(
    discovery.graph(),
    ros_graph.ros_discovery_snapshot(),
  )
  match
    ros_graph.reconcile_endpoints(
      graph.publications(),
      graph.subscriptions(),
      socket,
      participant_guid,
      vendor_id,
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  ros_graph.refresh(participant_guid, endpoints)
}

///|
async fn ParticipantDiscoveryState::process_discovery_event(
  self : ParticipantDiscoveryState,
  event : @rtps_discovery.DiscoveryEvent,
  discovery : @discovery.DiscoveryService,
  ros_graph : RosGraph,
  endpoints : LocalEndpointRegistry,
  participant_guid : @core.Guid,
  vendor_id : @core.VendorId,
  socket : @wire.Udp,
) -> Result[Unit, @errors.RosError] {
  match event {
    Participant(remote_participant) =>
      if remote_participant.participant_guid() != participant_guid {
        let remote_guid = remote_participant.participant_guid()
        let metadata = remote_participant.to_cdr_bytes()
        let replayed = self.replayed_sedp.any(fn(entry) {
          entry.participant_guid == remote_guid && entry.metadata == metadata
        })
        if !replayed {
          if self.fail_next_sedp_replay {
            self.fail_next_sedp_replay = false
            return Err(@errors.RosError::io("injected SEDP replay failure"))
          }
          if discovery.replay_sedp(remote_participant) is Err(message) {
            return Err(message)
          }
          self.mark_sedp_replayed(remote_guid, metadata)
        }
      }
    Publication(publication) =>
      match
        ros_graph.match_publication(
          publication, socket, participant_guid, vendor_id,
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    Subscription(subscription) =>
      match
        ros_graph.match_subscription(
          subscription,
          socket,
          participant_guid,
          vendor_id,
          true,
          match ros_graph.configured_info(participant_guid, endpoints) {
            Ok(info) => Some(info)
            Err(_) => None
          },
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    EndpointRemoved(kind, endpoint_guid) => {
      ros_graph.forget_endpoint(kind, endpoint_guid)
      ros_graph.remove_ros_discovery_endpoint(endpoint_guid)
    }
    ParticipantRemoved(remote_guid) => {
      self.forget_replayed_sedp(remote_guid)
      ros_graph.forget_participant(remote_guid.prefix())
      ros_graph.remove_ros_discovery_participant(remote_guid)
    }
  }
  Ok(())
}

///|
async fn RosParticipantLocked::set_ros_node_identity(
  self : RosParticipantLocked,
  node_namespace : String,
  node_name : String,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  participant.ros_graph.set_node_identity(
    participant.participant.participant_guid(),
    participant.endpoints,
    node_namespace,
    node_name,
  )
}

///|
/// Atomically claim the participant's single node identity for
/// `@rmw.ContextFactory::create_node`.
///
/// The open check, existing-node check, and context-consumed transition are
/// performed under the state lock so concurrent `create_node` calls cannot
/// both succeed.
async fn RosParticipant::claim_ros_node_identity(
  self : RosParticipant,
  node_namespace : String,
  node_name : String,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    let participant = state.participant
    if participant.ensure_open_under_lock() is Err(message) {
      return Err(message)
    }
    if participant.context_consumed ||
      participant.ros_graph.ros_node_namespace is Some(_) ||
      participant.ros_graph.ros_node_name is Some(_) {
      return Err(
        @errors.RosError::invalid_state(
          "a node already exists for this ROS participant",
        ),
      )
    }
    participant.context_consumed = true
    match state.set_ros_node_identity(node_namespace, node_name) {
      Ok(_) => Ok(())
      Err(message) => {
        participant.context_consumed = false
        Err(message)
      }
    }
  })
}

///|
async fn RosParticipantLocked::reconcile_ros_discovery_endpoints(
  self : RosParticipantLocked,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  reconcile_ros_discovery_endpoints(
    participant.discovery,
    participant.ros_graph,
    participant.endpoints,
    participant.user_socket.socket(),
    participant.participant.participant_guid(),
    participant.participant.vendor_id(),
  )
}

///|
async fn RosParticipantLocked::process_discovery_event(
  self : RosParticipantLocked,
  event : @rtps_discovery.DiscoveryEvent,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  participant.discovery_state.process_discovery_event(
    event,
    participant.discovery,
    participant.ros_graph,
    participant.endpoints,
    participant.participant.participant_guid(),
    participant.participant.vendor_id(),
    participant.user_socket.socket(),
  )
}
