///|
/// Locally registered SEDP endpoints and their ROS graph-discovery metadata.
///
/// The registry owns the local endpoint list and keeps the cached ROS graph
/// sample and ROS graph-discovery endpoint metadata in sync with endpoint
/// registration, removal, and rollback.
priv struct LocalEndpointRegistry {
  endpoints : Array[@rtps.SedpEndpointData]
}

///|
fn LocalEndpointRegistry::new() -> LocalEndpointRegistry {
  { endpoints: [], }
}

///|
fn LocalEndpointRegistry::contains(
  self : LocalEndpointRegistry,
  endpoint_guid : @rtps.Guid,
) -> Bool {
  self.endpoints.any(fn(endpoint) { endpoint.endpoint_guid() == endpoint_guid })
}

///|
fn LocalEndpointRegistry::snapshot(
  self : LocalEndpointRegistry,
) -> Array[@rtps.SedpEndpointData] {
  self.endpoints.map(fn(endpoint) { endpoint.copy() })
}

///|
fn LocalEndpointRegistry::participant_entities_info(
  self : LocalEndpointRegistry,
  participant_guid : @rtps.Guid,
  node_namespace : String,
  node_name : String,
) -> Result[@ros_types.ParticipantEntitiesInfo, @errors.RosError] {
  let node = @ros_types.NodeEntitiesInfo::new(node_namespace, node_name)
  for endpoint in self.endpoints {
    if endpoint.topic_name() == @ros_types.ROS_DISCOVERY_INFO_TOPIC_NAME {
      continue
    }
    let gid = match @ros_types.gid_from_guid(endpoint.endpoint_guid()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match endpoint.kind() {
      Publication => node.add_writer_gid(gid)
      Subscription => node.add_reader_gid(gid)
    }
  }
  let participant_gid = match @ros_types.gid_from_guid(participant_guid) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let info = @ros_types.ParticipantEntitiesInfo::new(participant_gid)
  info.add_node(node)
  Ok(info)
}

///|
fn LocalEndpointRegistry::admit(
  self : LocalEndpointRegistry,
  discovery : @discovery.DiscoveryService,
  participant_guid : @rtps.Guid,
  endpoint : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  let registered = endpoint.with_participant_guid(participant_guid)
  if self.contains(registered.endpoint_guid()) {
    return Err(
      @errors.RosError::invalid_state("the SEDP endpoint is already registered"),
    )
  }
  if discovery.queue_sedp_to_all(registered) is Err(message) {
    return Err(message)
  }
  self.endpoints.push(registered)
  Ok(())
}

///|
async fn LocalEndpointRegistry::register(
  self : LocalEndpointRegistry,
  discovery : @discovery.DiscoveryService,
  ros_graph : RosGraph,
  participant_guid : @rtps.Guid,
  endpoint : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  if self.admit(discovery, participant_guid, endpoint) is Err(message) {
    return Err(message)
  }
  if discovery.flush_outgoing() is Err(message) {
    return Err(message)
  }
  ros_graph.refresh(participant_guid, self)
}

///|
async fn LocalEndpointRegistry::unregister(
  self : LocalEndpointRegistry,
  discovery : @discovery.DiscoveryService,
  ros_graph : RosGraph,
  participant_guid : @rtps.Guid,
  endpoint_guid : @rtps.Guid,
) -> Result[Unit, @errors.RosError] {
  let endpoint_index = match
    self.endpoints.search_by(fn(endpoint) {
      endpoint.endpoint_guid() == endpoint_guid
    }) {
    Some(index) => index
    None =>
      return Err(
        @errors.RosError::invalid_state("the SEDP endpoint is not registered"),
      )
  }
  let endpoint = self.endpoints[endpoint_index]
  if discovery.dispose_sedp_to_all(endpoint) is Err(message) {
    return Err(message)
  }
  ignore(self.endpoints.remove(endpoint_index))
  ros_graph.forget_local_endpoint_metadata(participant_guid, endpoint_guid)
  ros_graph.refresh(participant_guid, self)
}

///|
async fn LocalEndpointRegistry::rollback(
  self : LocalEndpointRegistry,
  discovery : @discovery.DiscoveryService,
  ros_graph : RosGraph,
  participant_guid : @rtps.Guid,
  endpoint_guid : @rtps.Guid,
) -> Unit {
  let endpoint_index = match
    self.endpoints.search_by(fn(endpoint) {
      endpoint.endpoint_guid() == endpoint_guid
    }) {
    Some(index) => index
    None => return
  }
  let endpoint = self.endpoints[endpoint_index]
  ignore(self.endpoints.remove(endpoint_index))
  ros_graph.forget_local_endpoint_metadata(participant_guid, endpoint_guid)
  ignore(discovery.dispose_sedp_to_all(endpoint))
  ignore(ros_graph.refresh(participant_guid, self))
}

///|
async fn LocalEndpointRegistry::dispose_all(
  self : LocalEndpointRegistry,
  discovery : @discovery.DiscoveryService,
) -> Result[Unit, @errors.RosError] {
  for endpoint in self.endpoints {
    if discovery.dispose_sedp_to_all(endpoint) is Err(message) {
      return Err(message)
    }
  }
  Ok(())
}

///|
fn RosParticipant::has_local_endpoint_registered(
  self : RosParticipant,
  endpoint_guid : @rtps.Guid,
) -> Bool {
  self.endpoints.contains(endpoint_guid)
}

///|
/// Return a snapshot of the local SEDP endpoints registered with this participant.
pub fn RosParticipant::local_endpoints(
  self : RosParticipant,
) -> Array[@rtps.SedpEndpointData] {
  self.endpoints.snapshot()
}

///|
/// Build one ROS graph-discovery sample from the registered local endpoints.
pub fn RosParticipant::participant_entities_info(
  self : RosParticipant,
  node_namespace : String,
  node_name : String,
) -> Result[@ros_types.ParticipantEntitiesInfo, @errors.RosError] {
  self.endpoints.participant_entities_info(
    self.participant.participant_guid(),
    node_namespace,
    node_name,
  )
}

///|
async fn RosParticipantLocked::register_endpoint(
  self : RosParticipantLocked,
  endpoint : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  participant.endpoints.register(
    participant.discovery,
    participant.ros_graph,
    participant.participant.participant_guid(),
    endpoint,
  )
}

///|
/// The participant GUID in the endpoint is normalized to the local participant
/// GUID. The endpoint is retained so it can be announced to participants that
/// are discovered later.
pub async fn RosParticipant::register_endpoint(
  self : RosParticipant,
  endpoint : @rtps.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) { state.register_endpoint(endpoint) })
}

