///|
priv struct RosToMoqState {
  topic : String
  track : @protocol.TrackName
  dynamic : Bool
  queue : Array[Bytes]
  mut request_stream : @session.StreamId?
  mut publish_accepted : Bool
  mut forwarding_enabled : Bool
  mut terminal : Bool
  mut retry_after_ms : Int64
  mut republish_after_ms : Int64
  mut generation : UInt64
  mut object_failure_reported : Bool
  mut drop_reported : Bool
}

///|
priv struct MoqToRosState {
  track_name : String
  track : @protocol.TrackName
  mut active : Bool
  dynamic : Bool
  queue : Array[Bytes]
  mut request_stream : @session.StreamId?
  mut retry_after_ms : Int64
  mut subscribe_after_ms : Int64
  mut failure_reported : Bool
  mut drop_reported : Bool
  mut generation : UInt64
}

///|
priv struct InFlightObject {
  publisher_index : Int32
  generation : UInt64
  token : @session.ObjectStreamToken
  payload : Bytes
  mut object_stream : @session.StreamId?
  mut deadline_ms : Int64
}

///|
#derive(Eq, Hash)
priv struct PendingSlotKey {
  slot : Int32
  generation : UInt64
}

///|
priv enum SetupPhase {
  RosTopics
  MoqTracks
  Done
}

///|
priv enum PendingCommand {
  // (slot, ros_name, track, dynamic)
  SetupSubscription(Int32, String, @protocol.TrackName, Bool)
  // (slot, track_name, track, dynamic)
  SetupPublisher(Int32, String, @protocol.TrackName, Bool)
  // (slot, ros_name, track, publications, conflicted, next_index)
  DynamicSubscription(
    Int32,
    String,
    @protocol.TrackName,
    Array[DdsEndpointInfo],
    Map[String, Bool],
    Int32,
  )
  // (slot, track_name, track, request)
  PeerPublisherCreate(
    Int32,
    String,
    @protocol.TrackName,
    @session.InboundRequest,
  )
  PeerPublisherAccept(
    Int32,
    String,
    @protocol.TrackName,
    @session.InboundRequest,
    Int32,
  )
  // (slot)
  PublishAlias(Int32, UInt64)
  // (slot, generation)
  PublishTrack(Int32, UInt64)
  // (slot, generation)
  SubscribeTrack(Int32, UInt64)
  SubscribeTracks
  // (slot, payload, stream, generation, deadline_ms)
  OpenObject(Int32, Bytes, @session.StreamId, UInt64, Int64)
  // (slot, token, payload, stream, generation)
  SendObject(
    Int32,
    @session.ObjectStreamToken,
    Bytes,
    @session.StreamId,
    UInt64,
  )
  CancelRequest(@session.RequestId, String?, Int32)
  AcceptReusedPublication(Int32, String, @session.InboundRequest, UInt64, Int32)
  RejectPublication(
    @session.InboundRequest,
    @protocol.RequestErrorMessage,
    Int32,
  )
  AcceptSubscriptionUpdate(UInt64, @session.InboundRequestUpdate, Bool, Int32)
  // (slot, generation)
  PollSubscription(Int32, UInt64)
  // (slot, generation, payloads)
  PublishToRos(Int32, UInt64, Array[Bytes])
}

