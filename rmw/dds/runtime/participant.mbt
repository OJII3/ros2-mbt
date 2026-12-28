///|
const RUNTIME_VENDOR_MAJOR : Byte = 1

///|
const RUNTIME_VENDOR_MINOR : Byte = 15

///|
fn runtime_max_ddsi_participant_id(
  domain_id : UInt32,
) -> Result[UInt32, @errors.RosError] {
  let max_offset = if @rtps_core.DDSI_SPDP_UNICAST_OFFSET >
    @rtps_core.DDSI_USER_UNICAST_OFFSET {
    @rtps_core.DDSI_SPDP_UNICAST_OFFSET
  } else {
    @rtps_core.DDSI_USER_UNICAST_OFFSET
  }
  let max_domain = (65535 - @rtps_core.DDSI_PORT_BASE - max_offset) /
    @rtps_core.DDSI_DOMAIN_ID_GAIN
  if domain_id > max_domain.reinterpret_as_uint() {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDSI-RTPS domain ID is out of range",
      ),
    )
  }
  let domain = domain_id.reinterpret_as_int()
  let remaining = 65535 -
    @rtps_core.DDSI_PORT_BASE -
    domain * @rtps_core.DDSI_DOMAIN_ID_GAIN -
    max_offset
  if remaining < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDSI-RTPS domain ID is out of range",
      ),
    )
  }
  let global_limit = remaining / @rtps_core.DDSI_PARTICIPANT_ID_GAIN
  let domain_limit = (@rtps_core.DDSI_DOMAIN_ID_GAIN - 1 - max_offset) /
    @rtps_core.DDSI_PARTICIPANT_ID_GAIN
  Ok(global_limit.min(domain_limit).reinterpret_as_uint())
}

///|
/// An async DDSI participant backed by the pure `rmw/dds/core` state machine.
///
/// The participant owns its DDSI sockets and a runtime state machine. Start
/// the driver with `run()` (for example from a task group) or pass a task
/// group to `new_ddsi` so the driver is spawned immediately. Every handle
/// operation is synchronous and runs as a single critical section over the
/// core state that contains no await point, so it never interleaves with the
/// driver's datagram processing. Handle operations record outgoing datagrams
/// in a FIFO outbox; the driver sends them in order.
pub struct DdsParticipant {
  priv shared : RuntimeShared
  priv guid : @rtps_core.Guid
  priv vendor : @rtps_core.VendorId
  priv user_locator : @rtps_core.Locator
  priv node_namespace : String
  priv node_name : String
}