///|
async fn RosParticipantLocked::unregister_endpoint(
  self : RosParticipantLocked,
  endpoint_guid : @rtps.Guid,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  participant.endpoints.unregister(
    participant.discovery,
    participant.ros_graph,
    participant.participant.participant_guid(),
    endpoint_guid,
  )
}

///|
/// Dispose and forget one locally registered SEDP endpoint.
pub async fn RosParticipant::unregister_endpoint(
  self : RosParticipant,
  endpoint_guid : @rtps.Guid,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.unregister_endpoint(endpoint_guid)
  })
}

///|
async fn RosParticipantLocked::rollback_endpoint_registration(
  self : RosParticipantLocked,
  endpoint_guid : @rtps.Guid,
) -> Unit {
  let participant = self.participant
  participant.endpoints.rollback(
    participant.discovery,
    participant.ros_graph,
    participant.participant.participant_guid(),
    endpoint_guid,
  )
}

///|
async fn RosParticipant::rollback_endpoint_registration(
  self : RosParticipant,
  endpoint_guid : @rtps.Guid,
) -> Unit {
  self.with_state_lock(async fn(state) {
    state.rollback_endpoint_registration(endpoint_guid)
  })
}

///|
/// When `type_hash` is supplied, it is advertised in the SEDP USER_DATA
/// parameter as the RIHS01 type hash.
pub async fn RosParticipant::register_topic_endpoint(
  self : RosParticipant,
  topic : @ros_types.RosTopic,
  kind : @rtps.SedpEndpointKind,
  endpoint_id : @rtps.EntityId,
  qos : @rtps.SedpQos,
  type_hash? : String,
) -> Result[Unit, @errors.RosError] {
  self.register_topic_endpoint_at(
    topic,
    kind,
    endpoint_id,
    qos,
    self.user_locator,
    type_hash?,
  )
}

///|
async fn RosParticipantLocked::register_service_server(
  self : RosParticipantLocked,
  service : @ros_types.RosService,
  request_reader_id : @rtps.EntityId,
  response_writer_id : @rtps.EntityId,
  request_type_hash : String?,
  response_type_hash : String?,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  let prefix = participant.participant.participant_guid().prefix()
  let request_guid = @rtps.Guid::new(prefix, request_reader_id)
  let response_guid = @rtps.Guid::new(prefix, response_writer_id)
  let request = match
    ros_service_request_to_sedp(
      service,
      Subscription,
      request_guid,
      related_endpoint=response_guid,
      type_hash?=request_type_hash,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  request.add_unicast_locator(participant.user_locator)
  let response = match
    ros_service_response_to_sedp(
      service,
      Publication,
      response_guid,
      related_endpoint=request_guid,
      type_hash?=response_type_hash,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  response.add_unicast_locator(participant.user_locator)
  let request_existed = participant.has_local_endpoint_registered(request_guid)
  if self.register_endpoint(request) is Err(message) {
    if !request_existed {
      self.rollback_endpoint_registration(request_guid)
    }
    return Err(message)
  }
  let response_existed = participant.has_local_endpoint_registered(
    response_guid,
  )
  if self.register_endpoint(response) is Err(message) {
    if !response_existed {
      self.rollback_endpoint_registration(response_guid)
    }
    self.rollback_endpoint_registration(request_guid)
    return Err(message)
  }
  Ok(())
}

///|
/// Optional `request_type_hash` and `response_type_hash` values are advertised
/// in the corresponding SEDP USER_DATA parameters.
pub async fn RosParticipant::register_service_server(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_reader_id : @rtps.EntityId,
  response_writer_id : @rtps.EntityId,
  request_type_hash? : String,
  response_type_hash? : String,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.register_service_server(
      service, request_reader_id, response_writer_id, request_type_hash, response_type_hash,
    )
  })
}

