///|
fn ros_dispatch_bench_prefix() -> @core.GuidPrefix {
  @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]).unwrap()
}

///|
fn ros_dispatch_bench_reader_id(index : Int32) -> @core.EntityId {
  let keys : Array[Bytes] = [
    b"raa", b"rbb", b"rcc", b"rdd", b"ree", b"rff", b"rgg", b"rhh",
  ]
  @core.EntityId::new(keys[index], 0xC7).unwrap()
}

///|
#warnings("-unused_async")
async fn ros_dispatch_bench_handler(
  _message : @core.Message,
  _source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  Ok(())
}

///|
fn ros_dispatch_bench_dispatcher(
  route_count : Int32,
) -> (RosEndpointDispatcher, @core.Message) {
  let dispatcher = RosEndpointDispatcher::new()
  let prefix = ros_dispatch_bench_prefix()
  let writer_id = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  for index in 0..<route_count {
    let reader_id = ros_dispatch_bench_reader_id(index)
    ignore(
      dispatcher.register(
        Reader,
        reader_id,
        @core.Guid::new(prefix, writer_id),
        ros_dispatch_bench_handler,
        fn() {  },
      ),
    )
  }
  let target_reader_id = ros_dispatch_bench_reader_id(route_count - 1)
  let message = @core.DataSubmessage::new(
    target_reader_id, writer_id, 1L, b"benchmark payload",
  ).to_message(prefix, @core.VendorId::new(1, 15))
  (dispatcher, message)
}

///|
fn ros_dispatch_bench_match(
  dispatcher : RosEndpointDispatcher,
  message : @core.Message,
) -> Int32 {
  let routes = dispatcher.routes.copy()
  let matches = ros_dispatch_route_matches(routes, message)
  matches.routes.length()
}

///|
fn ros_dispatch_bench_dispatch_batch(
  dispatcher : RosEndpointDispatcher,
  message : @core.Message,
  count : Int32,
) -> Int32 {
  let source = @wire.udp_ipv4_addr(0x7F000001U, 12345)
  let mut matched = 0
  @async.run_async_main(async fn() {
    for _ in 0..<count {
      match dispatcher.dispatch_to_routes(message, source) {
        Ok(outcome) => if outcome.matched { matched += 1 }
        Err(_) => ()
      }
    }
  })
  matched
}

///|
test "bench ROS dispatch route matching single DATA with 1 route" (b : @bench.T) {
  let (dispatcher, message) = ros_dispatch_bench_dispatcher(1)
  b.bench(fn() { b.keep(ros_dispatch_bench_match(dispatcher, message)) })
}

///|
test "bench ROS dispatch route matching single DATA with 8 routes" (
  b : @bench.T,
) {
  let (dispatcher, message) = ros_dispatch_bench_dispatcher(8)
  b.bench(fn() { b.keep(ros_dispatch_bench_match(dispatcher, message)) })
}

///|
test "bench ROS dispatch_to_routes single DATA 256x with 1 route" (b : @bench.T) {
  let (dispatcher, message) = ros_dispatch_bench_dispatcher(1)
  b.bench(fn() {
    b.keep(ros_dispatch_bench_dispatch_batch(dispatcher, message, 256))
  })
}

///|
test "bench ROS dispatch_to_routes single DATA 256x with 8 routes" (
  b : @bench.T,
) {
  let (dispatcher, message) = ros_dispatch_bench_dispatcher(8)
  b.bench(fn() {
    b.keep(ros_dispatch_bench_dispatch_batch(dispatcher, message, 256))
  })
}