///|
/// Create a DDSI participant on the configured IPv4 address and domain.
///
/// This binds the SPDP unicast, user-data unicast, SPDP multicast receive, and
/// discovery send sockets, creates the pure core, announces the participant,
/// registers the ROS node identity, and leaves the driver ready to start.
/// Unless a `group` is supplied, start the driver with `run()` from a task
/// group (or call `spawn_driver`) before performing operations that wait for
/// incoming data. The driver runs until its task is cancelled or the
/// participant is closed, and can be started again after it stops. A wait
/// gives a directly spawned `run()` one scheduling opportunity to start; if
/// the driver still has not started, the wait returns `InvalidState`.
///
/// `participant_id` selects the DDSI unicast ports explicitly. When omitted,
/// candidate IDs are scanned in ascending order and the first free pair of
/// SPDP/user ports is used. `guid_prefix` makes the participant GUID
/// deterministic for tests; when omitted a random prefix is generated with
/// the runtime vendor ID as its first two bytes.
pub async fn DdsParticipant::new_ddsi(
  node_namespace : String,
  node_name : String,
  domain_id~ : UInt32 = 0U,
  participant_id? : UInt32,
  ip~ : UInt32 = 0x7F000001U,
  multicast_interface? : UInt32,
  guid_prefix? : @rtps_core.GuidPrefix,
  lease_seconds~ : Int32 = 60,
  first_sequence_number~ : Int64 = 1L,
  spdp_announce_interval_ms~ : Int64 = @dds_core.DEFAULT_SPDP_ANNOUNCE_INTERVAL_MS,
  heartbeat_interval_ms~ : Int64 = @dds_core.DEFAULT_HEARTBEAT_INTERVAL_MS,
  group? : @async.TaskGroup,
) -> Result[DdsParticipant, @errors.RosError] {
  let guid = match guid_prefix {
    Some(value) => value
    None => {
      let bytes = match @env.rand(12) {
        Some(value) => value.to_array()
        None =>
          return Err(
            @errors.RosError::io(
              "secure randomness is unavailable for a DDS GUID prefix",
            ),
          )
      }
      // ROS 2 validates the vendor prefix of participant GIDs, so pin the
      // first two bytes to the advertised vendor ID while keeping the rest
      // random for uniqueness.
      bytes[0] = RUNTIME_VENDOR_MAJOR
      bytes[1] = RUNTIME_VENDOR_MINOR
      match @rtps_core.GuidPrefix::from_array(bytes) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
    }
  }
  let vendor = @rtps_core.VendorId::new(
    RUNTIME_VENDOR_MAJOR,
    RUNTIME_VENDOR_MINOR,
  )
  let max_participant_id = match runtime_max_ddsi_participant_id(domain_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut chosen_id = 0U
  let mut spdp_socket : @rtps_wire.Udp? = None
  let mut user_socket : @rtps_wire.Udp? = None
  match participant_id {
    Some(id) => {
      if id > max_participant_id {
        return Err(
          @errors.RosError::invalid_argument(
            "the DDSI-RTPS participant ID " +
            id.to_string() +
            " exceeds the maximum " +
            max_participant_id.to_string() +
            " for domain " +
            domain_id.to_string(),
          ),
        )
      }
      let spdp = match @rtps_wire.Udp::ddsi_spdp_unicast(domain_id, id, ip) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let user = match @rtps_wire.Udp::ddsi_user_unicast(domain_id, id, ip) {
        Ok(value) => value
        Err(message) => {
          spdp.close()
          return Err(message)
        }
      }
      chosen_id = id
      spdp_socket = Some(spdp)
      user_socket = Some(user)
    }
    None => {
      let mut id = 0U
      let mut last_collision : @errors.RosError? = None
      while id <= max_participant_id {
        let spdp = match @rtps_wire.Udp::ddsi_spdp_unicast(domain_id, id, ip) {
          Ok(value) => value
          Err(message) =>
            if @rtps_wire.udp_bind_error_is_address_in_use(message) {
              last_collision = Some(message)
              id += 1U
              continue
            } else {
              return Err(message)
            }
        }
        let user = match @rtps_wire.Udp::ddsi_user_unicast(domain_id, id, ip) {
          Ok(value) => value
          Err(message) => {
            spdp.close()
            if @rtps_wire.udp_bind_error_is_address_in_use(message) {
              last_collision = Some(message)
              id += 1U
              continue
            } else {
              return Err(message)
            }
          }
        }
        chosen_id = id
        spdp_socket = Some(spdp)
        user_socket = Some(user)
        break
      }
      if spdp_socket is None {
        let message = "no DDSI-RTPS participant ID is available for domain " +
          domain_id.to_string() +
          ": all " +
          (max_participant_id + 1U).to_string() +
          " participant IDs are in use"
        return Err(
          match last_collision {
            Some(cause) =>
              @errors.RosError::wrap(cause, CapacityExceeded, message)
            None => @errors.RosError::capacity_exceeded(message)
          },
        )
      }
    }
  }
  let spdp = match spdp_socket {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_state("the SPDP socket was not bound"),
      )
  }
  let user = match user_socket {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::invalid_state("the user socket was not bound"),
      )
  }
  let interface_addr = multicast_interface.map(fn(ip) { @socket.IpAddr::v4(ip) })
  let multicast_socket = match
    @rtps_wire.Udp::ddsi_spdp_multicast(domain_id, interface_addr?) {
    Ok(value) => value
    Err(message) => {
      spdp.close()
      user.close()
      return Err(message)
    }
  }
  let discovery_send_socket = match
    @rtps_wire.Udp::bind(@rtps_wire.udp_ipv4_addr(0, 0)) {
    Ok(value) => value
    Err(message) => {
      spdp.close()
      user.close()
      multicast_socket.close()
      return Err(message)
    }
  }
  match interface_addr {
    Some(address) =>
      match discovery_send_socket.set_multicast_interface(address) {
        Ok(_) => ()
        Err(message) => {
          spdp.close()
          user.close()
          multicast_socket.close()
          discovery_send_socket.close()
          return Err(message)
        }
      }
    None => ()
  }
  let user_locator = match user.local_unicast_locator() {
    Ok(value) => value
    Err(message) => {
      spdp.close()
      user.close()
      multicast_socket.close()
      discovery_send_socket.close()
      return Err(message)
    }
  }
  let config = match
    @dds_core.DdsCoreConfig::new_ddsi(
      guid,
      vendor,
      domain_id,
      chosen_id,
      ip,
      lease_seconds,
      user_locator~,
      spdp_announce_interval_ms~,
      heartbeat_interval_ms~,
    ) {
    Ok(value) => value
    Err(message) => {
      spdp.close()
      user.close()
      multicast_socket.close()
      discovery_send_socket.close()
      return Err(message)
    }
  }
  let config = { ..config, first_sequence_number, }
  let core = match @dds_core.DdsCore::new(config) {
    Ok(value) => value
    Err(message) => {
      spdp.close()
      user.close()
      multicast_socket.close()
      discovery_send_socket.close()
      return Err(message)
    }
  }
  let sockets = RuntimeSockets::{
    spdp,
    multicast: multicast_socket,
    user,
    discovery_send: discovery_send_socket,
  }
  let shared = RuntimeShared::{
    core,
    core_gate: Mutex(),
    core_locked: false,
    send_lock: Mutex(),
    close_lock: Mutex(),
    sockets,
    inbox: Queue(kind=Blocking(RUNTIME_INBOX_CAPACITY)),
    outbox: [],
    change: ChangeSignal::new(),
    graph_change: ChangeSignal::new(),
    driver_done: ChangeSignal::new(),
    closed: false,
    shutdown_complete: false,
    sockets_closed: false,
    driver_state: NotSpawned,
    next_internal_entity_key: RUNTIME_INTERNAL_ENTITY_KEY_BASE,
    last_send_error: None,
    last_endpoint_error: None,
    endpoint_errors: [],
    events: [],
    dropped_endpoint_errors: 0UL,
    dropped_events: 0UL,
    dropped_events_by_kind: [],
  }
  let participant_guid = core.participant_guid()
  let participant = DdsParticipant::{
    shared,
    guid: participant_guid,
    vendor,
    user_locator,
    node_namespace,
    node_name,
  }
  let now = @async.now()
  match
    shared.with_core_locked(fn() {
      let result = shared.core.start(now)
      match result {
        Ok(_) => shared.drain_core_locked()
        Err(_) => ()
      }
      result
    }) {
    Ok(_) => ()
    Err(message) => {
      shared.close_sockets()
      return Err(message)
    }
  }
  match
    shared.with_core_locked(fn() {
      let result = shared.core.set_node_identity(node_namespace, node_name, now)
      match result {
        Ok(_) => shared.drain_core_locked()
        Err(_) => ()
      }
      result
    }) {
    Ok(_) => ()
    Err(message) => {
      shared.close_sockets()
      return Err(message)
    }
  }
  match group {
    Some(task_group) => participant.spawn_driver(task_group)
    None => ()
  }
  Ok(participant)
}