///|
/// Pure bridge state machine.
///
/// The state machine owns queues, retry timers, discovery decisions, and
/// request/slot mappings. It never holds DDS or MoQ handles, never reads a
/// clock, and never sleeps; drivers feed events with explicit timestamps and
/// execute the returned commands.
struct BridgeCore {
  config : BridgeCoreConfig
  ros_to_moq : Array[RosToMoqState]
  moq_to_ros : Array[MoqToRosState]
  publish_requests : Map[UInt64, Int32]
  subscribe_requests : Map[UInt64, Int32]
  local_subscribe_requests : Map[UInt64, Int32]
  publish_request_slots : Map[Int32, Int32]
  subscribe_request_slots : Map[Int32, Int32]
  local_subscribe_request_slots : Map[Int32, Int32]
  in_flight : Array[InFlightObject]
  in_flight_publisher_counts : Map[Int32, Int32]
  terminal_request_ids : Map[UInt64, Bool]
  terminal_request_order : Array[UInt64]
  pending_commands : Map[UInt64, PendingCommand]
  pending_deadlines : Map[UInt64, Int64]
  expired_open_commands : Map[UInt64, Bool]
  expired_open_order : Array[UInt64]
  pending_publish_slots : Map[PendingSlotKey, Int32]
  pending_subscribe_slots : Map[PendingSlotKey, Int32]
  pending_open_slots : Map[PendingSlotKey, Int32]
  pending_poll_slots : Map[PendingSlotKey, Int32]
  pending_publish_to_ros_slots : Map[PendingSlotKey, Int32]
  pending_send_slots : Map[PendingSlotKey, Int32]
  pending_subscription_slots : Map[Int32, Int32]
  pending_subscription_topics : Map[String, Int32]
  pending_publisher_slots : Map[Int32, Int32]
  pending_publisher_tracks : Map[String, Int32]
  pending_send_token_ids : Map[UInt64, UInt64]
  mut pending_subscribe_tracks_count : Int32
  mut pending_open_commands_count : Int32
  mut pending_send_count : Int32
  mut pending_publish_to_ros_count : Int32
  mut buffered_bytes_total : Int64
  mut buffered_count_total : Int64
  mut queued_ros_sample_count : Int32
  ros_topic_slots : Map[String, Int32]
  moq_to_ros_track_slots : Map[String, Int32]
  mut next_command_id : UInt64
  mut next_generation : UInt64
  mut next_publisher : Int32
  reported_conflicts : Map[String, Bool]
  auto_topic_retry_after : Map[String, Int64]
  mut subscribe_tracks_active : Bool
  mut subscribe_tracks_failure_reported : Bool
  mut subscribe_tracks_retry_after_ms : Int64
  mut subscribe_tracks_request_id : UInt64?
  mut subscribe_tracks_stream : @session.StreamId?
  mut ros_to_moq_capacity_reported : Bool
  mut session_backpressured : Bool
  mut session_failed : Bool
  mut next_topic_scan_ms : Int64
  mut setup_phase : SetupPhase
  mut setup_index : Int32
  mut setup_snapshot : DdsGraphSnapshot
  mut shutting_down : Bool
  mut shutdown_deadline_ms : Int64
  mut last_now_ms : Int64
}

///|
/// Create a bridge state machine with empty queues and no active slots.
pub fn BridgeCore::new(config : BridgeCoreConfig) -> BridgeCore {
  {
    config,
    ros_to_moq: [],
    moq_to_ros: [],
    publish_requests: {},
    subscribe_requests: {},
    local_subscribe_requests: {},
    publish_request_slots: {},
    subscribe_request_slots: {},
    local_subscribe_request_slots: {},
    in_flight: [],
    in_flight_publisher_counts: {},
    terminal_request_ids: {},
    terminal_request_order: [],
    pending_commands: {},
    pending_deadlines: {},
    expired_open_commands: {},
    expired_open_order: [],
    pending_publish_slots: {},
    pending_subscribe_slots: {},
    pending_open_slots: {},
    pending_poll_slots: {},
    pending_publish_to_ros_slots: {},
    pending_send_slots: {},
    pending_subscription_slots: {},
    pending_subscription_topics: {},
    pending_publisher_slots: {},
    pending_publisher_tracks: {},
    pending_send_token_ids: {},
    pending_subscribe_tracks_count: 0,
    pending_open_commands_count: 0,
    pending_send_count: 0,
    pending_publish_to_ros_count: 0,
    buffered_bytes_total: 0L,
    buffered_count_total: 0L,
    queued_ros_sample_count: 0,
    ros_topic_slots: {},
    moq_to_ros_track_slots: {},
    next_command_id: 1UL,
    next_generation: 1UL,
    next_publisher: 0,
    reported_conflicts: {},
    auto_topic_retry_after: {},
    subscribe_tracks_active: false,
    subscribe_tracks_failure_reported: false,
    subscribe_tracks_retry_after_ms: 0L,
    subscribe_tracks_request_id: None,
    subscribe_tracks_stream: None,
    ros_to_moq_capacity_reported: false,
    session_backpressured: false,
    session_failed: false,
    next_topic_scan_ms: 0L,
    setup_phase: Done,
    setup_index: 0,
    setup_snapshot: { publications: [], subscriptions: [], },
    shutting_down: false,
    shutdown_deadline_ms: 0L,
    last_now_ms: 0L,
  }
}

///|
/// Whether the explicit ROS topic and MoQ track setup has completed.
pub fn BridgeCore::setup_complete(self : BridgeCore) -> Bool {
  self.setup_phase is Done
}

///|
fn ros_to_moq_publisher_can_send(publisher : RosToMoqState) -> Bool {
  !publisher.terminal &&
  publisher.publish_accepted &&
  publisher.forwarding_enabled &&
  publisher.request_stream is Some(_)
}

