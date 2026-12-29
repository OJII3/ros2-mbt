///|
priv struct BagSummaryOptions {
  include_summary : Bool
  include_statistics : Bool
  corrupt_chunk_offset : Bool
  mismatch_summary_channel : Bool
  chunk_internal_records : Bool
  reverse_summary_channels : Bool
  omit_summary_channel : Bool
  mismatch_chunk_channel : Bool
  wrong_chunk_time : Bool
  omit_message_index_entry : Bool
  duplicate_message_index_offset : Bool
  corrupt_trailing_magic : Bool
  omit_data_end : Bool
  channel_before_schema : Bool
  message_before_channel : Bool
  late_chunk_channel : Bool
}

///|
fn bag_summary_options() -> BagSummaryOptions {
  {
    include_summary: true,
    include_statistics: true,
    corrupt_chunk_offset: false,
    mismatch_summary_channel: false,
    chunk_internal_records: false,
    reverse_summary_channels: false,
    omit_summary_channel: false,
    mismatch_chunk_channel: false,
    wrong_chunk_time: false,
    omit_message_index_entry: false,
    duplicate_message_index_offset: false,
    corrupt_trailing_magic: false,
    omit_data_end: false,
    channel_before_schema: false,
    message_before_channel: false,
    late_chunk_channel: false,
  }
}

///|
fn bag_summary_header(buffer : Buffer) -> Unit {
  buffer.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  write_test_string(header, "ros2")
  write_test_string(header, "")
  write_test_record(buffer, 0x01, header.to_bytes())
}

///|
fn bag_summary_schema(buffer : Buffer, id : UInt32, name : StringView) -> Unit {
  let schema = Buffer()
  write_test_u16_le(schema, id)
  write_test_string(schema, name)
  write_test_string(schema, "ros2msg")
  schema.write_uint_le(0U)
  write_test_record(buffer, 0x03, schema.to_bytes())
}

///|
fn bag_summary_channel(
  buffer : Buffer,
  id : UInt32,
  schema_id : UInt32,
  topic : StringView,
  metadata : Array[(String, String)],
) -> Unit {
  let channel = Buffer()
  write_test_u16_le(channel, id)
  write_test_u16_le(channel, schema_id)
  write_test_string(channel, topic)
  write_test_string(channel, "cdr")
  let entries = Buffer()
  for (key, value) in metadata {
    write_test_string(entries, key)
    write_test_string(entries, value)
  }
  let bytes = entries.to_bytes()
  channel.write_uint_le(bytes.length().reinterpret_as_uint())
  channel.write_bytesview(bytes)
  write_test_record(buffer, 0x04, channel.to_bytes())
}

///|
fn bag_summary_message_record(
  channel_id : UInt32,
  log_time_ns : UInt64,
  payload : Bytes,
) -> Bytes {
  let message = Buffer()
  write_test_u16_le(message, channel_id)
  message.write_uint_le(0U)
  message.write_uint64_le(log_time_ns)
  message.write_uint64_le(log_time_ns)
  message.write_bytesview(payload)
  let out = Buffer()
  write_test_record(out, 0x05, message.to_bytes())
  out.to_bytes()
}

///|
fn bag_summary_chunk_record(
  buffer : Buffer,
  records : Bytes,
  message_start_time_ns : UInt64,
  message_end_time_ns : UInt64,
) -> Unit {
  let chunk = Buffer()
  chunk.write_uint64_le(message_start_time_ns)
  chunk.write_uint64_le(message_end_time_ns)
  chunk.write_uint64_le(records.length().reinterpret_as_uint().to_uint64())
  chunk.write_uint_le(0U)
  write_test_string(chunk, "")
  chunk.write_uint64_le(records.length().reinterpret_as_uint().to_uint64())
  chunk.write_bytesview(records)
  write_test_record(buffer, 0x06, chunk.to_bytes())
}

///|
fn bag_summary_message_index_record(
  buffer : Buffer,
  channel_id : UInt32,
  records : Array[(UInt64, UInt64)],
) -> Unit {
  let payload = Buffer()
  write_test_u16_le(payload, channel_id)
  payload.write_uint_le((records.length() * 16).reinterpret_as_uint())
  for (timestamp, offset) in records {
    payload.write_uint64_le(timestamp)
    payload.write_uint64_le(offset)
  }
  write_test_record(buffer, 0x07, payload.to_bytes())
}