///|
/// Spawn the driver loop into `group`. The driver keeps running until the
/// participant is closed or the driver task is cancelled (for example when
/// its task group ends). This is the preferred way to start a driver;
/// calling `run()` directly from a task is also supported.
///
/// The driver state becomes `Spawned` synchronously before `run()` is
/// scheduled, and the runtime change signal is notified so waits observe the
/// transition. Calling this while the driver is `Spawned` or `Running` is a
/// no-op; a `Stopped` driver can be spawned again. The driver changes the state
/// to `Running` when its task enters `run()` and to `Stopped` when it exits,
/// notifying `change` each time.
pub fn DdsParticipant::spawn_driver(
  self : DdsParticipant,
  group : @async.TaskGroup,
) -> Unit {
  let shared = self.shared
  if shared.closed {
    return
  }
  match shared.driver_state {
    Spawned | Running => return
    NotSpawned | Stopped => ()
  }
  shared.set_driver_state(Spawned)
  group.spawn_bg(no_wait=true) <| () => { self.run() }
}

///|
/// Run the participant driver until the driver task is cancelled or `close`
/// is called.
///
/// It is intended to be spawned into a task group (see `spawn_driver`);
/// calling `run()` directly also works when its task starts promptly. A
/// second concurrent `run()` returns immediately.
///
/// Entering `run()` publishes the `Running` driver state; exiting publishes
/// `Stopped`, wakes `close`, and wakes data waiters so they report
/// `InvalidState` instead of hanging.
pub async fn DdsParticipant::run(self : DdsParticipant) -> Unit {
  let shared = self.shared
  if shared.closed || shared.driver_state == Running {
    return
  }
  shared.set_driver_state(Running)
  defer {
    shared.set_driver_state(Stopped)
    shared.driver_done.notify()
  }
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      shared.receive_loop(shared.sockets.spdp, Discovery)
    }
    group.spawn_bg(no_wait=true) <| () => {
      shared.receive_loop(shared.sockets.multicast, Discovery)
    }
    group.spawn_bg(no_wait=true) <| () => {
      shared.receive_loop(shared.sockets.user, User)
    }
    match @async.handle_cancellation(async fn() { shared.coordinator_loop() }) {
      Some(_) => ()
      None =>
        @async.protect_from_cancel(async fn() {
          match shared.flush_outbox() {
            Ok(_) => ()
            Err(_) => ()
          }
        })
    }
    group.return_immediately()
  }
}

