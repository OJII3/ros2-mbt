///|
test "reliable reader creates an ACKNACK for missing samples" {
  let reader_id = match @core.EntityId::new(b"rdr", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @core.EntityId::new(b"wrt", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let first = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    1L,
    b"first".exact_view(),
  )
  match reader.accept_data(first) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let heartbeat = match
    @core.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 3L, 1U) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let acknack = match reader.acknack_for_heartbeat(heartbeat) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(reader.sample_count(), 1)
  assert_eq(reader.next_acknack_count(), 2U)
  assert_eq(acknack.bitmap_base(), 2L)
  assert_eq(acknack.num_bits(), 2U)
  assert_eq(acknack.bitmap(), [0xC0000000U])
  assert_eq(acknack.count(), 1U)
  assert_true(
    reader.accept_data(
      @core.DataSubmessage::new(
        reader_id,
        writer_id,
        2L,
        b"second".exact_view(),
      ),
    )
    is Ok(_),
  )
  assert_true(
    reader.accept_data(
      @core.DataSubmessage::new(reader_id, writer_id, 3L, b"third".exact_view()),
    )
    is Ok(_),
  )
  let complete_acknack = reader.acknack_for_heartbeat(heartbeat).unwrap()
  assert_eq(complete_acknack.bitmap_base(), 4L)
  assert_eq(complete_acknack.num_bits(), 0U)
  assert_eq(complete_acknack.bitmap(), [])
  assert_eq(reader.retained_sample_count(), 0)
  assert_eq(reader.sample_count(), 3)
}

///|
test "reliable reader limits ACKNACK to the first missing window" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let heartbeat = @core.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, 300L, 1U,
  ).unwrap()
  let acknacks = reader.acknacks_for_heartbeat(heartbeat).unwrap()
  assert_eq(acknacks.length(), 1)
  assert_eq(acknacks[0].bitmap_base(), 1L)
  assert_eq(acknacks[0].num_bits(), 256U)
  assert_eq(acknacks[0].bitmap(), [
    0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU,
    0xFFFFFFFFU, 0xFFFFFFFFU,
  ])
  assert_eq(acknacks[0].count(), 1U)
  for offset in 0..<256 {
    assert_true(
      reader.accept_data(
        @core.DataSubmessage::new(
          reader_id,
          writer_id,
          (offset + 1).to_int64(),
          b"received".exact_view(),
        ),
      )
      is Ok(_),
    )
  }
  let next_acknack = reader.acknacks_for_heartbeat(heartbeat).unwrap()[0]
  assert_eq(next_acknack.bitmap_base(), 257L)
  assert_eq(next_acknack.num_bits(), 44U)
  assert_eq(next_acknack.bitmap(), [0xFFFFFFFFU, 0xFFF00000U])
  assert_eq(next_acknack.count(), 2U)
  assert_eq(reader.next_acknack_count(), 3U)
  assert_eq(reader.retained_sample_count(), 0)
  assert_eq(reader.sample_count(), 256)
}

///|
test "reliable reader accepts a multicast HEARTBEAT with unknown reader" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let heartbeat = @core.HeartbeatSubmessage::new(
    @core.EntityId::unknown(),
    writer_id,
    1L,
    1L,
    1U,
  ).unwrap()
  let acknack = reader.acknack_for_heartbeat(heartbeat).unwrap()
  assert_eq(acknack.reader_id(), reader_id)
  assert_eq(acknack.writer_id(), writer_id)
  assert_eq(acknack.num_bits(), 1U)
}

///|
test "reliable reader accepts DATA with an unknown reader ID" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let data = @core.DataSubmessage::new(
    @core.EntityId::unknown(),
    writer_id,
    1L,
    b"multicast payload".exact_view(),
  )
  assert_true(reader.accept_data(data) is Ok(_))
  assert_eq(reader.sample_count(), 1)
}

///|
test "reliable reader does not request sequences declared by GAP" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let gap = @core.GapSubmessage::new(reader_id, writer_id, 2L, 4L, 5U, [
    0x90000000U,
  ]).unwrap()
  reader.accept_gap(gap).unwrap()
  let heartbeat = @core.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, 5L, 1U,
  ).unwrap()
  let acknack = reader.acknack_for_heartbeat(heartbeat).unwrap()
  assert_eq(acknack.bitmap_base(), 1L)
  assert_eq(acknack.num_bits(), 5U)
  assert_eq(acknack.bitmap(), [0x88000000U])
}

