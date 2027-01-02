///|
const BRIDGE_NODE_NAMESPACE : String = "/"

///|
const BRIDGE_NODE_NAME : String = "ros2-mbt-bridge"

///|
const BRIDGE_MAX_NOTICES_PER_ITERATION : Int32 = 64

///|
const BRIDGE_HANDSHAKE_POLL_SLEEP_MS : Int32 = 1

///|
const BRIDGE_CLOSE_POLL_SLEEP_MS : Int32 = 1

///|
/// Maximum time after the QUIC connection is established to receive the peer
/// MoQ SETUP, independent of the QUIC handshake timeout.
const BRIDGE_SETUP_TIMEOUT_MS : UInt64 = 10000UL

///|
/// Failure from the bridge's cancellable native MoQ client. The variants mirror
/// moq-mbt's `NativeClientError` while the driver drives the handshake and close
/// itself so cancellation can interrupt them.
priv enum CancellableMoqClientError {
  Connection(String)
  ConnectSetup(String)
  TransportClosed(Int32)
  UnsupportedAlpn(String)
  InvalidSetup(@session.SessionError)
  Start(@driver.SessionOperationError)
  DriverFailed(@driver.SessionDriverFailureReason)
  SessionEnded(@session.SessionEnd)
  PeerClosed(Int64)
  ConnectTimeout
  SetupTimeout
}

///|
fn transport_error_message(error : @native_transport.TransportError) -> String {
  match error {
    TransportError(message) => message
    ConnectionClosed => "connection closed"
    ServerClosed => "server closed"
    SendQueueFull => "send queue full"
    SendTooLarge(length, limit) => "send too large (\{length} > \{limit})"
    StreamLimitReached => "stream limit reached"
    DatagramSendUnavailable => "datagram send unavailable"
    DatagramTooLarge(length, limit) =>
      "datagram too large (\{length} > \{limit})"
    DatagramSendQueueFull => "datagram send queue full"
    DatagramSendAllocationFailed => "datagram send allocation failed"
    DatagramSendFailed(status) => "datagram send failed (status \{status})"
  }
}

///|
fn transport_failure_message(failure : @session.TransportFailure) -> String {
  match failure {
    Closed => "closed"
    Unavailable => "unavailable"
    QueueOverflow => "queue overflow"
    Internal => "internal error"
    Backend(code) => "backend status \{code}"
    @session.TransportFailure::.. => "transport failure"
  }
}

///|
fn session_end_message(end : @session.SessionEnd) -> String {
  match end {
    Local(code, _reason) => "local close (code \{code})"
    Peer(code) => "peer close (code \{code})"
    Transport(failure) =>
      "transport failure: " + transport_failure_message(failure)
    @session.SessionEnd::.. => "unknown session end"
  }
}

///|
fn driver_failure_message(
  reason : @driver.SessionDriverFailureReason,
) -> String {
  match reason {
    SessionError(error) => "session error: " + error.message()
    Transport(failure) =>
      "transport failure: " + transport_failure_message(failure)
    PendingOverflow => "pending queue overflow"
    @driver.SessionDriverFailureReason::.. => "unknown driver failure"
  }
}

///|
fn CancellableMoqClientError::message(
  self : CancellableMoqClientError,
) -> String {
  match self {
    Connection(message) => "QUIC connection failed: " + message
    ConnectSetup(message) => "QUIC connection setup failed: " + message
    TransportClosed(status) => "QUIC transport failed (status \{status})"
    UnsupportedAlpn(alpn) =>
      "transport negotiated an unsupported MoQ ALPN: " + alpn
    InvalidSetup(error) => "invalid client setup: " + error.message()
    Start(error) => "could not start the session: " + error.message()
    DriverFailed(reason) =>
      "session driver failed: " + driver_failure_message(reason)
    SessionEnded(end) => "session ended: " + session_end_message(end)
    PeerClosed(code) => "connection closed by the peer (code \{code})"
    ConnectTimeout => "timed out connecting to the QUIC relay"
    SetupTimeout => "timed out waiting for the MoQ SETUP handshake"
  }
}

///|
fn session_operation_error_is_terminal(
  error : @driver.SessionOperationError,
) -> Bool {
  match error {
    Session(inner) =>
      @bridge_core.MoqFailure::from_session_error(inner).disposition()
      is SessionFatal
    Driver(reason) => driver_failure_is_terminal(reason)
  }
}

///|
fn driver_failure_is_terminal(
  reason : @driver.SessionDriverFailureReason,
) -> Bool {
  match reason {
    SessionError(error) =>
      @bridge_core.MoqFailure::from_session_error(error).disposition()
      is SessionFatal
    PendingOverflow => true
    Transport(Backend(code)) =>
      @bridge_core.transport_status_is_permanent(code.to_int())
    Transport(_) => false
    @driver.SessionDriverFailureReason::.. => true
  }
}

///|
fn client_error_is_terminal(error : CancellableMoqClientError) -> Bool {
  match error {
    ConnectSetup(_) => true
    InvalidSetup(_) => true
    UnsupportedAlpn(_) => true
    DriverFailed(reason) => driver_failure_is_terminal(reason)
    Connection(_) => false
    TransportClosed(status) =>
      @bridge_core.transport_status_is_permanent(status)
    Start(error) => session_operation_error_is_terminal(error)
    SessionEnded(end) => @bridge_core.session_end_is_terminal(end)
    PeerClosed(_) => true
    ConnectTimeout | SetupTimeout => false
  }
}

///|
fn client_error_to_ros(
  error : CancellableMoqClientError,
  host : String,
  port : Int32,
) -> @errors.RosError {
  let message = "could not connect to the MoQ relay at " +
    host +
    ":" +
    port.to_string() +
    ": " +
    error.message()
  match error {
    InvalidSetup(_) => @errors.RosError::protocol(message)
    UnsupportedAlpn(_) => @errors.RosError::unsupported(message)
    _ => @errors.RosError::io(message)
  }
}

///|
fn[C : @native_transport.NativeConnectionOps] connection_abandon_close(
  connection : C,
) -> Unit {
  @native_transport.ConnectionOps::close_connection(connection, 0)
  ignore(
    @native_transport.ConnectionOps::poll_close_connection(
      connection,
      @native_transport.monotonic_now_ms(),
      0UL,
    ),
  )
  ignore(
    @native_transport.ConnectionOps::poll_close_connection(
      connection,
      @native_transport.monotonic_now_ms(),
      0UL,
    ),
  )
}

///|
priv struct CancellableMoqClient[C] {
  connection : C
  pump : @native_transport.QuicSessionPump[C]
  mut notices : Array[@session.SessionNotice]
  mut opened : Array[(@session.StreamPurpose, @session.StreamId)]
  clock : () -> UInt64
  mut close_code : Int64?
  mut session_end : @session.SessionEnd?
}

///|
fn[C] CancellableMoqClient::record_notice(
  self : CancellableMoqClient[C],
  notice : @session.SessionNotice,
) -> Unit {
  match notice {
    Lifecycle(SessionEndedNotice(end)) => self.session_end = Some(end)
    _ => ()
  }
  self.notices.push(notice)
}

///|
fn[C : @native_transport.ConnectionOps] CancellableMoqClient::drain(
  self : CancellableMoqClient[C],
) -> Unit {
  for notice in self.pump.take_notices() {
    self.record_notice(notice)
  }
  for entry in self.pump.take_opened_streams() {
    self.opened.push(entry)
  }
}

///|
fn[C : @native_transport.ConnectionOps] CancellableMoqClient::operations(
  self : CancellableMoqClient[C],
) -> @driver.SessionOperations {
  self.pump.operations()
}

///|
fn[C] CancellableMoqClient::next_deadline_ms(
  self : CancellableMoqClient[C],
) -> UInt64? {
  self.pump.next_deadline_ms()
}

///|
fn[C : @native_transport.ConnectionOps] CancellableMoqClient::tick(
  self : CancellableMoqClient[C],
) -> Unit {
  self.pump.tick()
  self.drain()
}

