///|
/// Maximum number of payloads buffered per bridge direction before the oldest
/// payload is dropped.
pub const BRIDGE_QUEUE_LIMIT : Int32 = 64

///|
/// Maximum total payload bytes buffered per bridge direction. Enqueueing drops
/// the oldest payloads until both the payload count and this byte limit fit;
/// a single payload larger than this limit is dropped.
pub const BRIDGE_QUEUE_BYTE_LIMIT : Int32 = 4 * 1024 * 1024

///|
/// Maximum total payload bytes held by the whole bridge across both directions,
/// including queued, in-flight, and pending command payloads. A new payload
/// that would exceed this budget is dropped instead of being enqueued; the
/// per-slot limits still apply independently.
pub const BRIDGE_GLOBAL_BYTE_LIMIT : Int32 = 64 * 1024 * 1024

///|
/// Maximum number of payloads held by the whole bridge across both directions,
/// including queued, in-flight, and pending command payloads. A new payload
/// that would exceed this count is dropped.
pub const BRIDGE_GLOBAL_PAYLOAD_LIMIT : Int32 = 4096

///|
/// Delay before retrying a MoQ operation or re-opening an object stream, in
/// milliseconds.
pub const BRIDGE_RETRY_DELAY_MS : Int64 = 250L

///|
/// Maximum time an in-flight MoQ Object stream (or a pending OpenObject
/// command) may stay open before the bridge aborts it and requeues its
/// payload, in milliseconds.
pub const BRIDGE_OBJECT_TIMEOUT_MS : Int64 = 10000L

///|
/// Maximum time a non-Object pending MoQ command may remain outstanding before
/// the core drops it and schedules a retry, in milliseconds.
pub const BRIDGE_COMMAND_TIMEOUT_MS : Int64 = 10000L

///|
/// Maximum number of times a must-not-drop pending MoQ command (cancel,
/// publication/subscription responses) is reissued after timing out before the
/// core treats the repeated timeout as a session failure.
pub const BRIDGE_COMMAND_MAX_RETRIES : Int32 = 3

///|
/// Maximum interval between MoQ session polls while the driver waits for DDS
/// or core deadlines, in milliseconds.
pub const BRIDGE_MOQ_POLL_INTERVAL_MS : Int64 = 10L

///|
/// Rendezvous timeout passed to MoQ track subscriptions, in milliseconds.
pub const BRIDGE_RENDEZVOUS_TIMEOUT_MS : UInt64 = 10000UL

///|
/// Maximum number of queued MoQ payloads forwarded to ROS per tick.
pub const BRIDGE_MAX_SAMPLES_PER_PUBLISHER : Int32 = 16

///|
/// Interval between automatic ROS topic discovery scans, in milliseconds.
pub const BRIDGE_TOPIC_SCAN_INTERVAL_MS : Int64 = 1000L

///|
/// Delay before retrying a failed discovery, publication, or subscription
/// operation, in milliseconds.
pub const BRIDGE_TOPIC_RETRY_MS : Int64 = 5000L

///|
/// Maximum number of MoQ-to-ROS publisher slots.
pub const BRIDGE_MAX_MOQ_TO_ROS : Int32 = 1024

///|
/// Maximum number of ROS-to-MoQ subscription slots.
pub const BRIDGE_MAX_ROS_TO_MOQ : Int32 = 1024

///|
/// Maximum number of concurrently open MoQ Object streams.
pub const BRIDGE_MAX_IN_FLIGHT : Int32 = 16

///|
/// Maximum number of remembered terminal stream ids.
pub const BRIDGE_MAX_PENDING_TERMINAL_STREAMS : Int32 = 1024

///|
/// Maximum number of timed-out OpenObject command ids remembered so a late
/// ObjectGroupOpened result can still abort its writer.
pub const BRIDGE_MAX_EXPIRED_OPEN_COMMANDS : Int32 = 1024

///|
/// Initial reconnect delay after a failed MoQ session, in milliseconds.
pub const BRIDGE_RECONNECT_MIN_MS : Int64 = 500L

