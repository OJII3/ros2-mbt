///|
/// Bounded capacity used for subscriptions configured with KEEP_ALL history.
/// KEEP_ALL has no finite depth, so the core retains at most this many pending
/// samples per subscription and reports overflow instead of dropping silently.
pub const DDS_CORE_KEEP_ALL_SUBSCRIPTION_QUEUE_CAPACITY : Int32 = 64

///|
priv enum CorePreparedTarget {
  PreparedReliable(@rtps_core.ReliablePreparedWrite)
  PreparedBestEffort(Array[@rtps_core.Message])
}

///|
priv struct CorePreparedEntry {
  target : CoreWriterTarget
  prepared : CorePreparedTarget
}

///|
fn core_resolve_topic_options(
  topic_name : String,
  type_name : String,
  type_hash : String,
  qos : @rmw.Qos,
) -> Result[
  (@ros_endpoints.RosTopic, @rtps_discovery.SedpQos, String?),
  @errors.RosError,
] {
  let sedp_qos = match sedp_qos_from_rmw(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let topic = match
    @ros_endpoints.RosTopic::from_type_path(topic_name, type_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let validated_hash : String? = if type_hash == "" {
    None
  } else if @names.ros_type_hash_is_valid(type_hash) {
    Some(type_hash)
  } else {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS type hash is not a valid RIHS01 hash: " + type_hash,
      ),
    )
  }
  Ok((topic, sedp_qos, validated_hash))
}

///|
fn core_build_local_endpoint(
  topic : @ros_endpoints.RosTopic,
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_guid : @rtps_core.Guid,
  sedp_qos : @rtps_discovery.SedpQos,
  type_hash : String?,
  participant_guid : @rtps_core.Guid,
  locators : Array[@rtps_core.Locator],
) -> Result[@rtps_discovery.SedpEndpointData, @errors.RosError] {
  let endpoint = match
    ros_topic_to_sedp(topic, kind, endpoint_guid, qos=sedp_qos, type_hash?) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint = endpoint.with_participant_guid(participant_guid)
  for locator in locators {
    endpoint.add_unicast_locator(locator)
  }
  Ok(endpoint)
}

