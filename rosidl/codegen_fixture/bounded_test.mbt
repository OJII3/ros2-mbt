///|
test "generated bounded message constructor isolates input arrays" {
  let values = [10, 20, 30]
  let message = @codegen_fixture.Bounded::new(values)
  values.clear()
  assert_eq(message.values(), [10, 20, 30])
  let snapshot = message.values()
  snapshot.push(40)
  assert_eq(message.values(), [10, 20, 30])
}

///|
test "generated bounded sequence codec round trips and enforces bounds" {
  let message = @codegen_fixture.Bounded::new([10, 20, 30])
  let encoded = message.to_cdr_bytes().unwrap()
  assert_eq(@codegen_fixture.Bounded::from_cdr_bytes(encoded), Ok(message))

  let writer = @cdr.Writer::new()
  match @codegen_fixture.Bounded::new([10, 20, 30, 40]).write_cdr(writer) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected bounded sequence to reject writing past its bound")
  }
  assert_eq(writer.length(), @cdr.ENCAPSULATION_LENGTH)

  let over_bound = @cdr.Writer::new()
  over_bound.write_u32(4U)
  over_bound.write_i32(10)
  over_bound.write_i32(20)
  over_bound.write_i32(30)
  over_bound.write_i32(40)
  match
    @codegen_fixture.Bounded::from_cdr_bytes(over_bound.to_bytes().unwrap()) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected bounded sequence to reject reading past its bound")
  }
}

///|
test "generated message type support keeps identity and codecs together" {
  let message = @codegen_fixture.Bounded::new([1, 2, 3])
  let support = @codegen_fixture.Bounded::type_support().unwrap()
  let encoded = support.encode(message).unwrap()
  assert_eq(support.decode(encoded).unwrap(), message)
  assert_eq(support.package_name(), "demo")
  assert_eq(support.interface_namespace(), "msg")
  assert_eq(support.type_name(), "Bounded")
  assert_eq(support.type_hash(), @codegen_fixture.Bounded_TYPE_HASH)

  let writer = @cdr.Writer::new()
  support.write_body(writer, message).unwrap()
  let reader = @cdr.Reader::from_bytes(writer.to_bytes().unwrap()).unwrap()
  assert_eq(support.read_body(reader).unwrap(), message)
  assert_true(reader.remaining_is_zero_filled())
}

///|
test "generated bounded string codec round trips Unicode and enforces bounds" {
  let message = @codegen_fixture.BoundedString::new("猫犬鳥")
  let encoded = message.to_cdr_bytes().unwrap()
  assert_eq(
    @codegen_fixture.BoundedString::from_cdr_bytes(encoded),
    Ok(message),
  )
  match @codegen_fixture.BoundedString::new("猫犬鳥魚").to_cdr_bytes() {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected bounded string to reject writing past its bound")
  }

  let writer = @cdr.Writer::new()
  writer.write_string("猫犬鳥魚")
  match
    @codegen_fixture.BoundedString::from_cdr_bytes(writer.to_bytes().unwrap()) {
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
    Ok(_) => fail("expected bounded string to reject reading past its bound")
  }
}

///|
test "fixture messages expose validated type support metadata" {
  assert_eq(
    @codegen_fixture.BoundedString::type_support()
    .unwrap()
    .identity()
    .to_type_path(),
    "demo/msg/BoundedString",
  )
  assert_eq(
    @codegen_fixture.WideStrings::type_support().unwrap().type_hash(),
    @codegen_fixture.WideStrings_TYPE_HASH,
  )
  let message = @codegen_fixture.Bounded::new([1, 2, 3])
  let reader = @cdr.Reader::from_bytes(message.to_cdr_bytes().unwrap()).unwrap()
  assert_eq(@codegen_fixture.Bounded::read_cdr(reader).unwrap(), message)
  assert_true(reader.remaining_is_zero_filled())
}
