///|
async fn cleanup_schema_test_dir(directory : String) -> Unit nocancel {
  @fs.remove(directory, recursive=true, allow_missing=true)
}

///|
async test "schema loader caches source reads and parsed schemas" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-schema")
  defer cleanup_schema_test_dir(directory)
  let msg_dir = directory + "/share/demo_msgs/msg"
  @fs.mkdir(msg_dir, recursive=true)
  let source_path = msg_dir + "/Value.msg"
  @fs.write_text(source_path, "int32 value\n")
  let loader = SchemaLoader::from_prefixes([directory])
  let first = match loader.load_message_schema("demo_msgs/msg/Value") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(first.root().fields()[0].type_name(), "int32")
  assert_eq(loader.source_cache.length(), 1)
  assert_eq(loader.schema_cache.length(), 1)
  @fs.write_text(source_path, "string text\n")
  let second = match loader.load_message_schema("demo_msgs/msg/Value") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(second.root().fields()[0].type_name(), "int32")
  assert_eq(loader.source_cache.length(), 1)
  assert_eq(loader.schema_cache.length(), 1)
  let fresh = SchemaLoader::from_prefixes([directory])
  let third = match fresh.load_message_schema("demo_msgs/msg/Value") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(third.root().fields()[0].type_name(), "string")
}

///|
async test "schema loader validates hashes before reusing cached schemas" {
  let loader = SchemaLoader::from_prefixes([])
  let identity = @names.RosTypeIdentity::parse("std_msgs/msg/String").unwrap()
  let expected = "RIHS01_df668c740482bbd48fb39d76a70dfd4bd59db1288021743503259e948f6b1a18"
  match loader.load_message_schema_for(identity, expected_type_hash=expected) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let wrong = "RIHS01_0000000000000000000000000000000000000000000000000000000000000000"
  match loader.load_message_schema_for(identity, expected_type_hash=wrong) {
    Err(error) => assert_eq(error.kind(), InvalidData)
    Ok(_) => fail("expected cached schema hash mismatch to fail")
  }
  assert_eq(loader.schema_cache.length(), 1)
  assert_eq(loader.source_cache.length(), 1)
}

///|
/// A failed message-definition read keeps the I/O kind and the original
/// operating-system error instead of flattening it into the message text.
async test "schema loader keeps the I/O error of a failed message read" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-schema")
  defer cleanup_schema_test_dir(directory)
  let msg_dir = directory + "/share/demo_msgs/msg"
  @fs.mkdir(msg_dir, recursive=true)
  // A directory where a .msg file is expected makes the read fail.
  @fs.mkdir(msg_dir + "/Value.msg")
  let loader = SchemaLoader::from_prefixes([directory])
  match loader.load_message_schema("demo_msgs/msg/Value") {
    Ok(_) => fail("expected reading a message definition directory to fail")
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_eq(
        error.message(),
        "could not read ROS message definition: " + msg_dir + "/Value.msg",
      )
      assert_true(error.source_error() is Some(_))
      match error.cause() {
        Some(cause) => assert_eq(cause.kind(), Io)
        None => fail("a failed message read keeps the error it wrapped")
      }
    }
  }
}