///|
fn bag_summary_chunk_index_record(
  buffer : Buffer,
  message_start_time_ns : UInt64,
  message_end_time_ns : UInt64,
  chunk_start_offset : Int64,
  chunk_length : Int64,
  message_index_offsets : Array[(UInt32, Int64)],
  message_index_length : Int64,
  compressed_size : Int64,
) -> Unit {
  let payload = Buffer()
  payload.write_uint64_le(message_start_time_ns)
  payload.write_uint64_le(message_end_time_ns)
  payload.write_uint64_le(chunk_start_offset.reinterpret_as_uint64())
  payload.write_uint64_le(chunk_length.reinterpret_as_uint64())
  payload.write_uint_le(
    (message_index_offsets.length() * 10).reinterpret_as_uint(),
  )
  for (channel_id, offset) in message_index_offsets {
    write_test_u16_le(payload, channel_id)
    payload.write_uint64_le(offset.reinterpret_as_uint64())
  }
  payload.write_uint64_le(message_index_length.reinterpret_as_uint64())
  write_test_string(payload, "")
  payload.write_uint64_le(compressed_size.reinterpret_as_uint64())
  payload.write_uint64_le(compressed_size.reinterpret_as_uint64())
  write_test_record(buffer, 0x08, payload.to_bytes())
}

///|
fn bag_summary_statistics_record(
  buffer : Buffer,
  message_count : UInt64,
  schema_count : UInt32,
  channel_count : UInt32,
  metadata_count : UInt32,
  chunk_count : UInt32,
  message_start_time_ns : UInt64,
  message_end_time_ns : UInt64,
  channel_message_counts : Array[(UInt32, UInt64)],
) -> Unit {
  let payload = Buffer()
  payload.write_uint64_le(message_count)
  write_test_u16_le(payload, schema_count)
  payload.write_uint_le(channel_count)
  payload.write_uint_le(0U)
  payload.write_uint_le(metadata_count)
  payload.write_uint_le(chunk_count)
  payload.write_uint64_le(message_start_time_ns)
  payload.write_uint64_le(message_end_time_ns)
  payload.write_uint_le(
    (channel_message_counts.length() * 10).reinterpret_as_uint(),
  )
  for (channel_id, count) in channel_message_counts {
    write_test_u16_le(payload, channel_id)
    payload.write_uint64_le(count)
  }
  write_test_record(buffer, 0x0B, payload.to_bytes())
}

///|
fn bag_summary_footer(
  buffer : Buffer,
  summary_start : Int64,
  summary_offset_start : Int64,
  corrupt_magic : Bool,
) -> Unit {
  let payload = Buffer()
  payload.write_uint64_le(summary_start.reinterpret_as_uint64())
  payload.write_uint64_le(summary_offset_start.reinterpret_as_uint64())
  payload.write_uint_le(0U)
  write_test_record(buffer, 0x02, payload.to_bytes())
  if corrupt_magic {
    buffer.write_bytesview(b"\x88MCAP0\r\n")
  } else {
    buffer.write_bytesview(b"\x89MCAP0\r\n")
  }
}

