///|
/// One local publisher matched to one discovered remote subscription.
priv struct CoreWriterTarget {
  endpoint_guid : @rtps_core.Guid
  remote_prefix : @rtps_core.GuidPrefix
  destinations : Array[@rtps_core.Locator]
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
  topic : @ros_types.RosTopic
  sedp_qos : @rtps_discovery.SedpQos
  type_hash : String
  history_policy : @rtps_core.ReliableWriterHistoryPolicy
  max_history_samples : Int32
  max_history_bytes : Int32
  mut next_sequence_number : Int64
  mut targets : Array[CoreWriterTarget]
  mut closed : Bool
}

///|
/// One local subscription matched to one discovered remote publication.
priv struct CoreReaderTarget {
  endpoint_guid : @rtps_core.Guid
  destinations : Array[@rtps_core.Locator]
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
  topic : @ros_types.RosTopic
  sedp_qos : @rtps_discovery.SedpQos
  queue_capacity : Int32
  drop_oldest : Bool
  mut queue : Array[Bytes]
  mut targets : Array[CoreReaderTarget]
  mut closed : Bool
}

///|
/// Last SEDP metadata replayed to one discovered participant, so repeated
/// SPDP refreshes with unchanged metadata do not replay the SEDP history.
priv struct CoreReplayedSedp {
  participant_guid : @rtps_core.Guid
  metadata : Bytes
}
