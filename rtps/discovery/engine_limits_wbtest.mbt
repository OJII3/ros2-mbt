///|
fn limits_test_fragment(
  writer : @core.EntityId,
  reader : @core.EntityId,
  sequence : Int64,
  size : UInt32,
  fragment_size : Int32,
  number : UInt32,
) -> @core.DataFragSubmessage {
  @core.DataFragSubmessage::new(
    reader,
    writer,
    sequence,
    number,
    (1 : Int32).to_uint16(),
    fragment_size.to_uint16(),
    size,
    Bytes::from_array(Array::make(fragment_size, 0)).exact_view(),
  ).unwrap()
}

///|
fn limits_test_receive_effects(
  engine : DiscoveryEngine,
  remote : SpdpParticipantData,
  submessage : @core.Submessage,
  now_ms : Int64,
) -> DiscoveryEffects {
  let message = @core.Message::new(
    @core.Header::new(remote.participant_guid().prefix(), remote.vendor_id()),
  )
  message.add(submessage)
  engine.receive(
    message,
    @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 7410).unwrap(),
    now_ms,
  )
}

///|
test "discovery rejects oversized payload and bitmap claims before creating readers" {
  let engine = engine_test_new()
  let remote = engine_test_participant(1, 60)
  let kind = SedpEndpointKind::Publication
  for size in [DiscoveryPolicy::default().max_sample_bytes + 1U, 4097U] {
    let fragment = limits_test_fragment(
      kind.builtin_writer_id(),
      kind.builtin_reader_id(),
      1L,
      size,
      1,
      1U,
    )
    ignore(engine_test_receive(engine, remote, fragment.to_submessage(), 0L))
    assert_eq(engine.state.sedp_readers.length(), 0)
    assert_eq(engine.state.fragment_receive_usage(), (0, 0))
  }
  let fragment = limits_test_fragment(
    engine.writer_id,
    engine.reader_id,
    1L,
    DiscoveryPolicy::default().max_sample_bytes + 1U,
    1,
    1U,
  )
  ignore(engine_test_receive(engine, remote, fragment.to_submessage(), 0L))
  assert_eq(engine.state.spdp_fragment_readers.length(), 0)
}

///|
test "discovery fragment declared limits admit the exact maximum before allocation" {
  let kind = SedpEndpointKind::Publication
  let remote = engine_test_participant(1, 60)
  let at_limit_size = DiscoveryPolicy::default().max_fragments.reinterpret_as_uint()
  let at_limit = limits_test_fragment(
    kind.builtin_writer_id(),
    kind.builtin_reader_id(),
    1L,
    at_limit_size,
    1,
    1U,
  )
  let engine = engine_test_new()
  ignore(engine_test_receive(engine, remote, at_limit.to_submessage(), 0L))
  assert_eq(engine.state.sedp_readers.length(), 1)
  assert_true(engine.state.sedp_readers[0].reader.has_incomplete_fragment(1L))
  assert_eq(
    engine.state.fragment_receive_usage(),
    (
      1,
      at_limit_size.reinterpret_as_int() +
      at_limit_size.reinterpret_as_int() * 8,
    ),
  )
  let over_limit = limits_test_fragment(
    kind.builtin_writer_id(),
    kind.builtin_reader_id(),
    1L,
    at_limit_size + 1U,
    1,
    1U,
  )
  let fresh = engine_test_new()
  ignore(engine_test_receive(fresh, remote, over_limit.to_submessage(), 0L))
  assert_eq(fresh.state.sedp_readers.length(), 0)
  assert_eq(fresh.state.fragment_receive_usage(), (0, 0))
}

