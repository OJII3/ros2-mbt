///|
test "relay endpoint parsing accepts host and bracketed IPv6" {
  assert_eq(
    parse_relay_endpoint("127.0.0.1:4443").unwrap(),
    ("127.0.0.1", 4443),
  )
  assert_eq(
    parse_relay_endpoint("relay.example:443").unwrap(),
    ("relay.example", 443),
  )
  assert_eq(parse_relay_endpoint("[::1]:4443").unwrap(), ("::1", 4443))
  assert_true(parse_relay_endpoint("localhost") is Err(_))
  assert_true(parse_relay_endpoint("localhost:0") is Err(_))
  assert_true(parse_relay_endpoint("localhost:65536") is Err(_))
  assert_true(parse_relay_endpoint(":4443") is Err(_))
  assert_true(parse_relay_endpoint("::1:4443") is Err(_))
  assert_true(parse_relay_endpoint("[::1]") is Err(_))
  assert_true(parse_relay_endpoint("[::1]:abc") is Err(_))
}

///|
test "namespace validation rejects empty and reserved fields" {
  assert_eq(validate_namespace("ros2"), Ok(()))
  assert_true(validate_namespace("") is Err(_))
  assert_true(validate_namespace(".") is Err(_))
  assert_true(validate_namespace(".session") is Err(_))
}

///|
test "ros topics map to normalized MoQ track names" {
  let chatter = track_name_for_topic("ros2", "/chatter").unwrap()
  assert_eq(chatter.namespace_fields.length(), 1)
  assert_eq(chatter.namespace_fields[0], @utf8.encode("ros2"))
  assert_eq(chatter.name, @utf8.encode("chatter"))
  let relative = track_name_for_topic("ros2", "chatter").unwrap()
  assert_eq(relative.name, @utf8.encode("chatter"))
  let nested = track_name_for_topic("ros2", "/robot/status").unwrap()
  assert_eq(nested.name, @utf8.encode("robot/status"))
  assert_true(track_name_for_topic("", "/chatter") is Err(_))
  assert_true(track_name_for_topic(".", "/chatter") is Err(_))
  assert_true(track_name_for_topic(".session", "/chatter") is Err(_))
  assert_true(track_name_for_topic("ros2", "/") is Err(_))
  assert_true(track_name_for_topic("ros2", "/a//b") is Err(_))
  assert_true(track_name_for_topic("ros2", "bad topic") is Err(_))
}

///|
test "MoQ track names map back to absolute ROS topics" {
  assert_eq(ros_topic_for_track("chatter").unwrap(), "/chatter")
  assert_eq(ros_topic_for_track("robot/status").unwrap(), "/robot/status")
  assert_true(ros_topic_for_track("/chatter") is Err(_))
  assert_true(ros_topic_for_track("") is Err(_))
  assert_true(ros_topic_for_track("a//b") is Err(_))
  assert_true(ros_topic_for_track("bad topic") is Err(_))
}

///|
test "TLS trust options follow moq-mbt exclusivity rules" {
  assert_true(build_trust(true, [], [], false) is Ok(Insecure))
  assert_true(build_trust(false, [], [], false) is Ok(System))
  assert_true(build_trust(true, ["00"], [], false) is Err(_))
  assert_true(build_trust(true, [], ["root.pem"], false) is Err(_))
  assert_true(build_trust(true, [], [], true) is Err(_))
  assert_true(build_trust(false, [], [], true) is Err(_))
  assert_true(build_trust(false, ["zz"], [], false) is Err(_))
  assert_true(build_trust(false, ["00"], ["root.pem"], false) is Err(_))
}

