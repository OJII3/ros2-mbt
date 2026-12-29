///|
fn reliability_test_ids() -> Result[
  (@core.EntityId, @core.EntityId),
  @errors.RosError,
] {
  let reader_id = match @core.EntityId::new(b"rdr", 0xC7) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer_id = match @core.EntityId::new(b"wrt", 0xC2) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((reader_id, writer_id))
}

///|
fn reliability_test_append_u32_be(bytes : Array[Byte], value : UInt32) -> Unit {
  bytes.push((value >> 24).to_byte())
  bytes.push((value >> 16).to_byte())
  bytes.push((value >> 8).to_byte())
  bytes.push(value.to_byte())
}

///|
fn reliability_test_append_sequence_be(
  bytes : Array[Byte],
  value : UInt32,
) -> Unit {
  reliability_test_append_u32_be(bytes, 0U)
  reliability_test_append_u32_be(bytes, value)
}

///|
fn reliability_test_append_entity_id(
  bytes : Array[Byte],
  entity_id : @core.EntityId,
) -> Unit {
  let encoded = entity_id.to_bytes()
  for index in 0..<encoded.length() {
    bytes.push(encoded[index])
  }
}

///|
fn reliability_test_decode_big_endian_submessage(
  id : @core.SubmessageId,
  flags : Byte,
  payload : Array[Byte],
) -> @core.Submessage {
  let encoded = @core.Submessage::new(
      id,
      flags,
      Bytes::from_array(payload).exact_view(),
    )
    .to_bytes()
    .unwrap()
  @core.Submessage::from_bytes(encoded).unwrap().0
}

///|
test "RTPS HEARTBEAT round trip" {
  let (reader_id, writer_id) = match reliability_test_ids() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let heartbeat = match
    @core.HeartbeatSubmessage::new(reader_id, writer_id, 1L, 3L, 7U) {
    Ok(value) => value.with_final()
    Err(message) => fail(message.to_string())
  }
  let encoded = match heartbeat.to_submessage().to_bytes() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(encoded[0], 0x07)
  assert_eq(
    encoded[1],
    @core.HEARTBEAT_FLAG_LITTLE_ENDIAN | @core.HEARTBEAT_FLAG_FINAL,
  )
  let submessage = match @core.Submessage::from_bytes(encoded) {
    Ok((value, _)) => value
    Err(message) => fail(message.to_string())
  }
  let decoded = match @core.HeartbeatSubmessage::from_submessage(submessage) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.first_sequence_number(), 1L)
  assert_eq(decoded.last_sequence_number(), 3L)
  assert_eq(decoded.count(), 7U)
  assert_eq(decoded.flags(), heartbeat.flags())
}

