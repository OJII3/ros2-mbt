///|
test "RTPS message round trip" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let header = @core.Header::new(prefix, @core.VendorId::new(1, 15))
  let message = @core.Message::new(header)
  message.add(@core.Submessage::new(InfoTimestamp, 0x01, b"abcd".exact_view()))
  message.add(@core.Submessage::new(Data, 0x05, b"payload".exact_view()))
  let encoded = match message.to_bytes() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(
    encoded, b"RTPS\x02\x03\x01\x0F\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0A\x0B\x09\x01\x04\x00abcd\x15\x05\x07\x00payload",
  )
  let decoded = match @core.Message::from_bytes(encoded) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.header().to_bytes(), header.to_bytes())
  assert_eq(decoded.submessages(), message.submessages())
}

///|
test "RTPS message inserts PAD before an unaligned following submessage" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let message = @core.Message::new(
    @core.Header::new(prefix, @core.VendorId::new(1, 15)),
  )
  message.add(@core.Submessage::new(InfoTimestamp, 0x01, b"abc".exact_view()))
  message.add(@core.Submessage::new(Data, 0x05, b"payload".exact_view()))
  let encoded = match message.to_bytes() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let decoded = match @core.Message::from_bytes(encoded) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.submessages().length(), 3)
  assert_eq(decoded.submessages()[0].id(), InfoTimestamp)
  assert_eq(decoded.submessages()[1].id(), Pad)
  assert_eq(decoded.submessages()[1].payload().length(), 1)
  assert_eq(decoded.submessages()[2].id(), Data)
}

///|
test "RTPS submessage uses big-endian length without little-endian flag" {
  let submessage = @core.Submessage::new(Data, 0, b"abc".exact_view())
  let encoded = match submessage.to_bytes() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(encoded, b"\x15\x00\x00\x03abc")
  let decoded = match @core.Submessage::from_bytes(encoded) {
    Ok((value, _)) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded, submessage)
}

///|
test "RTPS message rejects truncated submessage" {
  match
    @core.Message::from_bytes(
      b"RTPS\x02\x03\x01\x0F\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0A\x0B\x15\x01\x08",
    ) {
    Err(error) => assert_eq(error.kind(), Protocol)
    Ok(_) => fail("expected truncated RTPS message to fail")
  }
}

///|
test "RTPS message rejects oversized submessage payloads" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let message = @core.Message::new(
    @core.Header::new(prefix, @core.VendorId::new(1, 15)),
  )
  message.add(
    @core.Submessage::new(Data, 0, Bytes::make(65536, 0).exact_view()),
  )
  match message.to_bytes() {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected oversized RTPS payload to fail")
  }
}

///|
test "RTPS message pads every unaligned non-final submessage" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let message = @core.Message::new(
    @core.Header::new(prefix, @core.VendorId::new(1, 15)),
  )
  message.add(@core.Submessage::new(InfoTimestamp, 0x01, b"a".exact_view()))
  message.add(@core.Submessage::new(Data, 0x01, b"bc".exact_view()))
  message.add(@core.Submessage::new(InfoDestination, 0x01, b"def".exact_view()))
  message.add(@core.Submessage::new(InfoTimestamp, 0x01, b"g".exact_view()))
  let encoded = message.to_bytes().unwrap()
  assert_eq(
    encoded, b"RTPS\x02\x03\x01\x0F\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0A\x0B\x09\x01\x01\x00a\x01\x01\x03\x00\x00\x00\x00\x15\x01\x02\x00bc\x01\x01\x02\x00\x00\x00\x0E\x01\x03\x00def\x01\x01\x01\x00\x00\x09\x01\x01\x00g",
  )
  assert_eq(encoded.length(), 61)
  let decoded = @core.Message::from_bytes(encoded).unwrap()
  let submessages = decoded.submessages()
  assert_eq(submessages.length(), 7)
  assert_eq(submessages[0].payload().to_owned(), b"a")
  assert_eq(submessages[1].id(), Pad)
  assert_eq(submessages[1].payload().length(), 3)
  assert_eq(submessages[2].payload().to_owned(), b"bc")
  assert_eq(submessages[3].id(), Pad)
  assert_eq(submessages[3].payload().length(), 2)
  assert_eq(submessages[4].payload().to_owned(), b"def")
  assert_eq(submessages[5].id(), Pad)
  assert_eq(submessages[5].payload().length(), 1)
  assert_eq(submessages[6].payload().to_owned(), b"g")
}

///|
test "RTPS empty message serializes only its header" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let header = @core.Header::new(prefix, @core.VendorId::new(1, 15))
  let message = @core.Message::new(header)
  let encoded = message.to_bytes().unwrap()
  assert_eq(encoded, header.to_bytes())
  assert_eq(encoded.length(), @core.HEADER_LENGTH)
  let decoded = @core.Message::from_bytes(encoded).unwrap()
  assert_eq(decoded.header(), header)
  assert_eq(decoded.submessages().length(), 0)
}

///|
test "RTPS Submessage::to_bytes rejects oversized payloads" {
  let submessage = @core.Submessage::new(
    Data,
    0x01,
    Bytes::make(65536, 0).exact_view(),
  )
  match submessage.to_bytes() {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected oversized RTPS submessage to fail")
  }
}

///|
test "RTPS Message::submessages returns a snapshot" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let message = @core.Message::new(
    @core.Header::new(prefix, @core.VendorId::new(1, 15)),
  )
  message.add(@core.Submessage::new(Data, 0x05, b"payload".exact_view()))
  let submessages = message.submessages()
  submessages.clear()
  assert_eq(message.submessages().length(), 1)
  assert_eq(message.submessages()[0].id(), Data)
}
