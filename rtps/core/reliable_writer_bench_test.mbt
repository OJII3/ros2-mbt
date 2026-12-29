///|
fn reliable_writer_bench_ids() -> (@core.EntityId, @core.EntityId) {
  (
    @core.EntityId::new(b"rdr", 0xC7).unwrap(),
    @core.EntityId::new(b"wrt", 0xC2).unwrap(),
  )
}

///|
fn reliable_writer_bench_state(
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
) -> @core.ReliableDataWriterState {
  let prefix = @core.GuidPrefix::from_array([
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,
  ]).unwrap()
  let config = {
    ..@core.ReliableDataWriterStateConfig::new(
      prefix,
      @core.VendorId::new(1, 15),
      reader_id,
      writer_id,
      1L,
    ),
    history_policy: KeepLast,
    max_history_samples: 4,
    max_history_bytes: 16 * 1024 * 1024,
  }
  @core.ReliableDataWriterState::new(config).unwrap()
}

///|
test "bench reliable writer prepare 1 MiB payload" (b : @bench.T) {
  let (reader_id, writer_id) = reliable_writer_bench_ids()
  let writer = reliable_writer_bench_state(reader_id, writer_id)
  let payload = Bytes::make(1024 * 1024, 0x2A)
  b.bench(fn() {
    let prepared = writer.prepare_write(payload.exact_view()).unwrap()
    b.keep(prepared)
  })
}

///|
test "bench reliable writer publish 1 MiB payload with 4-sample history" (
  b : @bench.T,
) {
  let (reader_id, writer_id) = reliable_writer_bench_ids()
  let writer = reliable_writer_bench_state(reader_id, writer_id)
  let payload = Bytes::make(1024 * 1024, 0x2A)
  for _ in 0..<4 {
    let prepared = writer.prepare_write(payload.exact_view()).unwrap()
    writer.commit_write(prepared).unwrap()
  }
  b.bench(fn() {
    let prepared = writer.prepare_write(payload.exact_view()).unwrap()
    writer.commit_write(prepared).unwrap()
    b.keep(writer.history_bytes())
  })
}

///|
test "bench reliable writer history_bytes with 4 retained 1 MiB samples" (
  b : @bench.T,
) {
  let (reader_id, writer_id) = reliable_writer_bench_ids()
  let writer = reliable_writer_bench_state(reader_id, writer_id)
  let payload = Bytes::make(1024 * 1024, 0x2A)
  for _ in 0..<4 {
    let prepared = writer.prepare_write(payload.exact_view()).unwrap()
    writer.commit_write(prepared).unwrap()
  }
  b.bench(fn() { b.keep(writer.history_bytes()) })
}

///|
fn reliable_writer_large_history(
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
) -> @core.ReliableDataWriterState {
  let prefix = @core.GuidPrefix::from_array([
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,
  ]).unwrap()
  let config = {
    ..@core.ReliableDataWriterStateConfig::new(
      prefix,
      @core.VendorId::new(1, 15),
      reader_id,
      writer_id,
      1L,
    ),
    history_policy: KeepAll,
    max_history_samples: 1024,
    max_history_bytes: 16 * 1024 * 1024,
  }
  let writer = @core.ReliableDataWriterState::new(config).unwrap()
  for _ in 0..<1024 {
    let prepared = writer.prepare_write(b"sample".exact_view()).unwrap()
    writer.commit_write(prepared).unwrap()
  }
  writer
}

///|
test "bench reliable writer retains_sequence with 1024-sample history" (
  b : @bench.T,
) {
  let (reader_id, writer_id) = reliable_writer_bench_ids()
  let writer = reliable_writer_large_history(reader_id, writer_id)
  b.bench(fn() { b.keep(writer.retains_sequence(1024L)) })
}

///|
test "bench reliable writer ACKNACK lookup with 1024-sample history" (
  b : @bench.T,
) {
  let (reader_id, writer_id) = reliable_writer_bench_ids()
  let writer = reliable_writer_large_history(reader_id, writer_id)
  let ack = @core.AckNackSubmessage::new(
    reader_id,
    writer_id,
    writer.next_sequence_number(),
    256U,
    [
      0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU, 0xFFFFFFFFU,
      0xFFFFFFFFU, 0xFFFFFFFFU,
    ],
    1U,
  ).unwrap()
  b.bench(fn() {
    let plan = writer.plan_acknack(None, ack, track_control=false).unwrap()
    b.keep(plan.messages().length())
  })
}