///|
fn core_udp_v4_destinations(
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Array[@rtps_core.Locator] {
  let destinations : Array[@rtps_core.Locator] = []
  for locator in endpoint.unicast_locators() {
    if locator.kind() == @rtps_core.LOCATOR_KIND_UDP_V4 {
      destinations.push(locator)
    }
  }
  if destinations.length() > 0 {
    return destinations
  }
  for locator in endpoint.multicast_locators() {
    if locator.kind() == @rtps_core.LOCATOR_KIND_UDP_V4 {
      destinations.push(locator)
    }
  }
  destinations
}

///|
fn core_qos_has_supported_durability(qos : @rtps_discovery.SedpQos) -> Bool {
  qos.durability() == @rtps_discovery.DURABILITY_VOLATILE ||
  qos.durability() == @rtps_discovery.DURABILITY_TRANSIENT_LOCAL
}

///|
fn core_type_hash_matches(
  local_hash : String,
  remote_endpoint : @rtps_discovery.SedpEndpointData,
) -> Bool {
  if local_hash == "" {
    return true
  }
  match remote_endpoint.type_hash() {
    Ok(Some(remote_hash)) => remote_hash == local_hash
    Ok(None) => true
    Err(_) => false
  }
}

///|
fn CorePublisher::matches_subscription(
  self : CorePublisher,
  subscription : @rtps_discovery.SedpEndpointData,
) -> Bool {
  if subscription.topic_name() != self.dds_topic_name ||
    subscription.type_name() != self.dds_type_name {
    return false
  }
  if !core_type_hash_matches(self.type_hash, subscription) {
    return false
  }
  if !ros_endpoint_has_udp_v4_locator(subscription) {
    return false
  }
  match subscription.qos() {
    Ok(requested) =>
      core_qos_has_supported_durability(requested) &&
      self.sedp_qos.compatible_with_peer(requested, Local, Remote)
    Err(_) => false
  }
}

///|
fn CoreSubscription::matches_publication(
  self : CoreSubscription,
  publication : @rtps_discovery.SedpEndpointData,
) -> Bool {
  if publication.topic_name() != self.dds_topic_name ||
    publication.type_name() != self.dds_type_name {
    return false
  }
  if !core_type_hash_matches(self.type_hash, publication) {
    return false
  }
  if !ros_endpoint_has_udp_v4_locator(publication) {
    return false
  }
  match publication.qos() {
    Ok(offered) =>
      core_qos_has_supported_durability(offered) &&
      offered.compatible_with_peer(self.sedp_qos, Remote, Local)
    Err(_) => false
  }
}

///|
/// Register a local user-topic publisher and announce it through SEDP.
///
/// The returned id identifies the publisher for `publish` and
/// `close_publisher`. Volatile and transient-local durability are supported;
/// a transient-local publisher retains its history and replays it to each
/// remote subscription that matches after the samples were published. KEEP_LAST
/// retains the most recent `depth` samples and KEEP_ALL retains all samples up
/// to the writer history limits. A finite QoS lifespan removes samples from
/// history and retransmission once it elapses.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::create_publisher(
  self : DdsCore,
  options : @rmw.PublisherOptions,
  now_ms : Int64,
) -> Result[UInt64, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let (topic, sedp_qos, type_hash) = match
    core_resolve_topic_options(
      options.topic_name(),
      options.type_name(),
      options.type_hash(),
      options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint_id = match self.allocate_endpoint_id(0x03) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint_guid = @rtps_core.Guid::new(
    self.participant_guid().prefix(),
    endpoint_id,
  )
  let endpoint = match
    core_build_local_endpoint(
      topic,
      Publication,
      endpoint_guid,
      sedp_qos,
      type_hash,
      self.participant_guid(),
      self.user_locators,
    ) {
    Ok(value) => value
    Err(message) => {
      self.release_endpoint_key(endpoint_guid)
      return Err(message)
    }
  }
  self.register_publisher(
    topic.dds_name(),
    topic.dds_type_name(),
    sedp_qos,
    type_hash,
    endpoint_guid,
    true,
    endpoint,
    now_ms,
  )
}

///|
/// Register a local user-topic subscription and announce it through SEDP.
///
/// The returned id identifies the subscription for `take_now` and
/// `close_subscription`. Volatile and transient-local durability are supported.
/// KEEP_LAST queues drop the oldest sample on overflow; KEEP_ALL queues are
/// bounded and report overflow through an event. A finite QoS lifespan
/// discards samples whose source timestamp plus lifespan has elapsed.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::create_subscription(
  self : DdsCore,
  options : @rmw.SubscriptionOptions,
  now_ms : Int64,
) -> Result[UInt64, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let (topic, sedp_qos, type_hash) = match
    core_resolve_topic_options(
      options.topic_name(),
      options.type_name(),
      options.type_hash(),
      options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint_id = match self.allocate_endpoint_id(0x04) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint_guid = @rtps_core.Guid::new(
    self.participant_guid().prefix(),
    endpoint_id,
  )
  let endpoint = match
    core_build_local_endpoint(
      topic,
      Subscription,
      endpoint_guid,
      sedp_qos,
      type_hash,
      self.participant_guid(),
      self.user_locators,
    ) {
    Ok(value) => value
    Err(message) => {
      self.release_endpoint_key(endpoint_guid)
      return Err(message)
    }
  }
  self.register_subscription(
    topic.dds_name(),
    topic.dds_type_name(),
    sedp_qos,
    type_hash,
    endpoint_guid,
    true,
    UserTopic,
    endpoint,
    now_ms,
  )
}

///|
fn core_validate_internal_type_hash(
  type_hash : String?,
) -> Result[String?, @errors.RosError] {
  match type_hash {
    Some(hash) if hash != "" =>
      if @names.ros_type_hash_is_valid(hash) {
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
/// Register an internal publisher with an explicit DDS topic/type identity,
/// QoS, and entity id.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::create_internal_publisher(
  self : DdsCore,
  dds_topic_name : String,
  dds_type_name : String,
  qos : @rtps_discovery.SedpQos,
  endpoint_id : @rtps_core.EntityId,
  now_ms : Int64,
  type_hash? : String,
) -> Result[UInt64, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  match validate_ros_sedp_qos(qos) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let validated_hash = match core_validate_internal_type_hash(type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint_guid = @rtps_core.Guid::new(
    self.participant_guid().prefix(),
    endpoint_id,
  )
  let endpoint = match
    sedp_topic_endpoint(
      Publication,
      endpoint_guid,
      dds_topic_name,
      dds_type_name,
      qos,
      validated_hash,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint = endpoint.with_participant_guid(self.participant_guid())
  for locator in self.user_locators {
    endpoint.add_unicast_locator(locator)
  }
  self.register_publisher(
    dds_topic_name, dds_type_name, qos, validated_hash, endpoint_guid, false, endpoint,
    now_ms,
  )
}

///|
/// Register an internal subscription with an explicit DDS topic/type identity,
/// QoS, and entity id.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::create_internal_subscription(
  self : DdsCore,
  dds_topic_name : String,
  dds_type_name : String,
  qos : @rtps_discovery.SedpQos,
  endpoint_id : @rtps_core.EntityId,
  now_ms : Int64,
  type_hash? : String,
) -> Result[UInt64, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  match validate_ros_sedp_qos(qos) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let validated_hash = match core_validate_internal_type_hash(type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint_guid = @rtps_core.Guid::new(
    self.participant_guid().prefix(),
    endpoint_id,
  )
  let endpoint = match
    sedp_topic_endpoint(
      Subscription,
      endpoint_guid,
      dds_topic_name,
      dds_type_name,
      qos,
      validated_hash,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint = endpoint.with_participant_guid(self.participant_guid())
  for locator in self.user_locators {
    endpoint.add_unicast_locator(locator)
  }
  self.register_subscription(
    dds_topic_name,
    dds_type_name,
    qos,
    validated_hash,
    endpoint_guid,
    false,
    UserTopic,
    endpoint,
    now_ms,
  )
}

///|
fn DdsCore::register_publisher(
  self : DdsCore,
  dds_topic_name : String,
  dds_type_name : String,
  sedp_qos : @rtps_discovery.SedpQos,
  type_hash : String?,
  endpoint_guid : @rtps_core.Guid,
  owns_entity_key : Bool,
  endpoint : @rtps_discovery.SedpEndpointData,
  now_ms : Int64,
) -> Result[UInt64, @errors.RosError] {
  let (history_policy, max_history_samples, max_history_bytes) = match
    sedp_qos.history() {
    @rtps_discovery.HISTORY_KEEP_LAST =>
      (
        @rtps_core.ReliableWriterHistoryPolicy::KeepLast,
        sedp_qos.depth(),
        @rtps_core.RELIABLE_WRITER_DEFAULT_MAX_HISTORY_BYTES,
      )
    _ =>
      (
        KeepAll,
        @rtps_core.RELIABLE_WRITER_DEFAULT_MAX_HISTORY_SAMPLES,
        @rtps_core.RELIABLE_WRITER_DEFAULT_MAX_HISTORY_BYTES,
      )
  }
  let id = self.allocate_entity_id()
  let publisher = CorePublisher::{
    id,
    endpoint_guid,
    owns_entity_key,
    dds_topic_name,
    dds_type_name,
    sedp_qos,
    type_hash: match type_hash {
      Some(hash) => hash
      None => ""
    },
    history_policy,
    max_history_samples,
    max_history_bytes,
    lifespan_ns: core_sedp_lifespan_ns(sedp_qos),
    next_sequence_number: 1L,
    history: [],
    targets: [],
  }
  self.local_endpoints.push(endpoint.copy())
  self.publishers.push(publisher)
  let publisher_index = self.publishers.length() - 1
  let mut new_targets = false
  match self.reconcile_publisher_at(publisher_index, now_ms) {
    Ok(added) => new_targets = added
    Err(message) => {
      self.remove_local_endpoint(endpoint_guid)
      self.discard_publisher(id)
      return Err(message)
    }
  }
  match self.announce_local_endpoint(endpoint, false) {
    Ok(_) => ()
    Err(message) => {
      self.remove_local_endpoint(endpoint_guid)
      self.discard_publisher(id)
      return Err(message)
    }
  }
  match self.refresh_ros_graph(now_ms) {
    Ok(_) => ()
    Err(message) => {
      self.remove_local_endpoint(endpoint_guid)
      ignore(self.announce_local_endpoint(endpoint, true))
      self.discard_publisher(id)
      return Err(message)
    }
  }
  self.emit_graph_changed()
  if new_targets {
    match self.replay_pending_user_datagrams(now_ms) {
      Ok(_) => ()
      Err(message) => self.emit_endpoint_error(0UL, message)
    }
  }
  Ok(id)
}

///|
fn DdsCore::register_subscription(
  self : DdsCore,
  dds_topic_name : String,
  dds_type_name : String,
  sedp_qos : @rtps_discovery.SedpQos,
  type_hash : String?,
  endpoint_guid : @rtps_core.Guid,
  owns_entity_key : Bool,
  role : CoreSubscriptionRole,
  endpoint : @rtps_discovery.SedpEndpointData,
  now_ms : Int64,
) -> Result[UInt64, @errors.RosError] {
  let (queue_capacity, drop_oldest) = match sedp_qos.history() {
    @rtps_discovery.HISTORY_KEEP_LAST => (sedp_qos.depth(), true)
    _ => (DDS_CORE_KEEP_ALL_SUBSCRIPTION_QUEUE_CAPACITY, false)
  }
  let id = self.allocate_entity_id()
  let subscription = CoreSubscription::{
    id,
    endpoint_guid,
    owns_entity_key,
    dds_topic_name,
    dds_type_name,
    sedp_qos,
    type_hash: match type_hash {
      Some(hash) => hash
      None => ""
    },
    queue_capacity,
    drop_oldest,
    lifespan_ns: core_sedp_lifespan_ns(sedp_qos),
    role,
    queue: [],
    targets: [],
  }
  self.local_endpoints.push(endpoint.copy())
  self.subscriptions.push(subscription)
  let subscription_index = self.subscriptions.length() - 1
  let mut new_targets = false
  match self.reconcile_subscription_at(subscription_index) {
    Ok(added) => new_targets = added
    Err(message) => {
      self.remove_local_endpoint(endpoint_guid)
      self.discard_subscription(id)
      return Err(message)
    }
  }
  match self.announce_local_endpoint(endpoint, false) {
    Ok(_) => ()
    Err(message) => {
      self.remove_local_endpoint(endpoint_guid)
      self.discard_subscription(id)
      return Err(message)
    }
  }
  match self.refresh_ros_graph(now_ms) {
    Ok(_) => ()
    Err(message) => {
      self.remove_local_endpoint(endpoint_guid)
      ignore(self.announce_local_endpoint(endpoint, true))
      self.discard_subscription(id)
      return Err(message)
    }
  }
  self.emit_graph_changed()
  if new_targets {
    match self.replay_pending_user_datagrams(now_ms) {
      Ok(_) => ()
      Err(message) => self.emit_endpoint_error(0UL, message)
    }
  }
  Ok(id)
}

///|
/// Remove a publisher from the registry and return its id and entity key to
/// the free lists.
fn DdsCore::discard_publisher(self : DdsCore, id : UInt64) -> Unit {
  match self.find_publisher_index(id) {
    Some(index) => {
      let publisher = self.publishers.remove(index)
      if publisher.owns_entity_key {
        self.release_endpoint_key(publisher.endpoint_guid)
      }
      self.release_entity_id(publisher.id)
    }
    None => ()
  }
}

///|
/// Remove a subscription from the registry and return its id and entity key
/// to the free lists.
fn DdsCore::discard_subscription(self : DdsCore, id : UInt64) -> Unit {
  match self.find_subscription_index(id) {
    Some(index) => {
      let subscription = self.subscriptions.remove(index)
      if subscription.owns_entity_key {
        self.release_endpoint_key(subscription.endpoint_guid)
      }
      self.release_entity_id(subscription.id)
    }
    None => ()
  }
}

///|
fn DdsCore::remove_local_endpoint(
  self : DdsCore,
  endpoint_guid : @rtps_core.Guid,
) -> Unit {
  match self.find_local_endpoint_index(endpoint_guid) {
    Some(index) => ignore(self.local_endpoints.remove(index))
    None => ()
  }
}

///|
fn DdsCore::announce_local_endpoint(
  self : DdsCore,
  endpoint : @rtps_discovery.SedpEndpointData,
  dispose : Bool,
) -> Result[Unit, @errors.RosError] {
  let remotes = self.engine.participants()
  let outputs = match self.engine.announce_sedp(endpoint, remotes, dispose) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.apply_discovery_outputs(outputs)
}

///|
/// Close a local publisher, dispose its SEDP endpoint, and remove it from the
/// registry. Its core id and RTPS entity key are returned to the free lists,
/// so closing it again, or any other call with this id, fails with `NotFound`.
///
/// `now_ms` is the caller's current time in milliseconds, used for the
/// `ros_discovery_info` notification that reports the removal and for the
/// source timestamp of that sample. The core keeps no clock, so a removal is
/// always reported at the time of the call that removed it.
pub fn DdsCore::close_publisher(
  self : DdsCore,
  id : UInt64,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  let index = match self.find_publisher_index(id) {
    Some(value) => value
    None =>
      return Err(@errors.RosError::not_found("the publisher is not registered"))
  }
  let publisher = self.publishers[index]
  let endpoint_guid = publisher.endpoint_guid
  let mut first_error : @errors.RosError? = None
  match self.find_local_endpoint_index(endpoint_guid) {
    Some(endpoint_index) => {
      let endpoint = self.local_endpoints[endpoint_index]
      match self.announce_local_endpoint(endpoint, true) {
        Ok(_) => ()
        Err(message) => first_error = Some(message)
      }
      ignore(self.local_endpoints.remove(endpoint_index))
      if self.graph_publication_core_id == Some(id) {
        self.graph_publication_core_id = None
        self.latest_graph_info = None
      }
      match self.refresh_ros_graph(now_ms) {
        Ok(_) => ()
        Err(message) =>
          match first_error {
            None => first_error = Some(message)
            Some(_) => ()
          }
      }
      self.emit_graph_changed()
    }
    None => ()
  }
  self.discard_publisher(id)
  match first_error {
    Some(message) => Err(message)
    None => Ok(())
  }
}

///|
/// Close a local subscription, discard queued samples, dispose its SEDP
/// endpoint, and detach its matched readers. The subscription is then removed
/// from the registry and its core id and RTPS entity key are returned to the
/// free lists, so closing it again, or any other call with this id, fails with
/// `NotFound`.
///
/// `now_ms` is the caller's current time in milliseconds, used for the
/// `ros_discovery_info` notification that reports the removal and for the
/// source timestamp of that sample. The core keeps no clock, so a removal is
/// always reported at the time of the call that removed it.
pub fn DdsCore::close_subscription(
  self : DdsCore,
  id : UInt64,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  let index = match self.find_subscription_index(id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the subscription is not registered"),
      )
  }
  let subscription = self.subscriptions[index]
  let endpoint_guid = subscription.endpoint_guid
  let mut first_error : @errors.RosError? = None
  match self.find_local_endpoint_index(endpoint_guid) {
    Some(endpoint_index) => {
      let endpoint = self.local_endpoints[endpoint_index]
      match self.announce_local_endpoint(endpoint, true) {
        Ok(_) => ()
        Err(message) => first_error = Some(message)
      }
      ignore(self.local_endpoints.remove(endpoint_index))
      if self.graph_subscription_core_id == Some(id) {
        self.graph_subscription_core_id = None
      }
      match self.refresh_ros_graph(now_ms) {
        Ok(_) => ()
        Err(message) =>
          match first_error {
            None => first_error = Some(message)
            Some(_) => ()
          }
      }
      self.emit_graph_changed()
    }
    None => ()
  }
  self.discard_subscription(id)
  match first_error {
    Some(message) => Err(message)
    None => Ok(())
  }
}

///|
fn DdsCore::reconcile_publishers(
  self : DdsCore,
  now_ms : Int64,
) -> Result[Bool, @errors.RosError] {
  let mut added_target = false
  for index in 0..<self.publishers.length() {
    match self.reconcile_publisher_at(index, now_ms) {
      Ok(added) => if added { added_target = true }
      Err(message) => return Err(message)
    }
  }
  match self.replay_pending_publishers(now_ms) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(added_target)
}

///|
fn DdsCore::reconcile_subscriptions(
  self : DdsCore,
) -> Result[Bool, @errors.RosError] {
  let mut added_target = false
  for index in 0..<self.subscriptions.length() {
    match self.reconcile_subscription_at(index) {
      Ok(added) => if added { added_target = true }
      Err(message) => return Err(message)
    }
  }
  Ok(added_target)
}

///|
fn DdsCore::reconcile_publisher_at(
  self : DdsCore,
  index : Int32,
  now_ms : Int64,
) -> Result[Bool, @errors.RosError] {
  let publisher = self.publishers[index]
  self.expire_publisher_lifespan(publisher, now_ms)
  let discovered = self.discovery_graph.find_subscriptions(
    publisher.dds_topic_name,
    publisher.dds_type_name,
  )
  let previous_count = publisher.targets.length()
  let retained : Array[CoreWriterTarget] = []
  for target in publisher.targets {
    let mut matched : @rtps_discovery.SedpEndpointData? = None
    for subscription in discovered {
      if subscription.endpoint_guid() == target.endpoint_guid &&
        publisher.matches_subscription(subscription) {
        matched = Some(subscription)
        break
      }
    }
    match matched {
      Some(subscription) => {
        let destinations = core_udp_v4_destinations(subscription)
        if destinations.length() > 0 {
          target.destinations = destinations
        }
        retained.push(target)
      }
      None => ()
    }
  }
  let mut added_target = false
  for subscription in discovered {
    if !publisher.matches_subscription(subscription) {
      continue
    }
    let endpoint_guid = subscription.endpoint_guid()
    let mut present = false
    for target in retained {
      if target.endpoint_guid == endpoint_guid {
        present = true
        break
      }
    }
    if present {
      continue
    }
    let replay_sequence = if publisher.sedp_qos.durability() ==
      @rtps_discovery.DURABILITY_TRANSIENT_LOCAL &&
      publisher.history.length() > 0 {
      Some(publisher.history[0].sequence_number)
    } else {
      None
    }
    let target = match
      self.create_writer_target(publisher, subscription, replay_sequence) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match replay_sequence {
      Some(_) => target.pending_replay = true
      None => ()
    }
    retained.push(target)
    added_target = true
  }
  publisher.targets = retained
  if retained.length() != previous_count || added_target {
    self.events.push(Matched(publisher.id, retained.length()))
  }
  Ok(added_target)
}

///|
fn DdsCore::reconcile_subscription_at(
  self : DdsCore,
  index : Int32,
) -> Result[Bool, @errors.RosError] {
  let subscription = self.subscriptions[index]
  let discovered = self.discovery_graph.find_publications(
    subscription.dds_topic_name,
    subscription.dds_type_name,
  )
  let previous_count = subscription.targets.length()
  let retained : Array[CoreReaderTarget] = []
  for target in subscription.targets {
    let mut matched : @rtps_discovery.SedpEndpointData? = None
    for publication in discovered {
      if publication.endpoint_guid() == target.endpoint_guid &&
        subscription.matches_publication(publication) {
        matched = Some(publication)
        break
      }
    }
    match matched {
      Some(publication) => {
        let destinations = core_udp_v4_destinations(publication)
        if destinations.length() > 0 {
          target.destinations = destinations
        }
        retained.push(target)
      }
      None => ()
    }
  }
  let mut added_target = false
  for publication in discovered {
    if !subscription.matches_publication(publication) {
      continue
    }
    let endpoint_guid = publication.endpoint_guid()
    let mut present = false
    for target in retained {
      if target.endpoint_guid == endpoint_guid {
        present = true
        break
      }
    }
    if present {
      continue
    }
    let target = match self.create_reader_target(subscription, publication) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    retained.push(target)
    added_target = true
  }
  subscription.targets = retained
  if retained.length() != previous_count || added_target {
    self.events.push(Matched(subscription.id, retained.length()))
  }
  Ok(added_target)
}

///|
fn initial_sequence_number(replay_sequence : Int64?, next : Int64) -> Int64 {
  match replay_sequence {
    Some(sequence) => sequence
    None => next
  }
}

///|
fn DdsCore::create_writer_target(
  self : DdsCore,
  publisher : CorePublisher,
  subscription : @rtps_discovery.SedpEndpointData,
  replay_sequence : Int64?,
) -> Result[CoreWriterTarget, @errors.RosError] {
  let destinations = core_udp_v4_destinations(subscription)
  if destinations.length() == 0 {
    return Err(
      @errors.RosError::not_found(
        "the discovered subscription has no UDP locators",
      ),
    )
  }
  let requested = match subscription.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let remote_guid = subscription.endpoint_guid()
  let remote_prefix = remote_guid.prefix()
  let local_prefix = self.participant_guid().prefix()
  let vendor_id = self.vendor_id()
  let first_sequence_number = initial_sequence_number(
    replay_sequence,
    publisher.next_sequence_number,
  )
  let writer = if requested.reliability() ==
    @rtps_discovery.RELIABILITY_RELIABLE {
    let base = @rtps_core.ReliableDataWriterStateConfig::new(
      local_prefix,
      vendor_id,
      remote_guid.entity_id(),
      publisher.endpoint_guid.entity_id(),
      first_sequence_number,
    )
    let config : @rtps_core.ReliableDataWriterStateConfig = {
      ..base,
      reader_prefix: Some(remote_prefix),
      fragment_size: @rtps_core.RELIABLE_WRITER_FRAGMENT_SIZE,
      datagram_fit_overhead: @rtps_core.RELIABLE_WRITER_DATA_DATAGRAM_OVERHEAD,
      history_policy: publisher.history_policy,
      max_history_samples: publisher.max_history_samples,
      max_history_bytes: publisher.max_history_bytes,
    }
    let state = match @rtps_core.ReliableDataWriterState::new(config) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    CoreWriter::Reliable(state)
  } else {
    let state = match
      @rtps_core.DataWriterState::new({
        guid_prefix: local_prefix,
        vendor_id,
        reader_id: remote_guid.entity_id(),
        writer_id: publisher.endpoint_guid.entity_id(),
        first_sequence_number,
      }) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    BestEffort(state)
  }
  Ok({
    endpoint_guid: remote_guid,
    remote_prefix,
    destinations,
    writer,
    next_heartbeat_ms: None,
    pending_replay: false,
  })
}

///|
fn DdsCore::create_reader_target(
  self : DdsCore,
  subscription : CoreSubscription,
  publication : @rtps_discovery.SedpEndpointData,
) -> Result[CoreReaderTarget, @errors.RosError] {
  let destinations = core_udp_v4_destinations(publication)
  if destinations.length() == 0 {
    return Err(
      @errors.RosError::not_found(
        "the discovered publication has no UDP locators",
      ),
    )
  }
  let remote_guid = publication.endpoint_guid()
  let remote_prefix = remote_guid.prefix()
  let local_prefix = self.participant_guid().prefix()
  let vendor_id = self.vendor_id()
  let reader = if subscription.sedp_qos.reliability() ==
    @rtps_discovery.RELIABILITY_RELIABLE {
    let state = match
      @rtps_core.ReliableReaderSessionState::new({
        guid_prefix: local_prefix,
        vendor_id,
        reader_id: subscription.endpoint_guid.entity_id(),
        writer_id: remote_guid.entity_id(),
        writer_prefix: remote_prefix,
        destinations,
      }) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    CoreReader::Reliable(state)
  } else {
    BestEffort(
      @rtps_core.DataReaderState::new({
        reader_id: subscription.endpoint_guid.entity_id(),
        writer_id: remote_guid.entity_id(),
        writer_prefix: Some(remote_prefix),
        participant_prefix: Some(local_prefix),
      }),
    )
  }
  Ok({
    endpoint_guid: remote_guid,
    destinations,
    reader,
    pending_control_plans: [],
  })
}

///|
fn core_publisher_history_check(
  publisher : CorePublisher,
  sample_bytes : Int32,
) -> Result[Unit, @errors.RosError] {
  if publisher.sedp_qos.durability() !=
    @rtps_discovery.DURABILITY_TRANSIENT_LOCAL {
    return Ok(())
  }
  if sample_bytes > publisher.max_history_bytes {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the publisher history byte limit is exceeded",
      ),
    )
  }
  match publisher.history_policy {
    KeepAll =>
      if publisher.history.length() + 1 > publisher.max_history_samples ||
        core_publisher_history_bytes(publisher) + sample_bytes >
        publisher.max_history_bytes {
        return Err(
          @errors.RosError::capacity_exceeded(
            "the publisher history limit is exceeded",
          ),
        )
      }
    KeepLast => ()
  }
  Ok(())
}

///|
fn core_publisher_history_retain(
  publisher : CorePublisher,
  sample : CorePublisherSample,
) -> Unit {
  if publisher.sedp_qos.durability() !=
    @rtps_discovery.DURABILITY_TRANSIENT_LOCAL {
    return
  }
  if publisher.history_policy is KeepLast {
    while publisher.history.length() > 0 &&
          (
            publisher.history.length() + 1 > publisher.max_history_samples ||
            core_publisher_history_bytes(publisher) + sample.bytes >
            publisher.max_history_bytes
          ) {
      ignore(publisher.history.remove(0))
    }
  }
  publisher.history.push(sample)
}

///|
/// Publish one serialized payload through every matched remote subscription.
///
/// The shared publisher sequence number advances once per call even when no
/// subscription matches. Reliable targets retain the sample for retransmission
/// and schedule a HEARTBEAT deadline; best-effort targets emit DATA only.
///
/// `now_ms` is the caller's current time in milliseconds and becomes the
/// source timestamp of the sample. The core keeps no clock, so the value is
/// used for this call only and must be monotonic with the times passed to
/// other calls.
pub fn DdsCore::publish(
  self : DdsCore,
  id : UInt64,
  payload : Bytes,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  match self.publish_at(id, payload, now_ms) {
    Ok(_) => Ok(())
    Err(message) => Err(message)
  }
}

///|
/// Publish one serialized payload and return the RTPS sequence number used.
///
/// `related_sample_identity` attaches the DDS-RPC request identity to reliable
/// targets. Service endpoints use it for inline request/response correlation.
fn DdsCore::publish_at(
  self : DdsCore,
  id : UInt64,
  payload : Bytes,
  now_ms : Int64,
  related_sample_identity? : @rtps_core.SampleIdentity,
) -> Result[Int64, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let index = match self.find_publisher_index(id) {
    Some(value) => value
    None =>
      return Err(@errors.RosError::not_found("the publisher is not registered"))
  }
  let publisher = self.publishers[index]
  self.expire_publisher_lifespan(publisher, now_ms)
  let sample_bytes = core_publisher_sample_bytes(
    publisher, payload, related_sample_identity,
  )
  let sequence_number = publisher.next_sequence_number
  if publisher.targets.length() == 0 {
    if sequence_number == @rtps_spec.RTPS_MAX_SEQUENCE_NUMBER {
      return Err(
        @errors.RosError::capacity_exceeded(
          "the publisher sequence number space is exhausted",
        ),
      )
    }
    match core_publisher_history_check(publisher, sample_bytes) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    publisher.next_sequence_number = sequence_number + 1L
    core_publisher_history_retain(publisher, {
      sequence_number,
      payload,
      write_time_ms: now_ms,
      bytes: sample_bytes,
      related_sample_identity,
    })
    return Ok(sequence_number)
  }
  match core_publisher_history_check(publisher, sample_bytes) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let timestamp_ns = core_ms_to_ns(now_ms)
  let prepared : Array[CorePreparedEntry] = []
  for target in publisher.targets {
    let entry = match target.writer {
      Reliable(state) => {
        let value = match
          state.prepare_write_at(
            sequence_number,
            payload,
            related_sample_identity?,
            timestamp_ns~,
          ) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        CorePreparedEntry::{ target, prepared: PreparedReliable(value), }
      }
      BestEffort(state) => {
        let messages = match
          state.messages_for_write_at(sequence_number, payload, timestamp_ns~) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        { target, prepared: PreparedBestEffort(messages), }
      }
    }
    prepared.push(entry)
  }
  for entry in prepared {
    match (entry.target.writer, entry.prepared) {
      (Reliable(state), PreparedReliable(value)) =>
        match state.commit_write(value) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
      (BestEffort(state), PreparedBestEffort(_)) =>
        match state.commit_write_at(sequence_number) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
      _ => ()
    }
  }
  if sequence_number == @rtps_spec.RTPS_MAX_SEQUENCE_NUMBER {
    publisher.next_sequence_number = sequence_number
  } else {
    publisher.next_sequence_number = sequence_number + 1L
  }
  core_publisher_history_retain(publisher, {
    sequence_number,
    payload,
    write_time_ms: now_ms,
    bytes: sample_bytes,
    related_sample_identity,
  })
  for entry in prepared {
    match entry.prepared {
      PreparedReliable(_) =>
        match entry.target.writer {
          Reliable(_) => {
            let next_deadline = now_ms + self.config.heartbeat_interval_ms
            match entry.target.next_heartbeat_ms {
              Some(existing) =>
                entry.target.next_heartbeat_ms = Some(
                  existing.min(next_deadline),
                )
              None => entry.target.next_heartbeat_ms = Some(next_deadline)
            }
          }
          BestEffort(_) => ()
        }
      PreparedBestEffort(_) => ()
    }
  }
  for entry in prepared {
    match entry.prepared {
      PreparedReliable(value) =>
        match entry.target.writer {
          Reliable(state) => {
            let messages = match state.messages_for_prepared(value) {
              Ok(value) => value
              Err(message) => return Err(message)
            }
            match
              self.push_writer_messages(
                User,
                publisher.id,
                entry.target,
                messages,
              ) {
              Ok(_) => ()
              Err(message) => return Err(message)
            }
          }
          BestEffort(_) => ()
        }
      PreparedBestEffort(messages) =>
        match
          self.push_writer_messages(User, publisher.id, entry.target, messages) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
    }
  }
  Ok(sequence_number)
}

///|
/// Remove and return the oldest queued sample for a local subscription, or
/// `None` when the queue is empty.
///
/// `now_ms` is the caller's current time in milliseconds, used to discard
/// samples whose lifespan elapsed. The core keeps no clock, so the value is
/// used for this call only and must be monotonic with the times passed to
/// other calls.
pub fn DdsCore::take_now(
  self : DdsCore,
  id : UInt64,
  now_ms : Int64,
) -> Result[Bytes?, @errors.RosError] {
  match self.take_now_with_info(id, now_ms) {
    Ok(Some(sample)) => Ok(Some(sample.payload))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
/// Take the oldest unexpired sample for the local clock `now_ms`, discarding
/// samples whose lifespan elapsed at `now_ms`. Errors match `take_now`.
///
/// `now_ms` is the caller's current time in milliseconds. The core keeps no
/// clock, so the value is used for this call only and must be monotonic with
/// the times passed to other calls.
pub fn DdsCore::take_now_with_info(
  self : DdsCore,
  id : UInt64,
  now_ms : Int64,
) -> Result[SubscriptionSample?, @errors.RosError] {
  if self.closed {
    return Err(@errors.RosError::invalid_state("the DDS core is closed"))
  }
  let index = match self.find_subscription_index(id) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found("the subscription is not registered"),
      )
  }
  let subscription = self.subscriptions[index]
  ignore(core_prune_subscription_queue(subscription, now_ms))
  if subscription.queue.length() == 0 {
    Ok(None)
  } else {
    let sample = subscription.queue.remove(0)
    Ok(Some({ payload: sample.payload, info: sample.info, }))
  }
}

///|
fn DdsCore::push_writer_messages(
  self : DdsCore,
  socket : CoreSocket,
  publisher_id : UInt64,
  target : CoreWriterTarget,
  messages : Array[@rtps_core.Message],
) -> Result[Unit, @errors.RosError] {
  for message in messages {
    let message = message.with_destination_guid_prefix(target.remote_prefix)
    let recovery = match target.writer {
      Reliable(_) => WriterHeartbeat(publisher_id, target.endpoint_guid)
      BestEffort(_) => Record
    }
    for destination in target.destinations {
      match self.push_message(socket, destination, message, recovery) {
        Ok(_) => ()
        Err(error) => return Err(error)
      }
    }
  }
  Ok(())
}

///|
/// Queue the control messages of one reliable reader plan. The plan is
/// committed only when every queued effect was reported as sent by
/// `DdsCore::on_effect_result`, so a send failure leaves the reader free to
/// plan the same response again. A plan without control messages is committed
/// immediately because nothing has to be sent.
fn DdsCore::push_reader_control_plan(
  self : DdsCore,
  subscription_id : UInt64,
  target : CoreReaderTarget,
  plan : @rtps_core.ReliableReaderSessionPlan,
) -> Result[Unit, @errors.RosError] {
  let state = match target.reader {
    Reliable(state) => state
    BestEffort(_) => return Ok(())
  }
  let messages = plan.control_messages()
  if messages.length() == 0 {
    state.commit_plan(plan)
    return Ok(())
  }
  let plan_id = self.next_control_plan_id
  self.next_control_plan_id += 1UL
  let entry = CoreReaderControlPlanState::{
    plan_id,
    plan,
    outstanding: 0,
    failed: false,
  }
  target.pending_control_plans.push(entry)
  for message in messages {
    for destination in target.destinations {
      match
        self.push_message(
          User,
          destination,
          message,
          ReaderControlPlan(subscription_id, target.endpoint_guid, plan_id),
        ) {
        Ok(_) => entry.outstanding += 1
        Err(error) => {
          let retained : Array[CoreReaderControlPlanState] = []
          for kept in target.pending_control_plans {
            if kept.plan_id != plan_id {
              retained.push(kept)
            }
          }
          target.pending_control_plans = retained
          return Err(error)
        }
      }
    }
  }
  if entry.outstanding == 0 {
    let retained : Array[CoreReaderControlPlanState] = []
    for kept in target.pending_control_plans {
      if kept.plan_id != plan_id {
        retained.push(kept)
      }
    }
    target.pending_control_plans = retained
    state.commit_plan(plan)
  }
  Ok(())
}

///|
fn DdsCore::buffer_pending_unmatched(
  self : DdsCore,
  message : @rtps_core.Message,
  source : @rtps_core.Locator,
) -> Unit {
  if self.pending_unmatched.length() >= DDS_CORE_PENDING_UNMATCHED_CAPACITY {
    ignore(self.pending_unmatched.remove(0))
  }
  self.pending_unmatched.push({ message, source, })
}

///|
fn DdsCore::replay_pending_user_datagrams(
  self : DdsCore,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  if self.pending_unmatched.length() == 0 {
    return Ok(())
  }
  let pending = self.pending_unmatched
  self.pending_unmatched = []
  let mut first_error : @errors.RosError? = None
  for entry in pending {
    match self.handle_user_message(entry.message, entry.source, now_ms) {
      Ok(_) => ()
      Err(error) => {
        self.buffer_pending_unmatched(entry.message, entry.source)
        match first_error {
          None => first_error = Some(error)
          Some(_) => ()
        }
      }
    }
  }
  match first_error {
    Some(error) => Err(error)
    None => Ok(())
  }
}

///|
const CORE_NTP_UNIX_EPOCH_OFFSET_SECONDS : Int64 = 2208988800L

///|
priv struct CoreSubmessageTimestamp {
  writer_id : @rtps_core.EntityId
  sequence_number : Int64
  timestamp_ns : Int64
}

///|
fn core_ntp_timestamp_ns(seconds : Int32, fraction : UInt32) -> Int64? {
  let unix_seconds = seconds
    .reinterpret_as_uint()
    .to_uint64()
    .reinterpret_as_int64() -
    CORE_NTP_UNIX_EPOCH_OFFSET_SECONDS
  if unix_seconds < 0L {
    None
  } else {
    let fraction_ns = (fraction.to_uint64() * 1_000_000_000UL) >> 32
    Some(unix_seconds * 1_000_000_000L + fraction_ns.reinterpret_as_int64())
  }
}

///|
/// Collect the RTPS source timestamp that applies to each DATA or DATA_FRAG
/// submessage in `message`. An INFO_TS submessage applies to the submessages
/// that follow it until the next INFO_TS, matching RTPS receiver semantics
/// (DDSI-RTPS 2.x, `INFO_TS`).
fn core_message_timestamps(
  message : @rtps_core.Message,
) -> Array[CoreSubmessageTimestamp] {
  let result : Array[CoreSubmessageTimestamp] = []
  let mut current : Int64? = None
  let submessages = message.submessages_view()
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    match submessage.id() {
      InfoTimestamp =>
        current = match
          @rtps_core.InfoTimestampSubmessage::from_submessage(submessage) {
          Ok(timestamp) =>
            if timestamp.is_valid() {
              core_ntp_timestamp_ns(timestamp.seconds(), timestamp.fraction())
            } else {
              None
            }
          Err(_) => None
        }
      Data =>
        match @rtps_core.DataSubmessage::from_submessage(submessage) {
          Ok(data) =>
            match current {
              Some(timestamp_ns) =>
                result.push({
                  writer_id: data.writer_id(),
                  sequence_number: data.writer_sequence_number(),
                  timestamp_ns,
                })
              None => ()
            }
          Err(_) => ()
        }
      DataFrag =>
        match @rtps_core.DataFragSubmessage::from_submessage(submessage) {
          Ok(fragment) =>
            match current {
              Some(timestamp_ns) =>
                result.push({
                  writer_id: fragment.writer_id(),
                  sequence_number: fragment.writer_sequence_number(),
                  timestamp_ns,
                })
              None => ()
            }
          Err(_) => ()
        }
      _ => ()
    }
  }
  result
}

///|
fn core_message_source_timestamp_ns(
  timestamps : Array[CoreSubmessageTimestamp],
  writer_id : @rtps_core.EntityId,
  sequence_number : Int64,
) -> Int64? {
  for entry in timestamps {
    if entry.writer_id == writer_id && entry.sequence_number == sequence_number {
      return Some(entry.timestamp_ns)
    }
  }
  None
}

///|
fn sample_identity_or_target(
  data : @rtps_core.DataSubmessage,
  target_guid : @rtps_core.Guid,
) -> (@rtps_core.Guid, Int64) {
  match data.sample_identity(target_guid.prefix()) {
    Ok(identity) => (identity.writer_guid(), identity.sequence_number())
    Err(_) => (target_guid, data.writer_sequence_number())
  }
}

///|
fn core_sample_info(
  data : @rtps_core.DataSubmessage,
  target : CoreReaderTarget,
  source_timestamp_ns : Int64,
  reception_timestamp_ns : Int64,
) -> SampleInfo {
  let (writer_gid, sequence_number) = sample_identity_or_target(
    data,
    target.endpoint_guid,
  )
  SampleInfo::new(
    writer_gid, sequence_number, source_timestamp_ns, reception_timestamp_ns,
  )
}

///|
fn core_reader_target_matches_message(
  local_prefix : @rtps_core.GuidPrefix,
  subscription_guid : @rtps_core.Guid,
  target : CoreReaderTarget,
  message : @rtps_core.Message,
) -> Bool {
  let destinations = match @rtps_core.destination_contexts(message) {
    Ok(value) => value
    Err(_) => return false
  }
  if message.header().guid_prefix() != target.endpoint_guid.prefix() {
    return false
  }
  let reader_id = subscription_guid.entity_id()
  let writer_id = target.endpoint_guid.entity_id()
  let submessages = message.submessages_view()
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !@rtps_core.destination_matches(destinations[index], Some(local_prefix)) {
      continue
    }
    match submessage.id() {
      Data =>
        match @rtps_core.DataSubmessage::from_submessage(submessage) {
          Ok(data) =>
            if (
                data.reader_id() == reader_id ||
                data.reader_id() == @rtps_core.EntityId::unknown()
              ) &&
              data.writer_id() == writer_id {
              return true
            }
          Err(_) => ()
        }
      DataFrag =>
        match @rtps_core.DataFragSubmessage::from_submessage(submessage) {
          Ok(fragment) =>
            if (
                fragment.reader_id() == reader_id ||
                fragment.reader_id() == @rtps_core.EntityId::unknown()
              ) &&
              fragment.writer_id() == writer_id {
              return true
            }
          Err(_) => ()
        }
      Gap =>
        match @rtps_core.GapSubmessage::from_submessage(submessage) {
          Ok(gap) =>
            if (
                gap.reader_id() == reader_id ||
                gap.reader_id() == @rtps_core.EntityId::unknown()
              ) &&
              gap.writer_id() == writer_id {
              return true
            }
          Err(_) => ()
        }
      Heartbeat =>
        match @rtps_core.HeartbeatSubmessage::from_submessage(submessage) {
          Ok(heartbeat) =>
            if (
                heartbeat.reader_id() == reader_id ||
                heartbeat.reader_id() == @rtps_core.EntityId::unknown()
              ) &&
              heartbeat.writer_id() == writer_id {
              return true
            }
          Err(_) => ()
        }
      HeartbeatFrag =>
        match @rtps_core.HeartbeatFragSubmessage::from_submessage(submessage) {
          Ok(heartbeat) =>
            if (
                heartbeat.reader_id() == reader_id ||
                heartbeat.reader_id() == @rtps_core.EntityId::unknown()
              ) &&
              heartbeat.writer_id() == writer_id {
              return true
            }
          Err(_) => ()
        }
      _ => ()
    }
  }
  false
}

///|
fn DdsCore::dispatch_user_message(
  self : DdsCore,
  message : @rtps_core.Message,
  source : @rtps_core.Locator,
  now_ms : Int64,
) -> Result[Bool, @errors.RosError] {
  let mut matched = false
  self.expire_lifespan(now_ms)
  let local_prefix = self.participant_guid().prefix()
  let timestamps = core_message_timestamps(message)
  let reception_timestamp_ns = now_ms * 1_000_000L
  for publisher in self.publishers {
    for target in publisher.targets {
      match target.writer {
        Reliable(state) =>
          match self.handle_writer_control(publisher, target, state, message) {
            Ok(handled) => if handled { matched = true }
            Err(error) => self.emit_endpoint_error(publisher.id, error)
          }
        BestEffort(_) => ()
      }
    }
  }
  for subscription in self.subscriptions {
    let mut added = false
    for target in subscription.targets {
      if core_reader_target_matches_message(
          local_prefix,
          subscription.endpoint_guid,
          target,
          message,
        ) {
        matched = true
      }
      match target.reader {
        Reliable(state) => {
          let plan = state.plan_message(message, source)
          match self.push_reader_control_plan(subscription.id, target, plan) {
            Ok(_) => ()
            Err(error) => self.emit_endpoint_error(subscription.id, error)
          }
          match plan.error() {
            Some(error) => self.emit_endpoint_error(subscription.id, error)
            None => ()
          }
          for (data, _locator) in state.drain_pending_samples() {
            let source_timestamp_ns = match
              core_message_source_timestamp_ns(
                timestamps,
                data.writer_id(),
                data.writer_sequence_number(),
              ) {
              Some(value) => value
              None => reception_timestamp_ns
            }
            match
              self.deliver_subscription_sample(
                subscription, target, data, source_timestamp_ns, now_ms,
              ) {
              Ok(true) => added = true
              Ok(false) => ()
              Err(error) => self.emit_endpoint_error(subscription.id, error)
            }
          }
        }
        BestEffort(state) =>
          match state.handle_message(message) {
            Ok(Some(data)) => {
              let source_timestamp_ns = match
                core_message_source_timestamp_ns(
                  timestamps,
                  data.writer_id(),
                  data.writer_sequence_number(),
                ) {
                Some(value) => value
                None => reception_timestamp_ns
              }
              match
                self.deliver_subscription_sample(
                  subscription, target, data, source_timestamp_ns, now_ms,
                ) {
                Ok(true) => added = true
                Ok(false) => ()
                Err(error) => self.emit_endpoint_error(subscription.id, error)
              }
            }
            Ok(None) => ()
            Err(error) => self.emit_endpoint_error(subscription.id, error)
          }
      }
    }
    if added {
      self.emit_sample_available(subscription.id)
    }
  }
  Ok(matched)
}

///|
fn DdsCore::handle_user_message(
  self : DdsCore,
  message : @rtps_core.Message,
  source : @rtps_core.Locator,
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  match self.dispatch_user_message(message, source, now_ms) {
    Ok(true) => Ok(())
    Ok(false) => {
      self.buffer_pending_unmatched(message, source)
      Ok(())
    }
    Err(error) => Err(error)
  }
}

///|
/// Route one received sample to the consumer named by the subscription's role.
///
/// The role is fixed when the subscription is registered, so routing never
/// depends on the order in which subscriptions were created or searched.
/// Service subscriptions route the full DATA submessage to the owning client
/// or server so request/response headers are preserved.
fn DdsCore::deliver_subscription_sample(
  self : DdsCore,
  subscription : CoreSubscription,
  target : CoreReaderTarget,
  data : @rtps_core.DataSubmessage,
  source_timestamp_ns : Int64,
  now_ms : Int64,
) -> Result[Bool, @errors.RosError] {
  match subscription.role {
    Graph => {
      match self.handle_graph_subscription_sample(data.serialized_payload()) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
      Ok(false)
    }
    ClientResponse =>
      // A client allocates its id after registering its response
      // subscription, so the subscription cannot carry its client. This
      // lookup scans only the clients of the one role that needs it rather
      // than every subscription for every received sample.
      match
        self.find_service_client_index_by_response_subscription(subscription.id) {
        Some(index) => {
          self.handle_service_client_response(
            index, target, data, source_timestamp_ns, now_ms,
          )
          Ok(false)
        }
        None => Ok(false)
      }
    ServerRequest =>
      match
        self.find_service_server_index_by_request_subscription(subscription.id) {
        Some(index) => {
          self.handle_service_server_request(
            index, target, data, source_timestamp_ns, now_ms,
          )
          Ok(false)
        }
        None => Ok(false)
      }
    UserTopic => {
      let reception_timestamp_ns = now_ms * 1_000_000L
      let info = core_sample_info(
        data, target, source_timestamp_ns, reception_timestamp_ns,
      )
      let expires_at_ns = core_source_expires_at_ns(
        source_timestamp_ns,
        subscription.lifespan_ns,
      )
      if core_expired_at(expires_at_ns, now_ms) {
        Ok(false)
      } else {
        self.enqueue_sample(
          subscription,
          data.serialized_payload(),
          info,
          expires_at_ns,
        )
      }
    }
  }
}

///|
fn DdsCore::handle_writer_control(
  self : DdsCore,
  publisher : CorePublisher,
  target : CoreWriterTarget,
  state : @rtps_core.ReliableDataWriterState,
  message : @rtps_core.Message,
) -> Result[Bool, @errors.RosError] {
  let destinations = match @rtps_core.destination_contexts(message) {
    Ok(value) => value
    Err(_) => return Ok(false)
  }
  let submessages = message.submessages_view()
  let header_prefix = message.header().guid_prefix()
  let local_prefix = self.participant_guid().prefix()
  let mut matched = false
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if destinations.length() > 0 &&
      !@rtps_core.destination_matches(destinations[index], Some(local_prefix)) {
      continue
    }
    match submessage.id() {
      AckNack => {
        let acknack = match
          @rtps_core.AckNackSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if acknack.writer_id() != publisher.endpoint_guid.entity_id() ||
          acknack.reader_id() != target.endpoint_guid.entity_id() {
          continue
        }
        matched = true
        let plan = match state.plan_acknack(Some(header_prefix), acknack) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        if plan.handled() {
          match
            self.push_writer_messages(
              User,
              publisher.id,
              target,
              plan.messages(),
            ) {
            Ok(_) => ()
            Err(message) => return Err(message)
          }
          match state.commit_control_plan(plan) {
            Ok(_) => ()
            Err(message) => return Err(message)
          }
          if state.history_length() == 0 {
            target.next_heartbeat_ms = None
          }
        }
      }
      NackFrag => {
        let nackfrag = match
          @rtps_core.NackFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if nackfrag.writer_id() != publisher.endpoint_guid.entity_id() ||
          nackfrag.reader_id() != target.endpoint_guid.entity_id() {
          continue
        }
        matched = true
        let plan = match state.plan_nackfrag(Some(header_prefix), nackfrag) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        if plan.handled() {
          match
            self.push_writer_messages(
              User,
              publisher.id,
              target,
              plan.messages(),
            ) {
            Ok(_) => ()
            Err(message) => return Err(message)
          }
          match state.commit_control_plan(plan) {
            Ok(_) => ()
            Err(message) => return Err(message)
          }
          if state.history_length() == 0 {
            target.next_heartbeat_ms = None
          }
        }
      }
      _ => ()
    }
  }
  Ok(matched)
}

///|
fn DdsCore::enqueue_sample(
  self : DdsCore,
  subscription : CoreSubscription,
  payload : Bytes,
  info : SampleInfo,
  expires_at_ns : Int64?,
) -> Result[Bool, @errors.RosError] {
  ignore(self)
  if subscription.drop_oldest {
    while subscription.queue.length() >= subscription.queue_capacity {
      ignore(subscription.queue.remove(0))
    }
  } else if subscription.queue.length() >= subscription.queue_capacity {
    return Err(
      @errors.RosError::capacity_exceeded(
        "the ROS subscription KEEP_ALL queue is full",
      ),
    )
  }
  subscription.queue.push({ payload, info, expires_at_ns, })
  Ok(true)
}
