///|
priv struct CoreWriterTarget {
  endpoint_guid : @rtps_core.Guid
  remote_prefix : @rtps_core.GuidPrefix
  mut destinations : Array[@rtps_core.Locator]
  writer : CoreWriter
  mut next_heartbeat_ms : Int64?
  mut pending_replay : Bool
}

///|
priv enum CoreWriter {
  Reliable(@rtps_core.ReliableDataWriterState)
  BestEffort(@rtps_core.DataWriterState)
}

///|
priv struct CorePublisherSample {
  sequence_number : Int64
  payload : Bytes
  write_time_ms : Int64
  bytes : Int32
  related_sample_identity : @rtps_core.SampleIdentity?
}

///|
priv struct CorePublisher {
  id : UInt64
  endpoint_guid : @rtps_core.Guid
  /// Whether `endpoint_guid` uses an entity key taken from the core's
  /// allocator. Endpoints registered with a caller-supplied entity id do not
  /// own their key, so closing them does not return it to the free list.
  owns_entity_key : Bool
  dds_topic_name : String
  dds_type_name : String
  sedp_qos : @rtps_discovery.SedpQos
  type_hash : String
  history_policy : @rtps_core.ReliableWriterHistoryPolicy
  max_history_samples : Int32
  max_history_bytes : Int32
  lifespan_ns : Int64?
  mut next_sequence_number : Int64
  mut history : Array[CorePublisherSample]
  mut targets : Array[CoreWriterTarget]
}

///|
priv struct CoreReaderTarget {
  endpoint_guid : @rtps_core.Guid
  mut destinations : Array[@rtps_core.Locator]
  reader : CoreReader
  /// Control plans whose messages were queued but whose send result has not
  /// been reported yet. A plan is committed only when every effect of the
  /// plan was sent, and is dropped otherwise.
  mut pending_control_plans : Array[CoreReaderControlPlanState]
}

///|
priv struct CoreReaderControlPlanState {
  plan_id : UInt64
  plan : @rtps_core.ReliableReaderSessionPlan
  mut outstanding : Int32
  mut failed : Bool
}

///|
/// What the core does when an effect's send result is reported as a failure.
priv enum CoreEffectRecovery {
  /// Retry the same datagram after `CORE_SEND_RETRY_DELAY_MS` while the given
  /// number of retries remains.
  RetrySend(Int32)
  /// Re-arm the heartbeat deadline of the reliable writer target named by the
  /// publisher id and remote endpoint guid.
  WriterHeartbeat(UInt64, @rtps_core.Guid)
  /// Commit the reader control plan named by the subscription id, remote
  /// endpoint guid, and plan id once all of its effects were sent.
  ReaderControlPlan(UInt64, @rtps_core.Guid, UInt64)
  /// Record the failure only.
  Record
}

///|
/// An effect whose send result has not been reported yet.
priv struct CorePendingEffect {
  socket : CoreSocket
  destination : @rtps_core.Locator
  bytes : Bytes
  recovery : CoreEffectRecovery
}

///|
/// A failed datagram waiting to be sent again at `at_ms`.
priv struct CorePendingRetry {
  at_ms : Int64
  socket : CoreSocket
  destination : @rtps_core.Locator
  bytes : Bytes
  remaining : Int32
}

///|
priv enum CoreReader {
  Reliable(@rtps_core.ReliableReaderSessionState)
  BestEffort(@rtps_core.DataReaderState)
}

///|
priv struct CoreQueuedSample {
  payload : Bytes
  info : SampleInfo
  expires_at_ns : Int64?
}

///|
/// The consumer that owns a local subscription.
///
/// A subscription keeps one role for its whole life and received samples are
/// routed by that role, so adding a kind of subscription adds a role instead
/// of another search in the receive path.
priv enum CoreSubscriptionRole {
  /// A user or internal subscription whose samples are queued for `take_now`.
  UserTopic
  /// The node's `ros_discovery_info` subscription, whose samples update the
  /// local ROS graph.
  Graph
  /// A service client's response subscription, whose samples are matched
  /// against the client's issued request tokens.
  ClientResponse
  /// A service server's request subscription, whose samples are queued for
  /// the server.
  ServerRequest
}

///|
priv struct CoreSubscription {
  id : UInt64
  endpoint_guid : @rtps_core.Guid
  /// Whether `endpoint_guid` uses an entity key taken from the core's
  /// allocator. Endpoints registered with a caller-supplied entity id do not
  /// own their key, so closing them does not return it to the free list.
  owns_entity_key : Bool
  dds_topic_name : String
  dds_type_name : String
  sedp_qos : @rtps_discovery.SedpQos
  type_hash : String
  queue_capacity : Int32
  drop_oldest : Bool
  lifespan_ns : Int64?
  /// The consumer that owns this subscription. It is fixed when the
  /// subscription is registered and selects how received samples are routed.
  role : CoreSubscriptionRole
  queue : Array[CoreQueuedSample]
  mut targets : Array[CoreReaderTarget]
}

///|
const DDS_CORE_PENDING_UNMATCHED_CAPACITY : Int32 = 64

///|
priv struct CorePendingUserDatagram {
  message : @rtps_core.Message
  source : @rtps_core.Locator
}

///|
priv struct CoreReplayedSedp {
  participant_guid : @rtps_core.Guid
  metadata : Bytes
}

///|
priv struct CoreServiceIssuedRequest {
  token : Bytes
  deadline_ms : Int64?
  mut expired : Bool
}

///|
priv struct CoreServicePendingRequest {
  payload : Bytes
  token : Bytes
  info : SampleInfo
  expires_at_ns : Int64?
}

///|
priv struct CoreServicePendingResponse {
  token : Bytes
  payload : Bytes
  info : SampleInfo
  expires_at_ns : Int64?
}

///|
priv struct CoreServiceClient {
  id : UInt64
  request_publisher_id : UInt64
  response_subscription_id : UInt64
  payload_client_id : UInt64
  request_writer_guid : @rtps_core.Guid
  response_reader_guid : @rtps_core.Guid
  issued : Array[CoreServiceIssuedRequest]
  consumed : Array[Bytes]
  responses : Array[CoreServicePendingResponse]
  mut matched_count : Int32
}

///|
priv struct CoreServiceServer {
  id : UInt64
  request_subscription_id : UInt64
  response_publisher_id : UInt64
  request_reader_guid : @rtps_core.Guid
  response_writer_guid : @rtps_core.Guid
  pending_requests : Array[CoreServicePendingRequest]
  issued : Array[Bytes]
  responded : Array[Bytes]
  mut matched_count : Int32
}
