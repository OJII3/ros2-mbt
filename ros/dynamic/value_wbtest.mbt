///|
async test "dynamic decode round-trips a generated std_msgs String" {
  let schema = match @introspection.load_message_schema("std_msgs/msg/String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let payload = @std_msgs.StringMessage::new("hello").to_cdr_bytes().unwrap()
  let value = match decode(schema, payload) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(value, ObjectValue([("data", StringValue("hello"))]))
  let yaml = match to_yaml(value) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(yaml, "data: \"hello\"\n")
}

///|
async test "dynamic decode rejects trailing garbage after the message" {
  let schema = match @introspection.load_message_schema("std_msgs/msg/String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let mut payload = @std_msgs.StringMessage::new("hi").to_cdr_bytes().unwrap()
  payload = payload + Bytes::from_array([0xFF, 0xFF, 0xFF, 0xFF])
  assert_true(decode(schema, payload) is Err(_))
}
