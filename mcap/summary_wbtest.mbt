///|
priv struct SummaryFixtureOptions {
  include_summary : Bool
  include_statistics : Bool
  corrupt_chunk_offset : Bool
  corrupt_message_index_offset : Bool
  duplicate_summary_channel : Bool
  corrupt_message_index_timestamp : Bool
  chunk_internal_records : Bool
  reverse_summary_channels : Bool
  omit_summary_channel : Bool
  mismatch_chunk_channel : Bool
  wrong_chunk_time : Bool
  omit_message_index_entry : Bool
  duplicate_message_index_offset : Bool
  corrupt_trailing_magic : Bool
  omit_data_end : Bool
}

///|
priv struct SummaryFixture {
  bytes : Bytes
  chunk1_start_offset : Int64
  chunk1_length : Int64
  chunk1_message_index_offsets : Array[(UInt32, Int64)]
}

///|
fn summary_test_options() -> SummaryFixtureOptions {
  {
    include_summary: true,
    include_statistics: true,
    corrupt_chunk_offset: false,
    corrupt_message_index_offset: false,
    duplicate_summary_channel: false,
    corrupt_message_index_timestamp: false,
    chunk_internal_records: false,
    reverse_summary_channels: false,
    omit_summary_channel: false,
    mismatch_chunk_channel: false,
    wrong_chunk_time: false,
    omit_message_index_entry: false,
    duplicate_message_index_offset: false,
    corrupt_trailing_magic: false,
    omit_data_end: false,
  }
}

///|
fn summary_test_header(buffer : Buffer) -> Unit {
  buffer.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  write_test_string(header, "ros2")
  write_test_string(header, "")
  write_test_record(buffer, 0x01, header.to_bytes())
}

///|
fn summary_test_schema(buffer : Buffer, id : UInt32, name : StringView) -> Unit {
  let schema = Buffer()
  write_test_u16_le(schema, id)
  write_test_string(schema, name)
  write_test_string(schema, "ros2msg")
  schema.write_uint_le(0U)
  write_test_record(buffer, 0x03, schema.to_bytes())
}

