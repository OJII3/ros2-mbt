///|
/// One local publisher matched to one discovered remote subscription.
priv struct CoreWriterTarget {
  endpoint_guid : @rtps_core.Guid
  remote_prefix : @rtps_core.GuidPrefix
  mut destinations : Array[@rtps_core.Locator]
  writer : CoreWriter
  mut next_heartbeat_ms : Int64?
}

///|
/// Pure RTPS writer state for one matched remote subscription.
priv enum CoreWriter {
  Reliable(@rtps_core.ReliableDataWriterState)
  BestEffort(@rtps_core.DataWriterState)
}

///|
/// One local publisher and its matched remote subscriptions.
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
  mut replay_pending : Bool
  mut targets : Array[CoreWriterTarget]
  mut closed : Bool
}

///|
/// One local subscription matched to one discovered remote publication.
priv struct CoreReaderTarget {
  endpoint_guid : @rtps_core.Guid
  mut destinations : Array[@rtps_core.Locator]
  reader : CoreReader
}

///|
/// Pure RTPS reader state for one matched remote publication.
priv enum CoreReader {
  Reliable(@rtps_core.ReliableReaderSessionState)
  BestEffort(@rtps_core.DataReaderState)
}

///|
/// One local subscription, its buffered samples, and matched remote
/// publications.
priv struct CoreSubscription {
  id : UInt64
  endpoint_guid : @rtps_core.Guid
  dds_topic_name : String
  dds_type_name : String
  sedp_qos : @rtps_discovery.SedpQos
  type_hash : String
  queue_capacity : Int32
  drop_oldest : Bool
  mut queue : Array[Bytes]
  mut targets : Array[CoreReaderTarget]
  mut closed : Bool
}

///|
/// Maximum number of unmatched user datagrams retained while discovery
/// creates the reader or writer target that can consume them.
const DDS_CORE_PENDING_UNMATCHED_CAPACITY : Int32 = 64

///|
/// One user-socket datagram that matched no local target when it arrived.
priv struct CorePendingUserDatagram {
  message : @rtps_core.Message
  source : @rtps_core.Locator
}

///|
/// Last SEDP metadata replayed to one discovered participant, so repeated
/// SPDP refreshes with unchanged metadata do not replay the SEDP history.
priv struct CoreReplayedSedp {
  participant_guid : @rtps_core.Guid
  metadata : Bytes
}

///|
/// One service request issued by a client, tracked until its response is
/// consumed, the request is cancelled, the request expires, or the client
/// closes.
priv struct CoreServiceIssuedRequest {
  token : Bytes
  deadline_ms : Int64?
  mut expired : Bool
}

///|
/// One service request retained by a service server until `take_request_now`.
priv struct CoreServicePendingRequest {
  payload : Bytes
  token : Bytes
}

///|
/// One matched service response retained by a service client until
/// `take_response_now`.
priv struct CoreServicePendingResponse {
  token : Bytes
  payload : Bytes
}

///|
/// One local service client: a request publisher and a response subscription.
priv struct CoreServiceClient {
  id : UInt64
  request_publisher_id : UInt64
  response_subscription_id : UInt64
  payload_client_id : UInt64
  response_reader_guid : @rtps_core.Guid
  mut issued : Array[CoreServiceIssuedRequest]
  mut consumed : Array[Bytes]
  mut responses : Array[CoreServicePendingResponse]
  mut closed : Bool
}

///|
/// One local service server: a request subscription and a response publisher.
priv struct CoreServiceServer {
  id : UInt64
  request_subscription_id : UInt64
  response_publisher_id : UInt64
  mut pending_requests : Array[CoreServicePendingRequest]
  mut issued : Array[Bytes]
  mut responded : Array[Bytes]
  mut closed : Bool
}
