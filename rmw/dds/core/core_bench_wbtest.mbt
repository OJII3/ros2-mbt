///|
test "bench pure DDS core reliable publish step" (b : @bench.T) {
  let (publisher, _subscriber, publisher_id, _subscription_id) = core_test_matched(
    @rmw.Qos::reliable(depth=8),
    @rmw.Qos::reliable(depth=8),
    60,
  )
  let payload = Bytes::make(256, 0x2A)
  b.bench(fn() {
    publisher.core.publish(publisher_id, payload.exact_view(), 0L).unwrap()
    let effects = publisher.core.take_effects()
    b.keep(effects.length())
  })
}

///|
test "bench pure DDS core best-effort publish step" (b : @bench.T) {
  let (publisher, _subscriber, publisher_id, _subscription_id) = core_test_matched(
    @rmw.Qos::best_effort(),
    @rmw.Qos::best_effort(),
    60,
  )
  let payload = Bytes::make(256, 0x2A)
  b.bench(fn() {
    publisher.core.publish(publisher_id, payload.exact_view(), 0L).unwrap()
    let effects = publisher.core.take_effects()
    b.keep(effects.length())
  })
}