///|
test "RTPS reliability parsers accept big-endian submessages" {
  let (reader_id, writer_id) = reliability_test_ids().unwrap()

  let heartbeat_body : Array[Byte] = []
  reliability_test_append_entity_id(heartbeat_body, reader_id)
  reliability_test_append_entity_id(heartbeat_body, writer_id)
  reliability_test_append_sequence_be(heartbeat_body, 1U)
  reliability_test_append_sequence_be(heartbeat_body, 3U)
  reliability_test_append_u32_be(heartbeat_body, 7U)
  let heartbeat = @core.HeartbeatSubmessage::from_submessage(
    reliability_test_decode_big_endian_submessage(
      Heartbeat,
      @core.HEARTBEAT_FLAG_FINAL,
      heartbeat_body,
    ),
  ).unwrap()
  assert_eq(heartbeat.first_sequence_number(), 1L)
  assert_eq(heartbeat.last_sequence_number(), 3L)
  assert_eq(heartbeat.count(), 7U)
  assert_eq(
    heartbeat.flags(),
    @core.HEARTBEAT_FLAG_LITTLE_ENDIAN | @core.HEARTBEAT_FLAG_FINAL,
  )

  let acknack_body : Array[Byte] = []
  reliability_test_append_entity_id(acknack_body, reader_id)
  reliability_test_append_entity_id(acknack_body, writer_id)
  reliability_test_append_sequence_be(acknack_body, 5U)
  reliability_test_append_u32_be(acknack_body, 33U)
  reliability_test_append_u32_be(acknack_body, 0x80000001U)
  reliability_test_append_u32_be(acknack_body, 0x00000001U)
  reliability_test_append_u32_be(acknack_body, 4U)
  let acknack = @core.AckNackSubmessage::from_submessage(
    reliability_test_decode_big_endian_submessage(
      AckNack,
      @core.ACKNACK_FLAG_FINAL,
      acknack_body,
    ),
  ).unwrap()
  assert_eq(acknack.bitmap_base(), 5L)
  assert_eq(acknack.num_bits(), 33U)
  assert_eq(acknack.bitmap(), [0x80000001U, 0x00000001U])
  assert_eq(acknack.count(), 4U)
  assert_eq(
    acknack.flags(),
    @core.ACKNACK_FLAG_LITTLE_ENDIAN | @core.ACKNACK_FLAG_FINAL,
  )

  let gap_body : Array[Byte] = []
  reliability_test_append_entity_id(gap_body, reader_id)
  reliability_test_append_entity_id(gap_body, writer_id)
  reliability_test_append_sequence_be(gap_body, 2U)
  reliability_test_append_sequence_be(gap_body, 4U)
  reliability_test_append_u32_be(gap_body, 5U)
  reliability_test_append_u32_be(gap_body, 0x90000000U)
  let gap = @core.GapSubmessage::from_submessage(
    reliability_test_decode_big_endian_submessage(Gap, 0, gap_body),
  ).unwrap()
  assert_eq(gap.gap_start(), 2L)
  assert_eq(gap.gap_list_base(), 4L)
  assert_eq(gap.gap_list_num_bits(), 5U)
  assert_eq(gap.gap_list_bitmap(), [0x90000000U])
  assert_eq(gap.flags(), @core.GAP_FLAG_LITTLE_ENDIAN)

  let heartbeat_frag_body : Array[Byte] = []
  reliability_test_append_entity_id(heartbeat_frag_body, reader_id)
  reliability_test_append_entity_id(heartbeat_frag_body, writer_id)
  reliability_test_append_sequence_be(heartbeat_frag_body, 9U)
  reliability_test_append_u32_be(heartbeat_frag_body, 7U)
  reliability_test_append_u32_be(heartbeat_frag_body, 3U)
  let heartbeat_frag = @core.HeartbeatFragSubmessage::from_submessage(
    reliability_test_decode_big_endian_submessage(
      HeartbeatFrag,
      0,
      heartbeat_frag_body,
    ),
  ).unwrap()
  assert_eq(heartbeat_frag.writer_sequence_number(), 9L)
  assert_eq(heartbeat_frag.last_fragment_number(), 7U)
  assert_eq(heartbeat_frag.count(), 3U)
  assert_eq(heartbeat_frag.flags(), @core.HEARTBEAT_FRAG_FLAG_LITTLE_ENDIAN)

  let nack_frag_body : Array[Byte] = []
  reliability_test_append_entity_id(nack_frag_body, reader_id)
  reliability_test_append_entity_id(nack_frag_body, writer_id)
  reliability_test_append_sequence_be(nack_frag_body, 9U)
  reliability_test_append_u32_be(nack_frag_body, 1U)
  reliability_test_append_u32_be(nack_frag_body, 7U)
  reliability_test_append_u32_be(nack_frag_body, 0xA0000000U)
  reliability_test_append_u32_be(nack_frag_body, 4U)
  let nack_frag = @core.NackFragSubmessage::from_submessage(
    reliability_test_decode_big_endian_submessage(NackFrag, 0, nack_frag_body),
  ).unwrap()
  assert_eq(nack_frag.writer_sequence_number(), 9L)
  assert_eq(nack_frag.bitmap_base(), 1U)
  assert_eq(nack_frag.num_bits(), 7U)
  assert_eq(nack_frag.bitmap(), [0xA0000000U])
  assert_eq(nack_frag.count(), 4U)
  assert_eq(nack_frag.flags(), @core.NACK_FRAG_FLAG_LITTLE_ENDIAN)
}