///|
async fn write_bag_summary_mcap(
  path : String,
  options : BagSummaryOptions,
) -> Unit {
  let out = Buffer()
  bag_summary_header(out)
  let metadata1 = [
    ("topic_type_hash", "RIHS01_first"),
    ("offered_qos_profiles", "qos_first"),
  ]
  let metadata2 = [("topic_type_hash", "RIHS01_second")]
  let rosbag2_metadata = [
    (
      "serialized_metadata",
      "rosbag2_bagfile_information:\n" +
      "  storage_identifier: mcap\n" +
      "  compression_mode: \"\"\n",
    ),
  ]
  if !options.chunk_internal_records {
    if options.channel_before_schema {
      bag_summary_channel(out, 1U, 1U, "/first", metadata1)
      bag_summary_channel(out, 2U, 1U, "/second", metadata2)
      bag_summary_schema(out, 1U, "std_msgs/msg/String")
    } else {
      bag_summary_schema(out, 1U, "std_msgs/msg/String")
      bag_summary_channel(out, 1U, 1U, "/first", metadata1)
      bag_summary_channel(out, 2U, 1U, "/second", metadata2)
    }
    write_test_metadata_record(out, "rosbag2", rosbag2_metadata)
  }
  let first = bag_summary_message_record(1U, 2_000_000_000UL, b"a1")
  let second = bag_summary_message_record(2U, 1_000_000_000UL, b"b1")
  let records1 = Buffer()
  let mut first_offset = 0L
  let mut second_offset = 0L
  if options.chunk_internal_records {
    bag_summary_schema(records1, 1U, "std_msgs/msg/String")
    bag_summary_channel(records1, 1U, 1U, "/first", metadata1)
    let second_topic = if options.mismatch_chunk_channel {
      "/wrong"
    } else {
      "/second"
    }
    if options.message_before_channel {
      first_offset = records1.length().to_int64()
      records1.write_bytesview(first)
      second_offset = records1.length().to_int64()
      records1.write_bytesview(second)
      bag_summary_channel(records1, 2U, 1U, second_topic, metadata2)
      write_test_metadata_record(records1, "rosbag2", rosbag2_metadata)
    } else {
      if !options.late_chunk_channel {
        bag_summary_channel(records1, 2U, 1U, second_topic, metadata2)
      }
      write_test_metadata_record(records1, "rosbag2", rosbag2_metadata)
      first_offset = records1.length().to_int64()
      records1.write_bytesview(first)
      second_offset = records1.length().to_int64()
      records1.write_bytesview(second)
    }
  } else {
    first_offset = 0L
    records1.write_bytesview(first)
    second_offset = first.length().to_int64()
    records1.write_bytesview(second)
  }
  let records1_bytes = records1.to_bytes()
  let chunk1_message_start = if options.wrong_chunk_time {
    0UL
  } else {
    1_000_000_000UL
  }
  let chunk1_message_end = 2_000_000_000UL
  let chunk1_start = out.length().to_int64()
  bag_summary_chunk_record(
    out, records1_bytes, chunk1_message_start, chunk1_message_end,
  )
  let chunk1_end = out.length().to_int64()
  let chunk1_length = chunk1_end - chunk1_start
  let mi1_channel1 = out.length().to_int64()
  bag_summary_message_index_record(out, 1U, [
    (2_000_000_000UL, first_offset.reinterpret_as_uint64()),
  ])
  let mi1_channel2 = out.length().to_int64()
  let channel2_offset = if options.duplicate_message_index_offset {
    first_offset
  } else {
    second_offset
  }
  let channel2_records = if options.omit_message_index_entry {
    []
  } else {
    [(1_000_000_000UL, channel2_offset.reinterpret_as_uint64())]
  }
  bag_summary_message_index_record(out, 2U, channel2_records)
  let mi1_end = out.length().to_int64()
  let mi1_length = mi1_end - chunk1_end
  let third = bag_summary_message_record(1U, 2_500_000_000UL, b"a2")
  let fourth = bag_summary_message_record(2U, 1_500_000_000UL, b"b2")
  let records2 = Buffer()
  if options.late_chunk_channel {
    bag_summary_schema(records2, 1U, "std_msgs/msg/String")
    bag_summary_channel(records2, 2U, 1U, "/second", metadata2)
  }
  let third_offset = records2.length().to_int64()
  records2.write_bytesview(third)
  let fourth_offset = records2.length().to_int64()
  records2.write_bytesview(fourth)
  let records2_bytes = records2.to_bytes()
  let chunk2_start = out.length().to_int64()
  bag_summary_chunk_record(
    out, records2_bytes, 1_500_000_000UL, 2_500_000_000UL,
  )
  let chunk2_end = out.length().to_int64()
  let chunk2_length = chunk2_end - chunk2_start
  let mi2_channel1 = out.length().to_int64()
  bag_summary_message_index_record(out, 1U, [
    (2_500_000_000UL, third_offset.reinterpret_as_uint64()),
  ])
  let mi2_channel2 = out.length().to_int64()
  bag_summary_message_index_record(out, 2U, [
    (1_500_000_000UL, fourth_offset.reinterpret_as_uint64()),
  ])
  let mi2_end = out.length().to_int64()
  let mi2_length = mi2_end - chunk2_end
  if !options.omit_data_end {
    write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  }
  if options.include_summary {
    let summary_start = out.length().to_int64()
    bag_summary_schema(out, 1U, "std_msgs/msg/String")
    let summary_topic = if options.mismatch_summary_channel {
      "/other"
    } else {
      "/first"
    }
    if options.reverse_summary_channels {
      bag_summary_channel(out, 2U, 1U, "/second", metadata2)
      if !options.omit_summary_channel {
        bag_summary_channel(out, 1U, 1U, summary_topic, metadata1)
      }
    } else {
      bag_summary_channel(out, 1U, 1U, summary_topic, metadata1)
      if !options.omit_summary_channel {
        bag_summary_channel(out, 2U, 1U, "/second", metadata2)
      }
    }
    let chunk1_index_offset = if options.corrupt_chunk_offset {
      chunk1_start + 1000L
    } else {
      chunk1_start
    }
    bag_summary_chunk_index_record(
      out,
      chunk1_message_start,
      chunk1_message_end,
      chunk1_index_offset,
      chunk1_length,
      [(1U, mi1_channel1), (2U, mi1_channel2)],
      mi1_length,
      records1_bytes.length().to_int64(),
    )
    bag_summary_chunk_index_record(
      out,
      1_500_000_000UL,
      2_500_000_000UL,
      chunk2_start,
      chunk2_length,
      [(1U, mi2_channel1), (2U, mi2_channel2)],
      mi2_length,
      records2_bytes.length().to_int64(),
    )
    if options.include_statistics {
      let summary_channel_count = if options.omit_summary_channel {
        1U
      } else {
        2U
      }
      bag_summary_statistics_record(
        out,
        4UL,
        1U,
        summary_channel_count,
        1U,
        2U,
        1_000_000_000UL,
        2_500_000_000UL,
        [(1U, 2UL), (2U, 2UL)],
      )
    }
    bag_summary_footer(out, summary_start, 0L, options.corrupt_trailing_magic)
  } else {
    bag_summary_footer(out, 0L, 0L, options.corrupt_trailing_magic)
  }
  @fs.write_binary(path, out.to_bytes())
}

