///|
test "RTPS QoS parameter helpers use CDR little-endian fields" {
  assert_eq(
    @discovery.qos_reliability(@discovery.RELIABILITY_RELIABLE, 0, 0).value(),
    b"\x02\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
  )
  assert_eq(
    @discovery.qos_durability(@discovery.DURABILITY_TRANSIENT_LOCAL).value(),
    b"\x01\x00\x00\x00",
  )
  assert_eq(
    @discovery.qos_history(@discovery.HISTORY_KEEP_LAST, 10).value(),
    b"\x00\x00\x00\x00\x0A\x00\x00\x00",
  )
  assert_eq(
    @discovery.qos_liveliness(@discovery.LIVELINESS_AUTOMATIC, 30, 0).value(),
    b"\x00\x00\x00\x00\x1E\x00\x00\x00\x00\x00\x00\x00",
  )
  assert_eq(
    @discovery.qos_resource_limits(10, 1, 10).value(),
    b"\x0A\x00\x00\x00\x01\x00\x00\x00\x0A\x00\x00\x00",
  )
}

///|
test "RTPS QoS durations encode nanoseconds as NTP fractions" {
  assert_eq(
    @discovery.qos_deadline(3, 500_000_000U).value(),
    b"\x03\x00\x00\x00\x00\x00\x00\x80",
  )
  assert_eq(
    @discovery.qos_deadline(0, 2U).value(),
    b"\x00\x00\x00\x00\x09\x00\x00\x00",
  )
  assert_eq(
    @discovery.qos_liveliness(@discovery.LIVELINESS_AUTOMATIC, 3, 500_000_000U).value(),
    b"\x00\x00\x00\x00\x03\x00\x00\x00\x00\x00\x00\x80",
  )
}

///|
test "RTPS QoS helper parameter identifiers" {
  assert_eq(@discovery.qos_deadline(1, 2).id(), @core.PID_DEADLINE)
  assert_eq(@discovery.qos_lifespan(1, 2).id(), @core.PID_LIFESPAN)
  assert_eq(@discovery.qos_latency_budget(1, 2).id(), 0x0027)
  assert_eq(
    @discovery.qos_ownership(@discovery.OWNERSHIP_SHARED).id(),
    @core.PID_OWNERSHIP,
  )
  assert_eq(
    @discovery.qos_destination_order(
      @discovery.DESTINATION_ORDER_BY_RECEPTION_TIMESTAMP,
    ).id(),
    @core.PID_DESTINATION_ORDER,
  )
  assert_eq(
    @discovery.qos_expects_inline_qos(false).value(),
    b"\x00\x00\x00\x00",
  )
  assert_eq(
    @discovery.qos_data_representation([0, 2]).value(),
    b"\x02\x00\x00\x00\x00\x00\x02\x00",
  )
  assert_eq(
    @discovery.qos_type_max_size_serialized(1024).value(),
    b"\x00\x04\x00\x00",
  )
}

///|
test "RTPS user data parameter uses the standard identifier" {
  assert_eq(@core.PID_USER_DATA, 0x002C)
  let parameter = @discovery.qos_user_data(b"typehash=RIHS01_000102;\x00")
  assert_eq(parameter.id(), @core.PID_USER_DATA)
  assert_eq(parameter.value(), b"typehash=RIHS01_000102;\x00")
}

///|
test "RTPS QoS helper encodes ROS type hash user data" {
  let type_hash = "RIHS01_df668c740482bbd48fb39d76a70dfd4bd59db1288021743503259e948f6b1a18"
  let parameter = @discovery.qos_user_data_type_hash(type_hash)
  assert_eq(parameter.id(), @core.PID_USER_DATA)
  assert_eq(parameter.value(), @utf8.encode("typehash=" + type_hash + ";"))
}