///|
test "reliable reader reassembles DATA_FRAG samples out of order" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let final_fragment = @core.DataFragSubmessage::new(
    reader_id,
    writer_id,
    9L,
    3U,
    (1 : Int32).to_uint16(),
    (4 : Int32).to_uint16(),
    10U,
    b"ij".exact_view(),
  ).unwrap()
  let first_fragment = @core.DataFragSubmessage::new(
    reader_id,
    writer_id,
    9L,
    1U,
    (1 : Int32).to_uint16(),
    (4 : Int32).to_uint16(),
    10U,
    b"abcd".exact_view(),
  ).unwrap()
  let second_fragment = @core.DataFragSubmessage::new(
    reader_id,
    writer_id,
    9L,
    2U,
    (1 : Int32).to_uint16(),
    (4 : Int32).to_uint16(),
    10U,
    b"efgh".exact_view(),
  ).unwrap()
  assert_eq(reader.accept_data_frag(final_fragment), Ok(None))
  assert_eq(reader.accept_data_frag(first_fragment), Ok(None))
  let data = match reader.accept_data_frag(second_fragment) {
    Ok(Some(value)) => value
    Ok(None) => fail("the final DATA_FRAG did not complete the sample")
    Err(message) => fail(message.to_string())
  }
  assert_eq(data.writer_sequence_number(), 9L)
  assert_eq(data.serialized_payload().to_owned(), b"abcdefghij")
  assert_eq(reader.sample_count(), 1)
  assert_eq(reader.incomplete_fragment_sequences().length(), 0)
}

///|
test "reliable reader reassembles a large sample received in reverse order" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let fragment_size = 1024
  let fragment_count = 128
  let sample_size = fragment_size * fragment_count
  let bytes : Array[Byte] = []
  for index in 0..<sample_size {
    bytes.push((index % 251).to_byte())
  }
  let payload = Bytes::from_array(bytes)
  let mut completed : @core.DataSubmessage? = None
  let mut index = fragment_count - 1
  while index >= 0 {
    let offset = index * fragment_size
    let fragment = @core.DataFragSubmessage::new(
      reader_id,
      writer_id,
      42L,
      (index + 1).reinterpret_as_uint(),
      1U.to_uint16(),
      fragment_size.to_uint16(),
      sample_size.reinterpret_as_uint(),
      payload[offset:offset + fragment_size].to_owned().exact_view(),
    ).unwrap()
    completed = reader.accept_data_frag(fragment).unwrap()
    index -= 1
  }
  let data = match completed {
    Some(value) => value
    None => fail("the reverse-ordered DATA_FRAGs did not complete the sample")
  }
  assert_eq(data.serialized_payload().to_owned(), payload)
  assert_eq(reader.incomplete_fragment_sequences().length(), 0)
}

///|
test "reliable reader preserves KEY flag when reassembling DATA_FRAG" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let first = @core.DataFragSubmessage::new(
    reader_id,
    writer_id,
    1L,
    1U,
    1U.to_uint16(),
    2U.to_uint16(),
    4U,
    b"ab".exact_view(),
  ).unwrap()
  let second = @core.DataFragSubmessage::new(
    reader_id,
    writer_id,
    1L,
    2U,
    1U.to_uint16(),
    2U.to_uint16(),
    4U,
    b"cd".exact_view(),
  ).unwrap()
  let first_key = @core.Submessage::new(
    DataFrag,
    first.flags() | @core.DATA_FRAG_FLAG_KEY,
    first.to_payload().exact_view(),
  )
  let second_key = @core.Submessage::new(
    DataFrag,
    second.flags() | @core.DATA_FRAG_FLAG_KEY,
    second.to_payload().exact_view(),
  )
  let decoded_first = @core.DataFragSubmessage::from_submessage(first_key).unwrap()
  let decoded_second = @core.DataFragSubmessage::from_submessage(second_key).unwrap()
  assert_eq(reader.accept_data_frag(decoded_first), Ok(None))
  let data = match reader.accept_data_frag(decoded_second) {
    Ok(Some(value)) => value
    Ok(None) => fail("the final key DATA_FRAG did not complete the sample")
    Err(message) => fail(message.to_string())
  }
  assert_true((data.flags() & @core.DATA_FLAG_KEY) != 0)
  assert_eq(data.serialized_payload().to_owned(), b"abcd")
}