///|
/// Maximum reconnect delay after a failed MoQ session, in milliseconds.
pub const BRIDGE_RECONNECT_MAX_MS : Int64 = 30000L

///|
/// Maximum time spent draining queued payloads after cancellation, in
/// milliseconds.
pub const BRIDGE_SHUTDOWN_DRAIN_MS : Int64 = 500L

///|
/// One DDS endpoint as observed by the driver.
///
/// `topic_name` and `type_name` are DDS names. `type_hash` is the advertised
/// type hash, or the empty string when none was advertised.
pub(all) struct DdsEndpointInfo {
  topic_name : String
  type_name : String
  type_hash : Result[String, @errors.RosError]
  qos : Result[@rmw.Qos, @errors.RosError]
}

///|
/// Snapshot of the participant discovery graph, with handles already
/// converted to plain values.
pub(all) struct DdsGraphSnapshot {
  publications : Array[DdsEndpointInfo]
  subscriptions : Array[DdsEndpointInfo]
}

///|
/// Static bridge configuration used by the pure state machine.
pub(all) struct BridgeCoreConfig {
  namespace_field : String
  ros_topics : Array[String]
  moq_tracks : Array[String]
  all_topics : Bool
  all_tracks : Bool
}

///|
/// Meaningful MoQ operation failure classes that change bridge behavior.
pub(all) enum MoqFailureClass {
  SubscriptionNotAccepted
  ObjectStreamNotReady
  Other
  SessionFatal
  LocalPayload
}

///|
pub(all) enum MoqFailureDisposition {
  /// Retry the operation for the affected topic after a short delay.
  RetryableTopic
  /// The MoQ session cannot continue; emit FailSession so the driver reconnects.
  SessionFatal
  /// The payload or operation failed locally (encoding, buffer limit, misuse).
  /// Drop only that payload/operation, log once per episode, and keep the topic
  /// forwarding.
  DropPayload
}

///|
/// A failed MoQ operation with the driver's classification and message.
pub(all) struct MoqFailure {
  class : MoqFailureClass
  message : String
}

///|
pub fn MoqFailureClass::disposition(
  self : MoqFailureClass,
) -> MoqFailureDisposition {
  match self {
    SessionFatal => SessionFatal
    LocalPayload => DropPayload
    SubscriptionNotAccepted | ObjectStreamNotReady | Other => RetryableTopic
  }
}

///|
pub fn MoqFailure::disposition(self : MoqFailure) -> MoqFailureDisposition {
  self.class.disposition()
}

///|
/// Build a MoqFailure from a moq-mbt SessionError, mapping connection-closing
/// session errors to SessionFatal, local encoding/buffer/misuse errors to
/// LocalPayload, and transient or rejected per-topic conditions to Other
/// (retryable). The driver can use this for
/// `@driver.SessionOperationError::Session(error)` values.
pub fn MoqFailure::from_session_error(
  error : @session.SessionError,
) -> MoqFailure {
  let class = match error {
    SubscriptionNotAccepted => SubscriptionNotAccepted
    ObjectStreamNotReady => ObjectStreamNotReady
    Handshake(_)
    | Decode(_)
    | SessionClosed
    | SessionDraining
    | HandshakeNotComplete => SessionFatal
    Encoding(_) | BufferLimitExceeded => LocalPayload
    RequestUpdatePending => Other
    Track(_) => Other
    _ =>
      match error.disposition() {
        ConnectionClose(_) => SessionFatal
        LocalMisuse | EncodeFailure => LocalPayload
        _ => Other
      }
  }
  { class, message: error.message(), }
}