///|
test "bridge mappings reject duplicates and bidirectional track conflicts" {
  assert_eq(
    validate_bridge_mappings("ros2", ["chatter", "/robot/status"], ["cmd"]),
    Ok(["/chatter", "/robot/status"]),
  )
  assert_true(
    validate_bridge_mappings("ros2", ["chatter", "/chatter"], []) is Err(_),
  )
  assert_true(validate_bridge_mappings("ros2", [], ["a", "a"]) is Err(_))
  assert_true(
    validate_bridge_mappings("ros2", ["/chatter"], ["chatter"]) is Err(_),
  )
  assert_true(validate_bridge_mappings("", ["/chatter"], []) is Err(_))
  assert_true(validate_bridge_mappings("ros2", [], ["/chatter"]) is Err(_))
}

///|
test "discovered QoS mirrors reliability, durability, history, and depth" {
  let profile = @rtps.SedpQos::new(
    @rtps.RELIABILITY_RELIABLE,
    @rtps.DURABILITY_TRANSIENT_LOCAL,
    @rtps.HISTORY_KEEP_ALL,
    7,
  )
  let qos = qos_from_sedp(profile)
  assert_eq(qos.reliability(), Reliable)
  assert_eq(qos.durability(), TransientLocal)
  assert_eq(qos.history(), KeepAll)
  assert_eq(qos.depth(), 7)
}

///|
test "BridgeConfig::new enables automatic discovery with defaults" {
  let config = BridgeConfig::new("127.0.0.1", 4443)
  assert_eq(config.relay_host, "127.0.0.1")
  assert_eq(config.relay_port, 4443)
  assert_eq(config.path, "/interop")
  assert_eq(config.namespace_field, "ros2")
  assert_eq(config.discovery_ms, 1000)
  assert_true(config.all_topics)
  assert_true(config.all_tracks)
  assert_eq(config.ros_topics.length(), 0)
  assert_eq(config.moq_tracks.length(), 0)
}

///|
test "BridgeConfig::from_relay parses relay endpoints" {
  let config = BridgeConfig::from_relay("[::1]:4443").unwrap()
  assert_eq(config.relay_host, "::1")
  assert_eq(config.relay_port, 4443)
  assert_true(BridgeConfig::from_relay("missing-port") is Err(_))
}

///|
test "driver wait picks the earliest deadline with the MoQ poll cap" {
  assert_eq(bridge_wait_ms(1000L, None, None, 10L, None), 10)
  assert_eq(bridge_wait_ms(1000L, Some(1004L), None, 10L, None), 4)
  assert_eq(bridge_wait_ms(1000L, None, Some(7L), 10L, None), 7)
  assert_eq(bridge_wait_ms(1000L, Some(1004L), Some(2L), 10L, None), 2)
  assert_eq(bridge_wait_ms(1000L, Some(1004L), Some(2L), 10L, Some(1001L)), 1)
  assert_eq(bridge_wait_ms(1000L, Some(900L), None, 10L, None), 0)
  assert_eq(bridge_wait_ms(1000L, None, Some(100L), 10L, None), 10)
  assert_eq(bridge_wait_ms(1000L, None, Some(0L), 10L, None), 0)
}

///|
test "client deadline remaining is relative to the monotonic clock" {
  assert_eq(remaining_ms_until_deadline(None, 5000UL), None)
  assert_eq(remaining_ms_until_deadline(Some(4000UL), 5000UL), Some(0L))
  assert_eq(remaining_ms_until_deadline(Some(5000UL), 5000UL), Some(0L))
  assert_eq(remaining_ms_until_deadline(Some(5007UL), 5000UL), Some(7L))
  assert_eq(
    remaining_ms_until_deadline(Some(9223372036854775807UL), 0UL),
    Some(2147483647L),
  )
}

///|
test "driver polls DDS only on version change, queued samples, or initially" {
  assert_true(bridge_should_poll_dds(None, 1UL, false))
  assert_true(bridge_should_poll_dds(Some(1UL), 1UL, true))
  assert_true(bridge_should_poll_dds(Some(1UL), 2UL, false))
  assert_true(!bridge_should_poll_dds(Some(1UL), 1UL, false))
}

///|
test "missing MoQ session operations are a terminal failure" {
  match require_operations(None) {
    Err(Terminal(error)) =>
      assert_eq(
        error.to_string(),
        "invalid state: the MoQ session is not connected",
      )
    _ => assert_true(false)
  }
}