///|
pub fn DdsParticipant::is_closed(self : DdsParticipant) -> Bool {
  self.shared.closed
}

///|
pub fn DdsParticipant::driver_state(self : DdsParticipant) -> DriverState {
  self.shared.driver_state
}

///|
/// Return whether the participant driver is currently running. A driver that
/// was spawned but has not entered `run()` yet reports `false`; use
/// `driver_state` to distinguish `Spawned` from `Stopped` or `NotSpawned`.
pub fn DdsParticipant::is_driver_started(self : DdsParticipant) -> Bool {
  self.shared.driver_state == Running
}

///|
pub fn DdsParticipant::is_driver_running(self : DdsParticipant) -> Bool {
  self.shared.driver_state == Running
}

///|
/// Wait until the participant's runtime driver is ready for blocking
/// operations.
///
/// Returns `Ok` when the driver is `Running`. Returns `InvalidState` when the
/// participant is closed or the driver is `Stopped`. A `NotSpawned` driver
/// gets one scheduling opportunity (`@async.pause()`) before `InvalidState`
/// is returned, so a directly spawned `run()` that starts promptly is
/// accepted. When the driver is `Spawned` but has not entered `run()` yet,
/// waits on the runtime change signal for up to one second and re-checks,
/// including once at the timeout boundary: a driver that became `Running`
/// returns `Ok`, while a stopped driver, closed participant, or driver still
/// `Spawned` after the timeout returns `InvalidState`. Driver state
/// transitions notify the runtime change signal, so waiters blocked on data
/// wake and re-check this condition when the driver stops.
pub async fn DdsParticipant::ensure_driver_ready(
  self : DdsParticipant,
) -> Result[Unit, @errors.RosError] {
  self.shared.ensure_driver_for_wait()
}