///|
fn summary_test_channel(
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
fn summary_test_metadata_record(
  buffer : Buffer,
  name : StringView,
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
fn summary_test_message_record(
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
fn summary_test_chunk_record(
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
fn summary_test_message_index_record(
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
fn summary_test_chunk_index_record(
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
fn summary_test_statistics_record(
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
fn summary_test_summary_offset_record(
  buffer : Buffer,
  group_opcode : Byte,
  group_start : Int64,
  group_length : Int64,
) -> Unit {
  let payload = Buffer()
  payload.write_byte(group_opcode)
  payload.write_uint64_le(group_start.reinterpret_as_uint64())
  payload.write_uint64_le(group_length.reinterpret_as_uint64())
  write_test_record(buffer, 0x0E, payload.to_bytes())
}

///|
fn summary_test_footer(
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
fn build_summary_fixture(options : SummaryFixtureOptions) -> SummaryFixture {
  let out = Buffer()
  summary_test_header(out)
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
    summary_test_schema(out, 1U, "std_msgs/msg/String")
    summary_test_channel(out, 1U, 1U, "/first", metadata1)
    summary_test_channel(out, 2U, 1U, "/second", metadata2)
    summary_test_metadata_record(out, "rosbag2", rosbag2_metadata)
  }
  let first = summary_test_message_record(1U, 2_000_000_000UL, b"a1")
  let second = summary_test_message_record(2U, 1_000_000_000UL, b"b1")
  let prefix1 = Buffer()
  if options.chunk_internal_records {
    summary_test_schema(prefix1, 1U, "std_msgs/msg/String")
    summary_test_channel(prefix1, 1U, 1U, "/first", metadata1)
    let second_topic = if options.mismatch_chunk_channel {
      "/wrong"
    } else {
      "/second"
    }
    summary_test_channel(prefix1, 2U, 1U, second_topic, metadata2)
    summary_test_metadata_record(prefix1, "rosbag2", rosbag2_metadata)
  }
  let prefix1_bytes = prefix1.to_bytes()
  let first_offset = prefix1_bytes.length().to_int64()
  let second_offset = first_offset + first.length().to_int64()
  let records1 = Buffer()
  records1.write_bytesview(prefix1_bytes)
  records1.write_bytesview(first)
  records1.write_bytesview(second)
  let records1_bytes = records1.to_bytes()
  let chunk1_message_start = if options.wrong_chunk_time {
    0UL
  } else {
    1_000_000_000UL
  }
  let chunk1_message_end = 2_000_000_000UL
  let chunk1_start = out.length().to_int64()
  summary_test_chunk_record(
    out, records1_bytes, chunk1_message_start, chunk1_message_end,
  )
  let chunk1_end = out.length().to_int64()
  let chunk1_length = chunk1_end - chunk1_start
  let mi1_channel1 = out.length().to_int64()
  let mi1_channel1_timestamp = if options.corrupt_message_index_timestamp {
    999UL
  } else {
    2_000_000_000UL
  }
  summary_test_message_index_record(out, 1U, [
    (mi1_channel1_timestamp, first_offset.reinterpret_as_uint64()),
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
  summary_test_message_index_record(out, 2U, channel2_records)
  let mi1_end = out.length().to_int64()
  let mi1_length = mi1_end - chunk1_end
  let third = summary_test_message_record(1U, 2_500_000_000UL, b"a2")
  let fourth = summary_test_message_record(2U, 1_500_000_000UL, b"b2")
  let records2 = Buffer()
  records2.write_bytesview(third)
  records2.write_bytesview(fourth)
  let records2_bytes = records2.to_bytes()
  let chunk2_start = out.length().to_int64()
  summary_test_chunk_record(
    out, records2_bytes, 1_500_000_000UL, 2_500_000_000UL,
  )
  let chunk2_end = out.length().to_int64()
  let chunk2_length = chunk2_end - chunk2_start
  let mi2_channel1 = out.length().to_int64()
  summary_test_message_index_record(out, 1U, [(2_500_000_000UL, 0UL)])
  let mi2_channel2 = out.length().to_int64()
  summary_test_message_index_record(out, 2U, [
    (1_500_000_000UL, third.length().reinterpret_as_uint().to_uint64()),
  ])
  let mi2_end = out.length().to_int64()
  let mi2_length = mi2_end - chunk2_end
  if !options.omit_data_end {
    write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  }
  let mut summary_start = 0L
  if options.include_summary {
    summary_start = out.length().to_int64()
    summary_test_schema(out, 1U, "std_msgs/msg/String")
    if options.reverse_summary_channels {
      summary_test_channel(out, 2U, 1U, "/second", metadata2)
      if !options.omit_summary_channel {
        summary_test_channel(out, 1U, 1U, "/first", metadata1)
      }
    } else {
      summary_test_channel(out, 1U, 1U, "/first", metadata1)
      if !options.omit_summary_channel {
        summary_test_channel(out, 2U, 1U, "/second", metadata2)
      }
    }
    if options.duplicate_summary_channel {
      summary_test_channel(out, 1U, 1U, "/other", metadata1)
    }
    let chunk1_index_offset = if options.corrupt_chunk_offset {
      chunk1_start + 1000L
    } else {
      chunk1_start
    }
    let mi1_channel2_offset = if options.corrupt_message_index_offset {
      mi1_channel2 + 100_000L
    } else {
      mi1_channel2
    }
    summary_test_chunk_index_record(
      out,
      chunk1_message_start,
      chunk1_message_end,
      chunk1_index_offset,
      chunk1_length,
      [(1U, mi1_channel1), (2U, mi1_channel2_offset)],
      mi1_length,
      records1_bytes.length().to_int64(),
    )
    summary_test_chunk_index_record(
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
      summary_test_statistics_record(
        out,
        4UL,
        1U,
        2U,
        1U,
        2U,
        1_000_000_000UL,
        2_500_000_000UL,
        [(1U, 2UL), (2U, 2UL)],
      )
    }
    let summary_offset_start = out.length().to_int64()
    summary_test_summary_offset_record(out, 0x03, summary_start, 1L)
    summary_test_footer(
      out,
      summary_start,
      summary_offset_start,
      options.corrupt_trailing_magic,
    )
  } else {
    summary_test_footer(out, 0L, 0L, options.corrupt_trailing_magic)
  }
  {
    bytes: out.to_bytes(),
    chunk1_start_offset: chunk1_start,
    chunk1_length,
    chunk1_message_index_offsets: [(1U, mi1_channel1), (2U, mi1_channel2)],
  }
}

///|
async fn write_summary_fixture(
  name : String,
  options : SummaryFixtureOptions,
) -> (SummaryFixture, @fs.File, String, String) {
  let directory = @fs.tmpdir(prefix="ros2-mbt-mcap-summary")
  let path = join_test_path(directory, name)
  let fixture = build_summary_fixture(options)
  @fs.write_binary(path, fixture.bytes)
  let handle = @fs.open(path, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  (fixture, handle, path, directory)
}

///|
async fn cleanup_summary_fixture(
  handle : @fs.File,
  path : String,
  directory : String,
) -> Unit nocancel {
  handle.close()
  @fs.remove(path, allow_missing=true)
  @fs.remove(directory, allow_missing=true)
}

///|
async test "summary reads chunk indexes, statistics, and message indexes" {
  let (fixture, handle, path, directory) = write_summary_fixture(
    "summary.mcap",
    summary_test_options(),
  )
  defer cleanup_summary_fixture(handle, path, directory)
  let summary = read_summary(handle).unwrap().unwrap()
  assert_eq(summary.schemas.length(), 1)
  assert_eq(summary.channels.length(), 2)
  assert_eq(summary.chunk_indexes.length(), 2)
  let statistics = summary.statistics.unwrap()
  assert_eq(statistics.message_count, 4UL)
  assert_eq(statistics.schema_count, (1 : UInt16))
  assert_eq(statistics.channel_count, 2U)
  assert_eq(statistics.chunk_count, 2U)
  assert_eq(statistics.message_start_time_ns, 1_000_000_000UL)
  assert_eq(statistics.message_end_time_ns, 2_500_000_000UL)
  assert_eq(statistics.channel_message_counts.get((1 : UInt16)), Some(2UL))
  assert_eq(statistics.channel_message_counts.get((2 : UInt16)), Some(2UL))
  let first_chunk = summary.chunk_indexes[0]
  assert_eq(first_chunk.chunk_start_offset, fixture.chunk1_start_offset)
  assert_eq(first_chunk.chunk_length, fixture.chunk1_length)
  assert_eq(first_chunk.message_start_time_ns, 1_000_000_000UL)
  assert_eq(first_chunk.message_end_time_ns, 2_000_000_000UL)
  assert_eq(
    first_chunk.message_index_offsets.get((1 : UInt16)),
    Some(fixture.chunk1_message_index_offsets[0].1),
  )
  assert_eq(
    first_chunk.message_index_offsets.get((2 : UInt16)),
    Some(fixture.chunk1_message_index_offsets[1].1),
  )
  let chunk = read_chunk_data(handle, first_chunk).unwrap()
  assert_eq(chunk.messages.length(), 2)
  assert_eq(chunk.message_indexes.length(), 2)
  let payloads : Array[Bytes] = []
  for message in chunk.messages {
    let payload = handle
      .at(message.payload_offset)
      .read_exactly(message.payload_length) catch {
        _ => fail("could not read the indexed payload")
      }
    payloads.push(payload)
  }
  assert_eq(payloads, [b"a1", b"b1"])
  assert_eq(chunk.messages[0].log_time_ns, 2_000_000_000UL)
  assert_eq(chunk.messages[1].log_time_ns, 1_000_000_000UL)
}

///|
async test "summary is absent without a summary section or footer" {
  let options = { ..summary_test_options(), include_summary: false, }
  let (_, handle, path, directory) = write_summary_fixture(
    "no_summary.mcap", options,
  )
  defer cleanup_summary_fixture(handle, path, directory)
  assert_true(read_summary(handle).unwrap() is None)
  let directory2 = @fs.tmpdir(prefix="ros2-mbt-mcap-summary")
  let path2 = join_test_path(directory2, "no_footer.mcap")
  let out = Buffer()
  summary_test_header(out)
  write_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  @fs.write_binary(path2, out.to_bytes())
  let handle2 = @fs.open(path2, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  defer cleanup_summary_fixture(handle2, path2, directory2)
  assert_true(read_summary(handle2).unwrap() is None)
}

///|
async test "summary rejects offsets and duplicate IDs outside its bounds" {
  let options = { ..summary_test_options(), corrupt_chunk_offset: true, }
  let (_, handle, path, directory) = write_summary_fixture(
    "bad_chunk.mcap", options,
  )
  defer cleanup_summary_fixture(handle, path, directory)
  guard read_summary(handle) is Err(error) else {
    fail("expected a bad chunk offset error")
  }
  assert_eq(error.kind(), InvalidData)
  let options = {
    ..summary_test_options(),
    corrupt_message_index_offset: true,
  }
  let (_, handle, path, directory) = write_summary_fixture(
    "bad_message_index.mcap", options,
  )
  defer cleanup_summary_fixture(handle, path, directory)
  guard read_summary(handle) is Err(error) else {
    fail("expected a bad message index offset error")
  }
  assert_eq(error.kind(), InvalidData)
  let options = { ..summary_test_options(), duplicate_summary_channel: true, }
  let (_, handle, path, directory) = write_summary_fixture(
    "duplicate_channel.mcap", options,
  )
  defer cleanup_summary_fixture(handle, path, directory)
  guard read_summary(handle) is Err(error) else {
    fail("expected a duplicate channel error")
  }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("channel ID is reused"))
}

///|
async test "chunk data marks incomplete message index coverage" {
  let options = {
    ..summary_test_options(),
    corrupt_message_index_timestamp: true,
  }
  let (_, handle, path, directory) = write_summary_fixture(
    "summary_body.mcap", options,
  )
  defer cleanup_summary_fixture(handle, path, directory)
  let summary = read_summary(handle).unwrap().unwrap()
  let chunk = read_chunk_data(handle, summary.chunk_indexes[0]).unwrap()
  assert_false(chunk.fully_indexed)
  assert_eq(chunk.messages.length(), 2)
}

///|
async test "data index reports top-level channels and chunks in file order" {
  let (fixture, handle, path, directory) = write_summary_fixture(
    "data_index.mcap",
    summary_test_options(),
  )
  defer cleanup_summary_fixture(handle, path, directory)
  let data_index = read_data_index(handle).unwrap().unwrap()
  assert_eq(data_index.chunk_count, 2U)
  assert_eq(data_index.channels.length(), 2)
  assert_eq(data_index.metadata.length(), 1)
  assert_eq(data_index.entries.length(), 5)
  match data_index.entries[0] {
    Schema(id) => assert_eq(id, (1 : UInt16))
    _ => fail("expected a schema entry")
  }
  match data_index.entries[1] {
    Channel(id) => assert_eq(id, (1 : UInt16))
    _ => fail("expected a channel entry")
  }
  match data_index.entries[2] {
    Channel(id) => assert_eq(id, (2 : UInt16))
    _ => fail("expected a channel entry")
  }
  match data_index.entries[3] {
    Chunk(offset) => assert_eq(offset, fixture.chunk1_start_offset)
    _ => fail("expected a chunk entry")
  }
  match data_index.entries[4] {
    Chunk(_) => ()
    _ => fail("expected a chunk entry")
  }
}

///|
async test "chunk data collects chunk schema, channels, and metadata in order" {
  let options = {
    ..summary_test_options(),
    chunk_internal_records: true,
    reverse_summary_channels: true,
  }
  let (_, handle, path, directory) = write_summary_fixture(
    "chunk_internal.mcap", options,
  )
  defer cleanup_summary_fixture(handle, path, directory)
  let summary = read_summary(handle).unwrap().unwrap()
  let summary_channels = summary.channels.to_array()
  assert_eq(summary_channels[0].1.topic, "/second")
  assert_eq(summary_channels[1].1.topic, "/first")
  let data_index = read_data_index(handle).unwrap().unwrap()
  assert_eq(data_index.channels.length(), 0)
  assert_eq(data_index.entries.length(), 2)
  let chunk = read_chunk_data(handle, summary.chunk_indexes[0]).unwrap()
  assert_true(chunk.fully_indexed)
  assert_eq(chunk.schemas.length(), 1)
  assert_eq(chunk.channels.length(), 2)
  assert_eq(chunk.channels[0].topic, "/first")
  assert_eq(chunk.channels[1].topic, "/second")
  assert_eq(chunk.metadata.length(), 1)
  assert_eq(chunk.metadata[0].name, "rosbag2")
  assert_eq(chunk.messages.length(), 2)
  assert_eq(chunk.entries.length(), 6)
  match chunk.entries[0] {
    SchemaRecord(schema) => assert_eq(schema.id, (1 : UInt16))
    _ => fail("expected a schema entry")
  }
  match chunk.entries[1] {
    ChannelRecord(channel) => assert_eq(channel.topic, "/first")
    _ => fail("expected a channel entry")
  }
  match chunk.entries[2] {
    ChannelRecord(channel) => assert_eq(channel.topic, "/second")
    _ => fail("expected a channel entry")
  }
  match chunk.entries[3] {
    MetadataRecord(metadata) => assert_eq(metadata.name, "rosbag2")
    _ => fail("expected a metadata entry")
  }
  match chunk.entries[4] {
    MessageRecord(message) => assert_eq(message.channel_id, (1 : UInt16))
    _ => fail("expected a message entry")
  }
  match chunk.entries[5] {
    MessageRecord(message) => assert_eq(message.channel_id, (2 : UInt16))
    _ => fail("expected a message entry")
  }
}

///|
async test "chunk data rejects chunk index times that disagree with its messages" {
  let options = { ..summary_test_options(), wrong_chunk_time: true, }
  let (_, handle, path, directory) = write_summary_fixture(
    "wrong_chunk_time.mcap", options,
  )
  defer cleanup_summary_fixture(handle, path, directory)
  let summary = read_summary(handle).unwrap().unwrap()
  guard read_chunk_data(handle, summary.chunk_indexes[0]) is Err(error) else {
    fail("expected a chunk time mismatch error")
  }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("message times"))
}

///|
async test "chunk data rejects overlapping message index offsets" {
  let options = {
    ..summary_test_options(),
    duplicate_message_index_offset: true,
  }
  let (_, handle, path, directory) = write_summary_fixture(
    "overlapping_index.mcap", options,
  )
  defer cleanup_summary_fixture(handle, path, directory)
  let summary = read_summary(handle).unwrap().unwrap()
  guard read_chunk_data(handle, summary.chunk_indexes[0]) is Err(error) else {
    fail("expected an overlapping message index error")
  }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("overlapping"))
}

///|
async test "chunk data marks missing message index entries" {
  let options = { ..summary_test_options(), omit_message_index_entry: true, }
  let (_, handle, path, directory) = write_summary_fixture(
    "missing_index_entry.mcap", options,
  )
  defer cleanup_summary_fixture(handle, path, directory)
  let summary = read_summary(handle).unwrap().unwrap()
  let chunk = read_chunk_data(handle, summary.chunk_indexes[0]).unwrap()
  assert_false(chunk.fully_indexed)
  assert_eq(chunk.messages.length(), 2)
}

///|
async test "summary rejects corrupted trailing magic when a footer is present" {
  let options = { ..summary_test_options(), corrupt_trailing_magic: true, }
  let (_, handle, path, directory) = write_summary_fixture(
    "corrupt_magic.mcap", options,
  )
  defer cleanup_summary_fixture(handle, path, directory)
  guard read_summary(handle) is Err(error) else {
    fail("expected a trailing magic error")
  }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("magic"))
}

///|
async test "data index gives up when the data end record is missing" {
  let options = { ..summary_test_options(), omit_data_end: true, }
  let (_, handle, path, directory) = write_summary_fixture(
    "no_data_end.mcap", options,
  )
  defer cleanup_summary_fixture(handle, path, directory)
  assert_true(read_data_index(handle).unwrap() is None)
}

///|
async test "summary parsers reject oversized map and array lengths" {
  let map_cursor = Cursor::new(b"\xfa\xff\xff\xff".exact_view())
  guard parse_u16_u64_map(map_cursor, "test") is Err(error) else {
    fail("expected a map length capacity error")
  }
  assert_eq(error.kind(), CapacityExceeded)
  let message_index_payload = b"\x00\x00\xf0\xff\xff\xff"
  guard parse_message_index_record(message_index_payload.exact_view())
    is Err(error) else {
    fail("expected a message index length capacity error")
  }
  assert_eq(error.kind(), CapacityExceeded)
}