///|
async fn scan_sequential_catalog(path : String) -> BagCatalog {
  let handle = @fs.open(path, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  let reader = @mcap.Reader::new(handle).unwrap()
  let catalog = scan_mcap_catalog(reader).unwrap()
  handle.close()
  catalog
}

///|
async fn scan_summary_catalog(path : String) -> BagCatalog? {
  let handle = @fs.open(path, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  let reader = @mcap.Reader::new(handle).unwrap()
  let catalog = scan_mcap_catalog_from_summary(reader, handle).unwrap()
  handle.close()
  catalog
}

///|
async fn cleanup_bag_summary(
  path : String,
  directory : String,
) -> Unit nocancel {
  @fs.remove(path, allow_missing=true)
  @fs.remove(directory, allow_missing=true)
}

///|
async test "summary catalog matches sequential scan and reads indexed payloads" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "summary.mcap")
  defer cleanup_bag_summary(path, directory)
  write_bag_summary_mcap(path, bag_summary_options())
  let sequential = scan_sequential_catalog(path)
  let indexed = scan_summary_catalog(path).unwrap()
  assert_eq(indexed.topics.length(), sequential.topics.length())
  for index in 0..<sequential.topics.length() {
    assert_eq(indexed.topics[index].name, sequential.topics[index].name)
    assert_eq(
      indexed.topics[index].type_name,
      sequential.topics[index].type_name,
    )
    assert_eq(
      indexed.topics[index].type_hash,
      sequential.topics[index].type_hash,
    )
    assert_eq(
      indexed.topics[index].qos_profiles,
      sequential.topics[index].qos_profiles,
    )
  }
  assert_eq(indexed.message_count, sequential.message_count)
  assert_eq(indexed.first_log_time_ns, sequential.first_log_time_ns)
  assert_eq(indexed.message_start_time_ns, sequential.message_start_time_ns)
  assert_eq(indexed.message_end_time_ns, sequential.message_end_time_ns)
  assert_eq(indexed.topic_message_counts, sequential.topic_message_counts)
  assert_eq(indexed.messages.length(), sequential.messages.length())
  for index in 0..<sequential.messages.length() {
    assert_eq(
      indexed.messages[index].topic_index,
      sequential.messages[index].topic_index,
    )
    assert_eq(
      indexed.messages[index].log_time_ns,
      sequential.messages[index].log_time_ns,
    )
    assert_eq(
      indexed.messages[index].payload_offset,
      sequential.messages[index].payload_offset,
    )
    assert_eq(
      indexed.messages[index].payload_length,
      sequential.messages[index].payload_length,
    )
  }
  let recording = scan_bag(path).unwrap()
  assert_eq(recording.message_count(), 4UL)
  assert_eq(recording.first_log_time_ns(), Some(1_000_000_000UL))
  assert_eq(recording.message_start_time_ns(), Some(1_000_000_000UL))
  assert_eq(recording.message_end_time_ns(), Some(2_500_000_000UL))
  assert_eq(recording.topic_message_count("/first"), Some(2UL))
  assert_eq(recording.topic_message_count("/second"), Some(2UL))
  assert_eq(recording.topic_message_count("/missing"), None)
  assert_eq(recording.topic_message_counts(), [
    ("/first", 2UL),
    ("/second", 2UL),
  ])
  let source = recording
    .open_file_source(0, recording.select_topics([]).unwrap())
    .unwrap()
  defer source.close()
  let payloads : Array[Bytes] = []
  while true {
    match source.next().unwrap() {
      None => break
      Some(message) => payloads.push(message.payload())
    }
  }
  assert_eq(payloads, [b"a1", b"b1", b"a2", b"b2"])
  assert_eq(source.payload_bytes_read(), 8UL)
}

