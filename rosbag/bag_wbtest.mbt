///|
fn write_test_u16_le(buffer : Buffer, value : UInt32) -> Unit {
  buffer.write_byte(value.to_uint16().to_byte())
  buffer.write_byte((value >> 8).to_uint16().to_byte())
}

///|
fn write_test_string(buffer : Buffer, value : StringView) -> Unit {
  let bytes = @utf8.encode(value)
  buffer.write_uint_le(bytes.length().reinterpret_as_uint())
  buffer.write_bytesview(bytes)
}

///|
fn write_test_record(buffer : Buffer, opcode : Byte, payload : Bytes) -> Unit {
  buffer.write_byte(opcode)
  buffer.write_uint64_le(payload.length().reinterpret_as_uint().to_uint64())
  buffer.write_bytesview(payload)
}

///|
async fn write_test_mcap(
  path : String,
  topic : String,
  log_time_ns : UInt64,
) -> Unit {
  let out = Buffer()
  out.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  write_test_string(header, "ros2")
  write_test_string(header, "")
  write_test_record(out, 0x01, header.to_bytes())
  let schema = Buffer()
  write_test_u16_le(schema, 1U)
  write_test_string(schema, "std_msgs/msg/String")
  write_test_string(schema, "ros2msg")
  schema.write_uint_le(0U)
  write_test_record(out, 0x03, schema.to_bytes())
  let channel = Buffer()
  write_test_u16_le(channel, 1U)
  write_test_u16_le(channel, 1U)
  write_test_string(channel, topic)
  write_test_string(channel, "cdr")
  channel.write_uint_le(0U)
  write_test_record(out, 0x04, channel.to_bytes())
  let message = Buffer()
  write_test_u16_le(message, 1U)
  message.write_uint_le(0U)
  message.write_uint64_le(log_time_ns)
  message.write_uint64_le(log_time_ns)
  message.write_bytesview(b"\x00\x01\x00\x00")
  write_test_record(out, 0x05, message.to_bytes())
  write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  @fs.write_binary(path, out.to_bytes())
}

///|
fn test_metadata(relative_file_paths : Array[String]) -> String {
  let lines = [
    "rosbag2_bagfile_information:", "  version: 9", "  storage_identifier: mcap",
    "  compression_mode: \"\"", "  relative_file_paths:",
  ]
  for path in relative_file_paths {
    lines.push("    - " + path)
  }
  lines.push("  files:")
  lines.push("    - path: " + relative_file_paths[0])
  lines.join("\n") + "\n"
}

///|
async fn cleanup_test_bag(directory : String) -> Unit nocancel {
  for name in ["part_0.mcap", "part_1.mcap", "single.mcap", "metadata.yaml"] {
    @fs.remove(join_bag_path(directory, name), allow_missing=true)
  }
  @fs.remove(directory, allow_missing=true)
}

///|
test "bag metadata reads storage identifier and playback order" {
  let metadata = parse_bag_metadata(
    "rosbag2_bagfile_information:\n" +
    "  version: 9\n" +
    "  storage_identifier: mcap\n" +
    "  compression_mode: \"\"\n" +
    "  relative_file_paths:\n" +
    "    - part_0.mcap\n" +
    "    - 'part_1.mcap'\n" +
    "  files:\n" +
    "    - path: part_0.mcap\n",
  ).unwrap()
  assert_eq(metadata.storage_identifier, "mcap")
  assert_eq(metadata.compression_mode, "")
  assert_eq(metadata.relative_file_paths, ["part_0.mcap", "part_1.mcap"])
}

///|
async test "scan bag follows metadata order across MCAP files" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag")
  defer cleanup_test_bag(directory)
  let first_path = join_bag_path(directory, "part_1.mcap")
  let second_path = join_bag_path(directory, "part_0.mcap")
  write_test_mcap(first_path, "/first", 1_000_000_000UL)
  write_test_mcap(second_path, "/second", 2_000_000_000UL)
  @fs.write_text(
    join_bag_path(directory, "metadata.yaml"),
    test_metadata(["part_1.mcap", "part_0.mcap"]),
  )
  let recording = scan_bag(directory).unwrap()
  assert_eq(recording.topics().map(fn(topic) { topic.name() }), [
    "/first", "/second",
  ])
  let published : Array[String] = []
  let sleeps : Array[Int32] = []
  let message_count = play(
    recording,
    [],
    1000U,
    fn() { 0L },
    fn(duration_ms) {
      sleeps.push(duration_ms)
      Ok(())
    },
    fn(topic, _) {
      published.push(topic)
      Ok(())
    },
  ).unwrap()
  assert_eq(message_count, 2UL)
  assert_eq(published, ["/first", "/second"])
  assert_eq(sleeps, [1000])
}

///|
async test "scan bag accepts a single MCAP file" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_test_mcap(path, "/chatter", 1_000_000_000UL)
  let recording = scan_bag(path).unwrap()
  assert_eq(recording.topics().map(fn(topic) { topic.name() }), ["/chatter"])
}

