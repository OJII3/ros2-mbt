///|
test "transport facade re-exports wire, discovery, and ROS entry points" {
  assert_eq(@transport.ddsi_spdp_multicast_port(0), Ok(7400))
  assert_eq(@transport.DEFAULT_DISCOVERY_TIMEOUT_MS, 10_000)
  let prefix = @transport.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant = @transport.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: @transport.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  assert_eq(participant.default_unicast_locators().length(), 1)
  let graph = @transport.DiscoveryGraph::new()
  assert_eq(graph.participant_count(), 0)
  let reader_config : @transport.RtpsReaderConfig? = None
  let writer_config : @transport.RtpsWriterConfig? = None
  let session_config : @transport.RtpsReaderSessionConfig? = None
  assert_true(reader_config is None)
  assert_true(writer_config is None)
  assert_true(session_config is None)
  let _executor = @transport.Executor::new()
  let _writer_kind = @transport.SedpEndpointKind::Subscription
  let _parameter = @transport.qos_reliability(
    @transport.RELIABILITY_RELIABLE,
    0,
    0,
  )
}
