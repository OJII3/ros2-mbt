///|
test "best effort fragment completions keep bounded sample history" {
  let reader_id = EntityId::unknown()
  let writer_id = EntityId::new(b"abc", 0xC2).unwrap()
  let reader = ReliableDataReader::new(reader_id, writer_id)
  for sequence in 1..<=4096 {
    for number in 1..<=2 {
      let fragment = DataFragSubmessage::new(
        reader_id,
        writer_id,
        sequence.to_int64(),
        number.reinterpret_as_uint(),
        (1 : Int32).to_uint16(),
        (1 : Int32).to_uint16(),
        2U,
        b"a".exact_view(),
      ).unwrap()
      let result = reader.accept_best_effort_fragment(fragment).unwrap()
      assert_eq(result is Some(_), number == 2)
      assert_true(reader.retained_sample_count() <= 256)
      assert_true(reader.fragments.length() <= 1)
      assert_eq(reader.gaps.length(), 0)
    }
  }
  assert_eq(reader.fragments.length(), 0)
  assert_eq(reader.retained_sample_count(), 256)
  assert_eq(reader.next_acknack_count(), 1U)
  assert_eq(reader.next_nackfrag_count(), 1U)
}

///|
test "best-effort eviction ignores remaining fragments of the evicted sample" {
  let reader_id = EntityId::unknown()
  let writer_id = EntityId::new(b"abc", 0xC2).unwrap()
  let reader = ReliableDataReader::new(reader_id, writer_id)
  for sequence in 1..<5 {
    let fragment = DataFragSubmessage::new(
      reader_id,
      writer_id,
      sequence.to_int64(),
      1U,
      1U.to_uint16(),
      4U.to_uint16(),
      8U,
      b"abcd".exact_view(),
    ).unwrap()
    assert_eq(reader.accept_best_effort_fragment(fragment), Ok(None))
  }
  assert_eq(reader.fragments.length(), 4)
  let fifth = DataFragSubmessage::new(
    reader_id,
    writer_id,
    5L,
    1U,
    1U.to_uint16(),
    4U.to_uint16(),
    8U,
    b"abcd".exact_view(),
  ).unwrap()
  assert_eq(reader.accept_best_effort_fragment(fifth), Ok(None))
  assert_eq(reader.fragments.length(), 4)
  assert_eq(reader.fragments[0].sequence_number, 2L)
  assert_true(reader.abandoned_fragments.contains(1L))
  let second_fragment = DataFragSubmessage::new(
    reader_id,
    writer_id,
    2L,
    2U,
    1U.to_uint16(),
    4U.to_uint16(),
    8U,
    b"efgh".exact_view(),
  ).unwrap()
  let completed = reader.accept_best_effort_fragment(second_fragment).unwrap()
  assert_true(completed is Some(_))
  assert_eq(reader.fragments.length(), 3)
  let late = DataFragSubmessage::new(
    reader_id,
    writer_id,
    1L,
    1U,
    1U.to_uint16(),
    4U.to_uint16(),
    8U,
    b"abcd".exact_view(),
  ).unwrap()
  assert_eq(reader.accept_best_effort_fragment(late), Ok(None))
  assert_eq(reader.fragments.length(), 3)
}

///|
test "reliable reader rejects oversized fragmented samples before allocation" {
  let reader_id = EntityId::unknown()
  let writer_id = EntityId::new(b"abc", 0xC2).unwrap()
  let reader = ReliableDataReader::new(reader_id, writer_id)
  let oversized = DataFragSubmessage::new(
    reader_id,
    writer_id,
    1L,
    1U,
    1U.to_uint16(),
    4U.to_uint16(),
    (RELIABLE_READER_MAX_FRAGMENTED_SAMPLE_SIZE + 1).reinterpret_as_uint(),
    b"abcd".exact_view(),
  ).unwrap()
  assert_eq(reader.accept_data_frag(oversized), Ok(None))
  assert_eq(reader.fragments.length(), 0)
}

///|
test "reliable reader rejects fragmented samples with too many fragments" {
  let reader_id = EntityId::unknown()
  let writer_id = EntityId::new(b"abc", 0xC2).unwrap()
  let reader = ReliableDataReader::new(reader_id, writer_id)
  let fragment = DataFragSubmessage::new(
    reader_id,
    writer_id,
    1L,
    1U,
    1U.to_uint16(),
    1U.to_uint16(),
    2U * 1024U * 1024U,
    b"a".exact_view(),
  ).unwrap()
  assert_eq(reader.accept_data_frag(fragment), Ok(None))
  assert_eq(reader.fragments.length(), 0)
}

