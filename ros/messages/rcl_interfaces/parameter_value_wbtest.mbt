///|
test "ParameterValue round trips every ROS parameter value variant" {
  let values : Array[RosParameterValue] = [
    NotSet,
    BoolValue(true),
    BoolValue(false),
    IntegerValue(-42L),
    IntegerValue(0L),
    DoubleValue(1.5),
    StringValue("héllo"),
    ByteArrayValue(b"\x00\x01\xff"),
    BoolArrayValue([true, false, true]),
    IntegerArrayValue([1L, -2L, 3L]),
    DoubleArrayValue([1.5, -2.25]),
    StringArrayValue(["", "hello", "世界"]),
    BoolArrayValue([]),
    ByteArrayValue(b""),
    IntegerArrayValue([]),
    DoubleArrayValue([]),
    StringArrayValue([]),
  ]
  for value in values {
    let payload = value.to_cdr_bytes()
    let decoded = RosParameterValue::from_cdr_bytes(payload).unwrap()
    assert_eq(decoded, value)
    assert_eq(decoded.parameter_type(), value.parameter_type())
  }
  assert_eq(NotSet.is_unset(), true)
  assert_eq(IntegerValue(1L).is_unset(), false)
}

///|
test "ParameterValue uses the ROS CDR field layout" {
  let integer_payload = IntegerValue(5L).to_cdr_bytes()
  assert_eq(integer_payload.length(), 56)
  assert_eq(integer_payload[0], 0)
  assert_eq(integer_payload[1], 1)
  assert_eq(integer_payload[4], 2)
  assert_eq(integer_payload[5], 0)
  assert_eq(integer_payload[12], 5)
  assert_eq(integer_payload[28], 1)
  assert_eq(integer_payload[36], 0)
  assert_eq(integer_payload[40], 0)
  assert_eq(integer_payload[44], 0)
  assert_eq(integer_payload[48], 0)
  assert_eq(integer_payload[52], 0)

  let double_array_payload = DoubleArrayValue([1.0, 2.0]).to_cdr_bytes()
  assert_eq(double_array_payload.length(), 72)
  let reader = @cdr.Reader::from_bytes(double_array_payload).unwrap()
  assert_eq(
    RosParameterValue::read_cdr(reader).unwrap(),
    DoubleArrayValue([1.0, 2.0]),
  )

  let empty_double_array_payload = DoubleArrayValue([]).to_cdr_bytes()
  assert_eq(empty_double_array_payload.length(), 56)
}

///|
test "ParameterValue accepts zero-filled trailing padding" {
  let value = StringArrayValue(["a", ""])
  let payload = value.to_cdr_bytes()
  let padded = payload + Bytes::from_array([0, 0, 0, 0, 0, 0, 0, 0])
  assert_eq(RosParameterValue::from_cdr_bytes(padded).unwrap(), value)
  let nonzero = payload + Bytes::from_array([0, 0, 1, 0])
  assert_true(RosParameterValue::from_cdr_bytes(nonzero) is Err(_))
}

///|
test "ParameterValue rejects truncated and malformed payloads" {
  let value = IntegerArrayValue([1L, -2L])
  let payload = value.to_cdr_bytes()
  for length in 0..<payload.length() {
    assert_true(
      RosParameterValue::from_cdr_bytes(payload[:length].to_owned()) is Err(_),
    )
  }

  let unknown_writer = @cdr.Writer::new()
  unknown_writer.write_u8(10)
  unknown_writer.write_bool(false)
  unknown_writer.write_i64(0L)
  unknown_writer.write_f64(0.0)
  unknown_writer.write_string("")
  unknown_writer.write_u32(0U)
  unknown_writer.write_u32(0U)
  unknown_writer.write_u32(0U)
  unknown_writer.write_u32(0U)
  unknown_writer.write_u32(0U)
  assert_true(
    RosParameterValue::from_cdr_bytes(unknown_writer.to_bytes()) is Err(_),
  )
  let invalid_bool_bytes = payload.to_array()
  invalid_bool_bytes[5] = 2
  assert_true(
    RosParameterValue::from_cdr_bytes(Bytes::from_array(invalid_bool_bytes))
    is Err(_),
  )

  let malformed_array = @cdr.Writer::new()
  malformed_array.write_u8(7)
  malformed_array.write_bool(false)
  malformed_array.write_i64(0L)
  malformed_array.write_f64(0.0)
  malformed_array.write_string("")
  malformed_array.write_u32(0U)
  malformed_array.write_u32(0U)
  malformed_array.write_u32(100U)
  malformed_array.write_u32(0U)
  malformed_array.write_u32(0U)
  assert_true(
    RosParameterValue::from_cdr_bytes(malformed_array.to_bytes()) is Err(_),
  )
}