///|
async test "summary catalog falls back when the summary is absent or incomplete" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "no_statistics.mcap")
  defer cleanup_bag_summary(path, directory)
  let options = { ..bag_summary_options(), include_statistics: false, }
  write_bag_summary_mcap(path, options)
  assert_true(scan_summary_catalog(path) is None)
  let recording = scan_bag(path).unwrap()
  assert_eq(recording.message_count(), 4UL)
  assert_eq(recording.first_log_time_ns(), Some(1_000_000_000UL))

  let directory2 = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path2 = join_bag_path(directory2, "no_summary.mcap")
  defer cleanup_bag_summary(path2, directory2)
  let options = { ..bag_summary_options(), include_summary: false, }
  write_bag_summary_mcap(path2, options)
  assert_true(scan_summary_catalog(path2) is None)
  let recording2 = scan_bag(path2).unwrap()
  assert_eq(recording2.message_count(), 4UL)
  assert_eq(recording2.first_log_time_ns(), Some(1_000_000_000UL))
}

///|
async test "summary catalog rejects invalid offsets and mismatched channels" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "bad_offset.mcap")
  defer cleanup_bag_summary(path, directory)
  let options = { ..bag_summary_options(), corrupt_chunk_offset: true, }
  write_bag_summary_mcap(path, options)
  match scan_bag(path) {
    Ok(_) => fail("expected a bad chunk offset error")
    Err(error) => assert_eq(error.kind(), InvalidData)
  }

  let directory2 = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path2 = join_bag_path(directory2, "mismatch.mcap")
  defer cleanup_bag_summary(path2, directory2)
  let options = { ..bag_summary_options(), mismatch_summary_channel: true, }
  write_bag_summary_mcap(path2, options)
  match scan_bag(path2) {
    Ok(_) => fail("expected a summary channel mismatch error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("summary channel"))
    }
  }
}

