///|
/// Low-level backend types re-exported for DDS transport adapters.
///
/// `rmw/dds` is the low-level DDS backend boundary: it intentionally exposes
/// these RTPS/DDSI wire, SEDP, discovery-session, and UDP types so transport
/// adapters can build DDS-specific endpoints without importing every `rtps/*`
/// package directly. The higher-level `transport` facade does not re-export
/// them; import `rmw/dds` (or the canonical `rtps/*` package) explicitly when
/// working at this boundary.
pub using @core {
  type AckNackSubmessage,
  type DataSubmessage,
  type EntityId,
  type Guid,
  type GuidPrefix,
  type Header,
  type Locator,
  type Message,
  type SampleIdentity,
  type SubmessageId,
  type VendorId,
}

///|
/// SEDP QoS and endpoint types re-exported for DDS transport adapters.
pub using @rtps_discovery {
  DURABILITY_TRANSIENT_LOCAL,
  DURABILITY_VOLATILE,
  ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  HISTORY_KEEP_ALL,
  HISTORY_KEEP_LAST,
  RELIABILITY_BEST_EFFORT,
  RELIABILITY_RELIABLE,
  qos_durability,
  qos_history,
  qos_reliability,
  type DiscoveryEvent,
  type SedpEndpointData,
  type SedpEndpointKind,
  type SedpQos,
  type SpdpParticipantData,
}

///|
/// Discovery-session helpers and types re-exported for DDS transport adapters.
///
/// `DdsiParticipantConfig` configures `new_ddsi_participant`, and
/// `DiscoveryService` is returned by `RosParticipant::into_parts`.
pub using @discovery {
  DEFAULT_DISCOVERY_TIMEOUT_MS,
  new_ddsi_participant,
  type DdsiParticipantConfig,
  type DiscoveryService,
  type DiscoverySession,
}

///|
/// RTPS UDP wire helpers re-exported for DDS transport adapters and tests.
pub using @wire {
  ddsi_user_unicast_port,
  receive_rtps_message,
  send_rtps_message,
  udp_ipv4_addr,
  type Udp,
}
