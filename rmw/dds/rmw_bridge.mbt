///|
/// Decode a DDS seconds/fraction duration into the ROS time model.
///
/// The DDS infinite sentinel `(0x7FFFFFFF, 0xFFFFFFFF)` maps to
/// `rmw::Duration::infinite()`. A DDS `(0, 0)` duration is read back as
/// `rmw::Duration::unspecified()`; converting unspecified or infinite values
/// back to DDS normalizes them to the infinite sentinel.
fn dds_duration_to_rmw(
  seconds : Int32,
  fraction : UInt32,
) -> Result[@rmw.Duration, @errors.RosError] {
  if seconds == 0x7FFFFFFF && fraction == 0xFFFFFFFFU {
    return Ok(@rmw.Duration::infinite())
  }
  if seconds < 0 {
    return Err(
      @errors.RosError::protocol("a DDS QoS duration must not be negative"),
    )
  }
  if seconds == 0 && fraction == 0U {
    return Ok(@rmw.Duration::unspecified())
  }
  let nanoseconds = (fraction.to_uint64() * 1_000_000_000UL) >> 32
  Ok(@rmw.Duration::new(seconds.to_uint64(), nanoseconds))
}

///|
fn rmw_duration_to_dds_seconds(
  seconds : UInt64,
) -> Result[Int32, @errors.RosError] {
  if seconds > 0x7FFFFFFFUL {
    return Err(
      @errors.RosError::unsupported(
        "a finite QoS duration exceeding the DDS int32 seconds range is unsupported",
      ),
    )
  }
  Ok(seconds.to_int())
}

///|
fn dds_liveliness_to_rmw(
  kind : UInt32,
) -> Result[@rmw.Liveliness, @errors.RosError] {
  let result : @rmw.Liveliness = match kind {
    @rtps_discovery.LIVELINESS_AUTOMATIC => Automatic
    @rtps_discovery.LIVELINESS_MANUAL_BY_PARTICIPANT => ManualByNode
    @rtps_discovery.LIVELINESS_MANUAL_BY_TOPIC => ManualByTopic
    _ =>
      return Err(
        @errors.RosError::protocol("the DDS liveliness kind is invalid"),
      )
  }
  Ok(result)
}

///|
fn rmw_liveliness_to_dds(kind : @rmw.Liveliness) -> UInt32 {
  match kind {
    Automatic => @rtps_discovery.LIVELINESS_AUTOMATIC
    ManualByNode => @rtps_discovery.LIVELINESS_MANUAL_BY_PARTICIPANT
    ManualByTopic => @rtps_discovery.LIVELINESS_MANUAL_BY_TOPIC
  }
}