///|
test "RTPS ACKNACK round trips a partial bitmap" {
  let (reader_id, writer_id) = match reliability_test_ids() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let acknack = match
    @core.AckNackSubmessage::new(
      reader_id,
      writer_id,
      5L,
      33U,
      [0x80000001U, 0x00000001U],
      4U,
    ) {
    Ok(value) => value.with_final()
    Err(message) => fail(message.to_string())
  }
  let submessage = match
    @core.Submessage::from_bytes(
      match acknack.to_submessage().to_bytes() {
        Ok(value) => value
        Err(message) => fail(message.to_string())
      },
    ) {
    Ok((value, _)) => value
    Err(message) => fail(message.to_string())
  }
  let decoded = match @core.AckNackSubmessage::from_submessage(submessage) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.bitmap_base(), 5L)
  assert_eq(decoded.num_bits(), 33U)
  assert_eq(decoded.bitmap(), [0x80000001U, 0x00000001U])
  assert_eq(decoded.count(), 4U)
  assert_eq(decoded.flags(), acknack.flags())
}

///|
test "RTPS ACKNACK accepts an empty preemptive bitmap" {
  let (reader_id, writer_id) = reliability_test_ids().unwrap()
  let acknack = @core.AckNackSubmessage::new(
    reader_id,
    writer_id,
    0L,
    0U,
    [],
    1U,
  ).unwrap()
  let submessage = @core.Submessage::from_bytes(
      acknack.to_submessage().to_bytes().unwrap(),
    ).unwrap().0
  let decoded = @core.AckNackSubmessage::from_submessage(submessage).unwrap()
  assert_eq(decoded.bitmap_base(), 0L)
  assert_eq(decoded.num_bits(), 0U)
  assert_eq(decoded.bitmap(), [])
}

///|
test "RTPS GAP round trips range and bitmap gaps" {
  let (reader_id, writer_id) = match reliability_test_ids() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let gap = match
    @core.GapSubmessage::new(reader_id, writer_id, 2L, 4L, 5U, [0x90000000U]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let submessage = match
    @core.Submessage::from_bytes(
      match gap.to_submessage().to_bytes() {
        Ok(value) => value
        Err(message) => fail(message.to_string())
      },
    ) {
    Ok((value, _)) => value
    Err(message) => fail(message.to_string())
  }
  let decoded = match @core.GapSubmessage::from_submessage(submessage) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.gap_start(), 2L)
  assert_eq(decoded.gap_list_base(), 4L)
  assert_eq(decoded.gap_list_num_bits(), 5U)
  assert_eq(decoded.gap_list_bitmap(), [0x90000000U])
  assert_true(decoded.contains_sequence(2L))
  assert_true(decoded.contains_sequence(3L))
  assert_true(decoded.contains_sequence(4L))
  assert_true(decoded.contains_sequence(7L))
  assert_false(decoded.contains_sequence(1L))
  assert_false(decoded.contains_sequence(5L))
  assert_false(decoded.contains_sequence(8L))
  assert_eq(decoded.flags(), gap.flags())
}

///|
test "RTPS reliability codecs reject invalid ranges" {
  let (reader_id, writer_id) = match reliability_test_ids() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_true(
    @core.HeartbeatSubmessage::new(reader_id, writer_id, 3L, 2L, 1U) is Err(_),
  )
  assert_true(
    @core.AckNackSubmessage::new(reader_id, writer_id, 1L, 33U, [0U], 1U)
    is Err(_),
  )
  assert_true(
    @core.AckNackSubmessage::new(reader_id, writer_id, 1L, 257U, [], 1U)
    is Err(_),
  )
  assert_true(
    @core.AckNackSubmessage::new(reader_id, writer_id, 0L, 1U, [0U], 1U)
    is Err(_),
  )
  assert_true(
    @core.GapSubmessage::new(reader_id, writer_id, 3L, 2L, 0U, []) is Err(_),
  )
  assert_true(
    @core.GapSubmessage::new(reader_id, writer_id, 1L, 1L, 33U, []) is Err(_),
  )
}

