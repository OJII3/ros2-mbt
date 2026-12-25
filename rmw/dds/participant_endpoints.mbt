///|
/// Locally registered SEDP endpoints and their ROS graph-discovery metadata.
///
/// The registry owns the local endpoint list and keeps the cached ROS graph
/// sample and ROS graph-discovery endpoint metadata in sync with endpoint
/// registration, removal, and rollback.
priv struct LocalEndpointRegistry {
  endpoints : Array[@rtps_discovery.SedpEndpointData]
}

///|
fn LocalEndpointRegistry::new() -> LocalEndpointRegistry {
  { endpoints: [], }
}

///|
fn LocalEndpointRegistry::contains(
  self : LocalEndpointRegistry,
  endpoint_guid : @core.Guid,
) -> Bool {
  self.endpoints.any(fn(endpoint) { endpoint.endpoint_guid() == endpoint_guid })
}

///|
fn LocalEndpointRegistry::snapshot(
  self : LocalEndpointRegistry,
) -> Array[@rtps_discovery.SedpEndpointData] {
  self.endpoints.map(fn(endpoint) { endpoint.copy() })
}

///|
fn LocalEndpointRegistry::participant_entities_info(
  self : LocalEndpointRegistry,
  participant_guid : @core.Guid,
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
fn LocalEndpointRegistry::clear(self : LocalEndpointRegistry) -> Unit {
  self.endpoints.clear()
}

///|
/// Transactionally register one local SEDP endpoint.
///
/// Duplicate checks, SEDP announcement queueing, flush and graph refresh are
/// rolled back if any step fails so no local registry or cached graph ghost
/// remains on error.
async fn LocalEndpointRegistry::register(
  self : LocalEndpointRegistry,
  discovery : @discovery.DiscoveryService,
  ros_graph : RosGraph,
  participant_guid : @core.Guid,
  endpoint : @rtps_discovery.SedpEndpointData,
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
  if discovery.flush_outgoing() is Err(message) {
    // Tombstone the history entry admitted above so a later flush cannot
    // announce an endpoint that was never locally registered.
    ignore(discovery.dispose_sedp_to_all(registered))
    return Err(message)
  }
  self.endpoints.push(registered)
  match ros_graph.refresh(participant_guid, self) {
    Ok(_) => Ok(())
    Err(message) => {
      match
        self.endpoints.search_by(fn(endpoint) {
          endpoint.endpoint_guid() == registered.endpoint_guid()
        }) {
        Some(index) => ignore(self.endpoints.remove(index))
        None => ()
      }
      ros_graph.forget_local_endpoint_metadata(
        participant_guid,
        registered.endpoint_guid(),
      )
      ignore(discovery.dispose_sedp_to_all(registered))
      ignore(ros_graph.refresh(participant_guid, self))
      Err(message)
    }
  }
}

///|
async fn LocalEndpointRegistry::unregister(
  self : LocalEndpointRegistry,
  discovery : @discovery.DiscoveryService,
  ros_graph : RosGraph,
  participant_guid : @core.Guid,
  endpoint_guid : @core.Guid,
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
    // Keep the local entry so the caller can retry the release.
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
  participant_guid : @core.Guid,
  endpoint_guid : @core.Guid,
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
/// Normalize and validate an optional SEDP type hash: an empty string means
/// "no type hash" and omits the `typehash=` USER_DATA parameter; any
/// non-empty hash must be a valid RIHS01 hash.
fn normalize_type_hash(
  type_hash : String?,
) -> Result[String?, @errors.RosError] {
  match type_hash {
    Some(hash) if hash != "" =>
      if @ros_types.ros_type_hash_is_valid(hash) {
        Ok(Some(hash))
      } else {
        Err(
          @errors.RosError::invalid_argument(
            "the ROS type hash is not a valid RIHS01 hash: " + hash,
          ),
        )
      }
    _ => Ok(None)
  }
}

///|
/// Central local-endpoint validation shared by every participant registration
/// path: the DDS backend does not enforce finite lifespan, and non-empty SEDP
/// type hashes must be valid RIHS01 hashes.
fn validate_local_endpoint(
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  let qos = match endpoint.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if qos.lifespan_seconds() != 0x7FFFFFFF ||
    qos.lifespan_fraction() != 0xFFFFFFFFU {
    return Err(
      @errors.RosError::unsupported(
        "finite lifespan is unsupported for local endpoints: the DDS backend does not enforce lifespan",
      ),
    )
  }
  match endpoint.type_hash() {
    Ok(Some(hash)) =>
      if !@ros_types.ros_type_hash_is_valid(hash) {
        return Err(
          @errors.RosError::invalid_argument(
            "the ROS type hash is not a valid RIHS01 hash: " + hash,
          ),
        )
      }
    Ok(None) => ()
    Err(message) => return Err(message)
  }
  Ok(())
}

///|
/// DDS transport API used by the ROS layer: `has_local_endpoint_registered`.
pub fn RosParticipant::has_local_endpoint_registered(
  self : RosParticipant,
  endpoint_guid : @core.Guid,
) -> Bool {
  self.endpoints.contains(endpoint_guid)
}

///|
/// Return a snapshot of the local SEDP endpoints registered with this participant.
#warnings("-unused_value")
pub fn RosParticipant::local_endpoints(
  self : RosParticipant,
) -> Array[@rtps_discovery.SedpEndpointData] {
  self.endpoints.snapshot()
}

///|
/// Build one ROS graph-discovery sample from the registered local endpoints.
#warnings("-unused_value")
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
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  if participant.ensure_open_under_lock() is Err(message) {
    return Err(message)
  }
  match validate_local_endpoint(endpoint) {
    Err(message) => return Err(message)
    Ok(_) => ()
  }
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
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) { state.register_endpoint(endpoint) })
}

