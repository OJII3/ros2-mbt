///|
priv struct CoreWriterTarget {
  endpoint_guid : @rtps_core.Guid
  remote_prefix : @rtps_core.GuidPrefix
  mut destinations : Array[@rtps_core.Locator]
  writer : CoreWriter
  mut next_heartbeat_ms : Int64?
  /// Set when the target joined after the publisher already retained a
  /// transient-local sample; only this target receives the replay.
  mut pending_replay : Bool
}

///|
priv enum CoreWriter {
  Reliable(@rtps_core.ReliableDataWriterState)
  BestEffort(@rtps_core.DataWriterState)
}

///|
priv struct CorePublisher {
  id : UInt64
  endpoint_guid : @rtps_core.Guid
  dds_topic_name : String
  dds_type_name : String
  sedp_qos : @rtps_discovery.SedpQos
  type_hash : String
  history_policy : @rtps_core.ReliableWriterHistoryPolicy
  max_history_samples : Int32
  max_history_bytes : Int32
  mut next_sequence_number : Int64
  mut last_payload : Bytes?
  mut last_payload_sequence : Int64?
  mut targets : Array[CoreWriterTarget]
  mut closed : Bool
}

///|
priv struct CoreReaderTarget {
  endpoint_guid : @rtps_core.Guid
  mut destinations : Array[@rtps_core.Locator]
  reader : CoreReader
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
}

///|
priv struct CoreSubscription {
  id : UInt64
  endpoint_guid : @rtps_core.Guid
  dds_topic_name : String
  dds_type_name : String
  sedp_qos : @rtps_discovery.SedpQos
  type_hash : String
  queue_capacity : Int32
  drop_oldest : Bool
  mut queue : Array[CoreQueuedSample]
  mut targets : Array[CoreReaderTarget]
  mut closed : Bool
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
}

///|
priv struct CoreServicePendingResponse {
  token : Bytes
  payload : Bytes
  info : SampleInfo
}

///|
priv struct CoreServiceClient {
  id : UInt64
  request_publisher_id : UInt64
  response_subscription_id : UInt64
  payload_client_id : UInt64
  request_writer_guid : @rtps_core.Guid
  response_reader_guid : @rtps_core.Guid
  mut issued : Array[CoreServiceIssuedRequest]
  mut consumed : Array[Bytes]
  mut responses : Array[CoreServicePendingResponse]
  mut matched_count : Int32
  mut closed : Bool
}

///|
priv struct CoreServiceServer {
  id : UInt64
  request_subscription_id : UInt64
  response_publisher_id : UInt64
  request_reader_guid : @rtps_core.Guid
  response_writer_guid : @rtps_core.Guid
  mut pending_requests : Array[CoreServicePendingRequest]
  mut issued : Array[Bytes]
  mut responded : Array[Bytes]
  mut matched_count : Int32
  mut closed : Bool
}
