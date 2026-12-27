///|
/// The driver owns the actual sockets; the core only names which one is
/// intended so a pure state machine never performs I/O.
pub(all) enum CoreSocket {
  Discovery
  User
}

///|
pub(all) enum EffectKind {
  SendDatagram(CoreSocket, @rtps_core.Locator, Bytes)
}

///|
/// One side effect produced by the core. The id is monotonically increasing
/// and unique for the lifetime of the core, so a driver can correlate an
/// effect with a future send result.
pub(all) struct Effect {
  priv id : UInt64
  priv kind : EffectKind
}

///|
pub fn Effect::id(self : Effect) -> UInt64 {
  self.id
}

///|
pub fn Effect::kind(self : Effect) -> EffectKind {
  self.kind
}

///|
/// One notification produced by the core. Waiting and wakeups belong to the
/// runtime; the core only records what happened.
pub(all) enum Event {
  /// A subscription identified by its id has at least one buffered sample.
  SampleAvailable(UInt64)
  /// A service server identified by its id has at least one buffered request.
  RequestAvailable(UInt64)
  /// A service client identified by its id has a response for the given token.
  ResponseAvailable(UInt64, @rmw.RequestToken)
  /// A service client request identified by its id and token reached its
  /// deadline before its response was consumed.
  RequestExpired(UInt64, @rmw.RequestToken)
  /// A service response arrived for an expired or timed-out request token and
  /// was dropped.
  LateResponseDropped(UInt64, @rmw.RequestToken)
  /// An endpoint identified by its core id now has the given number of matched
  /// remote endpoints. Emitted for publishers, subscriptions, service clients,
  /// and service servers when that count changes.
  Matched(UInt64, Int32)
  /// The local or discovered discovery graph changed.
  GraphChanged
  Closed
  /// An endpoint-scoped operation failed without invalidating the core. The
  /// id is the publisher or subscription id, or 0 for core-level failures.
  EndpointError(UInt64, @errors.RosError)
}

///|
/// Identity and timing metadata of one received sample.
///
/// `writer_gid` is the RTPS GUID of the writer that produced the sample and
/// `sequence_number` is that writer's RTPS sequence number. Timestamps are
/// nanoseconds since the Unix epoch. The source timestamp comes from the RTPS
/// INFO_TS submessage that applies to the sample when one is present; otherwise
/// it equals the reception timestamp.
#derive(Eq, Debug)
pub struct SampleInfo {
  priv writer_gid : @rtps_core.Guid
  priv sequence_number : Int64
  priv source_timestamp_ns : Int64
  priv reception_timestamp_ns : Int64
}

///|
pub fn SampleInfo::new(
  writer_gid : @rtps_core.Guid,
  sequence_number : Int64,
  source_timestamp_ns : Int64,
  reception_timestamp_ns : Int64,
) -> SampleInfo {
  { writer_gid, sequence_number, source_timestamp_ns, reception_timestamp_ns, }
}

///|
pub fn SampleInfo::writer_gid(self : SampleInfo) -> @rtps_core.Guid {
  self.writer_gid
}

///|
pub fn SampleInfo::sequence_number(self : SampleInfo) -> Int64 {
  self.sequence_number
}

///|
pub fn SampleInfo::source_timestamp_ns(self : SampleInfo) -> Int64 {
  self.source_timestamp_ns
}

///|
pub fn SampleInfo::reception_timestamp_ns(self : SampleInfo) -> Int64 {
  self.reception_timestamp_ns
}

///|
/// The identity of a service request: the GUID of the request writer and the
/// request's sequence number. A service response reports the identity of the
/// request it answers so a client can pair them.
#derive(Eq, Debug)
pub struct RequestId {
  priv writer_gid : @rtps_core.Guid
  priv sequence_number : Int64
}

///|
pub fn RequestId::new(
  writer_gid : @rtps_core.Guid,
  sequence_number : Int64,
) -> RequestId {
  { writer_gid, sequence_number, }
}

///|
pub fn RequestId::writer_gid(self : RequestId) -> @rtps_core.Guid {
  self.writer_gid
}

///|
pub fn RequestId::sequence_number(self : RequestId) -> Int64 {
  self.sequence_number
}

///|
/// One taken subscription sample together with its metadata.
#derive(Eq, Debug)
pub struct SubscriptionSample {
  priv payload : Bytes
  priv info : SampleInfo
}

///|
pub fn SubscriptionSample::payload(self : SubscriptionSample) -> Bytes {
  self.payload
}

///|
pub fn SubscriptionSample::info(self : SubscriptionSample) -> SampleInfo {
  self.info
}

///|
/// One taken service request, its correlation token, and its metadata.
///
/// `info()` reports the request's own writer GUID and sequence number, which
/// are also the request identity reported by `request_id()`.
#derive(Eq, Debug)
pub struct ServiceRequestSample {
  priv request : @rmw.ServiceRequest
  priv info : SampleInfo
}

