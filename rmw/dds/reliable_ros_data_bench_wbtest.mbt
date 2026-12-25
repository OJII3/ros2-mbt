///|
fn reliable_ros_bench_prefix() -> @core.GuidPrefix {
  @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]).unwrap()
}

///|
fn reliable_ros_bench_publish_batch(payload : Bytes, count : Int32) -> Int32 {
  @async.run_async_main(async fn() {
    let topic = @ros_types.RosTopic::from_name(
      "/bench", "std_msgs", "msg", "String",
    ).unwrap()
    let prefix = reliable_ros_bench_prefix()
    let writer_id = @core.EntityId::new(b"pub", 0xC2).unwrap()
    let reader_id = @core.EntityId::new(b"sub", 0xC7).unwrap()
    let subscription = @dds_core.ros_topic_to_sedp(
      topic,
      Subscription,
      @core.Guid::new(prefix, reader_id),
    ).unwrap()
    subscription.add_unicast_locator(
      @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 9U).unwrap(),
    )
    let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
    let publisher = ReliableRosPublisher::new(
      {
        topic,
        socket,
        guid_prefix: prefix,
        vendor_id: @core.VendorId::new(1, 15),
        writer_id,
        first_sequence_number: 1L,
      },
      subscription~,
    ).unwrap()
    for _ in 0..<count {
      publisher.publish(payload).unwrap()
    }
    socket.close()
  })
  count
}

///|
test "bench reliable ROS publisher publish 256 small payloads" (b : @bench.T) {
  let payload = b"benchmark payload"
  b.bench(fn() { b.keep(reliable_ros_bench_publish_batch(payload, 256)) })
}

///|
test "bench reliable ROS publisher publish 1 MiB payload" (b : @bench.T) {
  let payload = Bytes::make(1024 * 1024, 0x2A)
  b.bench(fn() { b.keep(reliable_ros_bench_publish_batch(payload, 1)) })
}
