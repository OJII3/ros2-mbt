///|
test "rtps facade re-exports core and discovery APIs" {
  let reader_id = @rtps.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @rtps.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @rtps.ReliableDataReader::new(reader_id, writer_id)
  assert_eq(reader.reader_id(), reader_id)
  assert_true(@rtps.reliable_control_count_is_new(None, 1U))
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let participant = @rtps.SpdpParticipantData::new(
    @rtps.Guid::new(prefix, @rtps.EntityId::new(b"prt", 0xC1).unwrap()),
    @rtps.VendorId::new(1, 15),
    0,
    60,
    0,
    @rtps.BUILTIN_ENDPOINT_PARTICIPANT_ANNOUNCER,
  )
  let engine = @rtps.DiscoveryEngine::new({
    participant,
    reader_id,
    writer_id,
    destination: @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 7400U).unwrap(),
    first_sequence_number: 1L,
  }).unwrap()
  let effects : @rtps.DiscoveryEffects = engine.advance(0L)
  assert_eq(effects.outgoing.length(), 0)
  assert_eq(@rtps.SedpQos::reliable().reliability(), @rtps.RELIABILITY_RELIABLE)
  let sender = @rtps.DiscoverySender::new({
    participant,
    reader_id,
    writer_id,
    destination: @rtps.Locator::udp_v4(b"\x7F\x00\x00\x01", 7400U).unwrap(),
    first_sequence_number: 1L,
  }).unwrap()
  assert_eq(sender.next_sequence_number(), 1L)
}

///|
test "rtps facade re-exports the error types its functions return" {
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let config = @rtps.ReliableDataWriterStateConfig::new(
    prefix,
    @rtps.VendorId::new(1, 15),
    @rtps.EntityId::new(b"rdr", 0xC7).unwrap(),
    @rtps.EntityId::new(b"wrt", 0xC2).unwrap(),
    0L,
  )
  let error = match @rtps.ReliableDataWriterState::new(config) {
    Err(error) => error
    Ok(_) => fail("a zero sequence number must be rejected")
  }
  assert_eq(error.kind(), Protocol)
  let kind : @rtps.ErrorKind = Protocol
  assert_eq(@rtps.RosError::new(kind, "boom").kind(), kind)
}