///|
test "Fail is terminal while FailSession is retryable" {
  let error = @errors.RosError::io("session ended")
  assert_true(failure_command_result(error, false, true) is Err(Terminal(_)))
  assert_true(failure_command_result(error, true, true) is Err(Retryable(_)))
  assert_true(failure_command_result(error, true, false) is Ok(_))
}

///|
test "bridge path validation requires non-empty path starting with / or ?" {
  assert_true(validate_bridge_path("/interop") is Ok(_))
  assert_true(validate_bridge_path("/") is Ok(_))
  assert_true(validate_bridge_path("?interop=1") is Ok(_))
  assert_true(validate_bridge_path("") is Err(_))
  assert_true(validate_bridge_path("interop") is Err(_))
  assert_true(validate_bridge_path("https://relay/interop") is Err(_))
  assert_true(validate_bridge_path("/a\u0000b") is Err(_))
}

///|
test "MoQ client errors separate terminal failures from retryable ones" {
  assert_true(client_error_is_terminal(ConnectSetup("invalid host or port")))
  assert_true(client_error_is_terminal(UnsupportedAlpn("h3")))
  assert_true(client_error_is_terminal(InvalidSetup(HandshakeNotComplete)))
  assert_true(
    client_error_is_terminal(DriverFailed(SessionError(SessionClosed))),
  )
  assert_true(
    !client_error_is_terminal(DriverFailed(SessionError(TrackNotPublished))),
  )
  assert_true(
    client_error_is_terminal(DriverFailed(Transport(Backend(200000298L)))),
  )
  assert_true(client_error_is_terminal(TransportClosed(126)))
  assert_true(client_error_is_terminal(TransportClosed(200000298)))
  assert_true(client_error_is_terminal(TransportClosed(200000513)))
  match @async.platform {
    Linux => {
      assert_true(client_error_is_terminal(TransportClosed(103)))
      assert_true(client_error_is_terminal(TransportClosed(92)))
      assert_true(client_error_is_terminal(TransportClosed(93)))
      assert_true(client_error_is_terminal(TransportClosed(71)))
      assert_true(!client_error_is_terminal(TransportClosed(53)))
    }
    MacOS => {
      assert_true(client_error_is_terminal(TransportClosed(53)))
      assert_true(client_error_is_terminal(TransportClosed(42)))
      assert_true(client_error_is_terminal(TransportClosed(43)))
      assert_true(client_error_is_terminal(TransportClosed(100)))
      assert_true(!client_error_is_terminal(TransportClosed(103)))
    }
    _ => ()
  }
  assert_true(
    client_error_is_terminal(SessionEnded(Transport(Backend(200000298L)))),
  )
  assert_true(!client_error_is_terminal(ConnectTimeout))
  assert_true(!client_error_is_terminal(SetupTimeout))
  assert_true(client_error_is_terminal(PeerClosed(1L)))
  assert_true(!client_error_is_terminal(SessionEnded(Peer(1UL))))
  assert_true(!client_error_is_terminal(TransportClosed(110)))
  assert_true(!client_error_is_terminal(TransportClosed(111)))
  assert_true(!client_error_is_terminal(TransportClosed(113)))
  assert_true(!client_error_is_terminal(TransportClosed(62)))
  assert_true(!client_error_is_terminal(DriverFailed(Transport(Backend(110L)))))
  assert_true(
    !client_error_is_terminal(
      Connection("server certificate verification failed"),
    ),
  )
  assert_true(
    !client_error_is_terminal(Connection("QUIC transport failed (status 1)")),
  )
  assert_true(!client_error_is_terminal(DriverFailed(Transport(Unavailable))))
}

