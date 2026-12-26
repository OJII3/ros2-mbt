///|
/// Logical socket a driver must send an outgoing datagram on.
///
/// The driver owns the actual sockets; the core only names which one is
/// intended so a pure state machine never performs I/O.
pub(all) enum CoreSocket {
  Discovery
  User
}

///|
/// What the driver should do for one effect.
pub(all) enum EffectKind {
  /// Send `bytes` to `destination` on `socket`.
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
/// Return the unique effect id.
pub fn Effect::id(self : Effect) -> UInt64 {
  self.id
}

///|
/// Return what the driver should do for this effect.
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
  /// The local or discovered discovery graph changed.
  GraphChanged
  /// The core was closed.
  Closed
  /// An endpoint-scoped operation failed without invalidating the core. The
  /// id is the publisher or subscription id, or 0 for core-level failures.
  EndpointError(UInt64, @errors.RosError)
}

///|
/// Default interval between periodic SPDP announcements.
pub const DEFAULT_SPDP_ANNOUNCE_INTERVAL_MS : Int64 = 1000L

///|
/// Default interval between reliable writer HEARTBEATs.
pub const DEFAULT_HEARTBEAT_INTERVAL_MS : Int64 = 1000L

///|
/// Configuration for one pure DDS/ROS core.
///
/// `participant` carries the local GUID prefix, vendor id, domain id, lease,
/// and advertised locators. `discovery_destination` is the metatraffic
/// destination for SPDP announcements. `user_locator` is the locator
/// advertised in local SEDP endpoints; when absent the participant's first
/// default unicast locator is used.
pub(all) struct DdsCoreConfig {
  participant : @rtps_discovery.SpdpParticipantData
  discovery_destination : @rtps_core.Locator
  discovery_reader_id : @rtps_core.EntityId
  discovery_writer_id : @rtps_core.EntityId
  first_sequence_number : Int64
  user_locator : @rtps_core.Locator?
  spdp_announce_interval_ms : Int64
  heartbeat_interval_ms : Int64
}

///|
/// Build a core configuration from an SPDP participant and discovery
/// destination.
///
/// The built-in SPDP reader/writer entity ids and the sequence/interval
/// defaults match the DDSI defaults used elsewhere in this repository.
pub fn DdsCoreConfig::new(
  participant~ : @rtps_discovery.SpdpParticipantData,
  discovery_destination~ : @rtps_core.Locator,
  user_locator? : @rtps_core.Locator,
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
    spdp_announce_interval_ms: DEFAULT_SPDP_ANNOUNCE_INTERVAL_MS,
    heartbeat_interval_ms: DEFAULT_HEARTBEAT_INTERVAL_MS,
  })
}

///|
/// Build a core configuration for a DDSI participant created from its
/// domain, participant id, and IPv4 address.
///
/// When `discovery_destination` is absent the domain's default SPDP multicast
/// locator is used. When `user_locator` is absent the participant's default
/// unicast locator is advertised.
pub fn DdsCoreConfig::new_ddsi(
  guid_prefix : @rtps_core.GuidPrefix,
  vendor_id : @rtps_core.VendorId,
  domain_id : UInt32,
  participant_id : UInt32,
  ip : UInt32,
  lease_seconds : Int32,
  discovery_destination? : @rtps_core.Locator,
  user_locator? : @rtps_core.Locator,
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
  )
}