///|
async test "scan bag rejects a directory without metadata" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag")
  defer cleanup_test_bag(directory)
  match scan_bag(directory) {
    Ok(_) => fail("expected a missing metadata.yaml error")
    Err(message) => {
      assert_eq(message.kind(), Io)
      assert_true(message.to_string().contains("metadata.yaml"))
    }
  }
}

///|
fn write_test_metadata_record(
  buffer : Buffer,
  name : String,
  entries : Array[(String, String)],
) -> Unit {
  let payload = Buffer()
  write_test_string(payload, name)
  let metadata = Buffer()
  for (key, value) in entries {
    write_test_string(metadata, key)
    write_test_string(metadata, value)
  }
  let bytes = metadata.to_bytes()
  payload.write_uint_le(bytes.length().reinterpret_as_uint())
  payload.write_bytesview(bytes)
  write_test_record(buffer, 0x0C, payload.to_bytes())
}

///|
async fn write_test_mcap_with_metadata(
  path : String,
  serialized_metadata : String,
) -> Unit {
  let out = Buffer()
  out.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  write_test_string(header, "ros2")
  write_test_string(header, "")
  write_test_record(out, 0x01, header.to_bytes())
  write_test_metadata_record(out, "rosbag2", [
    ("serialized_metadata", serialized_metadata),
  ])
  let schema = Buffer()
  write_test_u16_le(schema, 1U)
  write_test_string(schema, "std_msgs/msg/String")
  write_test_string(schema, "ros2msg")
  schema.write_uint_le(0U)
  write_test_record(out, 0x03, schema.to_bytes())
  let channel = Buffer()
  write_test_u16_le(channel, 1U)
  write_test_u16_le(channel, 1U)
  write_test_string(channel, "/chatter")
  write_test_string(channel, "cdr")
  channel.write_uint_le(0U)
  write_test_record(out, 0x04, channel.to_bytes())
  let message = Buffer()
  write_test_u16_le(message, 1U)
  message.write_uint_le(0U)
  message.write_uint64_le(1_000_000_000UL)
  message.write_uint64_le(1_000_000_000UL)
  message.write_bytesview(b"\x00\x01\x00\x00")
  write_test_record(out, 0x05, message.to_bytes())
  write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  @fs.write_binary(path, out.to_bytes())
}

///|
test "bag metadata reads known keys by name and ignores unknown keys" {
  let metadata = parse_bag_metadata(
    "rosbag2_bagfile_information:\n" +
    "  version: 9\n" +
    "  storage_identifier: mcap\n" +
    "  storage_identifier_note: mcap\n" +
    "  compression_mode: \"\"\n" +
    "  relative_file_paths:\n" +
    "    - part_0.mcap\n" +
    "    - 'part_1.mcap'\n" +
    "  files:\n" +
    "    - path: part_0.mcap\n" +
    "      message_count: 3\n" +
    "  custom:\n" +
    "    nested: value\n",
  ).unwrap()
  assert_eq(metadata.storage_identifier, "mcap")
  assert_eq(metadata.compression_mode, "")
  assert_eq(metadata.relative_file_paths, ["part_0.mcap", "part_1.mcap"])
}

///|
test "bag metadata rejects missing keys and mistyped values" {
  match parse_bag_metadata("version: 9\n") {
    Ok(_) => fail("expected a missing root key error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("rosbag2_bagfile_information"))
    }
  }
  match parse_bag_metadata("rosbag2_bagfile_information:\n  version: 9\n") {
    Ok(_) => fail("expected a missing storage_identifier error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("storage_identifier"))
    }
  }
  match
    parse_bag_metadata(
      "rosbag2_bagfile_information:\n" +
      "  storage_identifier:\n" +
      "    - mcap\n",
    ) {
    Ok(_) => fail("expected a storage_identifier type error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("storage_identifier"))
      assert_true(error.message().contains("scalar"))
    }
  }
  match
    parse_bag_metadata(
      "rosbag2_bagfile_information:\n" +
      "  storage_identifier: mcap\n" +
      "  relative_file_paths: part_0.mcap\n",
    ) {
    Ok(_) => fail("expected a relative_file_paths type error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("relative_file_paths"))
      assert_true(error.message().contains("list"))
    }
  }
  match
    parse_bag_metadata(
      "rosbag2_bagfile_information:\n" +
      "  storage_identifier: mcap\n" +
      "  compression_mode:\n" +
      "    - MESSAGE\n",
    ) {
    Ok(_) => fail("expected a compression_mode type error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("compression_mode"))
    }
  }
  match
    parse_bag_metadata(
      "rosbag2_bagfile_information:\n" +
      "  storage_identifier: mcap\n" +
      "  relative_file_paths:\n" +
      "    - \"\"\n",
    ) {
    Ok(_) => fail("expected an empty file path error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("empty file path"))
    }
  }
}

