///|
fn message_type_test_support(
  package_name : String,
  interface_namespace : String,
  type_name : String,
  type_hash : String,
) -> Result[@message_type.RosMessageType[Int32], @errors.RosError] {
  @message_type.RosMessageType::from_parts(
    package_name,
    interface_namespace,
    type_name,
    type_hash,
    fn(value) {
      let writer = @cdr.Writer::new()
      writer.write_i32(value)
      writer.to_bytes()
    },
    fn(payload) {
      let reader = match @cdr.Reader::from_bytes(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let value = match reader.read_i32() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if !reader.remaining_is_zero_filled() {
        return Err(
          @errors.RosError::invalid_data("trailing bytes after test message"),
        )
      }
      Ok(value)
    },
    fn(value, writer) {
      writer.write_i32(value)
      Ok(())
    },
    fn(reader) { reader.read_i32() },
  )
}

///|
test "RosMessageType validates metadata and carries nested body codecs" {
  let hash = "RIHS01_0000000000000000000000000000000000000000000000000000000000000001"
  let support = message_type_test_support("example", "msg", "Int", hash).unwrap()
  assert_eq(support.package_name(), "example")
  assert_eq(support.interface_namespace(), "msg")
  assert_eq(support.type_name(), "Int")
  assert_eq(support.type_hash(), hash)
  assert_eq(support.identity().to_type_path(), "example/msg/Int")
  let payload = support.encode(12).unwrap()
  assert_eq(support.decode(payload), Ok(12))
  let writer = @cdr.Writer::new()
  support.write_body(writer, 12).unwrap()
  assert_eq(writer.to_bytes().unwrap(), payload)
  let reader = @cdr.Reader::from_bytes(payload).unwrap()
  assert_eq(support.read_body(reader), Ok(12))
  assert_true(reader.remaining_is_zero_filled())
}

///|
test "RosMessageType rejects invalid identity and type hash metadata" {
  let valid_hash = "RIHS01_0000000000000000000000000000000000000000000000000000000000000001"
  assert_true(
    message_type_test_support("bad-package", "msg", "Int", valid_hash) is Err(_),
  )
  assert_true(
    message_type_test_support("example", "topic", "Int", valid_hash) is Err(_),
  )
  assert_true(
    message_type_test_support("example", "msg", "bad-type", valid_hash)
    is Err(_),
  )
  assert_true(
    message_type_test_support("example", "msg", "Int", "RIHS01_short") is Err(_),
  )
  assert_true(
    message_type_test_support(
      "example",
      "msg",
      "Int",
      "RIHS01_" + String::repeat("A", 64),
    )
    is Err(_),
  )
}

///|
fn[T : @rmw.TypeSupport] message_type_test_type_path(support : T) -> String {
  support.type_path()
}

///|
fn[T : @rmw.TypeSupport] message_type_test_type_hash(support : T) -> String {
  support.type_hash()
}

///|
test "RosMessageType implements the rmw TypeSupport metadata contract" {
  let hash = "RIHS01_0000000000000000000000000000000000000000000000000000000000000002"
  let support = message_type_test_support("example", "msg", "Int", hash).unwrap()
  assert_eq(message_type_test_type_path(support), "example/msg/Int")
  assert_eq(message_type_test_type_hash(support), hash)
}
