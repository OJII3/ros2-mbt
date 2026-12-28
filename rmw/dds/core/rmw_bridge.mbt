///|
/// The DDS infinite sentinel `(0x7FFFFFFF, 0xFFFFFFFF)` maps to
/// `rmw::Duration::infinite()`. A DDS `(0, 0)` duration is read back as
/// `rmw::Duration::unspecified()`.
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
/// durations map to `rmw::Duration::unspecified()`. A local deadline or
/// liveliness lease that was projected from an unspecified ROS duration keeps
/// its unspecified state through the SEDP value even though the wire value is
/// the DDS infinite sentinel. Deadline, liveliness lease, and lifespan
/// durations are all mapped this way. Durability values stronger than
/// transient-local (`DURABILITY_TRANSIENT` and `DURABILITY_PERSISTENT`) are
/// rejected as unsupported because the ROS 2 rmw profile exposes only volatile
/// and transient-local.
///
/// A missing PID_LIFESPAN parameter is read as the DDS infinite default, so an
/// endpoint that omits it maps to `rmw::Duration::infinite()`.
///
/// The DDS backend implements only XCDR1 data representation. A non-empty SEDP
/// data-representation set that contains a supported representation (for
/// example `[XCDR1, XCDR2]`) is accepted and normalized to `[XCDR1]`; a
/// non-empty set without a supported representation is rejected as unsupported,
/// and an empty set is rejected as invalid.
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
    @rtps_discovery.DURABILITY_TRANSIENT_LOCAL => TransientLocal
    @rtps_discovery.DURABILITY_TRANSIENT
    | @rtps_discovery.DURABILITY_PERSISTENT =>
      return Err(
        @errors.RosError::unsupported(
          "the DDS backend supports only volatile and transient-local durability",
        ),
      )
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
  let deadline = if qos.deadline_unspecified() {
    @rmw.Duration::unspecified()
  } else {
    match dds_duration_to_rmw(qos.deadline_seconds(), qos.deadline_fraction()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  }
  let lifespan = match
    dds_duration_to_rmw(qos.lifespan_seconds(), qos.lifespan_fraction()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let liveliness = match dds_liveliness_to_rmw(qos.liveliness()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let lease = if qos.liveliness_lease_unspecified() {
    @rmw.Duration::unspecified()
  } else {
    match
      dds_duration_to_rmw(
        qos.liveliness_lease_seconds(),
        qos.liveliness_lease_fraction(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  }
  let representations = qos.data_representation()
  if representations.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDS data representation set must not be empty",
      ),
    )
  }
  if !@rmw_spec.contains_supported_data_representation(
      FixedArray::from_array(representations),
    ) {
    return Err(
      @errors.RosError::unsupported(
        "the DDS backend supports only XCDR1 data representation",
      ),
    )
  }
  let result = @rmw.Qos::new(reliability, durability, history, qos.depth())
    .with_deadline(deadline)
    .with_lifespan(lifespan)
    .with_liveliness(liveliness)
    .with_liveliness_lease_duration(lease)
    .with_data_representation([@rtps_discovery.DATA_REPRESENTATION_XCDR1])
  match result.validate() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(result)
}

///|
/// Convert a ROS 2 RMW QoS model into an SEDP QoS value.
///
/// The conversion validates the profile with the shared QoS rule, which rejects
/// every data representation this library cannot serialize (only XCDR1 is
/// implemented). It maps infinite/unspecified deadline, lifespan, and
/// liveliness lease durations to the DDS infinite sentinel (the DDS default),
/// and converts nanosecond durations to DDS 2^-32 second fractions. An
/// unspecified deadline or liveliness lease also carries
/// an explicit unspecified state so local matching preserves the ROS
/// three-state rule; the wire value stays the infinite sentinel. A finite
/// lifespan maps to seconds and a 2^-32 second fraction.
/// `avoid_ros_namespace_conventions` cannot be represented by the current SEDP
/// projection; a `true` namespace bypass is rejected.
pub fn sedp_qos_from_rmw(
  qos : @rmw.Qos,
) -> Result[@rtps_discovery.SedpQos, @errors.RosError] {
  match qos.validate() {
    Ok(_) => ()
    Err(message) => return Err(message)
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
  if qos.deadline().is_unspecified() {
    result = result.with_deadline_unspecified()
  } else if !qos.deadline().is_infinite() {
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
  let lifespan = qos.lifespan()
  if lifespan.is_unspecified() || lifespan.is_infinite() {
    result = match result.with_lifespan(0x7FFFFFFF, 0xFFFFFFFFU) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  } else {
    let seconds = match rmw_duration_to_dds_seconds(lifespan.sec()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    result = match result.with_lifespan(seconds, lifespan.nsec().to_uint()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  }
  let lease = qos.liveliness_lease_duration()
  let liveliness = rmw_liveliness_to_dds(qos.liveliness())
  result = if lease.is_unspecified() {
    match result.with_liveliness_unspecified_lease(liveliness) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  } else if lease.is_infinite() {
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
  participants : Array[@rmw_dds_common.ParticipantEntitiesInfo],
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
/// Why a discovered DDS entry was left out of an `rmw::Graph` snapshot.
#derive(Eq, Debug)
pub(all) enum GraphSkipReason {
  /// The DDS topic or service name could not be converted to a ROS name.
  Name
  /// The DDS type name could not be converted to a ROS type.
  Type
  /// The DDS endpoint QoS could not be converted to the ROS QoS model.
  Qos
  /// A service request endpoint had no usable paired response endpoint.
  ServicePairing
  /// `rmw::Graph` rejected the converted endpoint.
  Rejected
  /// The local participant's entity information could not be produced.
  LocalEntities
}

///|
/// Counts of the discovery entries left out of an `rmw::Graph` snapshot, one
/// count per `GraphSkipReason`.
pub struct GraphDiagnostics {
  priv skipped : Array[(GraphSkipReason, Int32)]
}

///|
fn GraphDiagnostics::new() -> GraphDiagnostics {
  { skipped: [], }
}

///|
fn GraphDiagnostics::record(
  self : GraphDiagnostics,
  reason : GraphSkipReason,
) -> Unit {
  for index in 0..<self.skipped.length() {
    if self.skipped[index].0 == reason {
      let (_, count) = self.skipped[index]
      self.skipped[index] = (reason, count + 1)
      return
    }
  }
  self.skipped.push((reason, 1))
}

///|
/// Return the total number of skipped discovery entries.
pub fn GraphDiagnostics::skipped(self : GraphDiagnostics) -> Int32 {
  let mut total = 0
  for entry in self.skipped {
    total += entry.1
  }
  total
}

///|
/// Return how many discovery entries were skipped for `reason`.
pub fn GraphDiagnostics::count(
  self : GraphDiagnostics,
  reason : GraphSkipReason,
) -> Int32 {
  for entry in self.skipped {
    if entry.0 == reason {
      return entry.1
    }
  }
  0
}

///|
/// Return the reasons with a non-zero count, in the order they were first
/// recorded.
pub fn GraphDiagnostics::reasons(
  self : GraphDiagnostics,
) -> Array[(GraphSkipReason, Int32)] {
  self.skipped.copy()
}

///|
/// An `rmw::Graph` snapshot together with the diagnostics of the conversion
/// that built it.
pub struct GraphSnapshot {
  priv graph : @rmw.Graph
  priv diagnostics : GraphDiagnostics
}

///|
/// Return the graph snapshot. The value is shared, not copied; graph queries
/// never mutate it.
pub fn GraphSnapshot::graph(self : GraphSnapshot) -> @rmw.Graph {
  self.graph
}

///|
pub fn GraphSnapshot::diagnostics(self : GraphSnapshot) -> GraphDiagnostics {
  self.diagnostics
}

///|
fn rmw_topic_endpoint_info_from_sedp(
  endpoint : @rtps_discovery.SedpEndpointData,
  participants : Array[@rmw_dds_common.ParticipantEntitiesInfo],
  is_writer : Bool,
) -> Result[@rmw.EndpointInfo, GraphSkipReason] {
  let ros_name = match @names.dds_topic_to_ros_name(endpoint.topic_name()) {
    Ok(value) => value
    Err(_) => return Err(Name)
  }
  let identity = match @names.dds_type_to_ros_type(endpoint.type_name()) {
    Ok(value) => value
    Err(_) => return Err(Type)
  }
  let kind : @rmw.EndpointKind = if is_writer {
    Publisher
  } else {
    Subscription
  }
  let sedp_qos = match endpoint.qos() {
    Ok(value) => value
    Err(_) => return Err(Qos)
  }
  let qos = match rmw_qos_from_sedp(sedp_qos) {
    Ok(value) => value
    Err(_) => return Err(Qos)
  }
  let type_hash = match endpoint.type_hash() {
    Ok(Some(value)) => value
    _ => ""
  }
  let gid = endpoint.endpoint_guid().to_bytes()
  let (node_name, node_namespace) = rmw_graph_node_info(
    participants, gid, is_writer,
  )
  Ok(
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
) -> Result[(String, String), GraphSkipReason] {
  let (name, _) = match rmw_service_name_from_dds(endpoint.topic_name()) {
    Ok(value) => value
    Err(_) => return Err(Name)
  }
  let type_name = match rmw_service_type_from_dds(endpoint.type_name(), true) {
    Ok(value) => value
    Err(_) => return Err(Type)
  }
  Ok((name, type_name))
}

///|
fn rmw_service_response_identity(
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Result[(String, String), GraphSkipReason] {
  let (name, _) = match rmw_service_name_from_dds(endpoint.topic_name()) {
    Ok(value) => value
    Err(_) => return Err(Name)
  }
  let type_name = match rmw_service_type_from_dds(endpoint.type_name(), false) {
    Ok(value) => value
    Err(_) => return Err(Type)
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
/// Return the PID_RELATED_ENTITY_GUID of a service endpoint, if present.
pub fn related_endpoint_guid(
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Result[@rtps_core.Guid?, @errors.RosError] {
  let parameters = match endpoint.to_parameter_list() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for parameter in parameters.values() {
    if parameter.id() != @rtps_core.PID_RELATED_ENTITY_GUID {
      continue
    }
    let guid = match @rtps_core.Guid::from_bytes(parameter.value()) {
      Ok(value) => value
      Err(message) =>
        return Err(
          @errors.RosError::new(
            message.kind(),
            "invalid related service endpoint GUID: " + message.message(),
          ),
        )
    }
    return Ok(Some(guid))
  }
  Ok(None)
}

///|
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
fn rmw_service_endpoint_type_hash(
  request : @rtps_discovery.SedpEndpointData,
  response : @rtps_discovery.SedpEndpointData,
) -> String {
  let request_hash = match request.service_type_hash() {
    Ok(Some(value)) => Some(value)
    _ => None
  }
  let response_hash = match response.service_type_hash() {
    Ok(Some(value)) => Some(value)
    _ => None
  }
  match (request_hash, response_hash) {
    (Some(request_value), Some(response_value)) =>
      if request_value == response_value {
        request_value
      } else {
        ""
      }
    (Some(request_value), None) => request_value
    (None, Some(response_value)) => response_value
    (None, None) => ""
  }
}

///|
/// Build an `rmw::Graph` snapshot from ROS graph participants and DDS
/// endpoints.
///
/// The conversion is intentionally tolerant of partial or malformed remote
/// discovery state and is therefore lossy:
///
/// - Nodes come from `participants`. An endpoint whose owning node is missing
///   from `participants` (or whose GID is not listed by its participant) is
///   still reported, with empty `node_name` and `node_namespace` strings.
/// - Topic endpoints whose topic name, type, or QoS cannot be converted to the
///   RMW model are skipped, as are service request/response pairs whose
///   identity is malformed, that cannot be paired, or whose request or response
///   endpoint QoS cannot be converted to the RMW model.
/// - Service pairing converts and validates both endpoint QoS profiles. The
///   `ServiceEndpointInfo` stores the reader GID first and the writer GID
///   second, with the QoS profiles in the same order: for a client the reader
///   is the response endpoint and the writer is the request endpoint; for a
///   service server the reader is the request endpoint and the writer is the
///   response endpoint.
/// - A missing or malformed topic type hash is reported as an empty string.
///   A service endpoint's type hash comes from the paired request and response
///   endpoints' service-level `sertypehash=` USER_DATA entry: the request value
///   is preferred, the response value is used when the request has none, and
///   conflicting non-empty values yield an empty string. Peers that advertise
///   only the endpoint-specific `typehash=` entry (ROS 2 Jazzy) therefore
///   produce an empty service type hash.
/// - Entries rejected by `rmw::Graph` insertion are skipped rather than
///   failing the snapshot.
///
/// Every skipped entry is counted in the returned `GraphSnapshot`'s
/// diagnostics, so a lossy snapshot is still diagnosable:
///
/// - `Name` and `Type` count entries whose ROS name or type could not be
///   decoded, including malformed service request/response identities.
/// - `Qos` counts endpoints whose DDS QoS could not be read or converted.
/// - `ServicePairing` counts service request endpoints with no usable paired
///   response endpoint.
/// - `Rejected` counts converted endpoints that `rmw::Graph` refused.
/// - DDS endpoints that are neither ROS topic endpoints (`rt/`) nor service
///   endpoints (`rq/*Request`, `rr/*Reply`) are ignored and not counted.
///
/// `LocalEntities` is only recorded by `DdsCore::graph_snapshot`.
pub fn rmw_graph_from_endpoints(
  participants : Array[@rmw_dds_common.ParticipantEntitiesInfo],
  endpoints : Array[@rtps_discovery.SedpEndpointData],
) -> GraphSnapshot {
  let diagnostics = GraphDiagnostics::new()
  let graph = rmw_graph_build(participants, endpoints, diagnostics)
  { graph, diagnostics, }
}

///|
/// Build an `rmw::Graph` from ROS graph participants and DDS endpoints,
/// recording every skipped entry in `diagnostics`.
fn rmw_graph_build(
  participants : Array[@rmw_dds_common.ParticipantEntitiesInfo],
  endpoints : Array[@rtps_discovery.SedpEndpointData],
  diagnostics : GraphDiagnostics,
) -> @rmw.Graph {
  let builder = @rmw.GraphBuilder::new()
  for info in participants {
    for node in info.node_entities_info_seq() {
      builder.add_node(
        @rmw.NodeInfo::new(node.node_name(), node.node_namespace()),
      )
    }
  }
  let sorted = rmw_sort_endpoints_by_gid(endpoints)
  for endpoint in sorted {
    if !endpoint.topic_name().has_prefix("rt/") {
      continue
    }
    match
      rmw_topic_endpoint_info_from_sedp(
        endpoint,
        participants,
        rmw_endpoint_is_writer(endpoint),
      ) {
      Ok(info) =>
        match builder.add_endpoint(info) {
          Ok(_) => ()
          Err(_) => diagnostics.record(Rejected)
        }
      Err(reason) => diagnostics.record(reason)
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
    let (name, type_name) = match rmw_service_request_identity(request) {
      Ok(value) => value
      Err(reason) => {
        diagnostics.record(reason)
        continue
      }
    }
    let response = match rmw_find_service_response(request, responses, used) {
      Some(value) => value
      None => {
        diagnostics.record(ServicePairing)
        continue
      }
    }
    let request_sedp_qos = match request.qos() {
      Ok(value) => value
      Err(_) => {
        diagnostics.record(Qos)
        continue
      }
    }
    let request_qos = match rmw_qos_from_sedp(request_sedp_qos) {
      Ok(value) => value
      Err(_) => {
        diagnostics.record(Qos)
        continue
      }
    }
    let response_sedp_qos = match response.qos() {
      Ok(value) => value
      Err(_) => {
        diagnostics.record(Qos)
        continue
      }
    }
    let response_qos = match rmw_qos_from_sedp(response_sedp_qos) {
      Ok(value) => value
      Err(_) => {
        diagnostics.record(Qos)
        continue
      }
    }
    let request_writer = rmw_endpoint_is_writer(request)
    let request_gid = request.endpoint_guid()
    let response_gid = response.endpoint_guid()
    let reader_gid = if request_writer { response_gid } else { request_gid }
    let writer_gid = if request_writer { request_gid } else { response_gid }
    let (reader_qos, writer_qos) = if request_writer {
      (response_qos, request_qos)
    } else {
      (request_qos, response_qos)
    }
    let kind : @rmw.EndpointKind = if request_writer { Client } else { Service }
    let (node_name, node_namespace) = rmw_graph_node_info(
      participants,
      request_gid.to_bytes(),
      request_writer,
    )
    match
      builder.add_service_endpoint(
        @rmw.ServiceEndpointInfo::new(
          node_name,
          node_namespace,
          kind,
          name,
          type_name,
          rmw_service_endpoint_type_hash(request, response),
          [reader_gid.to_bytes(), writer_gid.to_bytes()],
          [reader_qos, writer_qos],
        ),
      ) {
      Ok(_) => ()
      Err(_) => diagnostics.record(Rejected)
    }
    used.push(response_gid.to_bytes())
  }
  builder.build()
}