///|
test "driver session errors use core MoQ failure classification" {
  let closed = moq_failure(Session(SessionClosed))
  assert_true(closed.disposition() is SessionFatal)
  let rejected = moq_failure(Session(TrackNotPublished))
  assert_true(rejected.class is Other)
  assert_true(rejected.disposition() is RetryableTopic)
  let encoding = moq_failure(
    Session(Encoding(@protocol.EncodeError::new(MalformedOptions))),
  )
  assert_true(encoding.class is LocalPayload)
  assert_true(encoding.disposition() is DropPayload)
  let not_ready = moq_failure(Session(ObjectStreamNotReady))
  assert_true(not_ready.class is ObjectStreamNotReady)
  let not_accepted = moq_failure(Session(SubscriptionNotAccepted))
  assert_true(not_accepted.class is SubscriptionNotAccepted)
  let driver = moq_failure(Driver(Transport(Unavailable)))
  assert_true(driver.class is Other)
  let driver_closed = moq_failure(Driver(SessionError(SessionClosed)))
  assert_true(driver_closed.disposition() is SessionFatal)
  let driver_rejected = moq_failure(Driver(SessionError(TrackNotPublished)))
  assert_true(driver_rejected.class is Other)
  let driver_not_accepted = moq_failure(
    Driver(SessionError(SubscriptionNotAccepted)),
  )
  assert_true(driver_not_accepted.class is SubscriptionNotAccepted)
}

///|
test "MoQ command actions respect backpressure" {
  let track = @protocol.TrackName::from_utf8_field("ros2", "chatter")
  let track_namespace = @protocol.TrackNamespace::{ fields: [], }
  let request = @session.InboundRequest::new(RequestId(1UL), StreamId(1L))
  let update = @session.InboundRequestUpdate::new(
    RequestId(1UL),
    RequestId(2UL),
    StreamId(1L),
  )
  let ok_message = @protocol.RequestOkMessage::{
    parameters: [],
    properties: b"",
  }
  let reject_message = @protocol.RequestErrorMessage::does_not_exist()
  let skip_commands : Array[@bridge_core.BridgeCommand] = [
    AllocateTrackAlias(1UL, 0),
    SubscribeTrack(2UL, 0, track, []),
    SubscribeTracks(3UL, track_namespace),
    OpenObjectGroup(4UL, 0, StreamId(1L), b""),
  ]
  for command in skip_commands {
    assert_true(moq_command_action(command, false) is Execute)
    assert_true(moq_command_action(command, true) is Skip)
  }
  let defer_commands : Array[@bridge_core.BridgeCommand] = [
    PublishTrack(5UL, 0, track, TrackAlias(1UL)),
    CancelRequest(6UL, RequestId(1UL)),
    AcceptPublication(7UL, request),
    RejectPublication(8UL, request, reject_message),
    AcceptSubscriptionUpdate(9UL, update, ok_message),
    SendObject(10UL, ObjectStreamToken(1UL), StreamId(1L), b""),
    AbortInFlightObject(ObjectStreamToken(1UL), 0UL),
    AbortUnusedObjectStream(StreamId(1L), 0UL),
    ReleaseObjectWriter(ObjectStreamToken(1UL)),
  ]
  for command in defer_commands {
    assert_true(moq_command_action(command, false) is Execute)
    assert_true(moq_command_action(command, true) is Defer)
  }
  assert_true(moq_command_action(CloseSubscription(0), true) is NotMoqCommand)
  assert_true(moq_command_action(Log("x"), true) is NotMoqCommand)
}

///|
test "driver deferred commands preserve order and clear" {
  let handles = DriverHandles::new()
  handles.defer_command(Log("a"))
  handles.defer_command(Log("b"))
  match handles.pop_deferred() {
    Some(Log("a")) => ()
    _ => assert_true(false)
  }
  match handles.pop_deferred() {
    Some(Log("b")) => ()
    _ => assert_true(false)
  }
  assert_true(handles.deferred.is_empty())
  handles.defer_command(Log("c"))
  handles.clear_deferred()
  assert_true(handles.deferred.is_empty())
  handles.defer_command(AllocateTrackAlias(7UL, 0))
  handles.defer_command(AllocateTrackAlias(8UL, 0))
  handles.abandon_deferred(7UL)
  assert_eq(handles.deferred.length(), 1)
  assert_eq(command_id_of(handles.deferred[0]), Some(8UL))
}