///|
/// Whether a msquic transport status describes a permanent TLS, certificate,
/// ALPN/version negotiation, or protocol failure. msquic encodes TLS alerts and
/// certificate errors at or above `TLS_ERROR_BASE` (200000000); below that the
/// POSIX errno values differ between Linux and macOS. Timeouts, connection
/// refusal, unreachable peers, idle closes, and internal/aborted failures stay
/// retryable.
pub fn transport_status_is_permanent(status : Int32) -> Bool {
  if status >= 200000000 {
    return true
  }
  match @async.platform {
    Linux =>
      status == 126 ||
      status == 103 ||
      status == 92 ||
      status == 93 ||
      status == 71
    MacOS =>
      status == 126 ||
      status == 53 ||
      status == 42 ||
      status == 43 ||
      status == 100
    _ => false
  }
}

///|
/// Whether a MoQ session end is terminal (a permanent transport/TLS failure)
/// rather than a retryable close. Local and peer closes are retryable; a
/// transport failure is terminal only when its backend status is permanent.
pub fn session_end_is_terminal(end : @session.SessionEnd) -> Bool {
  match end {
    Local(_, _) | Peer(_) => false
    Transport(failure) =>
      match failure {
        Backend(code) => transport_status_is_permanent(code.to_int())
        Closed | Unavailable | QueueOverflow | Internal => false
        @session.TransportFailure::.. => false
      }
    @session.SessionEnd::.. => false
  }
}

///|
/// Result of a MoQ operation command. `Skipped` means the driver did not call
/// the session operation, for example because the session was backpressured.
pub(all) enum MoqResult[T] {
  Completed(T)
  Failed(MoqFailure)
  Skipped
}

///|
/// Outcome of sending one queued payload through a MoQ Object writer.
pub(all) enum MoqObjectSendOutcome {
  Sent
  SendFailed(MoqFailureClass, String)
  FinishFailed(MoqFailureClass, String)
}

///|
/// Input event for the bridge state machine. All time-dependent behavior uses
/// the explicit `now_ms` in the event, in milliseconds on a monotonic clock.
///
/// Result events that can schedule a retry or discovery deadline carry
/// `now_ms`, and the state machine uses that result event's `now_ms` (not the
/// time the command was issued) for any deadline it updates. Result events
/// that only acknowledge an operation or emit a log carry no `now_ms`.
/// Drivers may deliver results later than the command; pending-command guards
/// prevent duplicate work for the same topic or track while a result is
/// outstanding, and slot generations discard results for retired or reused
/// slots.
///
/// Tuple fields are positional and documented on each variant.
pub(all) enum BridgeInput {
  /// (now_ms, snapshot)
  Start(Int64, DdsGraphSnapshot)
  /// (now_ms, snapshot)
  DdsGraphSnapshot(Int64, DdsGraphSnapshot)
  /// (now_ms, command_id, result)
  DdsSubscriptionResult(Int64, UInt64, Result[Unit, @errors.RosError])
  /// (now_ms, command_id, result)
  DdsPublisherResult(Int64, UInt64, Result[Unit, @errors.RosError])
  /// (command_id, payloads or error)
  SubscriptionPolled(UInt64, Result[Array[Bytes], @errors.RosError])
  /// (now_ms, notice, snapshot for peer publication discovery)
  MoqNotice(Int64, @session.SessionNotice, DdsGraphSnapshot?)
  /// (now_ms, purpose, stream)
  MoqStreamOpened(Int64, @session.StreamPurpose, @session.StreamId)
  /// (backpressured, failed)
  MoqStatus(Bool, Bool)
  /// (now_ms, command_id, result)
  TrackAliasResult(Int64, UInt64, MoqResult[@session.TrackAlias])
  /// (now_ms, command_id, result)
  PublishTrackResult(Int64, UInt64, MoqResult[@session.RequestId])
  /// (now_ms, command_id, result)
  SubscribeTrackResult(Int64, UInt64, MoqResult[@session.RequestId])
  /// (now_ms, command_id, result)
  SubscribeTracksResult(Int64, UInt64, MoqResult[@session.RequestId])
  /// (now_ms, command_id, result)
  ObjectGroupOpened(Int64, UInt64, MoqResult[@session.ObjectStreamToken])
  /// (now_ms, command_id, outcome)
  ObjectSendResult(Int64, UInt64, MoqObjectSendOutcome)
  /// (command_id, result)
  RequestCancelResult(UInt64, MoqResult[Unit])
  /// (command_id, result)
  PublicationAcceptResult(UInt64, MoqResult[Unit])
  /// (command_id, result)
  PublicationRejectResult(UInt64, MoqResult[Unit])
  /// (command_id, result)
  SubscriptionUpdateAcceptResult(UInt64, MoqResult[Unit])
  /// (result)
  UnusedObjectStreamAborted(MoqResult[Unit])
  /// (now_ms, command_id, sent count, error message)
  MoqToRosPublished(Int64, UInt64, Int32, String?)
  PollSubscriptions
  /// (now_ms)
  Tick(Int64)
  /// (now_ms) Reset MoQ-side session state while keeping DDS endpoints and
  /// queues; used before reconnecting a dropped MoQ session.
  SessionReset(Int64)
  /// (now_ms)
  DrainTick(Int64)
  /// (now_ms)
  ShutdownRequested(Int64)
}