///|
fn[C : @native_transport.ConnectionOps] CancellableMoqClient::take_opened_streams(
  self : CancellableMoqClient[C],
) -> Array[(@session.StreamPurpose, @session.StreamId)] {
  self.drain()
  let opened = self.opened
  self.opened = []
  opened
}

///|
priv enum BridgePumpOutcome {
  BridgeProgressed
  BridgeTimedOut
  BridgeStillInputBackpressured
}

///|
fn[C] CancellableMoqClient::driver_error(
  self : CancellableMoqClient[C],
) -> CancellableMoqClientError {
  match self.pump.failure() {
    Some(reason) => DriverFailed(reason)
    None => Connection("driver failed")
  }
}

///|
fn[C : @native_transport.NativeConnectionOps] CancellableMoqClient::deliver_event(
  self : CancellableMoqClient[C],
  event : @native_transport.Event,
) -> Result[Unit, CancellableMoqClientError] {
  let result = self.pump.handle_transport_event(event)
  self.drain()
  match result {
    DriverFailed => Err(self.driver_error())
    Backpressure => {
      let mut progress = true
      while progress && self.pump.input_backpressured() {
        progress = false
        let notices = self.pump.take_notices()
        if !notices.is_empty() {
          progress = true
        }
        for notice in notices {
          self.record_notice(notice)
        }
        let opened = self.pump.take_opened_streams()
        if !opened.is_empty() {
          progress = true
        }
        for entry in opened {
          self.opened.push(entry)
        }
        self.pump.pump()
      }
      self.drain()
      if self.pump.failed() {
        Err(self.driver_error())
      } else {
        Ok(())
      }
    }
    Accepted | Closed => Ok(())
    @driver.DriverReceiveResult::.. =>
      Err(Connection("unexpected driver receive result"))
  }
}

///|
fn[C : @native_transport.NativeConnectionOps] CancellableMoqClient::pump_once(
  self : CancellableMoqClient[C],
  timeout_ms : Int32,
) -> Result[BridgePumpOutcome, CancellableMoqClientError] {
  if self.pump.input_backpressured() {
    self.pump.pump()
    self.drain()
    if self.pump.failed() {
      return Err(self.driver_error())
    }
    if !self.notices.is_empty() || !self.opened.is_empty() {
      return Ok(BridgeProgressed)
    }
    if self.pump.input_backpressured() {
      return Ok(BridgeStillInputBackpressured)
    }
  }
  let event = self.connection.next_event(timeout_ms) catch {
    error => return Err(Connection(transport_error_message(error)))
  }
  match event {
    Timeout => Ok(BridgeTimedOut)
    PeerClosed(code) => {
      self.close_code = Some(code)
      match self.deliver_event(event) {
        Ok(_) => Ok(BridgeProgressed)
        Err(error) => Err(error)
      }
    }
    LocalClosed(code) => {
      self.close_code = Some(code)
      match self.deliver_event(event) {
        Ok(_) => Ok(BridgeProgressed)
        Err(error) => Err(error)
      }
    }
    _ =>
      match self.deliver_event(event) {
        Ok(_) => Ok(BridgeProgressed)
        Err(error) => Err(error)
      }
  }
}

///|
fn[C : @native_transport.NativeConnectionOps] CancellableMoqClient::next_notice(
  self : CancellableMoqClient[C],
  timeout_ms~ : Int32,
) -> Result[
  @native_transport.NativeClientWait[@session.SessionNotice],
  CancellableMoqClientError,
] {
  let deadline : UInt64? = if timeout_ms < 0 {
    None
  } else {
    Some((self.clock)() + timeout_ms.to_uint64())
  }
  while true {
    self.drain()
    if !self.notices.is_empty() {
      let value = self.notices.remove(0)
      return Ok(Value(value))
    }
    if self.pump.failed() {
      return Err(self.driver_error())
    }
    if self.pump.is_closed() {
      return Ok(Ended)
    }
    let wait : Int32 = match deadline {
      None => -1
      Some(end) => {
        let now = (self.clock)()
        if now >= end {
          0
        } else {
          let remaining = end - now
          if remaining > 2147483647UL {
            2147483647
          } else {
            remaining.to_int()
          }
        }
      }
    }
    match self.pump_once(wait) {
      Ok(BridgeProgressed) => ()
      Ok(BridgeTimedOut | BridgeStillInputBackpressured) => return Ok(Timeout)
      Err(error) => return Err(error)
    }
  } nobreak {
    Err(Connection("native client polling loop exited"))
  }
}

///|
priv enum HandshakeWaitDecision {
  HandshakeWait
  HandshakeTimedOut
}

///|
/// Decide whether a handshake loop should keep waiting after a poll that made
/// no progress. Already-ready progress is always processed before the deadline
/// is consulted.
fn bridge_handshake_wait_decision(
  now_ms : UInt64,
  deadline_ms : UInt64,
  made_progress : Bool,
) -> HandshakeWaitDecision {
  if made_progress || now_ms < deadline_ms {
    HandshakeWait
  } else {
    HandshakeTimedOut
  }
}

///|
async fn CancellableMoqClient::connect_cancellable(
  host : String,
  port : Int32,
  setup : @protocol.Setup,
  trust~ : @native_transport.Trust,
) -> Result[
  CancellableMoqClient[@native_transport.Connection],
  CancellableMoqClientError,
] {
  let transport_config = @native_transport.TransportConfig::default()
  let connection = @native_transport.Connection::connect_with_trust(
    host,
    port,
    trust~,
    config=transport_config,
  ) catch {
    error => return Err(ConnectSetup(transport_error_message(error)))
  }
  CancellableMoqClient::from_connection(
    connection,
    setup,
    connect_timeout_ms=transport_config.handshake_timeout_ms.to_uint64(),
    setup_timeout_ms=BRIDGE_SETUP_TIMEOUT_MS,
    clock=fn() { @native_transport.monotonic_now_ms() },
  )
}

