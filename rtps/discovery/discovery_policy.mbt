///|
/// Tunables for the discovery engine and sender. Every time and capacity limit
/// the discovery layer applies is read from here, so a caller can adjust them
/// without editing the engine.
///
/// Times are milliseconds on the clock the caller passes to `advance`; the
/// capacities are the units named by each field.
pub(all) struct DiscoveryPolicy {
  /// Delay between the periodic SEDP heartbeats the engine schedules.
  heartbeat_interval_ms : Int64
  /// Lifetime of a remote SEDP writer seen before its participant is known.
  unknown_writer_lifetime_ms : Int64
  /// Lifetime of the reader state assembled from SPDP fragments.
  spdp_fragment_lifetime_ms : Int64
  /// Maximum number of remote receive writers (SEDP plus SPDP fragments).
  max_receive_writers : Int32
  /// Largest discovery sample accepted from the network, in bytes.
  max_sample_bytes : UInt32
  /// Largest number of fragments a discovery sample may use.
  max_fragments : Int32
  /// Largest number of incomplete discovery samples held at once.
  max_incomplete_samples : Int32
  /// Largest aggregate reassembly budget for incomplete discovery samples, in
  /// bytes including eight bytes per fragment-presence slot.
  max_fragment_bytes : Int32
  /// Retained per-endpoint sequence numbers per SEDP reader.
  max_endpoint_sequences : Int32
  /// Retained SPDP writer sequence numbers.
  max_spdp_writer_sequences : Int32
  /// SEDP DATA fragment size in bytes.
  fragment_size : Int32
  /// Retained SEDP history samples per writer.
  history_max_endpoints : Int32
  /// Retained SEDP history bytes per writer.
  history_max_bytes : Int32
  /// Per-remote-reader control state entries per SEDP writer.
  max_reader_controls : Int32
  /// Datagram framing overhead, in bytes, reserved when deciding whether a
  /// sample fits in one datagram.
  data_datagram_fit_overhead : Int32
}

///|
/// The values the discovery layer uses when no policy is supplied. Changing a
/// default here changes it for every caller that does not pass a policy.
pub fn DiscoveryPolicy::default() -> DiscoveryPolicy {
  {
    heartbeat_interval_ms: 1000L,
    unknown_writer_lifetime_ms: 5000L,
    spdp_fragment_lifetime_ms: 5000L,
    max_receive_writers: 128,
    max_sample_bytes: 1024U * 1024U,
    max_fragments: 4096,
    max_incomplete_samples: 16,
    max_fragment_bytes: 4 * 1024 * 1024,
    max_endpoint_sequences: 4096,
    max_spdp_writer_sequences: 1024,
    fragment_size: 1200,
    history_max_endpoints: 1024,
    history_max_bytes: 16 * 1024 * 1024,
    max_reader_controls: 256,
    data_datagram_fit_overhead: 40,
  }
}