///|
test "discovery incomplete sample count is shared across writers and rejected sequences remain retryable" {
  let engine = engine_test_new()
  let kind = SedpEndpointKind::Publication
  for index in 1..<=DiscoveryPolicy::default().max_incomplete_samples {
    let remote = engine_test_participant(index.to_byte(), 60)
    let fragment = limits_test_fragment(
      kind.builtin_writer_id(),
      kind.builtin_reader_id(),
      1L,
      2U,
      1,
      1U,
    )
    ignore(engine_test_receive(engine, remote, fragment.to_submessage(), 0L))
  }
  assert_eq(
    engine.state.fragment_receive_usage().0,
    DiscoveryPolicy::default().max_incomplete_samples,
  )
  let remote = engine_test_participant(100, 60)
  let first = limits_test_fragment(
    engine.writer_id,
    engine.reader_id,
    1L,
    2U,
    1,
    1U,
  )
  ignore(engine_test_receive(engine, remote, first.to_submessage(), 0L))
  assert_eq(engine.state.spdp_fragment_readers.length(), 0)
  let finished = limits_test_fragment(
    kind.builtin_writer_id(),
    kind.builtin_reader_id(),
    1L,
    2U,
    1,
    2U,
  )
  ignore(
    engine_test_receive(
      engine,
      engine_test_participant(1, 60),
      finished.to_submessage(),
      0L,
    ),
  )
  assert_eq(
    engine.state.fragment_receive_usage().0,
    DiscoveryPolicy::default().max_incomplete_samples - 1,
  )
  ignore(engine_test_receive(engine, remote, first.to_submessage(), 0L))
  assert_eq(engine.state.spdp_fragment_readers.length(), 1)
  assert_eq(
    engine.state.fragment_receive_usage().0,
    DiscoveryPolicy::default().max_incomplete_samples,
  )
}

///|
test "discovery aggregate payload and fragment presence storage is shared across SPDP and SEDP" {
  let engine = engine_test_new()
  let kind = SedpEndpointKind::Publication
  for index in 1..<=3 {
    let fragment = limits_test_fragment(
      kind.builtin_writer_id(),
      kind.builtin_reader_id(),
      1L,
      DiscoveryPolicy::default().max_sample_bytes,
      1024,
      1U,
    )
    ignore(
      engine_test_receive(
        engine,
        engine_test_participant(index.to_byte(), 60),
        fragment.to_submessage(),
        0L,
      ),
    )
  }
  assert_eq(
    engine.state.fragment_receive_usage(),
    (3, 3 * (1024 * 1024 + 1024 * 8)),
  )
  let remote = engine_test_participant(100, 60)
  let fragment = limits_test_fragment(
    engine.writer_id,
    engine.reader_id,
    1L,
    DiscoveryPolicy::default().max_sample_bytes,
    1024,
    1U,
  )
  ignore(engine_test_receive(engine, remote, fragment.to_submessage(), 0L))
  assert_eq(engine.state.spdp_fragment_readers.length(), 0)
  engine.forget_remote_participant(
    engine_test_participant(1, 60).participant_guid(),
  )
  ignore(engine_test_receive(engine, remote, fragment.to_submessage(), 0L))
  assert_eq(engine.state.spdp_fragment_readers.length(), 1)
  assert_eq(engine.state.fragment_receive_usage().0, 3)
}

///|
test "undiscovered writer cap includes SPDP fragment state and heartbeat-only SEDP state" {
  let engine = engine_test_new()
  let fragment = limits_test_fragment(
    engine.writer_id,
    engine.reader_id,
    1L,
    2U,
    1,
    1U,
  )
  ignore(
    engine_test_receive(
      engine,
      engine_test_participant(200, 60),
      fragment.to_submessage(),
      0L,
    ),
  )
  let kind = SedpEndpointKind::Publication
  let heartbeat = @core.HeartbeatSubmessage::new(
    kind.builtin_reader_id(),
    kind.builtin_writer_id(),
    1L,
    1L,
    1U,
  ).unwrap()
  for index in 1..<=DiscoveryPolicy::default().max_receive_writers {
    let effects = limits_test_receive_effects(
      engine,
      engine_test_participant(index.to_byte(), 60),
      heartbeat.to_submessage(),
      0L,
    )
    if index < DiscoveryPolicy::default().max_receive_writers {
      assert_eq(effects.errors.length(), 0)
    } else {
      assert_eq(effects.errors.length(), 1)
      assert_eq(effects.errors[0].kind(), CapacityExceeded)
    }
  }
  assert_eq(
    engine.state.sedp_readers.length(),
    DiscoveryPolicy::default().max_receive_writers - 1,
  )
  assert_eq(engine.state.spdp_fragment_readers.length(), 1)
  assert_eq(engine.participants().length(), 0)
  let existing = engine_test_receive(
    engine,
    engine_test_participant(1, 60),
    heartbeat.to_submessage(),
    0L,
  )
  assert_true(existing.outgoing.length() > 0)
  assert_eq(
    engine.state.sedp_readers.length(),
    DiscoveryPolicy::default().max_receive_writers - 1,
  )
  assert_eq(engine.state.spdp_fragment_readers.length(), 1)
  let limited = limits_test_receive_effects(
    engine,
    engine_test_participant(201, 60),
    fragment.to_submessage(),
    0L,
  )
  assert_eq(limited.errors.length(), 1)
  assert_eq(limited.errors[0].kind(), CapacityExceeded)
  assert_eq(engine.state.spdp_fragment_readers.length(), 1)
  let huge = @core.HeartbeatFragSubmessage::new(
    kind.builtin_reader_id(),
    kind.builtin_writer_id(),
    1L,
    0xFFFFFFFFU,
    1U,
  ).unwrap()
  let fresh = engine_test_new()
  let output = engine_test_receive(
    fresh,
    engine_test_participant(1, 60),
    huge.to_submessage(),
    0L,
  )
  assert_eq(output.outgoing.length(), 0)
  assert_eq(fresh.state.sedp_readers.length(), 0)
}