///|
pub fn DdsParticipant::graph(self : DdsParticipant) -> @rmw.Graph {
  self.shared.with_core_locked(fn() { self.shared.core.graph() })
}

///|
/// Return the ROS graph snapshot together with the diagnostics of the
/// DDS-to-ROS conversion, so skipped discovery entries are inspectable.
pub fn DdsParticipant::graph_snapshot(
  self : DdsParticipant,
) -> @dds_core.GraphSnapshot {
  self.shared.with_core_locked(fn() { self.shared.core.graph_snapshot() })
}

///|
pub fn DdsParticipant::ros_discovery_graph(
  self : DdsParticipant,
) -> @dds_core.RosDiscoveryGraph {
  self.shared.with_core_locked(fn() { self.shared.core.ros_discovery_graph() })
}

///|
pub fn DdsParticipant::participant_guid(
  self : DdsParticipant,
) -> @rtps_core.Guid {
  self.guid
}

///|
pub fn DdsParticipant::vendor_id(self : DdsParticipant) -> @rtps_core.VendorId {
  self.vendor
}

///|
pub fn DdsParticipant::user_locator(
  self : DdsParticipant,
) -> @rtps_core.Locator {
  self.user_locator
}

///|
pub fn DdsParticipant::local_user_locator(
  self : DdsParticipant,
) -> @rtps_core.Locator? {
  self.shared.with_core_locked(fn() { self.shared.core.local_user_locator() })
}

///|
pub fn DdsParticipant::node_namespace(self : DdsParticipant) -> String {
  self.node_namespace
}

///|
pub fn DdsParticipant::node_name(self : DdsParticipant) -> String {
  self.node_name
}

///|
/// Return the current change version. Waiters pass this version to
/// `wait_for_change` after inspecting state.
pub fn DdsParticipant::change_version(self : DdsParticipant) -> UInt64 {
  self.shared.change.version
}

///|
/// Wait until the runtime change version differs from `version` or the
/// participant closes. This is the executor-facing wakeup primitive.
pub async fn DdsParticipant::wait_for_change(
  self : DdsParticipant,
  version : UInt64,
) -> Unit {
  self.shared.change.wait_after(version)
}

///|
pub fn DdsParticipant::graph_change_version(self : DdsParticipant) -> UInt64 {
  self.shared.graph_change.version
}

///|
/// Wait until the participant graph changes, an endpoint match count changes,
/// or the participant closes. Unlike `wait_for_change`, this does not wake on
/// publish, receive, or driver progress.
pub async fn DdsParticipant::wait_for_graph_change(
  self : DdsParticipant,
  version : UInt64,
) -> Unit {
  self.shared.graph_change.wait_after(version)
}

///|

///|
/// Error of the most recent datagram the driver failed to send, or `None`
/// while every send attempt succeeded. The driver also reports each result to
/// the core, which schedules its own recovery; see
/// `DdsCore::on_effect_result`.
pub fn DdsParticipant::last_send_error(
  self : DdsParticipant,
) -> @errors.RosError? {
  self.shared.last_send_error
}

///|
pub fn DdsParticipant::last_endpoint_error(
  self : DdsParticipant,
) -> @errors.RosError? {
  self.shared.with_core_locked(fn() { self.shared.last_endpoint_error })
}

///|
/// Take all buffered endpoint and participant errors, oldest first, and clear
/// the queue. An `entity_id` of 0 identifies a participant-level failure.
pub fn DdsParticipant::take_endpoint_errors(
  self : DdsParticipant,
) -> Array[EndpointErrorInfo] {
  self.shared.with_core_locked(fn() {
    let errors = self.shared.endpoint_errors
    self.shared.endpoint_errors = []
    errors
  })
}

///|
/// Take all buffered semantic runtime events, oldest first, and clear the
/// queue. The high-level transport API does not expose these events.
pub fn DdsParticipant::take_events(
  self : DdsParticipant,
) -> Array[@dds_core.Event] {
  self.shared.with_core_locked(fn() {
    let events = self.shared.events
    self.shared.events = []
    events
  })
}