///|
test "SedpQos presets configure standard reliability and volatile durability" {
  let reliable_qos = @discovery.SedpQos::reliable()
  assert_eq(reliable_qos.reliability(), @discovery.RELIABILITY_RELIABLE)
  assert_eq(reliable_qos.durability(), @discovery.DURABILITY_VOLATILE)
  assert_eq(reliable_qos.history(), @discovery.HISTORY_KEEP_LAST)
  assert_eq(reliable_qos.depth(), 10)

  let custom_reliable = @discovery.SedpQos::reliable(depth=5)
  assert_eq(custom_reliable.depth(), 5)

  let best_effort_qos = @discovery.SedpQos::best_effort()
  assert_eq(best_effort_qos.reliability(), @discovery.RELIABILITY_BEST_EFFORT)
  assert_eq(best_effort_qos.durability(), @discovery.DURABILITY_VOLATILE)
  assert_eq(best_effort_qos.history(), @discovery.HISTORY_KEEP_LAST)
  assert_eq(best_effort_qos.depth(), 10)

  let custom_best_effort = @discovery.SedpQos::best_effort(depth=20)
  assert_eq(custom_best_effort.depth(), 20)
}

///|
test "SedpQos compatible_with checks DDS offered and requested rules" {
  let reliable = @discovery.SedpQos::reliable()
  let best_effort = @discovery.SedpQos::best_effort()

  assert_true(reliable.compatible_with(reliable))
  assert_true(reliable.compatible_with(best_effort))

  assert_true(best_effort.compatible_with(best_effort))
  assert_false(best_effort.compatible_with(reliable))

  let transient_local = @discovery.SedpQos::new(
    @discovery.RELIABILITY_RELIABLE,
    @discovery.DURABILITY_TRANSIENT_LOCAL,
    @discovery.HISTORY_KEEP_LAST,
    10,
  )
  assert_true(transient_local.compatible_with(reliable))
  assert_false(reliable.compatible_with(transient_local))
}

///|
test "SedpQos compatible_with applies the deadline three-state rule" {
  let base = @discovery.SedpQos::reliable()
  let unspecified = base.with_deadline(0, 0U).unwrap()
  let one_second = base.with_deadline(1, 0U).unwrap()
  let two_seconds = base.with_deadline(2, 0U).unwrap()
  let one_and_half_seconds = base.with_deadline(1, 500_000_000U).unwrap()
  let infinite = base.with_deadline(0x7FFFFFFF, 0xFFFFFFFFU).unwrap()

  // An offered unspecified deadline only satisfies an unspecified request.
  assert_true(unspecified.compatible_with(unspecified))
  assert_false(unspecified.compatible_with(two_seconds))
  assert_false(unspecified.compatible_with(infinite))

  // A requested unspecified deadline accepts any offered duration.
  assert_true(one_second.compatible_with(unspecified))
  assert_true(infinite.compatible_with(unspecified))

  // Finite offered deadlines must not exceed finite requested deadlines.
  assert_true(one_second.compatible_with(two_seconds))
  assert_false(two_seconds.compatible_with(one_second))
  assert_true(one_second.compatible_with(one_and_half_seconds))
  assert_false(one_and_half_seconds.compatible_with(one_second))

  // The infinite sentinel is ordered after every finite duration.
  assert_false(infinite.compatible_with(two_seconds))
  assert_true(two_seconds.compatible_with(infinite))
  assert_true(infinite.compatible_with(infinite))
}

///|
test "SedpQos compatible_with applies the liveliness lease three-state rule" {
  let base = @discovery.SedpQos::reliable()
  let unspecified = base
    .with_liveliness(@discovery.LIVELINESS_AUTOMATIC, 0, 0U)
    .unwrap()
  let one_second = base
    .with_liveliness(@discovery.LIVELINESS_AUTOMATIC, 1, 0U)
    .unwrap()
  let two_seconds = base
    .with_liveliness(@discovery.LIVELINESS_AUTOMATIC, 2, 0U)
    .unwrap()
  let infinite = base
    .with_liveliness(@discovery.LIVELINESS_AUTOMATIC, 0x7FFFFFFF, 0xFFFFFFFFU)
    .unwrap()

  // Only the lease duration changes; the liveliness kind stays automatic.
  assert_true(unspecified.compatible_with(unspecified))
  assert_false(unspecified.compatible_with(two_seconds))
  assert_false(unspecified.compatible_with(infinite))
  assert_true(one_second.compatible_with(unspecified))
  assert_true(infinite.compatible_with(unspecified))
  assert_true(one_second.compatible_with(two_seconds))
  assert_false(two_seconds.compatible_with(one_second))
  assert_false(infinite.compatible_with(two_seconds))
  assert_true(two_seconds.compatible_with(infinite))
  assert_true(infinite.compatible_with(infinite))
}