///|
test "reliable sample admission retries a rejected sequence after another sample completes" {
  let engine = engine_test_new()
  let remote = engine_test_participant(1, 60)
  let kind = SedpEndpointKind::Publication
  for sequence in 1..<=DiscoveryPolicy::default().max_incomplete_samples {
    let fragment = limits_test_fragment(
      kind.builtin_writer_id(),
      kind.builtin_reader_id(),
      sequence.to_int64(),
      2U,
      1,
      1U,
    )
    ignore(engine_test_receive(engine, remote, fragment.to_submessage(), 0L))
  }
  let rejected_sequence = (DiscoveryPolicy::default().max_incomplete_samples + 1).to_int64()
  let rejected = limits_test_fragment(
    kind.builtin_writer_id(),
    kind.builtin_reader_id(),
    rejected_sequence,
    2U,
    1,
    1U,
  )
  ignore(engine_test_receive(engine, remote, rejected.to_submessage(), 0L))
  let reader = engine.state.sedp_readers[0].reader
  assert_false(reader.has_received_sequence(rejected_sequence))
  assert_false(reader.has_incomplete_fragment(rejected_sequence))
  let final_fragment = limits_test_fragment(
    kind.builtin_writer_id(),
    kind.builtin_reader_id(),
    1L,
    2U,
    1,
    2U,
  )
  ignore(
    engine_test_receive(engine, remote, final_fragment.to_submessage(), 0L),
  )
  ignore(engine_test_receive(engine, remote, rejected.to_submessage(), 0L))
  assert_true(reader.has_incomplete_fragment(rejected_sequence))
  let final_fragment = limits_test_fragment(
    kind.builtin_writer_id(),
    kind.builtin_reader_id(),
    rejected_sequence,
    2U,
    1,
    2U,
  )
  ignore(
    engine_test_receive(engine, remote, final_fragment.to_submessage(), 0L),
  )
  assert_true(reader.has_received_sequence(rejected_sequence))
}