///|
test "reliable reader bounds the number of incomplete fragmented samples" {
  let reader_id = EntityId::unknown()
  let writer_id = EntityId::new(b"abc", 0xC2).unwrap()
  let reader = ReliableDataReader::new(reader_id, writer_id)
  for sequence in 1..<=RELIABLE_READER_MAX_FRAGMENTED_SAMPLES {
    let fragment = DataFragSubmessage::new(
      reader_id,
      writer_id,
      sequence.to_int64(),
      1U,
      1U.to_uint16(),
      4U.to_uint16(),
      8U,
      b"abcd".exact_view(),
    ).unwrap()
    assert_eq(reader.accept_data_frag(fragment), Ok(None))
  }
  assert_eq(reader.fragments.length(), RELIABLE_READER_MAX_FRAGMENTED_SAMPLES)
  let extra = DataFragSubmessage::new(
    reader_id,
    writer_id,
    (RELIABLE_READER_MAX_FRAGMENTED_SAMPLES + 1).to_int64(),
    1U,
    1U.to_uint16(),
    4U.to_uint16(),
    8U,
    b"abcd".exact_view(),
  ).unwrap()
  assert_eq(reader.accept_data_frag(extra), Ok(None))
  assert_eq(reader.fragments.length(), RELIABLE_READER_MAX_FRAGMENTED_SAMPLES)
}

///|
test "reliable reader bounds received sequence history and marks out-of-window data" {
  let reader_id = EntityId::unknown()
  let writer_id = EntityId::new(b"abc", 0xC2).unwrap()
  let reader = ReliableDataReader::new(reader_id, writer_id)
  for sequence in 1..<=700 {
    let data = DataSubmessage::new(
      reader_id,
      writer_id,
      sequence.to_int64(),
      b"payload".exact_view(),
    )
    assert_eq(reader.accept_data(data), Ok(Accepted))
  }
  assert_eq(
    reader.retained_sample_count(),
    RELIABLE_READER_RECEIVED_SEQUENCE_WINDOW,
  )
  assert_true(reader.retained_sample_count() <= 256)
  assert_true(reader.has_received_sequence(1L))
  assert_eq(
    reader.accept_data(
      DataSubmessage::new(
        reader_id,
        writer_id,
        1L,
        b"old duplicate".exact_view(),
      ),
    ),
    Ok(Duplicate),
  )
  assert_eq(
    reader.accept_data(
      DataSubmessage::new(reader_id, writer_id, 700L, b"duplicate".exact_view()),
    ),
    Ok(Duplicate),
  )
  assert_eq(
    reader.accept_data(
      DataSubmessage::new(reader_id, writer_id, 701L, b"new".exact_view()),
    ),
    Ok(Accepted),
  )
  assert_eq(reader.sample_count(), 701)
  assert_eq(
    reader.retained_sample_count(),
    RELIABLE_READER_RECEIVED_SEQUENCE_WINDOW,
  )
}

///|
test "reliable reader bounds retained GAP ranges" {
  let reader_id = EntityId::unknown()
  let writer_id = EntityId::new(b"abc", 0xC2).unwrap()
  let reader = ReliableDataReader::new(reader_id, writer_id)
  for index in 1..<=400 {
    let sequence = index.to_int64() * 10L
    let gap = GapSubmessage::new(
      reader_id,
      writer_id,
      sequence,
      sequence + 1L,
      0U,
      [],
    ).unwrap()
    reader.accept_gap(gap).unwrap()
    assert_true(reader.retained_gap_count() <= RELIABLE_READER_MAX_GAP_RANGES)
  }
  assert_eq(reader.retained_gap_count(), RELIABLE_READER_MAX_GAP_RANGES)
  assert_true(reader.has_received_sequence(4000L))
  assert_false(reader.has_received_sequence(10L))
}

///|
test "best-effort duplicate pending fragment does not evict other samples" {
  let reader_id = EntityId::unknown()
  let writer_id = EntityId::new(b"abc", 0xC2).unwrap()
  let reader = ReliableDataReader::new(reader_id, writer_id)
  for sequence in 1..<=4 {
    let fragment = DataFragSubmessage::new(
      reader_id,
      writer_id,
      sequence.to_int64(),
      1U,
      1U.to_uint16(),
      4U.to_uint16(),
      8U,
      b"abcd".exact_view(),
    ).unwrap()
    assert_eq(reader.accept_best_effort_fragment(fragment), Ok(None))
  }
  let duplicate = DataFragSubmessage::new(
    reader_id,
    writer_id,
    4L,
    1U,
    1U.to_uint16(),
    4U.to_uint16(),
    8U,
    b"abcd".exact_view(),
  ).unwrap()
  assert_eq(reader.accept_best_effort_fragment(duplicate), Ok(None))
  assert_eq(reader.incomplete_fragment_sequences(), [1L, 2L, 3L, 4L])
  assert_eq(reader.abandoned_fragments.length(), 0)
}

///|
test "retire_received_range merges at the maximum sequence number" {
  let reader_id = EntityId::unknown()
  let writer_id = EntityId::new(b"abc", 0xC2).unwrap()
  let reader = ReliableDataReader::new(reader_id, writer_id)
  let max_sequence = @rtps_contracts.RTPS_MAX_SEQUENCE_NUMBER
  reader.retire_received_range(max_sequence - 1L, max_sequence - 1L)
  reader.retire_received_range(max_sequence, max_sequence)
  assert_eq(reader.retired_received, [(max_sequence - 1L, max_sequence)])
}