///|
pub fn DdsParticipant::dropped_endpoint_error_count(
  self : DdsParticipant,
) -> UInt64 {
  self.shared.with_core_locked(fn() { self.shared.dropped_endpoint_errors })
}

///|
/// Return the total number of buffered events dropped because the event queue
/// reached its capacity.
pub fn DdsParticipant::dropped_event_count(self : DdsParticipant) -> UInt64 {
  self.shared.with_core_locked(fn() { self.shared.dropped_events })
}

///|
/// Return how many buffered events of `kind` were dropped because the event
/// queue reached its capacity. The counts of every kind add up to
/// `dropped_event_count`.
pub fn DdsParticipant::dropped_event_count_by_kind(
  self : DdsParticipant,
  kind : EventKind,
) -> UInt64 {
  self.shared.with_core_locked(fn() {
    for entry in self.shared.dropped_events_by_kind {
      if entry.0 == kind {
        return entry.1
      }
    }
    0UL
  })
}

///|
/// Wait until `predicate` accepts the RMW graph snapshot. The snapshot is
/// checked before waiting, and the wait is bounded by `timeout_ms`.
pub async fn DdsParticipant::wait_for_graph(
  self : DdsParticipant,
  predicate : (@rmw.Graph) -> Bool,
  timeout_ms~ : Int32 = 10000,
) -> Result[@rmw.Graph, @errors.RosError] {
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the graph wait timeout must be positive",
      ),
    )
  }
  let timeout_message = "the graph wait timed out after " +
    timeout_ms.to_string() +
    " ms"
  let deadline = @async.now() + timeout_ms.to_int64()
  while true {
    let version = self.change_version()
    let snapshot = self.graph()
    if predicate(snapshot) {
      return Ok(snapshot)
    }
    if self.is_closed() {
      return Err(
        @errors.RosError::invalid_state("the DDS runtime participant is closed"),
      )
    }
    match self.ensure_driver_ready() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    let remaining = deadline - @async.now()
    if remaining <= 0L {
      let snapshot = self.graph()
      if predicate(snapshot) {
        return Ok(snapshot)
      }
      return Err(@errors.RosError::timeout(timeout_message))
    }
    let wait_ms = if remaining > RUNTIME_MAX_TIMEOUT_MS {
      RUNTIME_MAX_TIMEOUT_MS.to_int()
    } else {
      remaining.to_int()
    }
    match
      @async.with_timeout_opt(wait_ms, async fn() {
        self.wait_for_change(version)
      }) {
      None => continue
      Some(_) => ()
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("the graph wait stopped unexpectedly"))
  }
}

///|
pub async fn DdsParticipant::wait_for_ros_graph(
  self : DdsParticipant,
  predicate : (@dds_core.RosDiscoveryGraph) -> Bool,
  timeout_ms~ : Int32 = 10000,
) -> Result[@dds_core.RosDiscoveryGraph, @errors.RosError] {
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS discovery graph wait timeout must be positive",
      ),
    )
  }
  let timeout_message = "the ROS discovery graph wait timed out after " +
    timeout_ms.to_string() +
    " ms"
  let deadline = @async.now() + timeout_ms.to_int64()
  while true {
    let version = self.change_version()
    let snapshot = self.ros_discovery_graph()
    if predicate(snapshot) {
      return Ok(snapshot)
    }
    if self.is_closed() {
      return Err(
        @errors.RosError::invalid_state("the DDS runtime participant is closed"),
      )
    }
    match self.ensure_driver_ready() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    let remaining = deadline - @async.now()
    if remaining <= 0L {
      let snapshot = self.ros_discovery_graph()
      if predicate(snapshot) {
        return Ok(snapshot)
      }
      return Err(@errors.RosError::timeout(timeout_message))
    }
    let wait_ms = if remaining > RUNTIME_MAX_TIMEOUT_MS {
      RUNTIME_MAX_TIMEOUT_MS.to_int()
    } else {
      remaining.to_int()
    }
    match
      @async.with_timeout_opt(wait_ms, async fn() {
        self.wait_for_change(version)
      }) {
      None => continue
      Some(_) => ()
    }
  } nobreak {
    Err(
      @errors.RosError::invalid_state(
        "the ROS discovery graph wait stopped unexpectedly",
      ),
    )
  }
}