///|
test "unknown SPDP partial samples expire without traffic and free shared capacity" {
  let engine = engine_test_new()
  for cycle in 0..<3 {
    let now = cycle.to_int64() *
      DiscoveryPolicy::default().spdp_fragment_lifetime_ms
    for index in 1..<=DiscoveryPolicy::default().max_incomplete_samples {
      let remote = engine_test_participant(index.to_byte(), 60)
      let first = limits_test_fragment(
        engine.writer_id,
        engine.reader_id,
        1L,
        2U,
        1,
        1U,
      )
      ignore(engine_test_receive(engine, remote, first.to_submessage(), now))
    }
    assert_eq(engine.participants().length(), 0)
    assert_eq(
      engine.state.fragment_receive_usage().0,
      DiscoveryPolicy::default().max_incomplete_samples,
    )
    assert_eq(
      engine.next_deadline(),
      Some(now + DiscoveryPolicy::default().spdp_fragment_lifetime_ms),
    )
    let first = limits_test_fragment(
      engine.writer_id,
      engine.reader_id,
      1L,
      2U,
      1,
      1U,
    )
    ignore(
      engine_test_receive(
        engine,
        engine_test_participant(1, 60),
        first.to_submessage(),
        now + 1L,
      ),
    )
    assert_eq(
      engine.next_deadline(),
      Some(now + DiscoveryPolicy::default().spdp_fragment_lifetime_ms),
    )
    ignore(
      engine.advance(
        now + DiscoveryPolicy::default().spdp_fragment_lifetime_ms - 1L,
      ),
    )
    assert_eq(
      engine.state.spdp_fragment_readers.length(),
      DiscoveryPolicy::default().max_incomplete_samples,
    )
    assert_eq(
      engine.state.fragment_receive_usage().0,
      DiscoveryPolicy::default().max_incomplete_samples,
    )
    ignore(
      engine.advance(now + DiscoveryPolicy::default().spdp_fragment_lifetime_ms),
    )
    assert_eq(engine.state.fragment_receive_usage(), (0, 0))
    assert_eq(engine.state.spdp_fragment_readers.length(), 0)
    assert_eq(engine.next_deadline(), None)
  }
  let kind = SedpEndpointKind::Publication
  let remote = engine_test_participant(100, 60)
  let first = limits_test_fragment(
    kind.builtin_writer_id(),
    kind.builtin_reader_id(),
    1L,
    2U,
    1,
    1U,
  )
  let sedp_now = 3L * DiscoveryPolicy::default().spdp_fragment_lifetime_ms
  ignore(engine_test_receive(engine, remote, first.to_submessage(), sedp_now))
  assert_true(engine.state.sedp_readers[0].reader.has_incomplete_fragment(1L))
  ignore(
    engine.advance(
      sedp_now + DiscoveryPolicy::default().unknown_writer_lifetime_ms,
    ),
  )
  assert_eq(engine.state.sedp_readers.length(), 0)
  assert_eq(engine.state.fragment_receive_usage(), (0, 0))
}

///|
test "repeated fragmented SPDP completions use bounded best effort sequence tracking" {
  let engine = engine_test_new()
  let remote = engine_test_participant(1, 60)
  for port in 7400..<7500 {
    remote.add_metatraffic_unicast(
      @core.Locator::udp_v4(b"\x7F\x00\x00\x01", port.reinterpret_as_uint()).unwrap(),
    )
  }
  for sequence in 1..<=1024 {
    let data = remote.to_data_submessage(
      engine.reader_id,
      engine.writer_id,
      (sequence * 2).to_int64(),
    )
    let fragments = data
      .fragment_data(DiscoveryPolicy::default().fragment_size)
      .unwrap()
    assert_true(fragments.length() > 1)
    for fragment in fragments {
      ignore(engine_test_receive(engine, remote, fragment.to_submessage(), 0L))
    }
    assert_eq(engine.state.fragment_receive_usage(), (0, 0))
    assert_eq(engine.state.spdp_fragment_readers.length(), 1)
  }
  assert_eq(engine.participants().length(), 1)
  let reader = engine.state.spdp_fragment_readers[0].reader
  assert_true(reader.has_received_sequence(1L))
  assert_true(reader.has_received_sequence(2048L))
  assert_false(reader.has_received_sequence(2047L))
  assert_eq(reader.next_acknack_count(), 1U)
}

///|
test "SEDP receive state expires for unknown prefixes and follows a known participant lease" {
  let engine = engine_test_new()
  let remote = engine_test_participant(1, 60)
  let endpoint = engine_test_endpoint(remote, 1)
  ignore(
    engine_test_receive(
      engine,
      remote,
      engine_test_data(endpoint, 1L).to_submessage(),
      0L,
    ),
  )
  assert_eq(engine.state.sedp_readers.length(), 1)
  assert_true(engine.state.sedp_readers[0].expires_at is Some(_))
  ignore(
    engine_test_receive(
      engine,
      remote,
      remote
      .to_data_submessage(engine.reader_id, engine.writer_id, 1L)
      .to_submessage(),
      100L,
    ),
  )
  assert_eq(engine.participants().length(), 1)
  assert_true(engine.state.sedp_readers[0].expires_at is None)
  ignore(
    engine.advance(
      100L + DiscoveryPolicy::default().unknown_writer_lifetime_ms + 1L,
    ),
  )
  assert_eq(engine.state.sedp_readers.length(), 1)
  ignore(engine.advance(100L + 60_000L))
  assert_eq(engine.state.sedp_readers.length(), 0)
}