///|
async test "scan bag rejects message-compressed rosbag2 metadata" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_test_mcap_with_metadata(
    path,
    "rosbag2_bagfile_information:\n" +
    "  storage_identifier: mcap\n" +
    "  compression_mode: MESSAGE\n",
  )
  match scan_bag(path) {
    Ok(_) => fail("expected a message-compressed bag error")
    Err(error) => {
      assert_eq(error.kind(), Unsupported)
      assert_true(error.message().contains("compressed"))
    }
  }
}

///|
async test "scan bag ignores compression_mode text in unrelated metadata" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_test_mcap_with_metadata(
    path,
    "rosbag2_bagfile_information:\n" +
    "  storage_identifier: mcap\n" +
    "  compression_mode: \"\"\n" +
    "  note: compression_mode: MESSAGE\n",
  )
  let recording = scan_bag(path).unwrap()
  assert_eq(recording.topics().map(fn(topic) { topic.name() }), ["/chatter"])
}

///|
fn write_test_message_record(
  buffer : Buffer,
  channel_id : UInt32,
  log_time_ns : UInt64,
  payload : Bytes,
) -> Unit {
  let message = Buffer()
  write_test_u16_le(message, channel_id)
  message.write_uint_le(0U)
  message.write_uint64_le(log_time_ns)
  message.write_uint64_le(log_time_ns)
  message.write_bytesview(payload)
  write_test_record(buffer, 0x05, message.to_bytes())
}

///|
fn write_test_chunk_record(buffer : Buffer, records : Bytes) -> Unit {
  let chunk = Buffer()
  chunk.write_uint64_le(0UL)
  chunk.write_uint64_le(0UL)
  chunk.write_uint64_le(records.length().reinterpret_as_uint().to_uint64())
  chunk.write_uint_le(0U)
  write_test_string(chunk, "")
  chunk.write_uint64_le(records.length().reinterpret_as_uint().to_uint64())
  chunk.write_bytesview(records)
  write_test_record(buffer, 0x06, chunk.to_bytes())
}

///|
async fn write_test_chunked_bag(path : String) -> Unit {
  let out = Buffer()
  out.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  write_test_string(header, "ros2")
  write_test_string(header, "")
  write_test_record(out, 0x01, header.to_bytes())
  let schema = Buffer()
  write_test_u16_le(schema, 1U)
  write_test_string(schema, "std_msgs/msg/String")
  write_test_string(schema, "ros2msg")
  schema.write_uint_le(0U)
  write_test_record(out, 0x03, schema.to_bytes())
  for (channel_id, topic) in [(1U, "/first"), (2U, "/second")] {
    let channel = Buffer()
    write_test_u16_le(channel, channel_id)
    write_test_u16_le(channel, 1U)
    write_test_string(channel, topic)
    write_test_string(channel, "cdr")
    channel.write_uint_le(0U)
    write_test_record(out, 0x04, channel.to_bytes())
  }
  write_test_message_record(out, 1U, 1_000_000_000UL, b"a1")
  let records = Buffer()
  write_test_message_record(records, 2U, 1_500_000_000UL, b"b1")
  write_test_message_record(records, 1U, 2_000_000_000UL, b"a2")
  write_test_chunk_record(out, records.to_bytes())
  write_test_message_record(out, 2U, 2_500_000_000UL, b"b2")
  write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  @fs.write_binary(path, out.to_bytes())
}

///|
async test "bag scan indexes chunked and unchunked messages in one pass" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_test_chunked_bag(path)
  let recording = scan_bag(path).unwrap()
  assert_eq(recording.first_log_time_ns(), Some(1_000_000_000UL))
  assert_eq(recording.files[0].catalog.messages.length(), 4)
  let source = recording
    .open_file_source(0, recording.select_topics([]).unwrap())
    .unwrap()
  defer source.close()
  let seen : Array[String] = []
  while true {
    match source.next().unwrap() {
      None => break
      Some(message) =>
        seen.push(message.topic_name() + ":" + @utf8.decode(message.payload()))
    }
  }
  assert_eq(seen, ["/first:a1", "/second:b1", "/first:a2", "/second:b2"])
  assert_eq(source.payload_bytes_read(), 8UL)
}

///|
async test "bag playback reads only the payloads of selected topics" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_test_chunked_bag(path)
  let recording = scan_bag(path).unwrap()
  let source = recording
    .open_file_source(0, recording.select_topics(["/second"]).unwrap())
    .unwrap()
  defer source.close()
  let seen : Array[String] = []
  while true {
    match source.next().unwrap() {
      None => break
      Some(message) => seen.push(@utf8.decode(message.payload()))
    }
  }
  assert_eq(seen, ["b1", "b2"])
  // Two 2-byte payloads: the unselected topic's payloads are never read, so
  // the count stays at the selected payload bytes instead of the file size.
  assert_eq(source.payload_bytes_read(), 4UL)
}
