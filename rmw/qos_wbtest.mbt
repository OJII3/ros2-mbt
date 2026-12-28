///|
test "QoS presets mirror ROS 2 profiles" {
  let default = Qos::default()
  assert_eq(default.reliability(), Reliable)
  assert_eq(default.durability(), Volatile)
  assert_eq(default.history(), KeepLast)
  assert_eq(default.depth(), 10)
  assert_eq(default.liveliness(), Automatic)
  assert_true(default.deadline().is_unspecified())
  assert_true(default.liveliness_lease_duration().is_unspecified())
  assert_eq(default.data_representation(), [DATA_REPRESENTATION_XCDR1])
  assert_true(default.validate() is Ok(_))

  let system_default = Qos::system_default()
  assert_eq(system_default.reliability(), default.reliability())
  assert_eq(system_default.durability(), default.durability())
  assert_eq(system_default.history(), default.history())
  assert_eq(system_default.depth(), default.depth())

  let sensor = Qos::sensor_data()
  assert_eq(sensor.reliability(), BestEffort)
  assert_eq(sensor.durability(), Volatile)
  assert_eq(sensor.history(), KeepLast)
  assert_eq(sensor.depth(), 5)

  let transient = Qos::transient_local()
  assert_eq(transient.reliability(), Reliable)
  assert_eq(transient.durability(), TransientLocal)
}

///|
test "QoS validation rejects invalid depth and durations" {
  let zero_depth = Qos::new(Reliable, Volatile, KeepLast, 0)
  assert_true(zero_depth.validate() is Err(_))
  let keep_all = Qos::new(Reliable, Volatile, KeepAll, 0)
  assert_true(keep_all.validate() is Ok(_))
  let negative_depth = Qos::new(Reliable, Volatile, KeepAll, -1)
  assert_true(negative_depth.validate() is Err(_))
  let invalid_nsec = Duration::new(1UL, 1_000_000_000UL)
  assert_true(Qos::default().with_deadline(invalid_nsec).validate() is Err(_))
  assert_true(Qos::default().with_lifespan(invalid_nsec).validate() is Err(_))
  assert_true(
    Qos::default().with_liveliness_lease_duration(invalid_nsec).validate()
    is Err(_),
  )
  let empty_representation = Qos::default().with_data_representation([])
  assert_true(empty_representation.validate() is Err(_))
  let unknown_representation = Qos::default().with_data_representation([9])
  match unknown_representation.validate() {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("an unknown data representation must be invalid")
  }
  let xcdr2 = Qos::default().with_data_representation([
    DATA_REPRESENTATION_XCDR2,
  ])
  match xcdr2.validate() {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) => fail("XCDR2 is not implemented by the CDR codec")
  }
  let mixed_representation = Qos::default().with_data_representation([
    DATA_REPRESENTATION_XCDR1,
    DATA_REPRESENTATION_XCDR2,
  ])
  match mixed_representation.validate() {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) => fail("a set advertising XCDR2 must be rejected")
  }
}