///|
test "abandon commands remove deferred work before dispatch and preserve order" {
  let handles = DriverHandles::new()
  handles.defer_command(AllocateTrackAlias(7UL, 0))
  handles.defer_command(AllocateTrackAlias(8UL, 0))
  let commands : Array[@bridge_core.BridgeCommand] = [
    Log("before"),
    AbandonCommand(7UL),
    Log("after"),
  ]
  let remaining = apply_abandon_commands(handles, commands)
  assert_eq(handles.deferred.length(), 1)
  assert_eq(command_id_of(handles.deferred[0]), Some(8UL))
  assert_eq(remaining.length(), 2)
  assert_true(remaining[0] is Log("before"))
  assert_true(remaining[1] is Log("after"))
  match handles.pop_deferred() {
    Some(AllocateTrackAlias(id, _)) => assert_eq(id, 8UL)
    _ => assert_true(false)
  }
  assert_true(handles.pop_deferred() is None)
}

///|
fn test_endpoint(topic_name : String) -> @bridge_core.DdsEndpointInfo {
  {
    topic_name,
    type_name: "std_msgs/msg/String",
    type_hash: Ok(""),
    qos: Err(@errors.RosError::invalid_state("unused in test")),
  }
}

///|
test "static setup waits for explicit DDS endpoints only" {
  let empty = @bridge_core.DdsGraphSnapshot::{
    publications: [],
    subscriptions: [],
  }
  assert_true(all_static_endpoints_present([], [], empty))
  assert_true(!all_static_endpoints_present(["/chatter"], [], empty))
  let publications = @bridge_core.DdsGraphSnapshot::{
    publications: [test_endpoint("rt/chatter")],
    subscriptions: [],
  }
  assert_true(all_static_endpoints_present(["/chatter"], [], publications))
  assert_true(all_static_endpoints_present([], ["chatter"], publications))
  assert_true(
    !all_static_endpoints_present(["/chatter", "/other"], [], publications),
  )
  let subscriptions = @bridge_core.DdsGraphSnapshot::{
    publications: [],
    subscriptions: [test_endpoint("rt/chatter")],
  }
  assert_true(all_static_endpoints_present([], ["chatter"], subscriptions))
  assert_true(!all_static_endpoints_present(["/chatter"], [], subscriptions))
  let nested = @bridge_core.DdsGraphSnapshot::{
    publications: [test_endpoint("rt/robot/status")],
    subscriptions: [],
  }
  assert_true(
    all_static_endpoints_present(["/robot/status"], ["robot/status"], nested),
  )
}

///|
test "iteration wait stays at the poll interval until the notice cap is reached" {
  assert_eq(bridge_iteration_wait_ms(0, 10), 10)
  assert_eq(
    bridge_iteration_wait_ms(BRIDGE_MAX_NOTICES_PER_ITERATION - 1, 10),
    10,
  )
  assert_eq(bridge_iteration_wait_ms(BRIDGE_MAX_NOTICES_PER_ITERATION, 10), 0)
  assert_eq(
    bridge_iteration_wait_ms(BRIDGE_MAX_NOTICES_PER_ITERATION + 1, 10),
    0,
  )
}

///|
test "handshake deadline check processes ready progress before timing out" {
  assert_true(
    bridge_handshake_wait_decision(100UL, 200UL, false) is HandshakeWait,
  )
  assert_true(
    bridge_handshake_wait_decision(200UL, 200UL, false) is HandshakeTimedOut,
  )
  assert_true(
    bridge_handshake_wait_decision(250UL, 200UL, false) is HandshakeTimedOut,
  )
  assert_true(
    bridge_handshake_wait_decision(250UL, 200UL, true) is HandshakeWait,
  )
}