///|
/// Create a local publisher. The returned handle performs synchronous core
/// updates; outgoing datagrams are sent by the driver.
pub fn DdsParticipant::create_publisher(
  self : DdsParticipant,
  options : @rmw.PublisherOptions,
) -> Result[PublisherHandle, @errors.RosError] {
  if self.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let shared = self.shared
  let created = shared.with_core_locked(fn() {
    let id = match shared.core.create_publisher(options, @async.now()) {
      Ok(value) => value
      Err(message) => {
        shared.drain_core_after_error()
        return Err(message)
      }
    }
    let gid = match shared.core.publisher_gid(id) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    shared.drain_core_locked()
    Ok((id, gid))
  })
  let (id, gid) = match created {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    participant: self,
    id,
    gid,
    topic_name: options.topic_name(),
    type_name: options.type_name(),
    type_hash: options.type_hash(),
    qos: options.qos(),
    closed: false,
  })
}

///|
/// Create a local subscription. The returned handle performs synchronous core
/// updates; incoming datagrams are processed by the driver.
pub fn DdsParticipant::create_subscription(
  self : DdsParticipant,
  options : @rmw.SubscriptionOptions,
) -> Result[SubscriptionHandle, @errors.RosError] {
  if self.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let shared = self.shared
  let created = shared.with_core_locked(fn() {
    let id = match shared.core.create_subscription(options, @async.now()) {
      Ok(value) => value
      Err(message) => {
        shared.drain_core_after_error()
        return Err(message)
      }
    }
    let gid = match shared.core.subscription_gid(id) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    shared.drain_core_locked()
    Ok((id, gid))
  })
  let (id, gid) = match created {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    participant: self,
    id,
    gid,
    topic_name: options.topic_name(),
    type_name: options.type_name(),
    type_hash: options.type_hash(),
    qos: options.qos(),
    closed: false,
  })
}

///|
pub fn DdsParticipant::create_client(
  self : DdsParticipant,
  options : @rmw.ServiceOptions,
) -> Result[ClientHandle, @errors.RosError] {
  if self.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let shared = self.shared
  let created = shared.with_core_locked(fn() {
    let id = match shared.core.create_client(options, @async.now()) {
      Ok(value) => value
      Err(message) => {
        shared.drain_core_after_error()
        return Err(message)
      }
    }
    let request_writer_gid = match shared.core.client_request_writer_gid(id) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let response_reader_gid = match shared.core.client_response_reader_gid(id) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    shared.drain_core_locked()
    Ok((id, request_writer_gid, response_reader_gid))
  })
  let (id, request_writer_gid, response_reader_gid) = match created {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    participant: self,
    id,
    request_writer_gid,
    response_reader_gid,
    service_name: options.service_name(),
    type_name: options.type_name(),
    request_type_hash: options.request_type_hash(),
    response_type_hash: options.response_type_hash(),
    qos: options.qos(),
    closed: false,
  })
}

///|
pub fn DdsParticipant::create_service(
  self : DdsParticipant,
  options : @rmw.ServiceOptions,
) -> Result[ServiceHandle, @errors.RosError] {
  if self.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let shared = self.shared
  let created = shared.with_core_locked(fn() {
    let id = match shared.core.create_service(options, @async.now()) {
      Ok(value) => value
      Err(message) => {
        shared.drain_core_after_error()
        return Err(message)
      }
    }
    let request_reader_gid = match shared.core.service_request_reader_gid(id) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let response_writer_gid = match
      shared.core.service_response_writer_gid(id) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    shared.drain_core_locked()
    Ok((id, request_reader_gid, response_writer_gid))
  })
  let (id, request_reader_gid, response_writer_gid) = match created {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    participant: self,
    id,
    request_reader_gid,
    response_writer_gid,
    service_name: options.service_name(),
    type_name: options.type_name(),
    request_type_hash: options.request_type_hash(),
    response_type_hash: options.response_type_hash(),
    qos: options.qos(),
    closed: false,
  })
}