///|
test "QoS compatibility mirrors offered vs requested rules" {
  let reliable = Qos::reliable()
  let best_effort = Qos::best_effort()
  assert_true(reliable.compatible_with(reliable))
  assert_true(reliable.compatible_with(best_effort))
  assert_false(best_effort.compatible_with(reliable))

  let transient = Qos::transient_local()
  let volatile_qos = Qos::reliable()
  assert_true(transient.compatible_with(transient))
  assert_true(transient.compatible_with(volatile_qos))
  assert_false(volatile_qos.compatible_with(transient))

  let offered_deadline = Qos::reliable().with_deadline(
    Duration::from_seconds(1),
  )
  let requested_deadline = Qos::reliable().with_deadline(
    Duration::from_seconds(2),
  )
  let looser_offered = Qos::reliable().with_deadline(Duration::from_seconds(3))
  let infinite_deadline = Qos::reliable().with_deadline(Duration::infinite())
  assert_true(offered_deadline.compatible_with(requested_deadline))
  assert_true(offered_deadline.compatible_with(looser_offered))
  assert_false(looser_offered.compatible_with(requested_deadline))
  assert_false(reliable.compatible_with(requested_deadline))
  assert_false(reliable.compatible_with(infinite_deadline))
  assert_true(offered_deadline.compatible_with(reliable))
  assert_true(infinite_deadline.compatible_with(reliable))
  assert_true(offered_deadline.compatible_with(infinite_deadline))
  assert_false(infinite_deadline.compatible_with(offered_deadline))
  assert_true(infinite_deadline.compatible_with(infinite_deadline))

  let automatic = Qos::reliable().with_liveliness(Automatic)
  let by_node = Qos::reliable().with_liveliness(ManualByNode)
  let by_topic = Qos::reliable().with_liveliness(ManualByTopic)
  assert_true(by_topic.compatible_with(by_node))
  assert_false(by_node.compatible_with(by_topic))
  assert_true(by_node.compatible_with(automatic))
  assert_false(automatic.compatible_with(by_node))
  assert_false(automatic.compatible_with(by_topic))
  assert_true(by_topic.compatible_with(automatic))

  let short_lease = Qos::reliable().with_liveliness_lease_duration(
    Duration::from_seconds(1),
  )
  let long_lease = Qos::reliable().with_liveliness_lease_duration(
    Duration::from_seconds(2),
  )
  let infinite_lease = Qos::reliable().with_liveliness_lease_duration(
    Duration::infinite(),
  )
  assert_true(short_lease.compatible_with(long_lease))
  assert_false(long_lease.compatible_with(short_lease))
  assert_true(short_lease.compatible_with(reliable))
  assert_false(reliable.compatible_with(long_lease))
  assert_false(reliable.compatible_with(infinite_lease))
  assert_true(infinite_lease.compatible_with(reliable))
  assert_true(short_lease.compatible_with(infinite_lease))
  assert_false(infinite_lease.compatible_with(short_lease))
  assert_true(infinite_lease.compatible_with(infinite_lease))
}

///|
test "QoS builders change one field without resetting others" {
  let base = Qos::default()
    .with_deadline(Duration::from_seconds(1))
    .with_lifespan(Duration::from_seconds(2))
    .with_liveliness(ManualByNode)
    .with_liveliness_lease_duration(Duration::from_seconds(3))
    .with_data_representation([DATA_REPRESENTATION_XCDR2])
    .with_avoid_ros_namespace_conventions(true)

  let best_effort = base.with_reliability(BestEffort)
  assert_eq(best_effort.reliability(), BestEffort)
  assert_eq(best_effort.durability(), base.durability())
  assert_eq(best_effort.history(), base.history())
  assert_eq(best_effort.depth(), base.depth())
  assert_eq(best_effort.deadline(), base.deadline())
  assert_eq(best_effort.lifespan(), base.lifespan())
  assert_eq(best_effort.liveliness(), base.liveliness())
  assert_eq(
    best_effort.liveliness_lease_duration(),
    base.liveliness_lease_duration(),
  )
  assert_eq(best_effort.data_representation(), base.data_representation())
  assert_eq(
    best_effort.avoid_ros_namespace_conventions(),
    base.avoid_ros_namespace_conventions(),
  )

  let transient = base.with_durability(TransientLocal)
  assert_eq(transient.durability(), TransientLocal)
  assert_eq(transient.reliability(), base.reliability())
  assert_eq(transient.liveliness(), base.liveliness())

  let keep_all = base.with_history(KeepAll)
  assert_eq(keep_all.history(), KeepAll)
  assert_eq(keep_all.reliability(), base.reliability())
  assert_eq(keep_all.durability(), base.durability())

  let depth = base.with_depth(3)
  assert_eq(depth.depth(), 3)
  assert_eq(depth.history(), base.history())
  assert_eq(depth.reliability(), base.reliability())
  assert_eq(depth.data_representation(), base.data_representation())
}