///|
/// Output command produced by the bridge state machine. The driver executes
/// these against DDS, MoQ, and stderr, then feeds the results back as input
/// events.
///
/// Tuple fields are positional and documented on each variant.
pub(all) enum BridgeCommand {
  /// (message)
  Log(String)
  /// (command_id) Remove a command that the driver has not executed yet from
  /// its deferred queue. The core timed out, retired, or reset the pending
  /// command and will ignore any later result for this id.
  AbandonCommand(UInt64)
  /// (error)
  Fail(@errors.RosError)
  /// (error) Retryable session failure; the driver reconnects with backoff.
  FailSession(@errors.RosError)
  /// (command_id, slot, options)
  CreateSubscription(UInt64, Int32, @rmw.SubscriptionOptions)
  /// (slot)
  CloseSubscription(Int32)
  /// (command_id, slot, options)
  CreatePublisher(UInt64, Int32, @rmw.PublisherOptions)
  /// (slot)
  ClosePublisher(Int32)
  /// (command_id, slot, max_samples)
  PollSubscription(UInt64, Int32, Int32)
  /// (command_id, slot, payloads)
  PublishToRos(UInt64, Int32, Array[Bytes])
  /// (command_id, slot)
  AllocateTrackAlias(UInt64, Int32)
  /// (command_id, slot, track, alias)
  PublishTrack(UInt64, Int32, @protocol.TrackName, @session.TrackAlias)
  /// (command_id, slot, track, parameters)
  SubscribeTrack(
    UInt64,
    Int32,
    @protocol.TrackName,
    Array[@protocol.MessageParameter],
  )
  /// (command_id, namespace)
  SubscribeTracks(UInt64, @protocol.TrackNamespace)
  /// (command_id, request_id)
  CancelRequest(UInt64, @session.RequestId)
  /// (command_id, request)
  AcceptPublication(UInt64, @session.InboundRequest)
  /// (command_id, request, error)
  RejectPublication(
    UInt64,
    @session.InboundRequest,
    @protocol.RequestErrorMessage,
  )
  /// (command_id, update, response)
  AcceptSubscriptionUpdate(
    UInt64,
    @session.InboundRequestUpdate,
    @protocol.RequestOkMessage,
  )
  /// (command_id, slot, stream, payload)
  OpenObjectGroup(UInt64, Int32, @session.StreamId, Bytes)
  /// (command_id, token, stream, payload)
  SendObject(UInt64, @session.ObjectStreamToken, @session.StreamId, Bytes)
  /// (token, reset_code)
  AbortInFlightObject(@session.ObjectStreamToken, UInt64)
  /// (stream, reset_code)
  AbortUnusedObjectStream(@session.StreamId, UInt64)
  /// (token)
  ReleaseObjectWriter(@session.ObjectStreamToken)
  /// (now_ms)
  ScanDdsGraph(Int64)
}