///|
async fn RosParticipantLocked::unregister_endpoint(
  self : RosParticipantLocked,
  endpoint_guid : @core.Guid,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  match participant.lifecycle {
    Open => ()
    Closed | Transferred => return Ok(())
  }
  if participant.fail_endpoint_unregisters > 0 {
    participant.fail_endpoint_unregisters -= 1
    return Err(@errors.RosError::io("injected endpoint unregister failure"))
  }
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
  endpoint_guid : @core.Guid,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.unregister_endpoint(endpoint_guid)
  })
}

///|
async fn RosParticipantLocked::rollback_endpoint_registration(
  self : RosParticipantLocked,
  endpoint_guid : @core.Guid,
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
  endpoint_guid : @core.Guid,
) -> Unit {
  self.with_state_lock(async fn(state) {
    state.rollback_endpoint_registration(endpoint_guid)
  })
}

///|
/// When `type_hash` is supplied, it is advertised in the SEDP USER_DATA
/// parameter as the RIHS01 type hash.
///
/// Low-level CLI escape hatch; prefer the managed endpoint factories.
pub async fn RosParticipant::register_topic_endpoint(
  self : RosParticipant,
  topic : @ros_types.RosTopic,
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_id : @core.EntityId,
  qos : @rtps_discovery.SedpQos,
  type_hash? : String,
) -> Result[Unit, @errors.RosError] {
  let type_hash = match normalize_type_hash(type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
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
/// Register a ROS topic endpoint using an RMW-neutral QoS profile.
///
/// The profile is validated and converted by the DDS backend before the
/// endpoint is registered. Unlike user topic endpoints created through the
/// RMW node factory, internal endpoints such as action feedback and status may
/// use transient-local durability.
pub async fn RosParticipant::register_topic_endpoint_with_qos(
  self : RosParticipant,
  topic : @ros_types.RosTopic,
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_id : @core.EntityId,
  qos : @rmw.Qos,
  type_hash? : String,
) -> Result[Unit, @errors.RosError] {
  let middleware_qos = match MiddlewareQos::from_rmw(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.register_topic_endpoint(
    topic,
    kind,
    endpoint_id,
    middleware_qos.backend,
    type_hash?,
  )
}

///|
async fn RosParticipantLocked::register_service_server(
  self : RosParticipantLocked,
  service : @ros_types.RosService,
  request_reader_id : @core.EntityId,
  response_writer_id : @core.EntityId,
  request_type_hash : String?,
  response_type_hash : String?,
) -> Result[Unit, @errors.RosError] {
  let request_type_hash = match normalize_type_hash(request_type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_type_hash = match normalize_type_hash(response_type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let participant = self.participant
  let prefix = participant.participant.participant_guid().prefix()
  let request_guid = @core.Guid::new(prefix, request_reader_id)
  let response_guid = @core.Guid::new(prefix, response_writer_id)
  let request = match
    @dds_core.ros_service_request_to_sedp(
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
    @dds_core.ros_service_response_to_sedp(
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
    if !request_existed {
      self.rollback_endpoint_registration(request_guid)
    }
    return Err(message)
  }
  Ok(())
}

///|
/// Optional `request_type_hash` and `response_type_hash` values are advertised
/// in the corresponding SEDP USER_DATA parameters.
async fn RosParticipant::register_service_server(
  self : RosParticipant,
  service : @ros_types.RosService,
  request_reader_id : @core.EntityId,
  response_writer_id : @core.EntityId,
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
  request_writer_id : @core.EntityId,
  response_reader_id : @core.EntityId,
  request_type_hash : String?,
  response_type_hash : String?,
) -> Result[Unit, @errors.RosError] {
  let request_type_hash = match normalize_type_hash(request_type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_type_hash = match normalize_type_hash(response_type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let participant = self.participant
  let prefix = participant.participant.participant_guid().prefix()
  let request_guid = @core.Guid::new(prefix, request_writer_id)
  let response_guid = @core.Guid::new(prefix, response_reader_id)
  let request = match
    @dds_core.ros_service_request_to_sedp(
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
    @dds_core.ros_service_response_to_sedp(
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
    if !request_existed {
      self.rollback_endpoint_registration(request_guid)
    }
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
  request_writer_id : @core.EntityId,
  response_reader_id : @core.EntityId,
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
  publication_id : @core.EntityId,
  subscription_id : @core.EntityId,
) -> Result[Unit, @errors.RosError] {
  let participant = self.participant
  if participant.ensure_open_under_lock() is Err(message) {
    return Err(message)
  }
  let prefix = participant.participant.participant_guid().prefix()
  let publication = match
    @ros_types.ros_discovery_info_to_sedp(
      Publication,
      @core.Guid::new(prefix, publication_id),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  publication.add_unicast_locator(participant.user_locator)
  let publication_existed = participant.has_local_endpoint_registered(
    publication.endpoint_guid(),
  )
  if self.register_endpoint(publication) is Err(message) {
    return Err(message)
  }
  let subscription = match
    @ros_types.ros_discovery_info_to_sedp(
      Subscription,
      @core.Guid::new(prefix, subscription_id),
    ) {
    Ok(value) => value
    Err(message) => {
      if !publication_existed {
        self.rollback_endpoint_registration(publication.endpoint_guid())
      }
      return Err(message)
    }
  }
  subscription.add_unicast_locator(participant.user_locator)
  let subscription_existed = participant.has_local_endpoint_registered(
    subscription.endpoint_guid(),
  )
  if self.register_endpoint(subscription) is Err(message) {
    if !publication_existed {
      self.rollback_endpoint_registration(publication.endpoint_guid())
    }
    return Err(message)
  }
  let old_publication_id = participant.ros_graph.graph_publication_id
  let old_subscription_id = participant.ros_graph.graph_subscription_id
  participant.ros_graph.set_graph_endpoint_ids(publication_id, subscription_id)
  match self.reconcile_ros_discovery_endpoints() {
    Ok(_) => Ok(())
    Err(message) => {
      participant.ros_graph.reset_ros_discovery_links()
      match (old_publication_id, old_subscription_id) {
        (Some(old_publication), Some(old_subscription)) =>
          participant.ros_graph.set_graph_endpoint_ids(
            old_publication, old_subscription,
          )
        _ => participant.ros_graph.clear_graph_endpoint_ids()
      }
      if !publication_existed {
        self.rollback_endpoint_registration(publication.endpoint_guid())
      }
      if !subscription_existed {
        self.rollback_endpoint_registration(subscription.endpoint_guid())
      }
      // Best-effort restore of any graph-discovery links for the previous
      // graph endpoint identity.
      if old_publication_id is Some(_) && old_subscription_id is Some(_) {
        ignore(self.reconcile_ros_discovery_endpoints())
      }
      Err(message)
    }
  }
}

///|
/// Register the reliable ROS graph-discovery publication and subscription.
async fn RosParticipant::register_ros_discovery_info(
  self : RosParticipant,
  publication_id : @core.EntityId,
  subscription_id : @core.EntityId,
) -> Result[Unit, @errors.RosError] {
  self.with_state_lock(async fn(state) {
    state.register_ros_discovery_info(publication_id, subscription_id)
  })
}

///|
/// Register the default ROS graph endpoints (`b"gph"` publication and
/// subscription) and enable `ros_discovery_info` exchange.
///
/// Low-level CLI/graph setup helper.
pub async fn RosParticipant::register_default_ros_discovery_info(
  self : RosParticipant,
) -> Result[Unit, @errors.RosError] {
  let publication_id = match
    @core.EntityId::new(b"gph", @ros_types.ROS_GRAPH_PUBLICATION_ENTITY_KIND) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let subscription_id = match
    @core.EntityId::new(b"gph", @ros_types.ROS_GRAPH_SUBSCRIPTION_ENTITY_KIND) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.register_ros_discovery_info(publication_id, subscription_id)
}