///|
async fn RosParticipantLocked::register_service_client(
  self : RosParticipantLocked,
  service : @ros_types.RosService,
  request_writer_id : @rtps.EntityId,
  response_reader_id : @rtps.EntityId,
  request_type_hash : String?,
  response_type_hash : String?,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  let prefix = participant.participant.participant_guid().prefix()
  let request_guid = @rtps.Guid::new(prefix, request_writer_id)
  let response_guid = @rtps.Guid::new(prefix, response_reader_id)
  let request = match
    ros_service_request_to_sedp(
      service,
      Publication,
      request_guid,
      related_endpoint=response_guid,
      type_hash?=request_type_hash,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  request.add_unicast_locator(participant.user_locator)
  let response = match
    ros_service_response_to_sedp(
      service,
      Subscription,
      response_guid,
      related_endpoint=request_guid,
      type_hash?=response_type_hash,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  response.add_unicast_locator(participant.user_locator)
  let request_existed = participant.has_local_endpoint_registered(request_guid)
  if self.register_endpoint(request) is Err(message) {
    if !request_existed {
      self.rollback_endpoint_registration(request_guid)
    }
    return Err(message)
  }
  let response_existed = participant.has_local_endpoint_registered(
    response_guid,
  )
  if self.register_endpoint(response) is Err(message) {
    if !response_existed {
      self.rollback_endpoint_registration(response_guid)
    }
    self.rollback_endpoint_registration(request_guid)
    return Err(message)
  }
  Ok(())
}

///|
/// Optional `request_type_hash` and `response_type_hash` values are advertised
/// in the corresponding SEDP USER_DATA parameters.
pub async fn RosParticipant::register_service_client(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_writer_id : @rtps.EntityId,
  response_reader_id : @rtps.EntityId,
  request_type_hash? : String,
  response_type_hash? : String,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.register_service_client(
      service, request_writer_id, response_reader_id, request_type_hash, response_type_hash,
    )
  })
}

///|
async fn RosParticipantLocked::register_ros_discovery_info(
  self : RosParticipantLocked,
  publication_id : @rtps.EntityId,
  subscription_id : @rtps.EntityId,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  let prefix = participant.participant.participant_guid().prefix()
  let publication = match
    @ros_types.ros_discovery_info_to_sedp(
      Publication,
      @rtps.Guid::new(prefix, publication_id),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  publication.add_unicast_locator(participant.user_locator)
  if self.register_endpoint(publication) is Err(message) {
    return Err(message)
  }
  let subscription = match
    @ros_types.ros_discovery_info_to_sedp(
      Subscription,
      @rtps.Guid::new(prefix, subscription_id),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  subscription.add_unicast_locator(participant.user_locator)
  match self.register_endpoint(subscription) {
    Ok(_) => {
      participant.ros_graph.set_graph_endpoint_ids(
        publication_id, subscription_id,
      )
      self.reconcile_ros_discovery_endpoints()
    }
    Err(message) => Err(message)
  }
}

///|
/// Register the reliable ROS graph-discovery publication and subscription.
pub async fn RosParticipant::register_ros_discovery_info(
  self : RosParticipant,
  publication_id : @rtps.EntityId,
  subscription_id : @rtps.EntityId,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.register_ros_discovery_info(publication_id, subscription_id)
  })
}

///|
/// Register the default ROS graph endpoints (`b"gph"` publication and
/// subscription) and enable `ros_discovery_info` exchange.
pub async fn RosParticipant::register_default_ros_discovery_info(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  let publication_id = match
    @rtps.EntityId::new(b"gph", @ros_types.ROS_GRAPH_PUBLICATION_ENTITY_KIND) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let subscription_id = match
    @rtps.EntityId::new(b"gph", @ros_types.ROS_GRAPH_SUBSCRIPTION_ENTITY_KIND) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.register_ros_discovery_info(publication_id, subscription_id)
}