///|
async test "recording statistics aggregate across bag files" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  defer cleanup_test_bag(directory)
  let first_path = join_bag_path(directory, "part_1.mcap")
  let second_path = join_bag_path(directory, "part_0.mcap")
  write_test_mcap(first_path, "/first", 1_000_000_000UL)
  write_test_mcap(second_path, "/second", 3_000_000_000UL)
  @fs.write_text(
    join_bag_path(directory, "metadata.yaml"),
    test_metadata(["part_1.mcap", "part_0.mcap"]),
  )
  let recording = scan_bag(directory).unwrap()
  assert_eq(recording.message_count(), 2UL)
  assert_eq(recording.first_log_time_ns(), Some(1_000_000_000UL))
  assert_eq(recording.message_start_time_ns(), Some(1_000_000_000UL))
  assert_eq(recording.message_end_time_ns(), Some(3_000_000_000UL))
  assert_eq(recording.topic_message_count("/first"), Some(1UL))
  assert_eq(recording.topic_message_count("/second"), Some(1UL))
  assert_eq(recording.topic_message_counts(), [
    ("/first", 1UL),
    ("/second", 1UL),
  ])
}

///|
fn assert_bag_catalog_matches(
  indexed : BagCatalog,
  sequential : BagCatalog,
) -> Unit raise {
  assert_eq(indexed.topics.length(), sequential.topics.length())
  for index in 0..<sequential.topics.length() {
    assert_eq(indexed.topics[index].name, sequential.topics[index].name)
    assert_eq(
      indexed.topics[index].type_name,
      sequential.topics[index].type_name,
    )
    assert_eq(
      indexed.topics[index].type_hash,
      sequential.topics[index].type_hash,
    )
    assert_eq(
      indexed.topics[index].qos_profiles,
      sequential.topics[index].qos_profiles,
    )
  }
  assert_eq(indexed.message_count, sequential.message_count)
  assert_eq(indexed.first_log_time_ns, sequential.first_log_time_ns)
  assert_eq(indexed.message_start_time_ns, sequential.message_start_time_ns)
  assert_eq(indexed.message_end_time_ns, sequential.message_end_time_ns)
  assert_eq(indexed.topic_message_counts, sequential.topic_message_counts)
  assert_eq(indexed.messages.length(), sequential.messages.length())
  for index in 0..<sequential.messages.length() {
    assert_eq(
      indexed.messages[index].topic_index,
      sequential.messages[index].topic_index,
    )
    assert_eq(
      indexed.messages[index].log_time_ns,
      sequential.messages[index].log_time_ns,
    )
    assert_eq(
      indexed.messages[index].payload_offset,
      sequential.messages[index].payload_offset,
    )
    assert_eq(
      indexed.messages[index].payload_length,
      sequential.messages[index].payload_length,
    )
  }
}

///|
async test "summary catalog follows data channel order with chunk records" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "chunk_internal.mcap")
  defer cleanup_bag_summary(path, directory)
  let options = {
    ..bag_summary_options(),
    chunk_internal_records: true,
    reverse_summary_channels: true,
  }
  write_bag_summary_mcap(path, options)
  let sequential = scan_sequential_catalog(path)
  let indexed = scan_summary_catalog(path).unwrap()
  assert_bag_catalog_matches(indexed, sequential)
  assert_eq(indexed.topics.map(fn(topic) { topic.name }), ["/first", "/second"])
  let recording = scan_bag(path).unwrap()
  let source = recording
    .open_file_source(0, recording.select_topics([]).unwrap())
    .unwrap()
  defer source.close()
  let payloads : Array[Bytes] = []
  while true {
    match source.next().unwrap() {
      None => break
      Some(message) => payloads.push(message.payload())
    }
  }
  assert_eq(payloads, [b"a1", b"b1", b"a2", b"b2"])
  assert_eq(source.payload_bytes_read(), 8UL)
}

///|
async test "summary catalog falls back when chunk message index coverage is incomplete" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "missing_index.mcap")
  defer cleanup_bag_summary(path, directory)
  let options = { ..bag_summary_options(), omit_message_index_entry: true, }
  write_bag_summary_mcap(path, options)
  assert_true(scan_summary_catalog(path) is None)
  let recording = scan_bag(path).unwrap()
  assert_eq(recording.message_count(), 4UL)
  assert_eq(recording.first_log_time_ns(), Some(1_000_000_000UL))
}

