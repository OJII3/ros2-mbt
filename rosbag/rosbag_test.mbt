///|
fn pub_test_u16_le(buffer : Buffer, value : Int32) -> Unit {
  buffer.write_byte(value.to_uint16().to_byte())
  buffer.write_byte((value >> 8).to_uint16().to_byte())
}

///|
fn pub_test_string(buffer : Buffer, value : String) -> Unit {
  let bytes = @utf8.encode(value)
  buffer.write_uint_le(bytes.length().reinterpret_as_uint())
  buffer.write_bytesview(bytes)
}

///|
fn pub_test_record(buffer : Buffer, opcode : Byte, payload : Bytes) -> Unit {
  buffer.write_byte(opcode)
  buffer.write_uint64_le(payload.length().reinterpret_as_uint().to_uint64())
  buffer.write_bytesview(payload)
}

///|
async fn pub_write_mcap(
  path : String,
  messages : Array[(String, UInt64, Bytes)],
) -> Unit {
  let topics : Array[String] = []
  for (topic, _, _) in messages {
    if !topics.contains(topic) {
      topics.push(topic)
    }
  }
  let out = Buffer()
  out.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  pub_test_string(header, "ros2")
  pub_test_string(header, "")
  pub_test_record(out, 0x01, header.to_bytes())
  let schema = Buffer()
  pub_test_u16_le(schema, 1)
  pub_test_string(schema, "std_msgs/msg/String")
  pub_test_string(schema, "ros2msg")
  schema.write_uint_le(0U)
  pub_test_record(out, 0x03, schema.to_bytes())
  let mut index = 0
  while index < topics.length() {
    let channel = Buffer()
    pub_test_u16_le(channel, index + 1)
    pub_test_u16_le(channel, 1)
    pub_test_string(channel, topics[index])
    pub_test_string(channel, "cdr")
    channel.write_uint_le(0U)
    pub_test_record(out, 0x04, channel.to_bytes())
    index += 1
  }
  for (topic, log_time_ns, payload) in messages {
    let channel_id = match
      topics.search_by(fn(candidate) { candidate == topic }) {
      Some(found) => found + 1
      None => 1
    }
    let message = Buffer()
    pub_test_u16_le(message, channel_id)
    message.write_uint_le(0U)
    message.write_uint64_le(log_time_ns)
    message.write_uint64_le(log_time_ns)
    message.write_bytesview(payload)
    pub_test_record(out, 0x05, message.to_bytes())
  }
  pub_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  @fs.write_binary(path, out.to_bytes())
}

///|
fn pub_test_metadata(relative_file_paths : Array[String]) -> String {
  let lines = [
    "rosbag2_bagfile_information:", "  version: 9", "  storage_identifier: mcap",
    "  compression_mode: \"\"", "  relative_file_paths:",
  ]
  for path in relative_file_paths {
    lines.push("    - " + path)
  }
  lines.join("\n") + "\n"
}

///|
fn pub_join(directory : String, name : String) -> String {
  if directory.has_suffix("/") {
    directory + name
  } else {
    directory + "/" + name
  }
}

///|
async fn pub_cleanup(
  directory : String,
  names : Array[String],
) -> Unit nocancel {
  for name in names {
    @fs.remove(pub_join(directory, name), allow_missing=true)
  }
  @fs.remove(directory, allow_missing=true)
}

///|
async fn pub_test_bag(directory : String) -> @rosbag.BagRecording {
  let first_path = pub_join(directory, "part_1.mcap")
  let second_path = pub_join(directory, "part_0.mcap")
  let first : Array[(String, UInt64, Bytes)] = [
    ("/first", 1_000_000_000UL, b"a1"),
    ("/second", 1_500_000_000UL, b"b1"),
  ]
  let second : Array[(String, UInt64, Bytes)] = [
    ("/second", 2_000_000_000UL, b"b2"),
    ("/first", 3_000_000_000UL, b"a2"),
  ]
  pub_write_mcap(first_path, first)
  pub_write_mcap(second_path, second)
  @fs.write_text(
    pub_join(directory, "metadata.yaml"),
    pub_test_metadata(["part_1.mcap", "part_0.mcap"]),
  )
  @rosbag.scan_bag(directory).unwrap()
}