///|
/// Drive the QUIC connection handshake and MoQ SETUP exchange over any
/// NativeConnectionOps connection. The connect deadline uses connect_timeout_ms;
/// the MoQ SETUP deadline uses setup_timeout_ms and starts once the QUIC
/// connection is established. Polling is non-blocking so the cooperative
/// scheduler can run other tasks and cancellation is observed.
async fn[C : @native_transport.NativeConnectionOps] CancellableMoqClient::from_connection(
  connection : C,
  setup : @protocol.Setup,
  connect_timeout_ms~ : UInt64,
  setup_timeout_ms~ : UInt64,
  clock~ : () -> UInt64,
) -> Result[CancellableMoqClient[C], CancellableMoqClientError] {
  let mut handoff = false
  defer (if !handoff { connection_abandon_close(connection) })
  let connect_deadline = clock() + connect_timeout_ms
  let mut connected = false
  while !connected {
    let event = connection.next_event(0) catch {
      error => return Err(Connection(transport_error_message(error)))
    }
    let made_progress = match event {
      Timeout => false
      _ => true
    }
    // A ready event is progress and is processed before the deadline is
    // consulted, but the deadline is enforced after processing it so a
    // continuous stream of non-Connected events cannot extend the handshake.
    match
      bridge_handshake_wait_decision(clock(), connect_deadline, made_progress) {
      HandshakeTimedOut => return Err(ConnectTimeout)
      HandshakeWait => ()
    }
    match event {
      Connected => connected = true
      Timeout => @async.sleep(BRIDGE_HANDSHAKE_POLL_SLEEP_MS)
      PeerClosed(code) => return Err(PeerClosed(code))
      TransportClosed(status) => return Err(TransportClosed(status))
      AllocationFailed => return Err(Connection("transport allocation failed"))
      _ => if clock() >= connect_deadline { return Err(ConnectTimeout) }
    }
  }
  let negotiated_version = connection.negotiated_version() catch {
    error => return Err(Connection(transport_error_message(error)))
  }
  let version = match negotiated_version {
    Some(value) => value
    None => {
      let negotiated = connection.negotiated_alpn() catch {
        error => return Err(Connection(transport_error_message(error)))
      }
      return match negotiated {
        Some(alpn) => Err(UnsupportedAlpn(@utf8.decode_lossy(alpn)))
        None => Err(Connection("transport did not report a negotiated ALPN"))
      }
    }
  }
  let session = match
    @session.Session::new(
      Client,
      version,
      setup,
      config=@session.SessionConfig::default(),
    ) {
    Ok(value) => value
    Err(error) => return Err(InvalidSetup(error))
  }
  let pump = @native_transport.QuicSessionPump::new(
    connection,
    session,
    driver_config=@driver.SessionDriverConfig::default(),
    clock~,
  )
  let capability = connection.datagram_send_capability() catch {
    error => return Err(Connection(transport_error_message(error)))
  }
  let capability_event = @native_transport.DatagramSendCapability::{
    enabled: capability.enabled,
    max_length: capability.max_length,
  }
  ignore(
    pump.handle_transport_event(DatagramSendCapabilityChanged(capability_event)),
  )
  let operations = pump.operations()
  match operations.start() {
    Ok(_) => ()
    Err(error) => return Err(Start(error))
  }
  let client = CancellableMoqClient::{
    connection,
    pump,
    notices: [],
    opened: [],
    clock,
    close_code: None,
    session_end: None,
  }
  client.drain()
  let early : Array[@session.SessionNotice] = []
  let setup_deadline = clock() + setup_timeout_ms
  let mut handshake_complete = false
  while !handshake_complete {
    match client.next_notice(timeout_ms=0) {
      Ok(Value(notice)) => {
        match bridge_handshake_wait_decision(clock(), setup_deadline, true) {
          HandshakeTimedOut => return Err(SetupTimeout)
          HandshakeWait => ()
        }
        match notice {
          Control(HandshakeCompleteNotice(_)) => handshake_complete = true
          Lifecycle(SessionEndedNotice(end)) => return Err(SessionEnded(end))
          _ => {
            early.push(notice)
            if clock() >= setup_deadline {
              return Err(SetupTimeout)
            }
          }
        }
      }
      Ok(Timeout) =>
        match bridge_handshake_wait_decision(clock(), setup_deadline, false) {
          HandshakeTimedOut => return Err(SetupTimeout)
          HandshakeWait => @async.sleep(BRIDGE_HANDSHAKE_POLL_SLEEP_MS)
        }
      Ok(Ended) => {
        let code = match client.close_code {
          Some(value) => value
          None => 0L
        }
        return Err(PeerClosed(code))
      }
      Ok(@native_transport.NativeClientWait::..) =>
        match bridge_handshake_wait_decision(clock(), setup_deadline, false) {
          HandshakeTimedOut => return Err(SetupTimeout)
          HandshakeWait => @async.sleep(BRIDGE_HANDSHAKE_POLL_SLEEP_MS)
        }
      Err(error) => return Err(error)
    }
  }
  let remaining_notices = client.notices
  client.notices = []
  for notice in early {
    client.notices.push(notice)
  }
  for notice in remaining_notices {
    client.notices.push(notice)
  }
  handoff = true
  Ok(client)
}

///|
/// Graceful-shutdown grace period for a bounded close: half of the remaining
/// shared budget so a stalled shutdown (bounded by twice the grace period in
/// `poll_close`) still fits before the deadline. Returns zero when the
/// deadline has already passed and only the forced fallback remains. A 1 ms
/// remaining budget yields the minimum nonzero grace of 1 ms.
fn bridge_close_grace_timeout_ms(remaining_ms : Int64) -> UInt64 {
  if remaining_ms <= 0L {
    0UL
  } else {
    let half = remaining_ms / 2L
    if half < 1L {
      1UL
    } else {
      half.reinterpret_as_uint64()
    }
  }
}

///|
/// Close the connection without blocking the scheduler. Polls with a nonzero
/// graceful timeout derived from the remaining budget and sleeps between
/// polls until the connection is released or `deadline_ms` passes. Only after
/// the deadline is a zero-timeout forced shutdown and abandon attempted, which
/// `poll_close` completes in at most two polls.
async fn[C : @native_transport.NativeConnectionOps] CancellableMoqClient::close_bounded(
  self : CancellableMoqClient[C],
  deadline_ms : Int64,
) -> Unit {
  self.pump.begin_close(error_code=0)
  let grace_ms = bridge_close_grace_timeout_ms(deadline_ms - @async.now())
  if grace_ms > 0UL {
    let mut released = self.pump.poll_close(
      @native_transport.monotonic_now_ms(),
      grace_ms,
    )
    while !released && !bridge_shutdown_expired(@async.now(), deadline_ms) {
      @async.sleep(BRIDGE_CLOSE_POLL_SLEEP_MS)
      released = self.pump.poll_close(
        @native_transport.monotonic_now_ms(),
        grace_ms,
      )
    }
    if released {
      return
    }
  }
  let mut attempts = 0
  while attempts < 2 {
    if self.pump.poll_close(@native_transport.monotonic_now_ms(), 0UL) {
      break
    }
    attempts += 1
  }
}

///|
priv enum SessionFailure {
  Terminal(@errors.RosError)
  Retryable(@errors.RosError)
}

///|
fn bridge_setup(config : BridgeConfig) -> @protocol.Setup {
  let authority = if config.relay_host.contains(":") {
    "[\{config.relay_host}]:\{config.relay_port}"
  } else {
    "\{config.relay_host}:\{config.relay_port}"
  }
  {
    options: [
      {
        kind: @protocol.setup_option_path,
        value: Data(@utf8.encode(config.path)),
      },
      {
        kind: @protocol.setup_option_authority,
        value: Data(@utf8.encode(authority)),
      },
      {
        kind: @protocol.setup_option_moqt_implementation,
        value: Data(@protocol.implementation_name_bytes("ros2-mbt-bridge")),
      },
    ],
  }
}

///|
fn moq_failure(
  error : @driver.SessionOperationError,
) -> @bridge_core.MoqFailure {
  match error {
    Session(inner) => @bridge_core.MoqFailure::from_session_error(inner)
    Driver(SessionError(inner)) =>
      @bridge_core.MoqFailure::from_session_error(inner)
    Driver(_) => { class: Other, message: error.message(), }
  }
}

///|
fn[T] moq_result(
  result : Result[T, @driver.SessionOperationError],
) -> @bridge_core.MoqResult[T] {
  match result {
    Ok(value) => Completed(value)
    Err(error) => Failed(moq_failure(error))
  }
}

///|
fn qos_from_sedp(profile : @rtps.SedpQos) -> @rmw.Qos {
  let reliability : @rmw.Reliability = if profile.reliability() ==
    @rtps.RELIABILITY_RELIABLE {
    Reliable
  } else {
    BestEffort
  }
  let durability : @rmw.Durability = if profile.durability() ==
    @rtps.DURABILITY_TRANSIENT_LOCAL {
    TransientLocal
  } else {
    Volatile
  }
  let history : @rmw.History = if profile.history() == @rtps.HISTORY_KEEP_ALL {
    KeepAll
  } else {
    KeepLast
  }
  let depth = if profile.depth() > 0 { profile.depth() } else { 10 }
  @rmw.Qos::new(reliability, durability, history, depth)
}

///|
fn endpoint_info(
  endpoint : @rtps.SedpEndpointData,
) -> @bridge_core.DdsEndpointInfo {
  let qos = match endpoint.qos() {
    Ok(profile) => Ok(qos_from_sedp(profile))
    Err(error) => Err(error)
  }
  let type_hash = match endpoint.type_hash() {
    Ok(Some(value)) => Ok(value)
    Ok(None) => Ok("")
    Err(error) => Err(error)
  }
  {
    topic_name: endpoint.topic_name(),
    type_name: endpoint.type_name(),
    type_hash,
    qos,
  }
}