///|
test "reliable reader requests missing DATA_FRAGs" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let first_fragment = @core.DataFragSubmessage::new(
    reader_id,
    writer_id,
    10L,
    1U,
    (1 : Int32).to_uint16(),
    (4 : Int32).to_uint16(),
    10U,
    b"abcd".exact_view(),
  ).unwrap()
  assert_eq(reader.accept_data_frag(first_fragment), Ok(None))
  let heartbeat = @core.HeartbeatFragSubmessage::new(
    reader_id, writer_id, 10L, 3U, 1U,
  ).unwrap()
  let nackfrag = reader.nackfrag_for_heartbeat_frag(heartbeat).unwrap()
  assert_eq(nackfrag.bitmap_base(), 1U)
  assert_eq(nackfrag.num_bits(), 3U)
  assert_eq(nackfrag.bitmap(), [0x60000000U])
  assert_eq(nackfrag.count(), 1U)
  assert_eq(reader.next_nackfrag_count(), 2U)
  reader
  .accept_gap(
    @core.GapSubmessage::new(reader_id, writer_id, 10L, 11L, 0U, []).unwrap(),
  )
  .unwrap()
  let heartbeat = @core.HeartbeatSubmessage::new(
    reader_id, writer_id, 10L, 10L, 2U,
  ).unwrap()
  let acknack = reader.acknack_for_heartbeat(heartbeat).unwrap()
  assert_eq(acknack.bitmap_base(), 11L)
  assert_eq(acknack.num_bits(), 0U)
  assert_eq(reader.incomplete_fragment_sequences().length(), 0)
  assert_eq(reader.retained_gap_count(), 0)
}

///|
test "reliable reader splits a large HEARTBEAT_FRAG into NACK_FRAG windows" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let heartbeat = @core.HeartbeatFragSubmessage::new(
    reader_id, writer_id, 10L, 300U, 1U,
  ).unwrap()
  let nackfrags = reader.nackfrags_for_heartbeat_frag(heartbeat).unwrap()
  assert_eq(nackfrags.length(), 2)
  assert_eq(nackfrags[0].bitmap_base(), 1U)
  assert_eq(nackfrags[0].num_bits(), 256U)
  assert_eq(nackfrags[0].count(), 1U)
  assert_eq(nackfrags[1].bitmap_base(), 257U)
  assert_eq(nackfrags[1].num_bits(), 44U)
  assert_eq(nackfrags[1].count(), 2U)
  assert_eq(reader.next_nackfrag_count(), 3U)
}

///|
test "standard DATA_FRAG flags distinguish serialized data from key" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  for (flags, sequence, key) in [(0x01, 1L, false), (0x05, 2L, true)] {
    let reader = @core.ReliableDataReader::new(reader_id, writer_id)
    let fragment = @core.DataFragSubmessage::new(
      reader_id,
      writer_id,
      sequence,
      1U,
      1U.to_uint16(),
      4U.to_uint16(),
      4U,
      b"data".exact_view(),
    ).unwrap()
    assert_eq(fragment.flags(), 0x01)
    let decoded = @core.DataFragSubmessage::from_submessage(
      @core.Submessage::new(
        DataFrag,
        flags.to_byte(),
        fragment.to_payload().exact_view(),
      ),
    ).unwrap()
    let data = reader.accept_data_frag(decoded).unwrap().unwrap()
    assert_eq((data.flags() & @core.DATA_FLAG_KEY) != 0, key)
    assert_eq(data.serialized_payload().to_owned(), b"data")
  }
}

///|
test "ACKNACK skips enormous GAP prefixes without overflowing the final sequence" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let last = @rtps_contracts.RTPS_MAX_SEQUENCE_NUMBER
  ignore(
    reader
    .accept_data(
      @core.DataSubmessage::new(reader_id, writer_id, 1L, b"first".exact_view()),
    )
    .unwrap(),
  )
  ignore(
    reader
    .accept_data(
      @core.DataSubmessage::new(
        reader_id,
        writer_id,
        last,
        b"last".exact_view(),
      ),
    )
    .unwrap(),
  )
  reader
  .accept_gap(
    @core.GapSubmessage::new(reader_id, writer_id, 2L, last, 0U, []).unwrap(),
  )
  .unwrap()
  let heartbeat = @core.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, last, 1U,
  ).unwrap()
  let ack = reader.acknack_for_heartbeat(heartbeat).unwrap()
  assert_eq(ack.bitmap_base(), last)
  assert_eq(ack.num_bits(), 1U)
  assert_eq(ack.bitmap(), [0U])
  assert_eq(reader.acknack_for_heartbeat(heartbeat).unwrap().bitmap(), [0U])
}