///|
async test "summary catalog falls back when the summary omits a chunk channel" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "omit_channel.mcap")
  defer cleanup_bag_summary(path, directory)
  let options = {
    ..bag_summary_options(),
    chunk_internal_records: true,
    omit_summary_channel: true,
  }
  write_bag_summary_mcap(path, options)
  assert_true(scan_summary_catalog(path) is None)
  let recording = scan_bag(path).unwrap()
  assert_eq(recording.message_count(), 4UL)
  assert_eq(recording.first_log_time_ns(), Some(1_000_000_000UL))
}

///|
async test "summary catalog rejects chunk channel and time mismatches" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "chunk_channel_mismatch.mcap")
  defer cleanup_bag_summary(path, directory)
  let options = {
    ..bag_summary_options(),
    chunk_internal_records: true,
    mismatch_chunk_channel: true,
  }
  write_bag_summary_mcap(path, options)
  match scan_bag(path) {
    Ok(_) => fail("expected a chunk channel mismatch error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("chunk"))
    }
  }

  let directory2 = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path2 = join_bag_path(directory2, "wrong_chunk_time.mcap")
  defer cleanup_bag_summary(path2, directory2)
  let options = { ..bag_summary_options(), wrong_chunk_time: true, }
  write_bag_summary_mcap(path2, options)
  match scan_bag(path2) {
    Ok(_) => fail("expected a chunk time mismatch error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("message times"))
    }
  }

  let directory3 = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path3 = join_bag_path(directory3, "overlapping_index.mcap")
  defer cleanup_bag_summary(path3, directory3)
  let options = {
    ..bag_summary_options(),
    duplicate_message_index_offset: true,
  }
  write_bag_summary_mcap(path3, options)
  match scan_bag(path3) {
    Ok(_) => fail("expected an overlapping message index error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("overlapping"))
    }
  }
}

///|
async test "summary catalog rejects corrupted trailing magic" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "corrupt_magic.mcap")
  defer cleanup_bag_summary(path, directory)
  let options = { ..bag_summary_options(), corrupt_trailing_magic: true, }
  write_bag_summary_mcap(path, options)
  match scan_bag(path) {
    Ok(_) => fail("expected a trailing magic error")
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("magic"))
    }
  }
}

///|
async test "summary catalog gives up when the data end record is missing" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "no_data_end.mcap")
  defer cleanup_bag_summary(path, directory)
  let options = { ..bag_summary_options(), omit_data_end: true, }
  write_bag_summary_mcap(path, options)
  assert_true(scan_summary_catalog(path) is None)
}

///|
async test "summary catalog rejects a channel before its schema" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "channel_before_schema.mcap")
  defer cleanup_bag_summary(path, directory)
  let options = { ..bag_summary_options(), channel_before_schema: true, }
  write_bag_summary_mcap(path, options)
  match scan_bag(path) {
    Ok(_) => fail("expected a channel before schema error")
    Err(error) => {
      assert_eq(error.kind(), NotFound)
      assert_true(error.message().contains("missing schema"))
    }
  }
}

///|
async test "summary catalog rejects a message before its channel in a chunk" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "message_before_channel.mcap")
  defer cleanup_bag_summary(path, directory)
  let options = {
    ..bag_summary_options(),
    chunk_internal_records: true,
    message_before_channel: true,
  }
  write_bag_summary_mcap(path, options)
  match scan_bag(path) {
    Ok(_) => fail("expected a message before channel error")
    Err(error) => {
      assert_eq(error.kind(), NotFound)
      assert_true(error.message().contains("unknown channel"))
    }
  }
}

///|
async test "summary catalog rejects a message using a channel from a later chunk" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-summary")
  let path = join_bag_path(directory, "late_chunk_channel.mcap")
  defer cleanup_bag_summary(path, directory)
  let options = {
    ..bag_summary_options(),
    chunk_internal_records: true,
    late_chunk_channel: true,
  }
  write_bag_summary_mcap(path, options)
  match scan_bag(path) {
    Ok(_) => fail("expected a later chunk channel error")
    Err(error) => {
      assert_eq(error.kind(), NotFound)
      assert_true(error.message().contains("unknown channel"))
    }
  }
}