///|
fn capture_graph_snapshot(
  participant : @runtime.DdsParticipant,
) -> @bridge_core.DdsGraphSnapshot {
  let graph = participant.ros_discovery_graph()
  let publications : Array[@bridge_core.DdsEndpointInfo] = []
  for publication in graph.publications() {
    publications.push(endpoint_info(publication))
  }
  let subscriptions : Array[@bridge_core.DdsEndpointInfo] = []
  for subscription in graph.subscriptions() {
    subscriptions.push(endpoint_info(subscription))
  }
  { publications, subscriptions, }
}

///|
priv struct DriverHandles {
  subscriptions : Map[Int32, @runtime.SubscriptionHandle]
  publishers : Map[Int32, @runtime.PublisherHandle]
  writers : Map[UInt64, @driver.SessionObjectGroupWriter]
  mut deferred : Array[@bridge_core.BridgeCommand]
}

///|
fn DriverHandles::new() -> DriverHandles {
  let subscriptions : Map[Int32, @runtime.SubscriptionHandle] = Map([])
  let publishers : Map[Int32, @runtime.PublisherHandle] = Map([])
  let writers : Map[UInt64, @driver.SessionObjectGroupWriter] = Map([])
  let deferred : Array[@bridge_core.BridgeCommand] = []
  { subscriptions, publishers, writers, deferred, }
}

///|
fn DriverHandles::defer_command(
  self : DriverHandles,
  command : @bridge_core.BridgeCommand,
) -> Unit {
  self.deferred.push(command)
}

///|
fn DriverHandles::clear_deferred(self : DriverHandles) -> Unit {
  self.deferred.clear()
}

///|
fn DriverHandles::pop_deferred(
  self : DriverHandles,
) -> @bridge_core.BridgeCommand? {
  if self.deferred.is_empty() {
    return None
  }
  Some(self.deferred.remove(0))
}

///|
fn command_id_of(command : @bridge_core.BridgeCommand) -> UInt64? {
  match command {
    CreateSubscription(id, _, _) => Some(id)
    PollSubscription(id, _, _) => Some(id)
    PublishToRos(id, _, _) => Some(id)
    AllocateTrackAlias(id, _) => Some(id)
    PublishTrack(id, _, _, _) => Some(id)
    SubscribeTrack(id, _, _, _) => Some(id)
    SubscribeTracks(id, _) => Some(id)
    CancelRequest(id, _) => Some(id)
    AcceptPublication(id, _) => Some(id)
    RejectPublication(id, _, _) => Some(id)
    AcceptSubscriptionUpdate(id, _, _) => Some(id)
    OpenObjectGroup(id, _, _, _) => Some(id)
    SendObject(id, _, _, _) => Some(id)
    CreatePublisher(id, _, _) => Some(id)
    _ => None
  }
}

///|
fn DriverHandles::abandon_deferred(
  self : DriverHandles,
  command_id : UInt64,
) -> Unit {
  let remaining : Array[@bridge_core.BridgeCommand] = []
  for command in self.deferred {
    let abandoned = match command_id_of(command) {
      Some(id) => id == command_id
      None => false
    }
    if !abandoned {
      remaining.push(command)
    }
  }
  self.deferred = remaining
}

///|
fn DriverHandles::close_all(self : DriverHandles) -> Unit {
  self.close_writers()
  for (_, subscription) in self.subscriptions.to_array() {
    ignore(subscription.close())
  }
  self.subscriptions.clear()
  for (_, publisher) in self.publishers.to_array() {
    ignore(publisher.close())
  }
  self.publishers.clear()
}

///|
fn DriverHandles::close_writers(self : DriverHandles) -> Unit {
  for (_, writer) in self.writers.to_array() {
    ignore(writer.abort(@protocol.stream_reset_cancelled))
  }
  self.writers.clear()
}

///|
fn require_operations(
  operations : @driver.SessionOperations?,
) -> Result[@driver.SessionOperations, SessionFailure] {
  match operations {
    Some(value) => Ok(value)
    None =>
      Err(
        Terminal(
          @errors.RosError::invalid_state("the MoQ session is not connected"),
        ),
      )
  }
}

///|
fn failure_command_result(
  error : @errors.RosError,
  retryable : Bool,
  stop_on_fail : Bool,
) -> Result[Array[@bridge_core.BridgeCommand], SessionFailure] {
  if !stop_on_fail {
    return Ok([])
  }
  if retryable {
    Err(Retryable(error))
  } else {
    Err(Terminal(error))
  }
}

///|
priv enum MoqCommandAction {
  NotMoqCommand
  Execute
  Skip
  Defer
}

///|
fn moq_operations_blocked(operations : @driver.SessionOperations?) -> Bool {
  match operations {
    Some(ops) => ops.backpressured() || ops.failed()
    None => false
  }
}

///|
fn moq_command_action(
  command : @bridge_core.BridgeCommand,
  blocked : Bool,
) -> MoqCommandAction {
  match command {
    AllocateTrackAlias(_, _)
    | SubscribeTrack(_, _, _, _)
    | SubscribeTracks(_, _)
    | OpenObjectGroup(_, _, _, _) => if blocked { Skip } else { Execute }
    PublishTrack(_, _, _, _)
    | CancelRequest(_, _)
    | AcceptPublication(_, _)
    | RejectPublication(_, _, _)
    | AcceptSubscriptionUpdate(_, _, _)
    | SendObject(_, _, _, _)
    | AbortInFlightObject(_, _)
    | AbortUnusedObjectStream(_, _)
    | ReleaseObjectWriter(_) => if blocked { Defer } else { Execute }
    _ => NotMoqCommand
  }
}