///|
test "close grace timeout splits the remaining shutdown budget" {
  assert_eq(bridge_close_grace_timeout_ms(0L), 0UL)
  assert_eq(bridge_close_grace_timeout_ms(-5L), 0UL)
  assert_eq(bridge_close_grace_timeout_ms(1L), 1UL)
  assert_eq(bridge_close_grace_timeout_ms(2L), 1UL)
  assert_eq(bridge_close_grace_timeout_ms(5L), 2UL)
  assert_eq(bridge_close_grace_timeout_ms(500L), 250UL)
  let grace = bridge_close_grace_timeout_ms(500L)
  assert_true(grace * 2UL <= 500UL)
}

///|
test "shutdown deadline is shared by drain and close" {
  assert_eq(bridge_shutdown_deadline_ms(1000L), 1500L)
  assert_true(!bridge_shutdown_expired(1499L, 1500L))
  assert_true(bridge_shutdown_expired(1500L, 1500L))
  assert_true(bridge_shutdown_expired(1501L, 1500L))
}

///|
test "reconnect backoff resets only after an established session" {
  assert_eq(
    bridge_reconnect_after_failure(0, false),
    (1, @bridge_core.BRIDGE_RECONNECT_MIN_MS),
  )
  let (next_attempt, delay) = bridge_reconnect_after_failure(2, false)
  assert_eq(next_attempt, 3)
  assert_true(delay > @bridge_core.BRIDGE_RECONNECT_MIN_MS)
  let (reset_attempt, reset_delay) = bridge_reconnect_after_failure(5, true)
  assert_eq(reset_attempt, 1)
  assert_eq(reset_delay, @bridge_core.BRIDGE_RECONNECT_MIN_MS)
}

///|
priv struct FakeConnection {
  events : Array[@native_transport.Event]
  mut negotiated_alpn : Bytes?
  negotiated_version : @protocol.Version?
  mut closed_code : Int64?
  mut close_polls : Int32
  mut close_polls_until_done : Int32
  mut close_done : Bool
  poll_timeouts : Array[UInt64]
  sends : Array[(Int64, Bytes, Bool)]
  mut next_open : Int64
  close_observers : Array[() -> Unit]
}

///|
fn FakeConnection::new() -> FakeConnection {
  {
    events: [],
    negotiated_alpn: Some(b"moqt-22"),
    negotiated_version: None,
    closed_code: None,
    close_polls: 0,
    close_polls_until_done: 1,
    close_done: false,
    poll_timeouts: [],
    sends: [],
    next_open: 1L,
    close_observers: [],
  }
}

///|
impl @native_transport.ConnectionOps for FakeConnection with fn stream_capacity(
  _self,
) {
  true
}

///|
impl @native_transport.ConnectionOps for FakeConnection with fn open_uni_stream(
  self,
) {
  let id = self.next_open
  self.next_open += 4L
  id
}

///|
impl @native_transport.ConnectionOps for FakeConnection with fn open_bidi_stream(
  self,
) {
  let id = self.next_open
  self.next_open += 4L
  id
}

///|
impl @native_transport.ConnectionOps for FakeConnection with fn send_bytes(
  self,
  stream,
  bytes,
  fin,
) {
  self.sends.push((stream, bytes, fin))
}

///|
impl @native_transport.ConnectionOps for FakeConnection with fn send_datagram_bytes(
  _self,
  _bytes,
) {
  DatagramSendId(1L)
}

///|
impl @native_transport.ConnectionOps for FakeConnection with fn abort_send_stream(
  _self,
  _stream,
  _code,
) {
  ()
}

///|
impl @native_transport.ConnectionOps for FakeConnection with fn stop_receiving_stream(
  _self,
  _stream,
  _code,
) {
  ()
}

///|
impl @native_transport.ConnectionOps for FakeConnection with fn close_connection(
  self,
  code,
) {
  if self.closed_code is None {
    self.closed_code = Some(code)
    for observer in self.close_observers {
      observer()
    }
  }
}