///|
async test "bag topic selection validates once and rejects unknown topics" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-public")
  defer pub_cleanup(directory, ["part_1.mcap", "part_0.mcap", "metadata.yaml"])
  let recording = pub_test_bag(directory)
  let all = recording.select_topics([]).unwrap()
  assert_true(all.is_all())
  assert_eq(all.names(), ["/first", "/second"])
  assert_true(all.contains("/first"))
  assert_true(all.contains("/second"))
  let selected = recording.select_topics(["/first", "/first"]).unwrap()
  assert_false(selected.is_all())
  assert_eq(selected.names(), ["/first"])
  assert_eq(selected.topics().map(fn(topic) { topic.name() }), ["/first"])
  assert_true(selected.contains("/first"))
  assert_false(selected.contains("/second"))
  match recording.select_topics(["/missing"]) {
    Ok(_) => fail("expected unknown topic error")
    Err(error) => {
      assert_eq(error.kind(), NotFound)
      assert_true(error.message().contains("/missing"))
    }
  }
  match recording.open_source(["/missing"]) {
    Ok(_) => fail("expected unknown topic error")
    Err(error) => assert_eq(error.kind(), NotFound)
  }
}

///|
async test "bag message source follows metadata file order and filters topics" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-public")
  defer pub_cleanup(directory, ["part_1.mcap", "part_0.mcap", "metadata.yaml"])
  let recording = pub_test_bag(directory)
  assert_eq(recording.file_count(), 2)

  let all_messages : Array[String] = []
  let source = recording.open_source([]).unwrap()
  defer source.close()
  while true {
    match source.next().unwrap() {
      None => break
      Some(message) =>
        all_messages.push(
          message.topic_name() +
          ":" +
          message.log_time_ns().to_string() +
          ":" +
          @utf8.decode(message.payload()),
        )
    }
  }
  assert_eq(all_messages, [
    "/first:1000000000:a1", "/second:1500000000:b1", "/second:2000000000:b2", "/first:3000000000:a2",
  ])
  assert_true(source.next().unwrap() is None)

  let filtered : Array[String] = []
  let filtered_source = recording.open_source(["/second"]).unwrap()
  defer filtered_source.close()
  while true {
    match filtered_source.next().unwrap() {
      None => break
      Some(message) => filtered.push(message.topic_name())
    }
  }
  assert_eq(filtered, ["/second", "/second"])

  let file_source = recording
    .open_file_source(0, recording.select_topics(["/first"]).unwrap())
    .unwrap()
  defer file_source.close()
  assert_eq(file_source.next().unwrap().unwrap().topic_name(), "/first")
  assert_true(file_source.next().unwrap() is None)
  assert_true(file_source.next().unwrap() is None)
  assert_true(file_source.is_exhausted())
}

///|
async test "MCAP source is bound to its catalog and detects file changes" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-public")
  defer pub_cleanup(directory, [
    "part_1.mcap", "part_0.mcap", "metadata.yaml", "other.mcap",
  ])
  let recording = pub_test_bag(directory)
  let selection = recording.select_topics(["/first"]).unwrap()
  let source = recording.open_file_source(0, selection).unwrap()
  source.close()
  match source.next() {
    Ok(_) => fail("expected closed source error")
    Err(error) => assert_eq(error.kind(), InvalidState)
  }
  match recording.open_file_source(3, selection) {
    Ok(_) => fail("expected index error")
    Err(error) => assert_eq(error.kind(), InvalidArgument)
  }
  let other_path = pub_join(directory, "other.mcap")
  pub_write_mcap(other_path, [("/other", 1UL, b"o")])
  let other = @rosbag.scan_bag(other_path).unwrap()
  let other_selection = other.select_topics(["/other"]).unwrap()
  match recording.open_file_source(0, other_selection) {
    Ok(_) => fail("expected selection ownership error")
    Err(error) => assert_eq(error.kind(), NotFound)
  }

  let first_path = pub_join(directory, "part_1.mcap")
  pub_write_mcap(first_path, [("/first", 1_000_000_000UL, b"changed payload")])
  match recording.open_file_source(0, selection) {
    Ok(_) => fail("expected changed-file error")
    Err(error) => {
      assert_eq(error.kind(), InvalidState)
      assert_true(error.message().contains("changed"))
    }
  }
  match recording.open_source([]) {
    Ok(_) => fail("expected changed-file error")
    Err(error) => assert_eq(error.kind(), InvalidState)
  }
}

