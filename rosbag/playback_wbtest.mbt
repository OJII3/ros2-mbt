///|
async test "repeated playback drains after every completed pass" {
  let mut pass = 0
  let events : Array[String] = []
  let result = play_repeatedly(
    true,
    async fn() {
      @async.sleep(0)
      pass += 1
      if pass > 3 {
        return Err(@errors.RosError::invalid_state("stop"))
      }
      events.push("pass")
      Ok(1UL)
    },
    async fn(_message_count) {
      @async.sleep(0)
      events.push("after")
    },
  )
  assert_eq(result, Err(@errors.RosError::invalid_state("stop")))
  assert_eq(events, ["pass", "after", "pass", "after", "pass", "after"])
}

///|
async test "single playback drains after the pass" {
  let events : Array[String] = []
  let result = play_repeatedly(
    false,
    async fn() {
      @async.sleep(0)
      Ok(2UL)
    },
    async fn(message_count) {
      @async.sleep(0)
      events.push("after \{message_count}")
    },
  )
  assert_eq(result, Ok(2UL))
  assert_eq(events, ["after 2"])
}

///|
async fn write_playback_test_mcap(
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
  write_test_string(header, "ros2")
  write_test_string(header, "")
  write_test_record(out, 0x01, header.to_bytes())
  let schema = Buffer()
  write_test_u16_le(schema, 1U)
  write_test_string(schema, "std_msgs/msg/String")
  write_test_string(schema, "ros2msg")
  schema.write_uint_le(0U)
  write_test_record(out, 0x03, schema.to_bytes())
  let mut index = 0
  while index < topics.length() {
    let channel = Buffer()
    write_test_u16_le(channel, (index + 1).reinterpret_as_uint())
    write_test_u16_le(channel, 1U)
    write_test_string(channel, topics[index])
    write_test_string(channel, "cdr")
    channel.write_uint_le(0U)
    write_test_record(out, 0x04, channel.to_bytes())
    index += 1
  }
  for (topic, log_time_ns, payload) in messages {
    let channel_id = match
      topics.search_by(fn(candidate) { candidate == topic }) {
      Some(found) => found + 1
      None => 1
    }
    let message = Buffer()
    write_test_u16_le(message, channel_id.reinterpret_as_uint())
    message.write_uint_le(0U)
    message.write_uint64_le(log_time_ns)
    message.write_uint64_le(log_time_ns)
    message.write_bytesview(payload)
    write_test_record(out, 0x05, message.to_bytes())
  }
  write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  @fs.write_binary(path, out.to_bytes())
}

///|
async test "play_view matches play topics and payloads" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-playback-view")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_playback_test_mcap(path, [
    ("/first", 1_000_000_000UL, b"a1"),
    ("/second", 1_500_000_000UL, b"b1"),
    ("/first", 2_000_000_000UL, b"a2"),
  ])
  let bytes_events : Array[String] = []
  let recording = scan_bag(path).unwrap()
  let bytes_count = play(recording, [], 1000U, fn() { 0L }, fn(_) { Ok(()) }, fn(
    topic,
    payload,
  ) {
    bytes_events.push(topic + ":" + @utf8.decode_lossy(payload))
    Ok(())
  }).unwrap()
  let view_events : Array[String] = []
  let view_payloads : Array[Bytes] = []
  let view_recording = scan_bag(path).unwrap()
  let view_count = play_view(
    view_recording,
    [],
    1000U,
    fn() { 0L },
    fn(_) { Ok(()) },
    fn(topic, payload) {
      view_events.push(topic + ":" + @utf8.decode_lossy(payload))
      view_payloads.push(payload.to_owned())
      Ok(())
    },
  ).unwrap()
  assert_eq(view_count, bytes_count)
  assert_eq(view_events, bytes_events)
  assert_eq(view_payloads, [b"a1", b"b1", b"a2"])
  assert_eq(bytes_events, ["/first:a1", "/second:b1", "/first:a2"])
}

///|
async test "play_source_view passes views and closes the source" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-playback-source-view")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_playback_test_mcap(path, [
    ("/first", 1_000_000_000UL, b"a1"),
    ("/second", 2_000_000_000UL, b"b2"),
  ])
  let recording = scan_bag(path).unwrap()
  let source = recording.open_source([]).unwrap()
  let first_log_time_ns = recording.first_log_time_ns().unwrap()
  let events : Array[String] = []
  let count = play_source_view(
    source,
    first_log_time_ns,
    1000U,
    fn() { 0L },
    fn(_) { Ok(()) },
    fn(topic, payload) {
      events.push(topic + ":" + @utf8.decode_lossy(payload))
      Ok(())
    },
  ).unwrap()
  assert_eq(count, 2UL)
  assert_eq(events, ["/first:a1", "/second:b2"])
  assert_true(source.is_exhausted())
  let failing_source = recording.open_source([]).unwrap()
  let failed = play_source_view(
    failing_source,
    first_log_time_ns,
    1000U,
    fn() { 0L },
    fn(_) { Ok(()) },
    fn(_, _) { Err(@errors.RosError::invalid_argument("boom")) },
  )
  assert_true(failed is Err(_))
  match failing_source.next() {
    Ok(_) => fail("expected the playback source to be closed")
    Err(error) => assert_eq(error.kind(), InvalidState)
  }
}