///|
test "RTPS fragment reliability codecs round trip" {
  let (reader_id, writer_id) = reliability_test_ids().unwrap()
  let heartbeat = @core.HeartbeatFragSubmessage::new(
    reader_id, writer_id, 9L, 7U, 3U,
  ).unwrap()
  let heartbeat_submessage = @core.Submessage::from_bytes(
      heartbeat.to_submessage().to_bytes().unwrap(),
    ).unwrap().0
  let decoded_heartbeat = @core.HeartbeatFragSubmessage::from_submessage(
    heartbeat_submessage,
  ).unwrap()
  assert_eq(decoded_heartbeat.writer_sequence_number(), 9L)
  assert_eq(decoded_heartbeat.last_fragment_number(), 7U)
  assert_eq(decoded_heartbeat.count(), 3U)

  let nack = @core.NackFragSubmessage::new(
    reader_id,
    writer_id,
    9L,
    1U,
    7U,
    [0xA0000000U],
    4U,
  ).unwrap()
  let nack_submessage = @core.Submessage::from_bytes(
      nack.to_submessage().to_bytes().unwrap(),
    ).unwrap().0
  let decoded_nack = @core.NackFragSubmessage::from_submessage(nack_submessage).unwrap()
  assert_eq(decoded_nack.writer_sequence_number(), 9L)
  assert_eq(decoded_nack.bitmap_base(), 1U)
  assert_eq(decoded_nack.num_bits(), 7U)
  assert_eq(decoded_nack.bitmap(), [0xA0000000U])
  assert_eq(decoded_nack.count(), 4U)
}

///|
test "RTPS sequence bitmap constructors and getters isolate arrays" {
  let acknack_words = [0x80000000U]
  let acknack = @core.AckNackSubmessage::new(
    @core.EntityId::new(b"rdr", 0xC7).unwrap(),
    @core.EntityId::new(b"wrt", 0xC2).unwrap(),
    1L,
    1U,
    acknack_words,
    1U,
  ).unwrap()
  acknack_words[0] = 0U
  let bitmap = acknack.bitmap()
  bitmap[0] = 0U
  assert_eq(acknack.bitmap(), [0x80000000U])

  let gap_words = [0x80000000U]
  let gap = @core.GapSubmessage::new(
    @core.EntityId::new(b"rdr", 0xC7).unwrap(),
    @core.EntityId::new(b"wrt", 0xC2).unwrap(),
    1L,
    1L,
    1U,
    gap_words,
  ).unwrap()
  gap_words[0] = 0U
  let gap_bitmap = gap.gap_list_bitmap()
  gap_bitmap[0] = 0U
  assert_eq(gap.gap_list_bitmap(), [0x80000000U])

  let nackfrag_words = [0x80000000U]
  let nackfrag = @core.NackFragSubmessage::new(
    @core.EntityId::new(b"rdr", 0xC7).unwrap(),
    @core.EntityId::new(b"wrt", 0xC2).unwrap(),
    1L,
    1U,
    1U,
    nackfrag_words,
    1U,
  ).unwrap()
  nackfrag_words[0] = 0U
  let frag_bitmap = nackfrag.bitmap()
  frag_bitmap[0] = 0U
  assert_eq(nackfrag.bitmap(), [0x80000000U])
}

///|
test "RTPS GAP membership does not alias high sequence numbers" {
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let gap = @core.GapSubmessage::new(reader_id, writer_id, 1L, 1L, 1U, [
    0x80000000U,
  ]).unwrap()
  assert_true(gap.contains_sequence(1L))
  assert_false(gap.contains_sequence(1L + 4294967296L))
}