///|
test "SedpQos preserves local unspecified state and handles remote sentinel ambiguity" {
  let base = @discovery.SedpQos::reliable()
  let local_unspecified = base.with_deadline_unspecified()
  assert_true(local_unspecified.deadline_unspecified())
  assert_eq(local_unspecified.deadline_seconds(), 0x7FFFFFFF)
  assert_eq(local_unspecified.deadline_fraction(), 0xFFFFFFFFU)
  let remote_infinite = base
  assert_false(remote_infinite.deadline_unspecified())
  let local_infinite = base.with_deadline(0x7FFFFFFF, 0xFFFFFFFFU).unwrap()
  let local_finite = base.with_deadline(1, 0U).unwrap()

  // The local/local wrapper keeps the exact distinction between unspecified
  // and explicit infinite.
  assert_false(local_unspecified.compatible_with(remote_infinite))

  // A remote ROS peer sends the infinite sentinel for unspecified, so the
  // remote infinite state is ambiguous and the pair is compatible when some
  // resolution is compatible.
  assert_true(
    local_unspecified.compatible_with_peer(remote_infinite, Local, Remote),
  )
  // A local unspecified offer cannot satisfy a remote finite request.
  assert_false(
    local_unspecified.compatible_with_peer(local_finite, Local, Remote),
  )
  // A remote infinite offer satisfies local unspecified and local infinite
  // requests, but not a local finite request.
  assert_true(
    remote_infinite.compatible_with_peer(local_unspecified, Remote, Local),
  )
  assert_true(
    remote_infinite.compatible_with_peer(local_infinite, Remote, Local),
  )
  assert_false(
    remote_infinite.compatible_with_peer(local_finite, Remote, Local),
  )
  // A local finite offer satisfies a remote infinite request.
  assert_true(local_finite.compatible_with_peer(remote_infinite, Local, Remote))
  // A local explicit infinite offer satisfies a remote infinite request.
  assert_true(
    local_infinite.compatible_with_peer(remote_infinite, Local, Remote),
  )
  // Setting a concrete deadline clears the unspecified state.
  assert_false(
    local_unspecified.with_deadline(2, 0U).unwrap().deadline_unspecified(),
  )

  let local_lease_unspecified = base
    .with_liveliness_unspecified_lease(@discovery.LIVELINESS_AUTOMATIC)
    .unwrap()
  let remote_lease_infinite = base
    .with_liveliness(@discovery.LIVELINESS_AUTOMATIC, 0x7FFFFFFF, 0xFFFFFFFFU)
    .unwrap()
  assert_true(local_lease_unspecified.liveliness_lease_unspecified())
  assert_false(local_lease_unspecified.compatible_with(remote_lease_infinite))
  assert_true(
    local_lease_unspecified.compatible_with_peer(
      remote_lease_infinite,
      Local,
      Remote,
    ),
  )
  let remote_lease_finite = base
    .with_liveliness(@discovery.LIVELINESS_AUTOMATIC, 1, 0U)
    .unwrap()
  assert_false(
    local_lease_unspecified.compatible_with_peer(
      remote_lease_finite,
      Local,
      Remote,
    ),
  )
}