///|
impl @native_transport.ConnectionOps for FakeConnection with fn poll_close_connection(
  self,
  _now_ms,
  timeout_ms,
) {
  self.poll_timeouts.push(timeout_ms)
  self.close_polls += 1
  if self.close_polls >= self.close_polls_until_done {
    self.close_done = true
  }
  self.close_done
}

///|
impl @native_transport.ConnectionOps for FakeConnection with fn on_close(
  self,
  observer,
) {
  self.close_observers.push(observer)
}

///|
impl @native_transport.NativeConnectionOps for FakeConnection with fn next_event(
  self,
  _timeout_ms,
) {
  if self.events.is_empty() {
    Timeout
  } else {
    self.events.remove(0)
  }
}

///|
impl @native_transport.NativeConnectionOps for FakeConnection with fn offered_version(
  _self,
) {
  Draft22
}

///|
impl @native_transport.NativeConnectionOps for FakeConnection with fn negotiated_alpn(
  self,
) {
  self.negotiated_alpn
}

///|
impl @native_transport.NativeConnectionOps for FakeConnection with fn negotiated_version(
  self,
) {
  match self.negotiated_version {
    Some(value) => Some(value)
    None =>
      match self.negotiated_alpn {
        Some(alpn) => @protocol.version_from_alpn_bytes(alpn)
        None => None
      }
  }
}

///|
impl @native_transport.NativeConnectionOps for FakeConnection with fn datagram_send_capability(
  _self,
) {
  { enabled: true, max_length: 1200, }
}

///|
impl @native_transport.NativeConnectionOps for FakeConnection with fn close_connection_now(
  self,
  code,
) {
  if self.closed_code is None {
    self.closed_code = Some(code)
  }
}

///|
fn fake_setup() -> @protocol.Setup {
  { options: [], }
}

///|
fn fake_peer_setup_events(connection : FakeConnection) -> Unit {
  connection.events.push(Connected)
  connection.events.push(StreamStarted(StreamId(11), Unidirectional))
  connection.events.push(
    StreamData(StreamId(11), @protocol.encode_setup(fake_setup()).unwrap()),
  )
}

///|
async test "fake connection handshake succeeds and bounded close releases it" {
  let connection = FakeConnection::new()
  fake_peer_setup_events(connection)
  let client = match
    CancellableMoqClient::from_connection(
      connection,
      fake_setup(),
      connect_timeout_ms=1000UL,
      setup_timeout_ms=1000UL,
      clock=fn() { 0UL },
    ) {
    Ok(value) => value
    Err(error) => fail("handshake failed: " + error.message())
  }
  assert_true(connection.closed_code is None)
  client.close_bounded(@async.now() + 100L)
  assert_true(connection.closed_code is Some(0L))
  assert_true(connection.close_done)
}

///|
async test "fake connection reports connect timeout separately from setup timeout" {
  let no_connect = FakeConnection::new()
  match
    CancellableMoqClient::from_connection(
      no_connect,
      fake_setup(),
      connect_timeout_ms=0UL,
      setup_timeout_ms=1000UL,
      clock=fn() { 0UL },
    ) {
    Err(ConnectTimeout) => ()
    Ok(_) => fail("connect timeout was not reported")
    Err(error) => fail("unexpected error: " + error.message())
  }
  assert_true(no_connect.closed_code is Some(0L))
  let no_setup = FakeConnection::new()
  no_setup.events.push(Connected)
  match
    CancellableMoqClient::from_connection(
      no_setup,
      fake_setup(),
      connect_timeout_ms=1000UL,
      setup_timeout_ms=0UL,
      clock=fn() { 0UL },
    ) {
    Err(SetupTimeout) => ()
    Ok(_) => fail("setup timeout was not reported")
    Err(error) => fail("unexpected error: " + error.message())
  }
  assert_true(no_setup.closed_code is Some(0L))
}