///|
fn execute_command(
  core : @bridge_core.BridgeCore,
  participant : @runtime.DdsParticipant,
  operations : @driver.SessionOperations?,
  handles : DriverHandles,
  command : @bridge_core.BridgeCommand,
  stop_on_fail : Bool,
) -> Result[Array[@bridge_core.BridgeCommand], SessionFailure] {
  match moq_command_action(command, moq_operations_blocked(operations)) {
    Defer => {
      handles.defer_command(command)
      return Ok([])
    }
    Skip =>
      match command {
        AllocateTrackAlias(command_id, _) => {
          let result : @bridge_core.MoqResult[@session.TrackAlias] = Skipped
          return Ok(
            core.handle(TrackAliasResult(@async.now(), command_id, result)),
          )
        }
        SubscribeTrack(command_id, _, _, _) => {
          let result : @bridge_core.MoqResult[@session.RequestId] = Skipped
          return Ok(
            core.handle(SubscribeTrackResult(@async.now(), command_id, result)),
          )
        }
        SubscribeTracks(command_id, _) => {
          let result : @bridge_core.MoqResult[@session.RequestId] = Skipped
          return Ok(
            core.handle(SubscribeTracksResult(@async.now(), command_id, result)),
          )
        }
        OpenObjectGroup(command_id, _, _, _) => {
          let result : @bridge_core.MoqResult[@session.ObjectStreamToken] = Skipped
          return Ok(
            core.handle(ObjectGroupOpened(@async.now(), command_id, result)),
          )
        }
        _ => ()
      }
    NotMoqCommand | Execute => ()
  }
  match command {
    AbandonCommand(command_id) => {
      handles.abandon_deferred(command_id)
      Ok([])
    }
    Log(message) => {
      eprintln(message)
      Ok([])
    }
    Fail(error) => {
      if !stop_on_fail {
        eprintln(
          "bridge: terminal failure during shutdown drain: " + error.to_string(),
        )
      }
      failure_command_result(error, false, stop_on_fail)
    }
    FailSession(error) => {
      if !stop_on_fail {
        eprintln(
          "bridge: retryable session failure during shutdown drain: " +
          error.to_string(),
        )
      }
      failure_command_result(error, true, stop_on_fail)
    }
    CreateSubscription(command_id, slot, options) => {
      match handles.subscriptions.get(slot) {
        Some(previous) => {
          ignore(previous.close())
          handles.subscriptions.remove(slot)
        }
        None => ()
      }
      let result = match participant.create_subscription(options) {
        Ok(handle) => {
          handles.subscriptions.set(slot, handle)
          Ok(())
        }
        Err(error) => Err(error)
      }
      Ok(core.handle(DdsSubscriptionResult(@async.now(), command_id, result)))
    }
    CloseSubscription(slot) => {
      match handles.subscriptions.get(slot) {
        Some(handle) => {
          ignore(handle.close())
          handles.subscriptions.remove(slot)
        }
        None => ()
      }
      Ok([])
    }
    CreatePublisher(command_id, slot, options) => {
      match handles.publishers.get(slot) {
        Some(previous) => {
          ignore(previous.close())
          handles.publishers.remove(slot)
        }
        None => ()
      }
      let result = match participant.create_publisher(options) {
        Ok(handle) => {
          handles.publishers.set(slot, handle)
          Ok(())
        }
        Err(error) => Err(error)
      }
      Ok(core.handle(DdsPublisherResult(@async.now(), command_id, result)))
    }
    ClosePublisher(slot) => {
      match handles.publishers.get(slot) {
        Some(handle) => {
          ignore(handle.close())
          handles.publishers.remove(slot)
        }
        None => ()
      }
      Ok([])
    }
    PollSubscription(command_id, slot, max_samples) => {
      let payloads : Array[Bytes] = []
      let mut failure : @errors.RosError? = None
      match handles.subscriptions.get(slot) {
        Some(subscription) => {
          let mut drained = 0
          while drained < max_samples {
            match subscription.try_take() {
              Ok(Some(value)) => {
                payloads.push(value)
                drained += 1
              }
              Ok(None) => break
              Err(error) => {
                failure = Some(error)
                break
              }
            }
          }
        }
        None => ()
      }
      let result : Result[Array[Bytes], @errors.RosError] = match failure {
        Some(error) => Err(error)
        None => Ok(payloads)
      }
      Ok(core.handle(SubscriptionPolled(command_id, result)))
    }
    PublishToRos(command_id, slot, payloads) => {
      let mut sent = 0
      let mut error : String? = None
      match handles.publishers.get(slot) {
        Some(publisher) =>
          for payload in payloads {
            match publisher.publish(payload.exact_view()) {
              Ok(_) => sent += 1
              Err(failure) => {
                error = Some(failure.to_string())
                break
              }
            }
          }
        None => error = Some("the ROS publisher is not available")
      }
      Ok(core.handle(MoqToRosPublished(@async.now(), command_id, sent, error)))
    }
    AllocateTrackAlias(command_id, _slot) => {
      let ops = match require_operations(operations) {
        Ok(value) => value
        Err(error) => return Err(error)
      }
      let result = moq_result(ops.allocate_track_alias())
      Ok(core.handle(TrackAliasResult(@async.now(), command_id, result)))
    }
    PublishTrack(command_id, _slot, track, track_alias) => {
      let ops = match require_operations(operations) {
        Ok(value) => value
        Err(error) => return Err(error)
      }
      let result = moq_result(ops.publish_track(track, track_alias))
      Ok(core.handle(PublishTrackResult(@async.now(), command_id, result)))
    }
    SubscribeTrack(command_id, _slot, track, parameters) => {
      let ops = match require_operations(operations) {
        Ok(value) => value
        Err(error) => return Err(error)
      }
      let result = moq_result(ops.subscribe_track(track, parameters~))
      Ok(core.handle(SubscribeTrackResult(@async.now(), command_id, result)))
    }
    SubscribeTracks(command_id, track_namespace) => {
      let ops = match require_operations(operations) {
        Ok(value) => value
        Err(error) => return Err(error)
      }
      let result : @bridge_core.MoqResult[@session.RequestId] = match
        ops.subscribe_tracks(track_namespace) {
        Ok(request_id) => Completed(request_id)
        Err(error) => Failed(moq_failure(error))
      }
      Ok(core.handle(SubscribeTracksResult(@async.now(), command_id, result)))
    }
    CancelRequest(command_id, request_id) => {
      let ops = match require_operations(operations) {
        Ok(value) => value
        Err(error) => return Err(error)
      }
      let result = moq_result(ops.cancel_request(request_id))
      Ok(core.handle(RequestCancelResult(command_id, result)))
    }
    AcceptPublication(command_id, request) => {
      let ops = match require_operations(operations) {
        Ok(value) => value
        Err(error) => return Err(error)
      }
      let result = moq_result(ops.accept_publication(request))
      Ok(core.handle(PublicationAcceptResult(command_id, result)))
    }
    RejectPublication(command_id, request, error_message) => {
      let ops = match require_operations(operations) {
        Ok(value) => value
        Err(error) => return Err(error)
      }
      let result = moq_result(ops.reject_publication(request, error_message))
      Ok(core.handle(PublicationRejectResult(command_id, result)))
    }
    AcceptSubscriptionUpdate(command_id, update, response) => {
      let ops = match require_operations(operations) {
        Ok(value) => value
        Err(error) => return Err(error)
      }
      let result = moq_result(ops.accept_subscription_update(update, response))
      Ok(core.handle(SubscriptionUpdateAcceptResult(command_id, result)))
    }
    OpenObjectGroup(command_id, _slot, stream, payload) => {
      let ops = match require_operations(operations) {
        Ok(value) => value
        Err(error) => return Err(error)
      }
      let result : @bridge_core.MoqResult[@session.ObjectStreamToken] = match
        ops.open_next_object_group(stream, end_of_group=true) {
        Ok(writer) => {
          let token = writer.token()
          handles.writers.set(token.to_uint64(), writer)
          Completed(token)
        }
        Err(error) => Failed(moq_failure(error))
      }
      ignore(payload)
      Ok(core.handle(ObjectGroupOpened(@async.now(), command_id, result)))
    }
    SendObject(command_id, token, _stream, payload) => {
      let outcome : @bridge_core.MoqObjectSendOutcome = match
        handles.writers.get(token.to_uint64()) {
        Some(writer) =>
          match writer.send(payload) {
            Ok(_) =>
              match writer.finish() {
                Ok(_) => Sent
                Err(error) =>
                  FinishFailed(moq_failure(error).class, error.message())
              }
            Err(error) => SendFailed(moq_failure(error).class, error.message())
          }
        None => SendFailed(Other, "the MoQ Object writer is not available")
      }
      Ok(core.handle(ObjectSendResult(@async.now(), command_id, outcome)))
    }
    AbortInFlightObject(token, reset_code) => {
      match handles.writers.get(token.to_uint64()) {
        Some(writer) => {
          ignore(writer.abort(reset_code))
          handles.writers.remove(token.to_uint64())
        }
        None => ()
      }
      Ok([])
    }
    AbortUnusedObjectStream(stream, reset_code) => {
      let ops = match require_operations(operations) {
        Ok(value) => value
        Err(error) => return Err(error)
      }
      let result = moq_result(ops.abort_object_stream(stream, reset_code))
      Ok(core.handle(UnusedObjectStreamAborted(result)))
    }
    ReleaseObjectWriter(token) => {
      handles.writers.remove(token.to_uint64())
      Ok([])
    }
    ScanDdsGraph(now_ms) => {
      match operations {
        Some(ops) =>
          ignore(core.handle(MoqStatus(ops.backpressured(), ops.failed())))
        None => ()
      }
      let snapshot = capture_graph_snapshot(participant)
      Ok(core.handle(DdsGraphSnapshot(now_ms, snapshot)))
    }
  }
}