///|
test "Parameter descriptor and result messages round trip" {
  let range = RosParameterFloatingPointRange::new(-1.0, 1.0, 0.5)
  let integer_range = RosParameterIntegerRange::new(-5L, 5L, 2UL)
  let descriptor = RosParameterDescriptor::new(
    "gain",
    ROS_PARAMETER_TYPE_DOUBLE,
    "controller gain",
    "non-zero",
    true,
    false,
    floating_point_range=range,
    integer_range~,
  ).unwrap()
  assert_eq(descriptor.name(), "gain")
  assert_eq(descriptor.parameter_type(), ROS_PARAMETER_TYPE_DOUBLE)
  assert_eq(descriptor.floating_point_range(), Some(range))
  assert_eq(descriptor.integer_range(), Some(integer_range))
  let writer = @cdr.Writer::new()
  descriptor.write_cdr(writer)
  let reader = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_eq(RosParameterDescriptor::read_cdr(reader).unwrap(), descriptor)
  assert_true(reader.remaining_is_zero_filled())

  let empty_descriptor = RosParameterDescriptor::new(
    "name",
    ROS_PARAMETER_TYPE_INTEGER,
    "",
    "",
    false,
    false,
  ).unwrap()
  let writer = @cdr.Writer::new()
  empty_descriptor.write_cdr(writer)
  let reader = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_eq(RosParameterDescriptor::read_cdr(reader).unwrap(), empty_descriptor)
  assert_true(
    RosParameterDescriptor::new("bad", 10, "", "", false, false) is Err(_),
  )

  let result = RosParameterSetResult::new(false, "read only")
  let writer = @cdr.Writer::new()
  result.write_cdr(writer)
  let reader = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_eq(RosParameterSetResult::read_cdr(reader).unwrap(), result)

  let list_result = RosParameterListResult::new(["a", "b"], ["c"])
  let writer = @cdr.Writer::new()
  list_result.write_cdr(writer)
  let reader = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_eq(RosParameterListResult::read_cdr(reader).unwrap(), list_result)
}

///|
test "parameter list result snapshots and copy helper isolate arrays" {
  let names = ["alpha", "beta"]
  let prefixes = ["/demo"]
  let result = RosParameterListResult::new(names, prefixes)
  names.push("gamma")
  prefixes.clear()
  assert_eq(result.names(), ["alpha", "beta"])
  assert_eq(result.prefixes(), ["/demo"])
  let returned_names = result.names()
  returned_names.clear()
  let returned_prefixes = result.prefixes()
  returned_prefixes.push("/other")
  assert_eq(result.names(), ["alpha", "beta"])
  assert_eq(result.prefixes(), ["/demo"])
  let copied = result.copy()
  copied.names().push("ignored")
  assert_eq(result.names(), ["alpha", "beta"])
  let original = IntegerArrayValue([1L, 2L])
  match original.copy() {
    IntegerArrayValue(values) => {
      values.clear()
      assert_eq(original, IntegerArrayValue([1L, 2L]))
    }
    _ => fail("expected an integer array parameter value")
  }
}

///|
test "Parameter descriptor rejects malformed bounded ranges" {
  let writer = @cdr.Writer::new()
  writer.write_string("bad")
  writer.write_u8(2)
  writer.write_string("")
  writer.write_string("")
  writer.write_bool(false)
  writer.write_bool(false)
  writer.write_u32(2U)
  writer.write_f64(0.0)
  writer.write_f64(0.0)
  writer.write_f64(0.0)
  writer.write_u32(0U)
  let reader = @cdr.Reader::from_bytes(writer.to_bytes()).unwrap()
  assert_true(RosParameterDescriptor::read_cdr(reader) is Err(_))
}