///|
test "ACKNACK skips overlapping GAP prefixes but preserves unset bitmap holes" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  reader
  .accept_gap(
    @core.GapSubmessage::new(reader_id, writer_id, 500000L, 1000000L, 3U, [
      0xA0000000U,
    ]).unwrap(),
  )
  .unwrap()
  reader
  .accept_gap(
    @core.GapSubmessage::new(reader_id, writer_id, 1L, 700000L, 0U, []).unwrap(),
  )
  .unwrap()
  let heartbeat = @core.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, 1000003L, 1U,
  ).unwrap()
  let ack = reader.acknack_for_heartbeat(heartbeat).unwrap()
  assert_eq(ack.bitmap_base(), 1000001L)
  assert_eq(ack.num_bits(), 3U)
  assert_eq(ack.bitmap(), [0xA0000000U])
  reader
  .accept_gap(
    @core.GapSubmessage::new(reader_id, writer_id, 1000001L, 1000004L, 0U, []).unwrap(),
  )
  .unwrap()
  let ack = reader.acknack_for_heartbeat(heartbeat).unwrap()
  assert_eq(ack.bitmap_base(), 1000004L)
  assert_eq(ack.num_bits(), 0U)
}

///|
test "late retransmission below the duplicate window is accepted and not acknowledged early" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  assert_eq(
    reader.accept_data(
      @core.DataSubmessage::new(
        reader_id,
        writer_id,
        300L,
        b"late high".exact_view(),
      ),
    ),
    Ok(Accepted),
  )
  let heartbeat = @core.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, 300L, 1U,
  ).unwrap()
  let acknack = reader.acknack_for_heartbeat(heartbeat).unwrap()
  assert_eq(acknack.bitmap_base(), 1L)
  assert_eq(acknack.num_bits(), 256U)
  assert_eq(acknack.bitmap()[0], 0xFFFFFFFFU)
  assert_eq(reader.acknowledged_through(), 0L)
  assert_eq(
    reader.accept_data(
      @core.DataSubmessage::new(
        reader_id,
        writer_id,
        1L,
        b"late retransmit".exact_view(),
      ),
    ),
    Ok(Accepted),
  )
  assert_eq(reader.sample_count(), 2)
  assert_eq(
    reader.accept_data(
      @core.DataSubmessage::new(
        reader_id,
        writer_id,
        1L,
        b"duplicate".exact_view(),
      ),
    ),
    Ok(Duplicate),
  )
}

///|
test "retired received sequences stay covered without hiding earlier holes" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  assert_eq(
    reader.accept_data(
      @core.DataSubmessage::new(reader_id, writer_id, 1L, b"first".exact_view()),
    ),
    Ok(Accepted),
  )
  assert_eq(
    reader.accept_data(
      @core.DataSubmessage::new(
        reader_id,
        writer_id,
        300L,
        b"later".exact_view(),
      ),
    ),
    Ok(Accepted),
  )
  let heartbeat = @core.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, 300L, 1U,
  ).unwrap()
  let acknack = reader.acknack_for_heartbeat(heartbeat).unwrap()
  assert_eq(acknack.bitmap_base(), 2L)
  assert_eq(reader.acknowledged_through(), 1L)
  assert_eq(
    reader.accept_data(
      @core.DataSubmessage::new(
        reader_id,
        writer_id,
        1L,
        b"duplicate".exact_view(),
      ),
    ),
    Ok(Duplicate),
  )
}

///|
test "reliable reader rejects non-positive DATA sequence numbers" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  assert_true(
    reader.accept_data(
      @core.DataSubmessage::new(reader_id, writer_id, 0L, b"zero".exact_view()),
    )
    is Err(_),
  )
  assert_true(
    reader.accept_data(
      @core.DataSubmessage::new(
        reader_id,
        writer_id,
        -5L,
        b"negative".exact_view(),
      ),
    )
    is Err(_),
  )
  assert_eq(reader.sample_count(), 0)
}