///|
fn dispatch_commands(
  core : @bridge_core.BridgeCore,
  participant : @runtime.DdsParticipant,
  operations : @driver.SessionOperations?,
  handles : DriverHandles,
  commands : Array[@bridge_core.BridgeCommand],
  stop_on_fail : Bool,
) -> Result[Unit, SessionFailure] {
  let stack : Array[@bridge_core.BridgeCommand] = []
  let mut index = commands.length() - 1
  while index >= 0 {
    stack.push(commands[index])
    index -= 1
  }
  while !stack.is_empty() {
    let command = match stack.pop() {
      Some(value) => value
      None => break
    }
    match
      execute_command(
        core, participant, operations, handles, command, stop_on_fail,
      ) {
      Ok(next_commands) => {
        let mut next_index = next_commands.length() - 1
        while next_index >= 0 {
          stack.push(next_commands[next_index])
          next_index -= 1
        }
      }
      Err(error) => return Err(error)
    }
  }
  Ok(())
}

///|
fn flush_deferred_commands(
  core : @bridge_core.BridgeCore,
  participant : @runtime.DdsParticipant,
  operations : @driver.SessionOperations?,
  handles : DriverHandles,
  stop_on_fail : Bool,
) -> Result[Unit, SessionFailure] {
  while !moq_operations_blocked(operations) {
    match handles.pop_deferred() {
      None => return Ok(())
      Some(command) =>
        match
          dispatch_commands(
            core,
            participant,
            operations,
            handles,
            [command],
            stop_on_fail,
          ) {
          Err(error) => return Err(error)
          Ok(_) => ()
        }
    }
  }
  Ok(())
}

///|
fn apply_abandon_commands(
  handles : DriverHandles,
  commands : Array[@bridge_core.BridgeCommand],
) -> Array[@bridge_core.BridgeCommand] {
  let remaining : Array[@bridge_core.BridgeCommand] = []
  for command in commands {
    match command {
      AbandonCommand(command_id) => handles.abandon_deferred(command_id)
      _ => remaining.push(command)
    }
  }
  remaining
}

