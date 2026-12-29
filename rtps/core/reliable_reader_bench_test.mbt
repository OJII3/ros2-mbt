///|
fn reliable_reader_bench_ids() -> (@core.EntityId, @core.EntityId) {
  (
    @core.EntityId::new(b"rdr", 0xC7).unwrap(),
    @core.EntityId::new(b"wrt", 0xC2).unwrap(),
  )
}

///|
test "bench best-effort reader sequential DATA receive" (b : @bench.T) {
  let (reader_id, writer_id) = reliable_reader_bench_ids()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let payload = Bytes::make(64, 0x2A)
  let mut sequence = 0L
  b.bench(fn() {
    sequence += 1L
    let data = @core.DataSubmessage::new(
      reader_id,
      writer_id,
      sequence,
      payload.exact_view(),
    )
    ignore(reader.accept_data(data).unwrap())
    reader.prune_best_effort_receive_state(sequence)
    b.keep(reader.retained_sample_count())
  })
}

///|
test "bench best-effort reader sequential DATA receive with fragments" (
  b : @bench.T,
) {
  let (reader_id, writer_id) = reliable_reader_bench_ids()
  let reader = @core.ReliableDataReader::new(reader_id, writer_id)
  let payload = Bytes::make(64, 0x2A)
  let mut sequence = 0L
  b.bench(fn() {
    sequence += 1L
    let data = @core.DataSubmessage::new(
      reader_id,
      writer_id,
      sequence,
      payload.exact_view(),
    )
    ignore(reader.accept_data(data).unwrap())
    reader.prune_best_effort_receive_state(sequence)
    let fragment = @core.DataFragSubmessage::new(
      reader_id,
      writer_id,
      sequence + 1000000L,
      1U,
      1U.to_uint16(),
      4U.to_uint16(),
      8U,
      b"abcd".exact_view(),
    ).unwrap()
    ignore(reader.accept_best_effort_fragment(fragment).unwrap())
    b.keep(reader.retained_sample_count())
  })
}