///|
async test "fake connection rejects an unsupported negotiated ALPN" {
  let connection = FakeConnection::new()
  connection.negotiated_alpn = Some(b"moqt-21")
  connection.events.push(Connected)
  match
    CancellableMoqClient::from_connection(
      connection,
      fake_setup(),
      connect_timeout_ms=1000UL,
      setup_timeout_ms=1000UL,
      clock=fn() { 0UL },
    ) {
    Err(UnsupportedAlpn(alpn)) => assert_eq(alpn, "moqt-21")
    Ok(_) => fail("an unsupported ALPN was accepted")
    Err(error) => fail("unexpected error: " + error.message())
  }
  assert_true(connection.closed_code is Some(0L))
}

///|
async test "fake connection handshake cancellation abandons the connection" {
  let connection = FakeConnection::new()
  let result = @async.with_timeout_opt(10, async fn() {
    CancellableMoqClient::from_connection(
      connection,
      fake_setup(),
      connect_timeout_ms=100000UL,
      setup_timeout_ms=100000UL,
      clock=fn() { 0UL },
    )
  })
  assert_true(result is None)
  assert_true(connection.closed_code is Some(0L))
}

///|
async test "fake connection handshake deadline stops a ready-event stream" {
  let connection = FakeConnection::new()
  for _ in 0..<5 {
    connection.events.push(StreamStarted(StreamId(11), Unidirectional))
  }
  match
    CancellableMoqClient::from_connection(
      connection,
      fake_setup(),
      connect_timeout_ms=0UL,
      setup_timeout_ms=1000UL,
      clock=fn() { 0UL },
    ) {
    Err(ConnectTimeout) => ()
    Ok(_) => fail("a ready-event stream passed the connect deadline")
    Err(error) => fail("unexpected error: " + error.message())
  }
  assert_eq(connection.events.length(), 4)
  assert_true(connection.closed_code is Some(0L))
}

///|
async test "fake connection bounded close uses a nonzero graceful timeout" {
  let connection = FakeConnection::new()
  fake_peer_setup_events(connection)
  let client = match
    CancellableMoqClient::from_connection(
      connection,
      fake_setup(),
      connect_timeout_ms=1000UL,
      setup_timeout_ms=1000UL,
      clock=fn() { 0UL },
    ) {
    Ok(value) => value
    Err(error) => fail("handshake failed: " + error.message())
  }
  connection.close_polls_until_done = 3
  client.close_bounded(@async.now() + 100L)
  assert_eq(connection.close_polls, 3)
  assert_eq(connection.poll_timeouts.length(), 3)
  for timeout in connection.poll_timeouts {
    assert_eq(timeout, 50UL)
  }
  assert_true(connection.close_done)
}

///|
async test "fake connection bounded close forces only after the deadline" {
  let connection = FakeConnection::new()
  fake_peer_setup_events(connection)
  let client = match
    CancellableMoqClient::from_connection(
      connection,
      fake_setup(),
      connect_timeout_ms=1000UL,
      setup_timeout_ms=1000UL,
      clock=fn() { 0UL },
    ) {
    Ok(value) => value
    Err(error) => fail("handshake failed: " + error.message())
  }
  connection.close_polls_until_done = 1000
  client.close_bounded(@async.now() - 1L)
  assert_eq(connection.close_polls, 2)
  assert_eq(connection.poll_timeouts.length(), 2)
  assert_eq(connection.poll_timeouts[0], 0UL)
  assert_eq(connection.poll_timeouts[1], 0UL)
  assert_true(!connection.close_done)
  let before = connection.poll_timeouts.length()
  client.close_bounded(@async.now() + 5L)
  let total = connection.poll_timeouts.length()
  assert_true(total - before >= 3)
  let grace = connection.poll_timeouts[before]
  assert_true(grace > 0UL)
  let mut index = before
  while index < total - 2 {
    assert_eq(connection.poll_timeouts[index], grace)
    index += 1
  }
  assert_eq(connection.poll_timeouts[total - 2], 0UL)
  assert_eq(connection.poll_timeouts[total - 1], 0UL)
  assert_true(connection.close_polls < 100)
  assert_true(!connection.close_done)
}