///|
fn BridgeCore::alloc_command_id(self : BridgeCore) -> UInt64 {
  let id = self.next_command_id
  self.next_command_id = self.next_command_id + 1UL
  id
}

///|
fn BridgeCore::alloc_generation(self : BridgeCore) -> UInt64 {
  let id = self.next_generation
  self.next_generation = self.next_generation + 1UL
  id
}

///|
/// Process one input event and return the commands the driver must execute.
pub fn BridgeCore::handle(
  self : BridgeCore,
  input : BridgeInput,
) -> Array[BridgeCommand] {
  let out : Array[BridgeCommand] = []
  match input {
    Start(now_ms, snapshot) => {
      self.last_now_ms = now_ms
      self.setup_snapshot = snapshot
      self.setup_phase = RosTopics
      self.setup_index = 0
      self.advance_setup(now_ms, out)
    }
    DdsGraphSnapshot(now_ms, snapshot) => {
      self.last_now_ms = now_ms
      self.on_graph_snapshot(now_ms, snapshot, out)
    }
    DdsSubscriptionResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_dds_subscription_result(now_ms, command_id, result, out)
    }
    DdsPublisherResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_dds_publisher_result(now_ms, command_id, result, out)
    }
    SubscriptionPolled(command_id, result) =>
      self.on_poll_result(command_id, result, out)
    MoqNotice(now_ms, notice, snapshot) => {
      self.last_now_ms = now_ms
      self.handle_bridge_notice(notice, snapshot, now_ms, out)
    }
    MoqStreamOpened(now_ms, purpose, stream) => {
      self.last_now_ms = now_ms
      self.handle_opened_stream(now_ms, purpose, stream, out)
    }
    MoqStreamTerminal(now_ms, stream, purpose, reset) => {
      self.last_now_ms = now_ms
      self.handle_stream_terminal(stream, purpose, reset, now_ms, out)
    }
    MoqStatus(backpressured, failed) => {
      self.session_backpressured = backpressured
      self.session_failed = failed
    }
    TrackAliasResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_track_alias_result(now_ms, command_id, result, out)
    }
    PublishTrackResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_publish_track_result(now_ms, command_id, result, out)
    }
    SubscribeTrackResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_subscribe_track_result(now_ms, command_id, result, out)
    }
    SubscribeTracksResult(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_subscribe_tracks_result(now_ms, command_id, result, out)
    }
    ObjectGroupOpened(now_ms, command_id, result) => {
      self.last_now_ms = now_ms
      self.on_open_object_result(now_ms, command_id, result, out)
    }
    ObjectSendResult(now_ms, command_id, outcome) => {
      self.last_now_ms = now_ms
      self.on_send_object_result(now_ms, command_id, outcome, out)
    }
    RequestCancelResult(command_id, result) =>
      self.on_cancel_request_result(command_id, result, out)
    PublicationAcceptResult(command_id, result) =>
      self.on_publication_accept_result(command_id, result, out)
    PublicationRejectResult(command_id, result) =>
      self.on_publication_reject_result(command_id, result, out)
    SubscriptionUpdateAcceptResult(command_id, result) =>
      self.on_subscription_update_result(command_id, result, out)
    UnusedObjectStreamAborted(result) =>
      match result {
        Failed(failure) =>
          match failure.disposition() {
            SessionFatal =>
              out.push(
                FailSession(
                  @errors.RosError::io(
                    "MoQ session failure: " + failure.message,
                  ),
                ),
              )
            _ =>
              out.push(
                Log(
                  "bridge: could not abort an unused MoQ Object stream: " +
                  failure.message,
                ),
              )
          }
        _ => ()
      }
    MoqToRosPublished(now_ms, command_id, sent, error) => {
      self.last_now_ms = now_ms
      self.on_moq_to_ros_published(now_ms, command_id, sent, error, out)
    }
    PollSubscriptions => self.poll_subscriptions(out)
    Tick(now_ms) => {
      self.last_now_ms = now_ms
      self.tick(now_ms, out)
    }
    SessionReset(now_ms) => {
      self.last_now_ms = now_ms
      self.reset_session(now_ms, out)
    }
    DrainTick(now_ms) => {
      self.last_now_ms = now_ms
      self.drain_tick(now_ms, out)
    }
    ShutdownRequested(now_ms) => {
      self.last_now_ms = now_ms
      self.shutting_down = true
      self.shutdown_deadline_ms = now_ms + BRIDGE_SHUTDOWN_DRAIN_MS
      self.discard_unsendable_ros_queues(out)
    }
  }
  out
}