///|
test "reliable reader plans an ACKNACK without changing state" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  assert_eq(
    reader.accept_data(
      @core.DataSubmessage::new(reader_id, writer_id, 1L, b"first".exact_view()),
    ),
    Ok(Accepted),
  )
  let heartbeat = @core.HeartbeatSubmessage::new(
    reader_id, writer_id, 1L, 3L, 1U,
  ).unwrap()
  let plan = reader.plan_acknacks_for_heartbeat(heartbeat).unwrap()
  assert_false(plan.is_empty())
  assert_eq(plan.acknacks().length(), 1)
  assert_eq(plan.nackfrags().length(), 0)
  let acknack = plan.acknacks()[0]
  assert_eq(acknack.bitmap_base(), 2L)
  assert_eq(acknack.num_bits(), 2U)
  assert_eq(acknack.bitmap(), [0xC0000000U])
  assert_eq(acknack.count(), 1U)
  assert_eq(reader.next_acknack_count(), 1U)
  assert_eq(reader.acknowledged_through(), 0L)
  assert_eq(reader.retained_sample_count(), 1)
  let replanned = reader.plan_acknacks_for_heartbeat(heartbeat).unwrap()
  assert_eq(replanned.acknacks()[0].count(), 1U)
  assert_eq(replanned.acknacks()[0].bitmap_base(), 2L)
  assert_eq(replanned.acknacks()[0].bitmap(), [0xC0000000U])
  reader.commit_control_plan(plan)
  assert_eq(reader.next_acknack_count(), 2U)
  assert_eq(reader.acknowledged_through(), 1L)
  assert_eq(reader.retained_sample_count(), 0)
  reader.commit_control_plan(plan)
  assert_eq(reader.next_acknack_count(), 2U)
  assert_eq(reader.acknowledged_through(), 1L)
  let next = reader.plan_acknacks_for_heartbeat(heartbeat).unwrap()
  assert_eq(next.acknacks()[0].count(), 2U)
}

///|
test "reliable reader plans NACK_FRAG windows without changing state" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let heartbeat = @core.HeartbeatFragSubmessage::new(
    reader_id, writer_id, 10L, 300U, 1U,
  ).unwrap()
  let plan = reader.plan_nackfrags_for_heartbeat_frag(heartbeat).unwrap()
  assert_eq(plan.acknacks().length(), 0)
  let nackfrags = plan.nackfrags()
  assert_eq(nackfrags.length(), 2)
  assert_eq(nackfrags[0].bitmap_base(), 1U)
  assert_eq(nackfrags[0].num_bits(), 256U)
  assert_eq(nackfrags[0].count(), 1U)
  assert_eq(nackfrags[1].bitmap_base(), 257U)
  assert_eq(nackfrags[1].num_bits(), 44U)
  assert_eq(nackfrags[1].count(), 2U)
  assert_eq(reader.next_nackfrag_count(), 1U)
  let replanned = reader.plan_nackfrags_for_heartbeat_frag(heartbeat).unwrap()
  assert_eq(replanned.nackfrags()[0].count(), 1U)
  assert_eq(replanned.nackfrags()[1].count(), 2U)
  reader.commit_control_plan(plan)
  assert_eq(reader.next_nackfrag_count(), 3U)
  reader.commit_control_plan(plan)
  assert_eq(reader.next_nackfrag_count(), 3U)
  let next = reader.plan_nackfrags_for_heartbeat_frag(heartbeat).unwrap()
  assert_eq(next.nackfrags()[0].count(), 3U)
  assert_eq(next.nackfrags()[1].count(), 4U)
  reader.commit_control_plan(next)
  assert_eq(reader.next_nackfrag_count(), 5U)
  ignore(
    reader
    .accept_data(
      @core.DataSubmessage::new(
        reader_id,
        writer_id,
        10L,
        b"sample".exact_view(),
      ),
    )
    .unwrap(),
  )
  let complete = reader.plan_nackfrags_for_heartbeat_frag(heartbeat).unwrap()
  assert_true(complete.is_empty())
  reader.commit_control_plan(complete)
  assert_eq(reader.next_nackfrag_count(), 5U)
}

///|
test "singular NACK_FRAG wrapper advances one count for a large HEARTBEAT_FRAG" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let heartbeat = @core.HeartbeatFragSubmessage::new(
    reader_id, writer_id, 10L, 300U, 1U,
  ).unwrap()
  let nackfrag = reader.nackfrag_for_heartbeat_frag(heartbeat).unwrap()
  assert_eq(nackfrag.bitmap_base(), 1U)
  assert_eq(nackfrag.num_bits(), 256U)
  assert_eq(nackfrag.count(), 1U)
  assert_eq(reader.next_nackfrag_count(), 2U)
  let second = reader.nackfrag_for_heartbeat_frag(heartbeat).unwrap()
  assert_eq(second.count(), 2U)
  assert_eq(reader.next_nackfrag_count(), 3U)
  ignore(
    reader
    .accept_data(
      @core.DataSubmessage::new(
        reader_id,
        writer_id,
        10L,
        b"sample".exact_view(),
      ),
    )
    .unwrap(),
  )
  assert_true(reader.nackfrag_for_heartbeat_frag(heartbeat) is Err(_))
  assert_eq(reader.next_nackfrag_count(), 3U)
}