///|
async test "bag playback paces messages and propagates sleep and publish errors" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-public")
  defer pub_cleanup(directory, ["part_1.mcap", "part_0.mcap", "metadata.yaml"])
  let recording = pub_test_bag(directory)
  let mut now = 0L
  let sleeps : Array[Int32] = []
  let published : Array[String] = []
  let count = @rosbag.play(
    recording,
    [],
    1000U,
    fn() { now },
    fn(duration_ms) {
      sleeps.push(duration_ms)
      now += duration_ms.to_int64()
      Ok(())
    },
    fn(topic, _) {
      published.push(topic)
      Ok(())
    },
  ).unwrap()
  assert_eq(count, 4UL)
  assert_eq(sleeps, [500, 500, 1000])
  assert_eq(published, ["/first", "/second", "/second", "/first"])

  let zero_rate_sleeps : Array[Int32] = []
  let zero_rate_publishes : Array[String] = []
  match
    @rosbag.play(
      recording,
      [],
      0U,
      fn() { 0L },
      fn(duration_ms) {
        zero_rate_sleeps.push(duration_ms)
        Ok(())
      },
      fn(topic, _) {
        zero_rate_publishes.push(topic)
        Ok(())
      },
    ) {
    Ok(_) => fail("expected zero-rate error")
    Err(error) => assert_eq(error.kind(), InvalidArgument)
  }
  assert_eq(zero_rate_sleeps, [])
  assert_eq(zero_rate_publishes, [])

  let publish_error = @errors.RosError::capacity_exceeded("queue full")
  let failed_publish = @rosbag.play(
    recording,
    ["/first"],
    1000U,
    fn() { 0L },
    fn(_) { Ok(()) },
    fn(_, _) { Err(publish_error) },
  )
  guard failed_publish is Err(error) else { fail("expected publish failure") }
  assert_eq(error.kind(), CapacityExceeded)
  assert_eq(error.message(), "queue full")
  assert_eq(error.cause(), Some(publish_error))
  assert_true(error.context().unwrap().contains("publish"))
  assert_true(error.to_string().contains("/first"))

  let sleep_error = @errors.RosError::timeout("sleep interrupted")
  let published_before_sleep : Array[String] = []
  let failed_sleep = @rosbag.play(
    recording,
    ["/first"],
    1000U,
    fn() { 0L },
    fn(_) { Err(sleep_error) },
    fn(topic, _) {
      published_before_sleep.push(topic)
      Ok(())
    },
  )
  assert_eq(failed_sleep, Err(sleep_error))
  assert_eq(published_before_sleep, ["/first"])
}

///|
async test "bag playback reads only the payloads of selected topics" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-public")
  defer pub_cleanup(directory, ["single.mcap"])
  let path = pub_join(directory, "single.mcap")
  let buffer = Buffer()
  for _ in 0..<64 {
    buffer.write_byte(b's')
  }
  let big_payload = buffer.to_bytes()
  pub_write_mcap(path, [
    ("/first", 1_000_000_000UL, b"a1"),
    ("/second", 1_500_000_000UL, big_payload),
    ("/first", 2_000_000_000UL, b"a2"),
  ])
  let recording = @rosbag.scan_bag(path).unwrap()
  let selected = recording
    .open_file_source(0, recording.select_topics(["/first"]).unwrap())
    .unwrap()
  defer selected.close()
  assert_eq(selected.payload_bytes_read(), 0UL)
  let payloads : Array[Bytes] = []
  while true {
    match selected.next().unwrap() {
      None => break
      Some(message) => payloads.push(message.payload().to_owned())
    }
  }
  assert_eq(payloads, [b"a1", b"a2"])
  assert_eq(selected.payload_bytes_read(), 4UL)
  let all = recording
    .open_file_source(0, recording.select_topics([]).unwrap())
    .unwrap()
  defer all.close()
  let all_payloads : Array[Bytes] = []
  while true {
    match all.next().unwrap() {
      None => break
      Some(message) => all_payloads.push(message.payload().to_owned())
    }
  }
  assert_eq(all_payloads.length(), 3)
  assert_eq(all.payload_bytes_read(), 68UL)
  assert_true(
    all.payload_bytes_read() < @fs.file_size(path).reinterpret_as_uint64(),
  )
}