///|
async test "play_view adds playback context to publish errors" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-playback-view-error")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_playback_test_mcap(path, [("/first", 1_000_000_000UL, b"a1")])
  let recording = scan_bag(path).unwrap()
  let result = play_view(recording, [], 1000U, fn() { 0L }, fn(_) { Ok(()) }, fn(
    _,
    _,
  ) {
    Err(@errors.RosError::invalid_argument("boom"))
  })
  match result {
    Ok(_) => fail("expected the publish error to propagate")
    Err(error) => {
      assert_eq(error.kind(), InvalidArgument)
      assert_eq(error.message(), "boom")
      assert_eq(
        error.context(),
        Some("failed to publish bag message for topic /first"),
      )
    }
  }
}

///|
async test "play_with_selection_view plays only the selected topics" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-playback-selection-view")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_playback_test_mcap(path, [
    ("/first", 1_000_000_000UL, b"a1"),
    ("/second", 1_500_000_000UL, b"b1"),
    ("/first", 2_000_000_000UL, b"a2"),
  ])
  let recording = scan_bag(path).unwrap()
  let selection = recording.select_topics(["/second"]).unwrap()
  let events : Array[String] = []
  let count = play_with_selection_view(
    recording,
    selection,
    1000U,
    fn() { 0L },
    fn(_) { Ok(()) },
    fn(topic, payload) {
      events.push(topic + ":" + @utf8.decode_lossy(payload))
      Ok(())
    },
  ).unwrap()
  assert_eq(count, 1UL)
  assert_eq(events, ["/second:b1"])
}

///|
async test "play_view rejects a zero playback rate" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-playback-zero-rate")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_playback_test_mcap(path, [("/first", 1_000_000_000UL, b"a1")])
  let recording = scan_bag(path).unwrap()
  match
    play_view(recording, [], 0U, fn() { 0L }, fn(_) { Ok(()) }, fn(_, _) {
      Ok(())
    }) {
    Ok(_) => fail("expected a zero playback rate to be rejected")
    Err(error) => {
      assert_eq(error.kind(), InvalidArgument)
      assert_true(error.message().contains("playback rate must be positive"))
    }
  }
}

///|
async test "play_view propagates sleep errors without publishing later messages" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-playback-sleep-error")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_playback_test_mcap(path, [
    ("/first", 1_000_000_000UL, b"a1"),
    ("/second", 2_000_000_000UL, b"b2"),
  ])
  let recording = scan_bag(path).unwrap()
  let published : Array[String] = []
  let sleeps : Array[Int32] = []
  let result = play_view(
    recording,
    [],
    1000U,
    fn() { 0L },
    fn(duration_ms) {
      sleeps.push(duration_ms)
      Err(@errors.RosError::invalid_state("sleep failed"))
    },
    fn(topic, payload) {
      published.push(topic + ":" + @utf8.decode_lossy(payload))
      Ok(())
    },
  )
  match result {
    Ok(_) => fail("expected the sleep error to propagate")
    Err(error) => {
      assert_eq(error.kind(), InvalidState)
      assert_eq(error.message(), "sleep failed")
    }
  }
  assert_eq(published, ["/first:a1"])
  assert_eq(sleeps, [1000])
}

///|
async test "play_source_view rejects a zero playback rate and closes the source" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-playback-source-zero-rate")
  defer cleanup_test_bag(directory)
  let path = join_bag_path(directory, "single.mcap")
  write_playback_test_mcap(path, [("/first", 1_000_000_000UL, b"a1")])
  let recording = scan_bag(path).unwrap()
  let first_log_time_ns = recording.first_log_time_ns().unwrap()
  let source = recording.open_source([]).unwrap()
  match
    play_source_view(
      source,
      first_log_time_ns,
      0U,
      fn() { 0L },
      fn(_) { Ok(()) },
      fn(_, _) { Ok(()) },
    ) {
    Ok(_) => fail("expected a zero playback rate to be rejected")
    Err(error) => {
      assert_eq(error.kind(), InvalidArgument)
      assert_true(error.message().contains("playback rate must be positive"))
    }
  }
  match source.next() {
    Ok(_) => fail("expected the playback source to be closed")
    Err(error) => assert_eq(error.kind(), InvalidState)
  }
}