///|
test "QoS compatibility rejects unsupported data representations" {
  let xcdr1 = Qos::reliable()
  let xcdr2 = Qos::reliable().with_data_representation([
    DATA_REPRESENTATION_XCDR2,
  ])
  let both = Qos::reliable().with_data_representation([
    DATA_REPRESENTATION_XCDR1,
    DATA_REPRESENTATION_XCDR2,
  ])
  assert_true(xcdr1.compatible_with(xcdr1))
  assert_false(xcdr1.compatible_with(xcdr2))
  assert_false(xcdr2.compatible_with(xcdr1))
  assert_false(both.compatible_with(xcdr1))
  assert_false(xcdr1.compatible_with(both))
}

///|
test "Duration validation covers infinite and nanosecond boundaries" {
  assert_true(Duration::infinite().is_valid())
  assert_true(
    Duration::new(DURATION_INFINITE_SECONDS, DURATION_INFINITE_NANOSECONDS).is_valid(),
  )
  assert_false(
    Duration::new(
      DURATION_INFINITE_SECONDS,
      DURATION_INFINITE_NANOSECONDS + 1UL,
    ).is_valid(),
  )
  assert_false(Duration::new(0UL, 1_000_000_000UL).is_valid())
  assert_true(Duration::new(0x7FFFFFFFUL, 0UL).is_valid())
  assert_true(Duration::new(1UL, 999_999_999UL).is_valid())
}

///|
test "QoS compatibility rejects malformed durations" {
  let good = Qos::reliable().with_deadline(Duration::from_seconds(1))
  let invalid = Duration::new(1UL, 1_000_000_000UL)
  let malformed_offered = Qos::reliable().with_deadline(invalid)
  let malformed_requested = Qos::reliable().with_deadline(invalid)
  assert_false(good.compatible_with(malformed_requested))
  assert_false(malformed_offered.compatible_with(good))
  assert_false(malformed_offered.compatible_with(malformed_requested))
  let malformed_lease = Qos::reliable().with_liveliness_lease_duration(invalid)
  assert_false(malformed_lease.compatible_with(Qos::reliable()))
  assert_false(Qos::reliable().compatible_with(malformed_lease))
}

///|
test "QoS compatibility rejects malformed and unknown profiles" {
  let good = Qos::reliable()
  let invalid_nsec = Duration::new(1UL, 1_000_000_000UL)
  let empty_representation = Qos::reliable().with_data_representation([])
  let unknown_representation = Qos::reliable().with_data_representation([9])
  let malformed_lifespan = Qos::reliable().with_lifespan(invalid_nsec)
  let malformed_lease = Qos::reliable().with_liveliness_lease_duration(
    invalid_nsec,
  )
  let zero_depth = Qos::new(Reliable, Volatile, KeepLast, 0)
  let negative_depth = Qos::new(Reliable, Volatile, KeepAll, -1)

  assert_false(good.compatible_with(empty_representation))
  assert_false(empty_representation.compatible_with(good))
  assert_false(good.compatible_with(unknown_representation))
  assert_false(unknown_representation.compatible_with(good))
  assert_false(good.compatible_with(malformed_lifespan))
  assert_false(malformed_lifespan.compatible_with(good))
  assert_false(good.compatible_with(malformed_lease))
  assert_false(malformed_lease.compatible_with(good))
  assert_false(good.compatible_with(zero_depth))
  assert_false(zero_depth.compatible_with(good))
  assert_false(good.compatible_with(negative_depth))
  assert_false(negative_depth.compatible_with(good))
  assert_false(empty_representation.compatible_with(empty_representation))
  assert_false(unknown_representation.compatible_with(unknown_representation))
}

///|
test "QoS compatibility ignores finite lifespan differences" {
  let short = Qos::reliable().with_lifespan(Duration::from_seconds(1))
  let long = Qos::reliable().with_lifespan(Duration::from_seconds(5))
  assert_true(short.compatible_with(long))
  assert_true(long.compatible_with(short))
  assert_true(short.compatible_with(Qos::reliable()))
  assert_true(Qos::reliable().compatible_with(long))
}