///|
pub fn ServiceRequestSample::request(
  self : ServiceRequestSample,
) -> @rmw.ServiceRequest {
  self.request
}

///|
pub fn ServiceRequestSample::info(self : ServiceRequestSample) -> SampleInfo {
  self.info
}

///|
pub fn ServiceRequestSample::request_id(
  self : ServiceRequestSample,
) -> RequestId {
  RequestId::new(self.info.writer_gid, self.info.sequence_number)
}

///|
/// One taken service response, the identity of the request it answers, and its
/// metadata.
///
/// `sample_info()` describes the response sample itself: the response writer
/// GUID, the response sequence number, and the response timestamps.
#derive(Eq, Debug)
pub struct ServiceResponse {
  priv payload : Bytes
  priv request_id : RequestId
  priv sample_info : SampleInfo
}

///|
pub fn ServiceResponse::payload(self : ServiceResponse) -> Bytes {
  self.payload
}

///|
pub fn ServiceResponse::request_id(self : ServiceResponse) -> RequestId {
  self.request_id
}

///|
pub fn ServiceResponse::sample_info(self : ServiceResponse) -> SampleInfo {
  self.sample_info
}

///|
pub const DEFAULT_SPDP_ANNOUNCE_INTERVAL_MS : Int64 = 1000L

///|
pub const DEFAULT_HEARTBEAT_INTERVAL_MS : Int64 = 1000L

///|
/// `discovery_destination` is the metatraffic destination for SPDP
/// announcements. `user_locator` is the locator advertised in local SEDP
/// endpoints; when absent the participant's first default unicast locator is
/// used.
pub(all) struct DdsCoreConfig {
  participant : @rtps_discovery.SpdpParticipantData
  discovery_destination : @rtps_core.Locator
  discovery_reader_id : @rtps_core.EntityId
  discovery_writer_id : @rtps_core.EntityId
  first_sequence_number : Int64
  user_locator : @rtps_core.Locator?
  /// SPDP announcement interval in milliseconds. Must be positive; smaller
  /// values shorten discovery latency at the cost of more metatraffic.
  spdp_announce_interval_ms : Int64
  /// Reliable writer HEARTBEAT interval in milliseconds. Must be positive;
  /// smaller values shorten retransmission latency at the cost of more
  /// metatraffic.
  heartbeat_interval_ms : Int64
}

///|
/// `spdp_announce_interval_ms` and `heartbeat_interval_ms` are positive
/// millisecond durations that default to 1000 ms.
pub fn DdsCoreConfig::new(
  participant~ : @rtps_discovery.SpdpParticipantData,
  discovery_destination~ : @rtps_core.Locator,
  user_locator? : @rtps_core.Locator,
  spdp_announce_interval_ms~ : Int64 = DEFAULT_SPDP_ANNOUNCE_INTERVAL_MS,
  heartbeat_interval_ms~ : Int64 = DEFAULT_HEARTBEAT_INTERVAL_MS,
) -> Result[DdsCoreConfig, @errors.RosError] {
  let reader_id = match
    @rtps_core.EntityId::new(
      b"\x00\x01\x00",
      @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer_id = match
    @rtps_core.EntityId::new(
      b"\x00\x01\x00",
      @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    participant: participant.copy(),
    discovery_destination,
    discovery_reader_id: reader_id,
    discovery_writer_id: writer_id,
    first_sequence_number: 1L,
    user_locator,
    spdp_announce_interval_ms,
    heartbeat_interval_ms,
  })
}

///|
/// When `discovery_destination` is absent the domain's default SPDP multicast
/// locator is used. When `user_locator` is absent the participant's default
/// unicast locator is advertised. `spdp_announce_interval_ms` and
/// `heartbeat_interval_ms` are positive millisecond durations that default to
/// 1000 ms.
pub fn DdsCoreConfig::new_ddsi(
  guid_prefix : @rtps_core.GuidPrefix,
  vendor_id : @rtps_core.VendorId,
  domain_id : UInt32,
  participant_id : UInt32,
  ip : UInt32,
  lease_seconds : Int32,
  discovery_destination? : @rtps_core.Locator,
  user_locator? : @rtps_core.Locator,
  spdp_announce_interval_ms~ : Int64 = DEFAULT_SPDP_ANNOUNCE_INTERVAL_MS,
  heartbeat_interval_ms~ : Int64 = DEFAULT_HEARTBEAT_INTERVAL_MS,
) -> Result[DdsCoreConfig, @errors.RosError] {
  let participant = match
    @rtps_discovery.new_ddsi_participant({
      guid_prefix,
      vendor_id,
      domain_id,
      participant_id,
      ip,
      lease_seconds,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let destination = match discovery_destination {
    Some(value) => value
    None =>
      match @rtps_core.ddsi_default_spdp_multicast_locator(domain_id) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
  }
  DdsCoreConfig::new(
    participant~,
    discovery_destination=destination,
    user_locator?,
    spdp_announce_interval_ms~,
    heartbeat_interval_ms~,
  )
}