///|
test "SedpQos compatible_with_peer uses the DDS liveliness total order" {
  let base = @discovery.SedpQos::reliable()
  let automatic = base
  let by_participant = base
    .with_liveliness(@discovery.LIVELINESS_MANUAL_BY_PARTICIPANT, 1, 0U)
    .unwrap()
  let by_topic = base
    .with_liveliness(@discovery.LIVELINESS_MANUAL_BY_TOPIC, 1, 0U)
    .unwrap()
  let local_remote = fn(
    offered : @discovery.SedpQos,
    requested : @discovery.SedpQos,
  ) {
    offered.compatible_with_peer(requested, Local, Remote)
  }
  assert_true(local_remote(by_topic, by_participant))
  assert_false(local_remote(by_participant, by_topic))
  assert_true(local_remote(by_participant, automatic))
  assert_false(local_remote(automatic, by_participant))
  assert_false(local_remote(automatic, by_topic))
  assert_true(local_remote(by_topic, automatic))
}

///|
test "SedpQos compatible_with_peer fails closed for unknown QoS values" {
  let valid = @discovery.SedpQos::reliable()
  let bad_reliability = @discovery.SedpQos::new(99U, 0U, 0U, 1)
  let bad_durability = @discovery.SedpQos::new(
    @discovery.RELIABILITY_RELIABLE,
    4U,
    @discovery.HISTORY_KEEP_LAST,
    1,
  )
  let bad_representation = valid.with_data_representation([99])
  let empty_representation = valid.with_data_representation([])
  assert_false(bad_reliability.compatible_with_peer(valid, Local, Local))
  assert_false(valid.compatible_with_peer(bad_reliability, Local, Local))
  assert_false(bad_durability.compatible_with_peer(valid, Local, Local))
  assert_false(valid.compatible_with_peer(bad_durability, Local, Local))
  assert_false(bad_representation.compatible_with_peer(valid, Local, Local))
  assert_false(valid.compatible_with_peer(bad_representation, Local, Local))
  assert_false(empty_representation.compatible_with_peer(valid, Local, Local))
  assert_false(valid.compatible_with(empty_representation))
}

///|
test "SedpQos lifespan defaults to DDS infinite and encodes finite and infinite values" {
  let qos = @discovery.SedpQos::reliable()
  assert_eq(qos.lifespan_seconds(), 0x7FFFFFFF)
  assert_eq(qos.lifespan_fraction(), 0xFFFFFFFFU)
  assert_eq(qos.lifespan_parameter().id(), @core.PID_LIFESPAN)
  assert_eq(
    qos.lifespan_parameter().value(),
    b"\xFF\xFF\xFF\x7F\xFF\xFF\xFF\xFF",
  )

  let finite = qos.with_lifespan(3, 500_000_000U).unwrap()
  assert_eq(finite.lifespan_seconds(), 3)
  assert_eq(finite.lifespan_fraction(), 0x80000000U)
  assert_eq(
    finite.lifespan_parameter().value(),
    b"\x03\x00\x00\x00\x00\x00\x00\x80",
  )

  let infinite = qos.with_lifespan(0x7FFFFFFF, 0xFFFFFFFFU).unwrap()
  assert_eq(infinite.lifespan_seconds(), 0x7FFFFFFF)
  assert_eq(infinite.lifespan_fraction(), 0xFFFFFFFFU)
  assert_eq(
    infinite.lifespan_parameter().value(),
    b"\xFF\xFF\xFF\x7F\xFF\xFF\xFF\xFF",
  )

  // The raw setter still represents the zero duration, but the default is the
  // DDS infinite sentinel.
  let zero = qos.with_lifespan(0, 0U).unwrap()
  assert_eq(zero.lifespan_seconds(), 0)
  assert_eq(zero.lifespan_fraction(), 0U)
  assert_eq(
    zero.lifespan_parameter().value(),
    b"\x00\x00\x00\x00\x00\x00\x00\x00",
  )

  assert_true(qos.with_lifespan(-1, 0U) is Err(_))
  assert_true(qos.with_lifespan(0, 1_000_000_000U) is Err(_))
}
