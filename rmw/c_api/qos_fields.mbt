///|
/// A QoS profile flattened into the numeric fields exchanged with the C shim.
///
/// Enum fields use the `rmw_qos_*_policy_t` numbering after resolving
/// implementation defaults:
/// - `reliability`: 1 = reliable, 2 = best effort
/// - `durability`: 1 = transient local, 2 = volatile
/// - `history`: 1 = keep last, 2 = keep all
/// - `liveliness`: 1 = automatic, 2 = manual by node, 3 = manual by topic
///
/// `depth` is the KEEP_LAST history depth. Durations are split into seconds
/// and nanoseconds in the `rmw_time_t` representation, including the
/// unspecified and infinite sentinels. `avoid` mirrors
/// `rmw_qos_profile_t.avoid_ros_namespace_conventions`.
#derive(Eq, Debug)
pub(all) struct QosFields {
  reliability : Int32
  durability : Int32
  history : Int32
  depth : Int32
  deadline_sec : UInt64
  deadline_nsec : UInt64
  lifespan_sec : UInt64
  lifespan_nsec : UInt64
  liveliness : Int32
  lease_sec : UInt64
  lease_nsec : UInt64
  avoid : Bool
}

///|
/// Flatten a QoS profile into the canonical numeric fields.
pub fn QosFields::from_qos(qos : @rmw.Qos) -> QosFields {
  let reliability : Int32 = match qos.reliability() {
    Reliable => 1
    BestEffort => 2
  }
  let durability : Int32 = match qos.durability() {
    TransientLocal => 1
    Volatile => 2
  }
  let history : Int32 = match qos.history() {
    KeepLast => 1
    KeepAll => 2
  }
  let liveliness : Int32 = match qos.liveliness() {
    Automatic => 1
    ManualByNode => 2
    ManualByTopic => 3
  }
  let deadline = qos.deadline()
  let lifespan = qos.lifespan()
  let lease = qos.liveliness_lease_duration()
  {
    reliability,
    durability,
    history,
    depth: qos.depth(),
    deadline_sec: deadline.sec(),
    deadline_nsec: deadline.nsec(),
    lifespan_sec: lifespan.sec(),
    lifespan_nsec: lifespan.nsec(),
    liveliness,
    lease_sec: lease.sec(),
    lease_nsec: lease.nsec(),
    avoid: qos.avoid_ros_namespace_conventions(),
  }
}

///|
/// Build a QoS profile from the canonical numeric fields.
///
/// Returns `InvalidArgument` for an unknown enum value and propagates
/// `Qos::validate` failures such as a non-positive KEEP_LAST depth or an
/// invalid duration. Data representation is fixed to XCDR1 because the
/// `rmw_qos_profile_t` ABI carries no data representation field.
pub fn QosFields::to_qos(
  self : QosFields,
) -> Result[@rmw.Qos, @errors.RosError] {
  let reliability : @rmw.Reliability = match self.reliability {
    1 => Reliable
    2 => BestEffort
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "the QoS reliability policy is not supported",
        ),
      )
  }
  let durability : @rmw.Durability = match self.durability {
    1 => TransientLocal
    2 => Volatile
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "the QoS durability policy is not supported",
        ),
      )
  }
  let history : @rmw.History = match self.history {
    1 => KeepLast
    2 => KeepAll
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "the QoS history policy is not supported",
        ),
      )
  }
  let liveliness : @rmw.Liveliness = match self.liveliness {
    1 => Automatic
    2 => ManualByNode
    3 => ManualByTopic
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "the QoS liveliness policy is not supported",
        ),
      )
  }
  let qos = @rmw.Qos::new(reliability, durability, history, self.depth)
    .with_deadline(@rmw.Duration::new(self.deadline_sec, self.deadline_nsec))
    .with_lifespan(@rmw.Duration::new(self.lifespan_sec, self.lifespan_nsec))
    .with_liveliness(liveliness)
    .with_liveliness_lease_duration(
      @rmw.Duration::new(self.lease_sec, self.lease_nsec),
    )
    .with_data_representation([@rmw.DATA_REPRESENTATION_XCDR1])
    .with_avoid_ros_namespace_conventions(self.avoid)
  match qos.validate() {
    Ok(_) => Ok(qos)
    Err(error) => Err(error)
  }
}

///|
test "qos fields round trip" {
  let qos = @rmw.Qos::new(Reliable, TransientLocal, KeepAll, 7)
    .with_deadline(@rmw.Duration::new(3UL, 4UL))
    .with_lifespan(@rmw.Duration::new(5UL, 6UL))
    .with_liveliness(ManualByTopic)
    .with_liveliness_lease_duration(@rmw.Duration::new(7UL, 8UL))
    .with_avoid_ros_namespace_conventions(true)
  let fields = QosFields::from_qos(qos)
  assert_eq(fields, {
    reliability: 1,
    durability: 1,
    history: 2,
    depth: 7,
    deadline_sec: 3UL,
    deadline_nsec: 4UL,
    lifespan_sec: 5UL,
    lifespan_nsec: 6UL,
    liveliness: 3,
    lease_sec: 7UL,
    lease_nsec: 8UL,
    avoid: true,
  })
  assert_eq(fields.to_qos(), Ok(qos))
}

///|
test "qos fields reject unknown policies" {
  let base = QosFields::from_qos(@rmw.Qos::default())
  assert_true({ ..base, reliability: 0, }.to_qos() is Err(_))
  assert_true({ ..base, durability: 0, }.to_qos() is Err(_))
  assert_true({ ..base, history: 0, }.to_qos() is Err(_))
  assert_true({ ..base, liveliness: 0, }.to_qos() is Err(_))
  assert_true({ ..base, depth: 0, }.to_qos() is Err(_))
  assert_true({ ..base, deadline_nsec: 1_000_000_000UL, }.to_qos() is Err(_))
}
