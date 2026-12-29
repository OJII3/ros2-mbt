///|
fn bench_scalar_array_schema() -> @introspection.MessageSchema {
  let root = @names.RosTypeIdentity::new("bench_msgs", "msg", "ScalarArray").unwrap()
  @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new(
      "bench_msgs", "msg", "ScalarArray", "float64[] values",
    ).unwrap(),
  ]).unwrap()
}

///|
fn bench_scalar_array_payload() -> Bytes {
  let writer = @cdr.Writer::new()
  writer.write_u32(256U)
  for _ in 0..<256 {
    writer.write_f64(1.5)
  }
  writer.to_bytes().unwrap()
}

///|
fn bench_nested_array_schema() -> @introspection.MessageSchema {
  let root = @names.RosTypeIdentity::new("bench_msgs", "msg", "NestedArray").unwrap()
  @schema.resolve_message_schema(root, [
    @rosidl.MessageSource::new(
      "bench_msgs", "msg", "NestedArray", "Nested[] items",
    ).unwrap(),
    @rosidl.MessageSource::new(
      "bench_msgs", "msg", "Nested", "float64 x\nfloat64 y\nfloat64 z",
    ).unwrap(),
  ]).unwrap()
}

///|
fn bench_nested_array_payload() -> Bytes {
  let writer = @cdr.Writer::new()
  writer.write_u32(128U)
  for index in 0..<128 {
    writer.write_f64(index.to_double())
    writer.write_f64(1.5)
    writer.write_f64(2.5)
  }
  writer.to_bytes().unwrap()
}

///|
test "bench dynamic decode scalar array" (b : @bench.T) {
  let schema = bench_scalar_array_schema()
  let payload = bench_scalar_array_payload()
  b.bench(fn() { b.keep(@dynamic.decode(schema, payload).unwrap()) })
}

///|
test "bench dynamic decode nested message array" (b : @bench.T) {
  let schema = bench_nested_array_schema()
  let payload = bench_nested_array_payload()
  b.bench(fn() { b.keep(@dynamic.decode(schema, payload).unwrap()) })
}