///|
fn dispatch_commands_in_order(
  core : @bridge_core.BridgeCore,
  participant : @runtime.DdsParticipant,
  operations : @driver.SessionOperations?,
  handles : DriverHandles,
  commands : Array[@bridge_core.BridgeCommand],
  stop_on_fail : Bool,
) -> Result[Unit, SessionFailure] {
  let remaining = apply_abandon_commands(handles, commands)
  match
    flush_deferred_commands(
      core, participant, operations, handles, stop_on_fail,
    ) {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  match
    dispatch_commands(
      core, participant, operations, handles, remaining, stop_on_fail,
    ) {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  flush_deferred_commands(core, participant, operations, handles, stop_on_fail)
}

///|
fn notice_snapshot(
  participant : @runtime.DdsParticipant,
  notice : @session.SessionNotice,
) -> @bridge_core.DdsGraphSnapshot? {
  match notice {
    Publish(PeerPublicationRequestedNotice(_, _, _, _)) =>
      Some(capture_graph_snapshot(participant))
    _ => None
  }
}

///|
fn bridge_should_poll_dds(
  last_poll_version : UInt64?,
  current_version : UInt64,
  has_queued_samples : Bool,
) -> Bool {
  if has_queued_samples {
    return true
  }
  match last_poll_version {
    None => true
    Some(version) => version != current_version
  }
}

///|
fn bridge_wait_ms(
  now_ms : Int64,
  core_deadline : Int64?,
  client_remaining_ms : Int64?,
  poll_cap_ms : Int64,
  hard_deadline_ms : Int64?,
) -> Int32 {
  let mut wait = poll_cap_ms
  match core_deadline {
    Some(deadline) => {
      let remaining = deadline - now_ms
      if remaining < wait {
        wait = remaining
      }
    }
    None => ()
  }
  match client_remaining_ms {
    Some(remaining) => if remaining < wait { wait = remaining }
    None => ()
  }
  match hard_deadline_ms {
    Some(deadline) => {
      let remaining = deadline - now_ms
      if remaining < wait {
        wait = remaining
      }
    }
    None => ()
  }
  if wait <= 0L {
    0
  } else if wait > 2147483647L {
    2147483647
  } else {
    wait.to_int()
  }
}

///|
fn remaining_ms_until_deadline(
  deadline_ms : UInt64?,
  now_monotonic_ms : UInt64,
) -> Int64? {
  match deadline_ms {
    None => None
    Some(deadline) =>
      if deadline <= now_monotonic_ms {
        Some(0L)
      } else {
        let remaining = deadline - now_monotonic_ms
        if remaining > 2147483647UL {
          Some(2147483647L)
        } else {
          Some(remaining.reinterpret_as_int64())
        }
      }
  }
}

///|
fn[C] client_remaining_ms(client : CancellableMoqClient[C]) -> Int64? {
  remaining_ms_until_deadline(
    client.next_deadline_ms(),
    @native_transport.monotonic_now_ms(),
  )
}

///|
/// When a notice batch reaches the per-iteration cap, keep draining on the next
/// iteration without waiting for the MoQ poll interval.
fn bridge_iteration_wait_ms(notice_count : Int32, wait_ms : Int32) -> Int32 {
  if notice_count >= BRIDGE_MAX_NOTICES_PER_ITERATION {
    0
  } else {
    wait_ms
  }
}

///|
/// Absolute deadline shared by the cancellation drain and connection close.
fn bridge_shutdown_deadline_ms(now_ms : Int64) -> Int64 {
  now_ms + @bridge_core.BRIDGE_SHUTDOWN_DRAIN_MS
}

///|
fn bridge_shutdown_expired(now_ms : Int64, deadline_ms : Int64) -> Bool {
  now_ms >= deadline_ms
}

///|
/// Compute the reconnect delay and the attempt counter for the next failure.
/// A session that was established and then failed retryably resets the
/// exponential backoff; a failed connection keeps incrementing it.
fn bridge_reconnect_after_failure(
  attempt : Int32,
  session_established : Bool,
) -> (Int32, Int64) {
  let effective = if session_established { 0 } else { attempt }
  let delay = @bridge_core.reconnect_delay_ms(
    effective,
    @bridge_core.BRIDGE_RECONNECT_MIN_MS,
    @bridge_core.BRIDGE_RECONNECT_MAX_MS,
  )
  (effective + 1, delay)
}

///|
fn log_drain_result(result : Result[Unit, SessionFailure]) -> Unit {
  match result {
    Ok(_) => ()
    Err(Terminal(error)) =>
      eprintln("bridge: error during shutdown drain: " + error.to_string())
    Err(Retryable(error)) =>
      eprintln(
        "bridge: retryable error during shutdown drain: " + error.to_string(),
      )
  }
}

///|
async fn drain_bridge_on_shutdown(
  participant : @runtime.DdsParticipant,
  core : @bridge_core.BridgeCore,
  operations : @driver.SessionOperations,
  client : CancellableMoqClient[@native_transport.Connection],
  handles : DriverHandles,
  deadline_ms : Int64,
) -> Unit {
  // `ShutdownRequested` starts the core's own drain deadline at this timestamp,
  // which is a few milliseconds after the driver computed `deadline_ms`. The
  // driver's shared deadline is therefore the binding one: the drain loop and
  // the connection close both stop no later than the core deadline.
  let started = @async.now()
  let shutdown_commands = core.handle(ShutdownRequested(started))
  log_drain_result(
    dispatch_commands_in_order(
      core,
      participant,
      Some(operations),
      handles,
      shutdown_commands,
      false,
    ),
  )
  while true {
    if bridge_shutdown_expired(@async.now(), deadline_ms) {
      break
    }
    let version = participant.change_version()
    client.tick()
    let mut notice_count = 0
    while notice_count < BRIDGE_MAX_NOTICES_PER_ITERATION {
      match client.next_notice(timeout_ms=0) {
        Ok(Value(notice)) => {
          notice_count += 1
          let commands = core.handle(
            MoqNotice(
              @async.now(),
              notice,
              notice_snapshot(participant, notice),
            ),
          )
          log_drain_result(
            dispatch_commands_in_order(
              core,
              participant,
              Some(operations),
              handles,
              commands,
              false,
            ),
          )
        }
        Ok(Timeout) => break
        Ok(Ended) => {
          eprintln("bridge: MoQ session ended during shutdown drain")
          break
        }
        Ok(@native_transport.NativeClientWait::..) => break
        Err(error) => {
          eprintln(
            "bridge: MoQ client error during shutdown drain: " + error.message(),
          )
          break
        }
      }
    }
    for (purpose, stream) in client.take_opened_streams() {
      let commands = core.handle(MoqStreamOpened(@async.now(), purpose, stream))
      log_drain_result(
        dispatch_commands_in_order(
          core,
          participant,
          Some(operations),
          handles,
          commands,
          false,
        ),
      )
    }
    let poll_commands = core.handle(PollSubscriptions)
    log_drain_result(
      dispatch_commands_in_order(
        core,
        participant,
        Some(operations),
        handles,
        poll_commands,
        false,
      ),
    )
    ignore(
      core.handle(MoqStatus(operations.backpressured(), operations.failed())),
    )
    let drain_commands = core.handle(DrainTick(@async.now()))
    log_drain_result(
      dispatch_commands_in_order(
        core,
        participant,
        Some(operations),
        handles,
        drain_commands,
        false,
      ),
    )
    let now_ms = @async.now()
    if core.drain_finished(now_ms) {
      break
    }
    let wait_ms = bridge_iteration_wait_ms(
      notice_count,
      bridge_wait_ms(
        now_ms,
        core.next_deadline_ms(now_ms),
        client_remaining_ms(client),
        @bridge_core.BRIDGE_MOQ_POLL_INTERVAL_MS,
        Some(deadline_ms),
      ),
    )
    ignore(
      @async.any([
        async fn() { participant.wait_for_change(version) },
        async fn() { @async.sleep(wait_ms) },
      ]),
    )
  }
}

///|
priv struct BridgeSessionLoopOutcome {
  result : Result[Unit, SessionFailure]
  shutdown_deadline_ms : Int64?
}

///|
priv struct BridgeSessionOutcome {
  established : Bool
  result : Result[Unit, SessionFailure]
}

///|
async fn run_bridge_session(
  participant : @runtime.DdsParticipant,
  core : @bridge_core.BridgeCore,
  handles : DriverHandles,
  config : BridgeConfig,
) -> BridgeSessionOutcome {
  let setup = bridge_setup(config)
  let client = match
    CancellableMoqClient::connect_cancellable(
      config.relay_host,
      config.relay_port,
      setup,
      trust=config.trust,
    ) {
    Ok(value) => value
    Err(error) => {
      let ros_error = client_error_to_ros(
        error,
        config.relay_host,
        config.relay_port,
      )
      let result : Result[Unit, SessionFailure] = if client_error_is_terminal(
          error,
        ) {
        Err(Terminal(ros_error))
      } else {
        Err(Retryable(ros_error))
      }
      return { established: false, result, }
    }
  }
  handles.clear_deferred()
  let outcome = run_bridge_session_loop(participant, core, handles, client)
  let close_deadline = match outcome.shutdown_deadline_ms {
    Some(value) => value
    None => bridge_shutdown_deadline_ms(@async.now())
  }
  @async.protect_from_cancel(async fn() { client.close_bounded(close_deadline) })
  handles.clear_deferred()
  { established: true, result: outcome.result, }
}

///|
async fn run_bridge_session_loop(
  participant : @runtime.DdsParticipant,
  core : @bridge_core.BridgeCore,
  handles : DriverHandles,
  client : CancellableMoqClient[@native_transport.Connection],
) -> BridgeSessionLoopOutcome {
  let operations = client.operations()
  let mut last_poll_version : UInt64? = None
  while true {
    let iteration_version = participant.change_version()
    client.tick()
    let mut notice_count = 0
    while notice_count < BRIDGE_MAX_NOTICES_PER_ITERATION {
      match client.next_notice(timeout_ms=0) {
        Ok(Value(notice)) => {
          notice_count += 1
          let commands = core.handle(
            MoqNotice(
              @async.now(),
              notice,
              notice_snapshot(participant, notice),
            ),
          )
          match
            dispatch_commands_in_order(
              core,
              participant,
              Some(operations),
              handles,
              commands,
              true,
            ) {
            Ok(_) => ()
            Err(failure) => {
              handles.close_writers()
              return { result: Err(failure), shutdown_deadline_ms: None, }
            }
          }
        }
        Ok(Timeout) => break
        Ok(Ended) => {
          handles.close_writers()
          let ended_error = @errors.RosError::io("the MoQ session ended")
          let result : Result[Unit, SessionFailure] = match client.session_end {
            Some(end) =>
              if @bridge_core.session_end_is_terminal(end) {
                Err(Terminal(ended_error))
              } else {
                Err(Retryable(ended_error))
              }
            None => Err(Retryable(ended_error))
          }
          return { result, shutdown_deadline_ms: None, }
        }
        Ok(@native_transport.NativeClientWait::..) => break
        Err(error) => {
          handles.close_writers()
          let ros_error = @errors.RosError::io(
            "the MoQ client failed: " + error.message(),
          )
          let result : Result[Unit, SessionFailure] = if client_error_is_terminal(
              error,
            ) {
            Err(Terminal(ros_error))
          } else {
            Err(Retryable(ros_error))
          }
          return { result, shutdown_deadline_ms: None, }
        }
      }
    }
    for (purpose, stream) in client.take_opened_streams() {
      let commands = core.handle(MoqStreamOpened(@async.now(), purpose, stream))
      match
        dispatch_commands_in_order(
          core,
          participant,
          Some(operations),
          handles,
          commands,
          true,
        ) {
        Ok(_) => ()
        Err(failure) => {
          handles.close_writers()
          return { result: Err(failure), shutdown_deadline_ms: None, }
        }
      }
    }
    let has_queued = core.has_queued_ros_samples()
    if bridge_should_poll_dds(last_poll_version, iteration_version, has_queued) {
      last_poll_version = Some(iteration_version)
      let poll_commands = core.handle(PollSubscriptions)
      match
        dispatch_commands_in_order(
          core,
          participant,
          Some(operations),
          handles,
          poll_commands,
          true,
        ) {
        Ok(_) => ()
        Err(failure) => {
          handles.close_writers()
          return { result: Err(failure), shutdown_deadline_ms: None, }
        }
      }
    }
    ignore(
      core.handle(MoqStatus(operations.backpressured(), operations.failed())),
    )
    let tick_commands = core.handle(Tick(@async.now()))
    match
      dispatch_commands_in_order(
        core,
        participant,
        Some(operations),
        handles,
        tick_commands,
        true,
      ) {
      Ok(_) => ()
      Err(failure) => {
        handles.close_writers()
        return { result: Err(failure), shutdown_deadline_ms: None, }
      }
    }
    let now_ms = @async.now()
    let wait_ms = bridge_iteration_wait_ms(
      notice_count,
      bridge_wait_ms(
        now_ms,
        core.next_deadline_ms(now_ms),
        client_remaining_ms(client),
        @bridge_core.BRIDGE_MOQ_POLL_INTERVAL_MS,
        None,
      ),
    )
    match
      @async.handle_cancellation(async fn() {
        ignore(
          @async.any([
            async fn() { participant.wait_for_change(iteration_version) },
            async fn() { @async.sleep(wait_ms) },
          ]),
        )
      }) {
      Some(_) => ()
      None => {
        let deadline_ms = bridge_shutdown_deadline_ms(@async.now())
        @async.protect_from_cancel(async fn() {
          drain_bridge_on_shutdown(
            participant, core, operations, client, handles, deadline_ms,
          )
        })
        handles.close_writers()
        return { result: Ok(()), shutdown_deadline_ms: Some(deadline_ms), }
      }
    }
  }
  { result: Ok(()), shutdown_deadline_ms: None, }
}

///|
/// Run the ROS 2 <-> MoQ bridge until its async task is cancelled. ROS-to-MoQ
/// samples are published as one Object per group; MoQ-to-ROS Objects and
/// datagrams are forwarded as raw CDR payloads. Cancellation drains queued
/// payloads for a bounded time and returns `Ok(())`.
pub async fn BridgeConfig::run(
  self : BridgeConfig,
) -> Result[Unit, @errors.RosError] {
  run_bridge(self)
}

///|
/// Map a normalized absolute ROS topic to its DDS discovery topic name
/// (`rt/<topic>`), matching `ros_topic_to_dds` for ROS topics.
fn ros_topic_dds_name(ros_name : String) -> String {
  if ros_name.has_prefix("/") {
    "rt/" + ros_name[1:].to_owned()
  } else {
    "rt/" + ros_name
  }
}

///|
fn snapshot_has_publication(
  snapshot : @bridge_core.DdsGraphSnapshot,
  dds_name : String,
) -> Bool {
  for publication in snapshot.publications {
    if publication.topic_name == dds_name {
      return true
    }
  }
  false
}

///|
fn snapshot_has_endpoint(
  snapshot : @bridge_core.DdsGraphSnapshot,
  dds_name : String,
) -> Bool {
  if snapshot_has_publication(snapshot, dds_name) {
    return true
  }
  for subscription in snapshot.subscriptions {
    if subscription.topic_name == dds_name {
      return true
    }
  }
  false
}

///|
fn all_static_endpoints_present(
  ros_topics : Array[String],
  moq_tracks : Array[String],
  snapshot : @bridge_core.DdsGraphSnapshot,
) -> Bool {
  for ros_topic in ros_topics {
    if !snapshot_has_publication(snapshot, ros_topic_dds_name(ros_topic)) {
      return false
    }
  }
  for track in moq_tracks {
    let ros_name = match ros_topic_for_track(track) {
      Ok(value) => value
      Err(_) => return false
    }
    if !snapshot_has_endpoint(snapshot, ros_topic_dds_name(ros_name)) {
      return false
    }
  }
  true
}

///|
async fn wait_for_static_endpoints_snapshot(
  participant : @runtime.DdsParticipant,
  ros_topics : Array[String],
  moq_tracks : Array[String],
  timeout_ms : Int32,
) -> @bridge_core.DdsGraphSnapshot {
  let deadline = @async.now() + timeout_ms.to_int64()
  while true {
    let version = participant.change_version()
    let snapshot = capture_graph_snapshot(participant)
    if all_static_endpoints_present(ros_topics, moq_tracks, snapshot) {
      return snapshot
    }
    let now = @async.now()
    if now >= deadline {
      return snapshot
    }
    let remaining = deadline - now
    let wait_ms = if remaining > 10L { 10 } else { remaining.to_int() }
    ignore(
      @async.any([
        async fn() { participant.wait_for_change(version) },
        async fn() { @async.sleep(wait_ms) },
      ]),
    )
  } nobreak {
    capture_graph_snapshot(participant)
  }
}

///|
/// Run the ROS 2 <-> MoQ bridge. A failed MoQ session is retried with
/// exponential backoff while the DDS participant stays alive. Cancellation
/// drains queued payloads for a bounded time and returns `Ok(())`. See
/// `BridgeConfig::run` for the embedding contract.
pub async fn run_bridge(
  config : BridgeConfig,
) -> Result[Unit, @errors.RosError] {
  if config.ros_topics.is_empty() &&
    config.moq_tracks.is_empty() &&
    !config.all_topics &&
    !config.all_tracks {
    return Err(
      @errors.RosError::invalid_argument(
        "the bridge requires at least one ROS topic, MoQ track, or enabled automatic discovery",
      ),
    )
  }
  if config.discovery_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument("the discovery time must be positive"),
    )
  }
  match validate_bridge_path(config.path) {
    Ok(_) => ()
    Err(error) => return Err(error)
  }
  if config.relay_host.length() == 0 ||
    config.relay_port <= 0 ||
    config.relay_port > 65535 {
    return Err(
      @errors.RosError::invalid_argument(
        "the relay endpoint must be a non-empty host and a port between 1 and 65535",
      ),
    )
  }
  let ros_topics = match
    validate_bridge_mappings(
      config.namespace_field,
      config.ros_topics,
      config.moq_tracks,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let env = match @env_config.load() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let multicast_interface = match env.multicast_interface {
    Some(ip) => ip
    None => env.ip
  }
  let participant = match
    @runtime.DdsParticipant::new_ddsi(
      BRIDGE_NODE_NAMESPACE,
      BRIDGE_NODE_NAME,
      domain_id=env.domain_id,
      ip=env.ip,
      multicast_interface~,
      lease_seconds=60,
      first_sequence_number=1L,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let normalized_config = BridgeConfig::{
    relay_host: config.relay_host,
    relay_port: config.relay_port,
    path: config.path,
    namespace_field: config.namespace_field,
    ros_topics,
    moq_tracks: config.moq_tracks,
    all_topics: config.all_topics,
    all_tracks: config.all_tracks,
    discovery_ms: config.discovery_ms,
    trust: config.trust,
  }
  let core = @bridge_core.BridgeCore::new({
    namespace_field: normalized_config.namespace_field,
    ros_topics: normalized_config.ros_topics,
    moq_tracks: normalized_config.moq_tracks,
    all_topics: normalized_config.all_topics,
    all_tracks: normalized_config.all_tracks,
  })
  let handles = DriverHandles::new()
  let mut result : Result[Unit, @errors.RosError] = Err(
    @errors.RosError::invalid_state("the bridge session did not run"),
  )
  @async.with_task_group() <| group => {
    participant.spawn_driver(group)
    let mut setup_ok = true
    match
      @async.handle_cancellation(async fn() {
        let snapshot = wait_for_static_endpoints_snapshot(
          participant,
          normalized_config.ros_topics,
          normalized_config.moq_tracks,
          normalized_config.discovery_ms,
        )
        let start_commands = core.handle(Start(@async.now(), snapshot))
        match
          dispatch_commands(
            core,
            participant,
            None,
            handles,
            start_commands,
            true,
          ) {
          Ok(_) => Ok(())
          Err(Terminal(error)) => Err(error)
          Err(Retryable(error)) => Err(error)
        }
      }) {
      Some(Ok(_)) => ()
      Some(Err(error)) => {
        result = Err(error)
        setup_ok = false
      }
      None => {
        result = Ok(())
        setup_ok = false
      }
    }
    if setup_ok {
      let mut attempt = 0
      let mut session_result : Result[Unit, @errors.RosError] = Ok(())
      let mut stopped = false
      while !stopped {
        let outcome = match
          @async.handle_cancellation(async fn() {
            run_bridge_session(participant, core, handles, normalized_config)
          }) {
          Some(value) => value
          None => { established: false, result: Ok(()), }
        }
        match outcome.result {
          Ok(_) => {
            session_result = Ok(())
            stopped = true
          }
          Err(Terminal(error)) => {
            session_result = Err(error)
            stopped = true
          }
          Err(Retryable(error)) => {
            eprintln(
              "bridge: MoQ session failed: " +
              error.to_string() +
              "; reconnecting",
            )
            let reset_commands = core.handle(SessionReset(@async.now()))
            match
              dispatch_commands(
                core,
                participant,
                None,
                handles,
                reset_commands,
                true,
              ) {
              Ok(_) => ()
              Err(Terminal(reset_error)) => {
                session_result = Err(reset_error)
                stopped = true
              }
              Err(Retryable(_)) => ()
            }
            if stopped {
              break
            }
            let (next_attempt, delay) = bridge_reconnect_after_failure(
              attempt,
              outcome.established,
            )
            attempt = next_attempt
            match
              @async.handle_cancellation(async fn() {
                @async.sleep(delay.to_int())
              }) {
              Some(_) => ()
              None => {
                session_result = Ok(())
                stopped = true
              }
            }
          }
        }
      }
      result = session_result
    }
    @async.protect_from_cancel(async fn() {
      handles.close_all()
      match participant.close() {
        Ok(_) => ()
        Err(message) =>
          eprintln(
            "bridge: failed to close the DDS participant: " +
            message.to_string(),
          )
      }
    })
  }
  result
}