///|
/// Must be called from inside a `with_core_locked` section.
fn RuntimeShared::allocate_internal_entity_id(
  self : RuntimeShared,
  kind : Byte,
) -> Result[@rtps_core.EntityId, @errors.RosError] {
  while self.next_internal_entity_key <= RUNTIME_INTERNAL_ENTITY_KEY_MAX {
    let value = self.next_internal_entity_key
    self.next_internal_entity_key += 1U
    let key = Bytes::from_array([
      (value >> 16).to_byte(),
      (value >> 8).to_byte(),
      value.to_byte(),
    ])
    let entity_id = match @rtps_core.EntityId::new(key, kind) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let mut used = false
    for endpoint in self.core.local_endpoints() {
      if endpoint.endpoint_guid().entity_id() == entity_id {
        used = true
        break
      }
    }
    if !used {
      return Ok(entity_id)
    }
  }
  Err(
    @errors.RosError::capacity_exceeded(
      "the DDS runtime exhausted its internal endpoint identifiers",
    ),
  )
}

///|
/// Create an internal publisher with explicit DDS topic and type names.
pub fn DdsParticipant::create_internal_publisher(
  self : DdsParticipant,
  dds_topic_name : String,
  dds_type_name : String,
  qos : @rmw.Qos,
  type_hash : String,
) -> Result[PublisherHandle, @errors.RosError] {
  if self.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let sedp_qos = match @dds_core.sedp_qos_from_rmw(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let shared = self.shared
  let created = shared.with_core_locked(fn() {
    let entity_id = match shared.allocate_internal_entity_id(0x03) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let id = match
      shared.core.create_internal_publisher(
        dds_topic_name,
        dds_type_name,
        sedp_qos,
        entity_id,
        @async.now(),
        type_hash~,
      ) {
      Ok(value) => value
      Err(message) => {
        shared.drain_core_after_error()
        return Err(message)
      }
    }
    let gid = match shared.core.publisher_gid(id) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    shared.drain_core_locked()
    Ok((id, gid))
  })
  let (id, gid) = match created {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    participant: self,
    id,
    gid,
    topic_name: dds_topic_name,
    type_name: dds_type_name,
    type_hash,
    qos,
    closed: false,
  })
}

///|
/// Create an internal subscription with explicit DDS topic and type names.
pub fn DdsParticipant::create_internal_subscription(
  self : DdsParticipant,
  dds_topic_name : String,
  dds_type_name : String,
  qos : @rmw.Qos,
  type_hash : String,
) -> Result[SubscriptionHandle, @errors.RosError] {
  if self.is_closed() {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  let sedp_qos = match @dds_core.sedp_qos_from_rmw(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let shared = self.shared
  let created = shared.with_core_locked(fn() {
    let entity_id = match shared.allocate_internal_entity_id(0x04) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let id = match
      shared.core.create_internal_subscription(
        dds_topic_name,
        dds_type_name,
        sedp_qos,
        entity_id,
        @async.now(),
        type_hash~,
      ) {
      Ok(value) => value
      Err(message) => {
        shared.drain_core_after_error()
        return Err(message)
      }
    }
    let gid = match shared.core.subscription_gid(id) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    shared.drain_core_locked()
    Ok((id, gid))
  })
  let (id, gid) = match created {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    participant: self,
    id,
    gid,
    topic_name: dds_topic_name,
    type_name: dds_type_name,
    type_hash,
    qos,
    closed: false,
  })
}

///|
/// Close the participant, send the core's dispose effects, release sockets,
/// and stop the driver. Closing is idempotent.
pub async fn DdsParticipant::close(
  self : DdsParticipant,
) -> Result[Unit, @errors.RosError] {
  self.shared.shutdown()
}