///|
/// Convert an SEDP QoS value into the ROS 2 RMW QoS model.
///
/// Infinite DDS durations map to `rmw::Duration::infinite()`, DDS 2^-32
/// second fractions are converted to nanoseconds, and unspecified zero
/// durations map to `rmw::Duration::unspecified()`. Durability values stronger
/// than transient-local are represented as `rmw::Durability::TransientLocal`
/// because the ROS 2 rmw profile exposes only volatile and transient-local.
/// The DDS backend supports only XCDR1 data representation, so SEDP QoS values
/// containing another data representation are rejected.
pub fn rmw_qos_from_sedp(
  qos : @rtps_discovery.SedpQos,
) -> Result[@rmw.Qos, @errors.RosError] {
  let reliability : @rmw.Reliability = match qos.reliability() {
    @rtps_discovery.RELIABILITY_BEST_EFFORT => BestEffort
    @rtps_discovery.RELIABILITY_RELIABLE => Reliable
    _ =>
      return Err(
        @errors.RosError::protocol("the DDS reliability policy is invalid"),
      )
  }
  let durability : @rmw.Durability = match qos.durability() {
    @rtps_discovery.DURABILITY_VOLATILE => Volatile
    @rtps_discovery.DURABILITY_TRANSIENT_LOCAL
    | @rtps_discovery.DURABILITY_TRANSIENT
    | @rtps_discovery.DURABILITY_PERSISTENT => TransientLocal
    _ =>
      return Err(
        @errors.RosError::protocol("the DDS durability policy is invalid"),
      )
  }
  let history : @rmw.History = match qos.history() {
    @rtps_discovery.HISTORY_KEEP_LAST => KeepLast
    @rtps_discovery.HISTORY_KEEP_ALL => KeepAll
    _ =>
      return Err(
        @errors.RosError::protocol("the DDS history policy is invalid"),
      )
  }
  let deadline = match
    dds_duration_to_rmw(qos.deadline_seconds(), qos.deadline_fraction()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let liveliness = match dds_liveliness_to_rmw(qos.liveliness()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let lease = match
    dds_duration_to_rmw(
      qos.liveliness_lease_seconds(),
      qos.liveliness_lease_fraction(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result = @rmw.Qos::new(reliability, durability, history, qos.depth())
    .with_deadline(deadline)
    .with_liveliness(liveliness)
    .with_liveliness_lease_duration(lease)
    .with_data_representation(qos.data_representation())
  match result.validate() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  for representation in result.data_representation() {
    if representation != @rtps_discovery.DATA_REPRESENTATION_XCDR1 {
      return Err(
        @errors.RosError::unsupported(
          "the DDS backend supports only XCDR1 data representation",
        ),
      )
    }
  }
  Ok(result)
}

///|
/// Convert a ROS 2 RMW QoS model into an SEDP QoS value.
///
/// The conversion validates the profile, requires XCDR1 data representation
/// (the only representation supported by the current DDS backend), maps
/// infinite/unspecified deadline and liveliness lease durations to the DDS
/// infinite sentinel, and converts nanosecond durations to DDS 2^-32 second
/// fractions. Lifespan and `avoid_ros_namespace_conventions` cannot be
/// represented by the current SEDP projection; finite lifespan or a `true`
/// namespace bypass is rejected.
pub fn sedp_qos_from_rmw(
  qos : @rmw.Qos,
) -> Result[@rtps_discovery.SedpQos, @errors.RosError] {
  match qos.validate() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  for representation in qos.data_representation() {
    if representation != @rtps_discovery.DATA_REPRESENTATION_XCDR1 {
      return Err(
        @errors.RosError::unsupported(
          "the DDS backend supports only XCDR1 data representation",
        ),
      )
    }
  }
  if !qos.lifespan().is_unspecified() && !qos.lifespan().is_infinite() {
    return Err(
      @errors.RosError::unsupported(
        "a finite ROS lifespan cannot be represented in SEDP QoS",
      ),
    )
  }
  if qos.avoid_ros_namespace_conventions() {
    return Err(
      @errors.RosError::unsupported(
        "avoid_ros_namespace_conventions is unsupported by the DDS backend",
      ),
    )
  }
  let reliability = match qos.reliability() {
    BestEffort => @rtps_discovery.RELIABILITY_BEST_EFFORT
    Reliable => @rtps_discovery.RELIABILITY_RELIABLE
  }
  let durability = match qos.durability() {
    Volatile => @rtps_discovery.DURABILITY_VOLATILE
    TransientLocal => @rtps_discovery.DURABILITY_TRANSIENT_LOCAL
  }
  let (history, depth) = match qos.history() {
    KeepLast => (@rtps_discovery.HISTORY_KEEP_LAST, qos.depth())
    KeepAll =>
      (
        @rtps_discovery.HISTORY_KEEP_ALL,
        if qos.depth() < 0 {
          0
        } else {
          qos.depth()
        },
      )
  }
  let mut result = @rtps_discovery.SedpQos::new(
    reliability, durability, history, depth,
  ).with_data_representation(qos.data_representation())
  if !qos.deadline().is_unspecified() && !qos.deadline().is_infinite() {
    let seconds = match rmw_duration_to_dds_seconds(qos.deadline().sec()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    result = match
      result.with_deadline(seconds, qos.deadline().nsec().to_uint()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  }
  let lease = qos.liveliness_lease_duration()
  let liveliness = rmw_liveliness_to_dds(qos.liveliness())
  result = if lease.is_unspecified() || lease.is_infinite() {
    match result.with_liveliness_infinite_lease(liveliness) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  } else {
    let seconds = match rmw_duration_to_dds_seconds(lease.sec()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match result.with_liveliness(liveliness, seconds, lease.nsec().to_uint()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  }
  Ok(result)
}

///|
fn rmw_graph_node_info(
  participants : Array[@ros_types.ParticipantEntitiesInfo],
  gid : Bytes,
  writer : Bool,
) -> (String, String) {
  for info in participants {
    for node in info.node_entities_info_seq() {
      let gids = if writer {
        node.writer_gid_seq()
      } else {
        node.reader_gid_seq()
      }
      for entry in gids {
        if entry.data() == gid {
          return (node.node_name(), node.node_namespace())
        }
      }
    }
  }
  ("", "")
}

///|
fn rmw_service_name_from_dds(
  dds_name : String,
) -> Result[(String, Bool), @errors.RosError] {
  if dds_name.has_prefix("rq/") && dds_name.has_suffix("Request") {
    let body = dds_name[3:dds_name.length() - 7].to_owned()
    if body.length() == 0 {
      return Err(
        @errors.RosError::invalid_argument(
          "the DDS service request name is empty",
        ),
      )
    }
    let name = match @names.RosName::new("/" + body) {
      Ok(value) => value.value()
      Err(message) => return Err(message)
    }
    return Ok((name, true))
  }
  if dds_name.has_prefix("rr/") && dds_name.has_suffix("Reply") {
    let body = dds_name[3:dds_name.length() - 5].to_owned()
    if body.length() == 0 {
      return Err(
        @errors.RosError::invalid_argument(
          "the DDS service response name is empty",
        ),
      )
    }
    let name = match @names.RosName::new("/" + body) {
      Ok(value) => value.value()
      Err(message) => return Err(message)
    }
    return Ok((name, false))
  }
  Err(
    @errors.RosError::invalid_argument(
      "a DDS service endpoint name must use rq/*Request or rr/*Reply",
    ),
  )
}

///|
fn rmw_service_type_from_dds(
  dds_type_name : String,
  request : Bool,
) -> Result[String, @errors.RosError] {
  let identity = match @names.dds_type_to_ros_type(dds_type_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let suffix = if request { "_Request" } else { "_Response" }
  let type_name = identity.type_name()
  if !type_name.has_suffix(suffix) {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDS service type name has an unexpected suffix",
      ),
    )
  }
  let base = type_name[0:type_name.length() - suffix.length()].to_owned()
  let service_identity = match
    @names.RosTypeIdentity::new(
      identity.package_name(),
      identity.interface_namespace(),
      base,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(service_identity.to_type_path())
}

///|
fn rmw_topic_endpoint_info_from_sedp(
  endpoint : @rtps_discovery.SedpEndpointData,
  participants : Array[@ros_types.ParticipantEntitiesInfo],
  is_writer : Bool,
) -> @rmw.EndpointInfo? {
  let dds_name = endpoint.topic_name()
  if !dds_name.has_prefix("rt/") {
    return None
  }
  let ros_name = match @names.dds_topic_to_ros_name(dds_name) {
    Ok(value) => value
    Err(_) => return None
  }
  let identity = match @names.dds_type_to_ros_type(endpoint.type_name()) {
    Ok(value) => value
    Err(_) => return None
  }
  let kind : @rmw.EndpointKind = if is_writer {
    Publisher
  } else {
    Subscription
  }
  let sedp_qos = match endpoint.qos() {
    Ok(value) => value
    Err(_) => return None
  }
  let qos = match rmw_qos_from_sedp(sedp_qos) {
    Ok(value) => value
    Err(_) => return None
  }
  let type_hash = match endpoint.type_hash() {
    Ok(Some(value)) => value
    _ => ""
  }
  let gid = endpoint.endpoint_guid().to_bytes()
  let (node_name, node_namespace) = rmw_graph_node_info(
    participants, gid, is_writer,
  )
  Some(
    @rmw.EndpointInfo::new(
      node_name,
      node_namespace,
      kind,
      ros_name.value(),
      identity.to_type_path(),
      type_hash,
      qos,
      gid,
    ),
  )
}

///|
fn rmw_bridge_bytes_compare(left : Bytes, right : Bytes) -> Int32 {
  let common = if left.length() < right.length() {
    left.length()
  } else {
    right.length()
  }
  for index in 0..<common {
    let left_byte = left[index].to_int()
    let right_byte = right[index].to_int()
    if left_byte != right_byte {
      return if left_byte < right_byte { -1 } else { 1 }
    }
  }
  if left.length() < right.length() {
    -1
  } else if left.length() > right.length() {
    1
  } else {
    0
  }
}

///|
fn rmw_sort_endpoints_by_gid(
  endpoints : Array[@rtps_discovery.SedpEndpointData],
) -> Array[@rtps_discovery.SedpEndpointData] {
  let result = endpoints.copy()
  result.sort_by(fn(left, right) {
    rmw_bridge_bytes_compare(
      left.endpoint_guid().to_bytes(),
      right.endpoint_guid().to_bytes(),
    )
  })
  result
}

///|
fn rmw_endpoint_is_writer(endpoint : @rtps_discovery.SedpEndpointData) -> Bool {
  endpoint.kind() == Publication
}

///|
fn rmw_service_request_identity(
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Result[(String, String), @errors.RosError] {
  let (name, _) = match rmw_service_name_from_dds(endpoint.topic_name()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let type_name = match rmw_service_type_from_dds(endpoint.type_name(), true) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((name, type_name))
}

///|
fn rmw_service_response_identity(
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Result[(String, String), @errors.RosError] {
  let (name, _) = match rmw_service_name_from_dds(endpoint.topic_name()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let type_name = match rmw_service_type_from_dds(endpoint.type_name(), false) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((name, type_name))
}

///|
fn rmw_used_guid(used : Array[Bytes], gid : Bytes) -> Bool {
  for entry in used {
    if entry == gid {
      return true
    }
  }
  false
}

///|
/// Find the response endpoint paired with a service request endpoint.
///
/// The primary lookup uses PID_RELATED_ENTITY_GUID from the request endpoint
/// and requires the response endpoint kind (reads pair with writes) and
/// service identity to match. Both sides' PID_RELATED_ENTITY_GUID must agree:
/// when the response carries a relation, it must be well-formed and point back
/// to the request. When the relation is present but malformed or does not
/// resolve to a valid response, no pair is produced. Only when the request's
/// PID_RELATED_ENTITY_GUID is absent does the lookup fall back to selecting the
/// first unused response with the same service name, type, and expected kind
/// deterministically by endpoint GUID; a response whose own relation is
/// malformed or points to a different request is skipped.
fn rmw_service_response_matches_request(
  request : @rtps_discovery.SedpEndpointData,
  response : @rtps_discovery.SedpEndpointData,
) -> Bool {
  match related_endpoint_guid(response) {
    Ok(None) => true
    Ok(Some(related_guid)) => related_guid == request.endpoint_guid()
    Err(_) => false
  }
}

///|
fn rmw_find_service_response(
  request : @rtps_discovery.SedpEndpointData,
  responses : Array[@rtps_discovery.SedpEndpointData],
  used : Array[Bytes],
) -> @rtps_discovery.SedpEndpointData? {
  let request_writer = rmw_endpoint_is_writer(request)
  let expected_kind : @rtps_discovery.SedpEndpointKind = if request_writer {
    Subscription
  } else {
    Publication
  }
  let (name, type_name) = match rmw_service_request_identity(request) {
    Ok(value) => value
    Err(_) => return None
  }
  match related_endpoint_guid(request) {
    Ok(Some(related_guid)) => {
      for response in responses {
        let response_gid = response.endpoint_guid()
        if rmw_used_guid(used, response_gid.to_bytes()) ||
          response.kind() != expected_kind ||
          response_gid != related_guid ||
          !rmw_service_response_matches_request(request, response) {
          continue
        }
        match rmw_service_response_identity(response) {
          Ok((response_name, response_type)) =>
            if response_name == name && response_type == type_name {
              return Some(response)
            }
          Err(_) => ()
        }
      }
      None
    }
    Ok(None) => {
      for response in responses {
        let response_gid = response.endpoint_guid()
        if rmw_used_guid(used, response_gid.to_bytes()) ||
          response.kind() != expected_kind ||
          !rmw_service_response_matches_request(request, response) {
          continue
        }
        match rmw_service_response_identity(response) {
          Ok((response_name, response_type)) =>
            if response_name == name && response_type == type_name {
              return Some(response)
            }
          Err(_) => ()
        }
      }
      None
    }
    Err(_) => None
  }
}

///|
fn rmw_graph_from_endpoints(
  participants : Array[@ros_types.ParticipantEntitiesInfo],
  endpoints : Array[@rtps_discovery.SedpEndpointData],
) -> @rmw.Graph {
  let mut result = @rmw.Graph::new()
  for info in participants {
    for node in info.node_entities_info_seq() {
      result = result.add_node(
        @rmw.NodeInfo::new(node.node_name(), node.node_namespace()),
      )
    }
  }
  let sorted = rmw_sort_endpoints_by_gid(endpoints)
  for endpoint in sorted {
    match
      rmw_topic_endpoint_info_from_sedp(
        endpoint,
        participants,
        rmw_endpoint_is_writer(endpoint),
      ) {
      Some(info) =>
        match result.add_endpoint(info) {
          Ok(updated) => result = updated
          Err(_) => ()
        }
      None => ()
    }
  }
  let requests = sorted.filter(fn(endpoint) {
    endpoint.topic_name().has_prefix("rq/") &&
    endpoint.topic_name().has_suffix("Request")
  })
  let responses = sorted.filter(fn(endpoint) {
    endpoint.topic_name().has_prefix("rr/") &&
    endpoint.topic_name().has_suffix("Reply")
  })
  let used : Array[Bytes] = []
  for request in requests {
    let response = match rmw_find_service_response(request, responses, used) {
      Some(value) => value
      None => continue
    }
    let (name, type_name) = match rmw_service_request_identity(request) {
      Ok(value) => value
      Err(_) => continue
    }
    let sedp_qos = match request.qos() {
      Ok(value) => value
      Err(_) => continue
    }
    let qos = match rmw_qos_from_sedp(sedp_qos) {
      Ok(value) => value
      Err(_) => continue
    }
    let request_writer = rmw_endpoint_is_writer(request)
    let request_gid = request.endpoint_guid()
    let response_gid = response.endpoint_guid()
    // ROS 2 service endpoint GIDs are reported reader first, writer second.
    let reader_gid = if request_writer { response_gid } else { request_gid }
    let writer_gid = if request_writer { request_gid } else { response_gid }
    let kind : @rmw.EndpointKind = if request_writer { Client } else { Service }
    let (node_name, node_namespace) = rmw_graph_node_info(
      participants,
      request_gid.to_bytes(),
      request_writer,
    )
    match
      result.add_service_endpoint(
        @rmw.ServiceEndpointInfo::new(
          node_name,
          node_namespace,
          kind,
          name,
          type_name,
          "",
          reader_gid.to_bytes(),
          writer_gid.to_bytes(),
          qos,
        ),
      ) {
      Ok(updated) => result = updated
      Err(_) => ()
    }
    used.push(response_gid.to_bytes())
  }
  result
}

///|
/// Build an `rmw::Graph` snapshot from a ROS discovery graph and its ROS graph
/// participant samples.
///
/// This converts the remote discovery state represented by `graph`. Local
/// endpoints are not part of that state; use `RosParticipant::to_rmw_graph` to
/// include local entities. ROS graph participant samples supply node
/// identities and map endpoint GIDs to their owning node. DDS topic and type
/// names are converted back to ROS names. Service request/response endpoint
/// pairs are collapsed into one `ServiceEndpointInfo` per client or service
/// server, with reader GID first and writer GID second, QoS from the request
/// endpoint, and an empty service type hash.
pub fn rmw_graph_from_ros_discovery_graph(
  graph : RosDiscoveryGraph,
  participants : Array[@ros_types.ParticipantEntitiesInfo],
) -> @rmw.Graph {
  let endpoints = graph.publications()
  for endpoint in graph.subscriptions() {
    endpoints.push(endpoint)
  }
  rmw_graph_from_endpoints(participants, endpoints)
}

///|
/// Return an `rmw::Graph` snapshot of the remote discovery state in this graph.
///
/// Local endpoints are intentionally not included here; use
/// `RosParticipant::to_rmw_graph` for a snapshot that includes local entities.
pub fn RosDiscoveryGraph::to_rmw_graph(self : RosDiscoveryGraph) -> @rmw.Graph {
  rmw_graph_from_ros_discovery_graph(self, self.ros_participants())
}

///|
/// Return an `rmw::Graph` snapshot containing remote discovery entries and the
/// participant's local endpoints.
///
/// The local node identity and a local `ParticipantEntitiesInfo` sample are
/// added so local endpoints map to the local node. Local graph-discovery
/// (`ros_discovery_info`) endpoints are excluded. Service request/response
/// pairs are reported as one client or service endpoint with reader GID first
/// and writer GID second.
pub fn RosParticipant::to_rmw_graph(self : RosParticipant) -> @rmw.Graph {
  let discovery = self.graph()
  let participants = discovery.ros_participants()
  match (self.ros_graph.ros_node_namespace, self.ros_graph.ros_node_name) {
    (Some(node_namespace), Some(node_name)) =>
      match self.participant_entities_info(node_namespace, node_name) {
        Ok(info) => participants.push(info)
        Err(_) => ()
      }
    _ => ()
  }
  let endpoints = discovery.publications()
  for endpoint in discovery.subscriptions() {
    endpoints.push(endpoint)
  }
  for endpoint in self.local_endpoints() {
    if endpoint.topic_name() == @ros_types.ROS_DISCOVERY_INFO_TOPIC_NAME {
      continue
    }
    let gid = endpoint.endpoint_guid()
    let mut exists = false
    for known in endpoints {
      if known.endpoint_guid() == gid {
        exists = true
        break
      }
    }
    if !exists {
      endpoints.push(endpoint)
    }
  }
  rmw_graph_from_endpoints(participants, endpoints)
}
