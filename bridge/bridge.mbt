///|
const BRIDGE_NODE_NAMESPACE : String = "/"

///|
const BRIDGE_NODE_NAME : String = "ros2-mbt-bridge"

///|
const BRIDGE_MAX_NOTICES_PER_ITERATION : Int32 = 64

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
fn is_subscription_not_accepted(error : @driver.SessionOperationError) -> Bool {
  match error {
    Session(inner) =>
      match inner {
        SubscriptionNotAccepted => true
        _ => false
      }
    _ => false
  }
}

///|
fn is_object_stream_not_ready(error : @driver.SessionOperationError) -> Bool {
  match error {
    Session(inner) =>
      match inner {
        ObjectStreamNotReady => true
        _ => false
      }
    _ => false
  }
}

///|
fn moq_failure_class(
  error : @driver.SessionOperationError,
) -> @bridge_core.MoqFailureClass {
  if is_subscription_not_accepted(error) {
    SubscriptionNotAccepted
  } else if is_object_stream_not_ready(error) {
    ObjectStreamNotReady
  } else {
    Other
  }
}

///|
fn moq_failure(
  error : @driver.SessionOperationError,
) -> @bridge_core.MoqFailure {
  { class: moq_failure_class(error), message: error.message(), }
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
}

///|
fn DriverHandles::new() -> DriverHandles {
  let subscriptions : Map[Int32, @runtime.SubscriptionHandle] = Map([])
  let publishers : Map[Int32, @runtime.PublisherHandle] = Map([])
  let writers : Map[UInt64, @driver.SessionObjectGroupWriter] = Map([])
  { subscriptions, publishers, writers, }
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
fn execute_command(
  core : @bridge_core.BridgeCore,
  participant : @runtime.DdsParticipant,
  operations : @driver.SessionOperations?,
  handles : DriverHandles,
  command : @bridge_core.BridgeCommand,
  stop_on_fail : Bool,
) -> Result[Array[@bridge_core.BridgeCommand], SessionFailure] {
  match command {
    Log(message) => {
      eprintln(message)
      Ok([])
    }
    Fail(error) => failure_command_result(error, false, stop_on_fail)
    FailSession(error) => failure_command_result(error, true, stop_on_fail)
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
      let result : @bridge_core.MoqResult[@session.TrackAlias] = if ops.backpressured() ||
        ops.failed() {
        Skipped
      } else {
        moq_result(ops.allocate_track_alias())
      }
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
      let result : @bridge_core.MoqResult[@session.RequestId] = if ops.backpressured() ||
        ops.failed() {
        Skipped
      } else {
        moq_result(ops.subscribe_track(track, parameters~))
      }
      Ok(core.handle(SubscribeTrackResult(@async.now(), command_id, result)))
    }
    SubscribeTracks(command_id, track_namespace) => {
      let ops = match require_operations(operations) {
        Ok(value) => value
        Err(error) => return Err(error)
      }
      let result : @bridge_core.MoqResult[Unit] = if ops.backpressured() ||
        ops.failed() {
        Skipped
      } else {
        match ops.subscribe_tracks(track_namespace) {
          Ok(_) => Completed(())
          Err(error) => Failed(moq_failure(error))
        }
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
      let result : @bridge_core.MoqResult[@session.ObjectStreamToken] = if ops.backpressured() ||
        ops.failed() {
        Skipped
      } else {
        match ops.open_next_object_group(stream, end_of_group=true) {
          Ok(writer) => {
            let token = writer.token()
            handles.writers.set(token.to_uint64(), writer)
            Completed(token)
          }
          Err(error) => Failed(moq_failure(error))
        }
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
                Err(error) => FinishFailed(error.message())
              }
            Err(error) => SendFailed(moq_failure_class(error), error.message())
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
fn bridge_client_remaining_ms(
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
fn bridge_client_remaining(
  client : @native_transport.NativeClient[@native_transport.Connection],
) -> Int64? {
  bridge_client_remaining_ms(
    client.next_deadline_ms(),
    @native_transport.monotonic_now_ms(),
  )
}

///|
fn handles_any_subscription_has_samples(handles : DriverHandles) -> Bool {
  for (_, subscription) in handles.subscriptions.to_array() {
    match subscription.queue_length() {
      Ok(length) => if length > 0 { return true }
      Err(_) => ()
    }
  }
  false
}

///|
async fn drain_bridge_on_shutdown(
  participant : @runtime.DdsParticipant,
  core : @bridge_core.BridgeCore,
  operations : @driver.SessionOperations,
  client : @native_transport.NativeClient[@native_transport.Connection],
  handles : DriverHandles,
) -> Unit {
  let started = @async.now()
  ignore(core.handle(ShutdownRequested(started)))
  let deadline_ms = started + @bridge_core.BRIDGE_SHUTDOWN_DRAIN_MS
  while true {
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
          ignore(
            dispatch_commands(
              core,
              participant,
              Some(operations),
              handles,
              commands,
              false,
            ),
          )
        }
        _ => break
      }
    }
    for (purpose, stream) in client.take_opened_streams() {
      let commands = core.handle(MoqStreamOpened(@async.now(), purpose, stream))
      ignore(
        dispatch_commands(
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
    ignore(
      dispatch_commands(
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
    ignore(
      dispatch_commands(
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
    let wait_ms = bridge_wait_ms(
      now_ms,
      core.next_deadline_ms(now_ms),
      bridge_client_remaining(client),
      @bridge_core.BRIDGE_MOQ_POLL_INTERVAL_MS,
      Some(deadline_ms),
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
async fn run_bridge_session(
  participant : @runtime.DdsParticipant,
  core : @bridge_core.BridgeCore,
  handles : DriverHandles,
  config : BridgeConfig,
) -> Result[Unit, SessionFailure] {
  let setup = bridge_setup(config)
  let client = match
    @native_transport.NativeClient::connect(
      config.relay_host,
      config.relay_port,
      setup,
      trust=config.trust,
    ) {
    Ok(value) => value
    Err(error) =>
      return Err(
        Retryable(
          @errors.RosError::io(
            "could not connect to the MoQ relay: " + error.message(),
          ),
        ),
      )
  }
  defer client.close()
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
            dispatch_commands(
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
              return Err(failure)
            }
          }
        }
        Ok(Timeout) => break
        Ok(Ended) => {
          handles.close_writers()
          return Err(Retryable(@errors.RosError::io("the MoQ session ended")))
        }
        Ok(@native_transport.NativeClientWait::..) => break
        Err(error) => {
          handles.close_writers()
          return Err(
            Retryable(
              @errors.RosError::io("the MoQ client failed: " + error.message()),
            ),
          )
        }
      }
    }
    for (purpose, stream) in client.take_opened_streams() {
      let commands = core.handle(MoqStreamOpened(@async.now(), purpose, stream))
      match
        dispatch_commands(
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
          return Err(failure)
        }
      }
    }
    let has_queued = handles_any_subscription_has_samples(handles)
    if bridge_should_poll_dds(last_poll_version, iteration_version, has_queued) {
      last_poll_version = Some(iteration_version)
      let poll_commands = core.handle(PollSubscriptions)
      match
        dispatch_commands(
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
          return Err(failure)
        }
      }
    }
    ignore(
      core.handle(MoqStatus(operations.backpressured(), operations.failed())),
    )
    let tick_commands = core.handle(Tick(@async.now()))
    match
      dispatch_commands(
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
        return Err(failure)
      }
    }
    let now_ms = @async.now()
    let wait_ms = bridge_wait_ms(
      now_ms,
      core.next_deadline_ms(now_ms),
      bridge_client_remaining(client),
      @bridge_core.BRIDGE_MOQ_POLL_INTERVAL_MS,
      None,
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
        @async.protect_from_cancel(async fn() {
          drain_bridge_on_shutdown(
            participant, core, operations, client, handles,
          )
        })
        handles.close_writers()
        return Ok(())
      }
    }
  }
  Ok(())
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
        @async.sleep(normalized_config.discovery_ms.to_int())
        let snapshot = capture_graph_snapshot(participant)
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
      let mut need_discovery_delay = false
      let mut stopped = false
      while !stopped {
        if need_discovery_delay {
          match
            @async.handle_cancellation(async fn() {
              @async.sleep(normalized_config.discovery_ms.to_int())
            }) {
            Some(_) => ()
            None => {
              session_result = Ok(())
              stopped = true
            }
          }
        }
        if stopped {
          break
        }
        need_discovery_delay = true
        let started = @async.now()
        let outcome = match
          @async.handle_cancellation(async fn() {
            run_bridge_session(participant, core, handles, normalized_config)
          }) {
          Some(value) => value
          None => Ok(())
        }
        match outcome {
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
            if @async.now() - started >= @bridge_core.BRIDGE_RECONNECT_MAX_MS {
              attempt = 0
            }
            let delay = @bridge_core.reconnect_delay_ms(
              attempt,
              @bridge_core.BRIDGE_RECONNECT_MIN_MS,
              @bridge_core.BRIDGE_RECONNECT_MAX_MS,
            )
            attempt += 1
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
          match result {
            Ok(_) => result = Err(message)
            Err(_) => ()
          }
      }
    })
  }
  result
}
