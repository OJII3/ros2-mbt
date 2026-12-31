///|
test "qos spec ordered compatibility follows the DDS total orders" {
  assert_true(@qos.reliability_compatible(Reliable, Reliable))
  assert_true(@qos.reliability_compatible(Reliable, BestEffort))
  assert_false(@qos.reliability_compatible(BestEffort, Reliable))
  assert_true(@qos.reliability_compatible(BestEffort, BestEffort))

  assert_true(@qos.durability_compatible(Persistent, Volatile))
  assert_true(@qos.durability_compatible(TransientLocal, Volatile))
  assert_true(@qos.durability_compatible(Transient, TransientLocal))
  assert_true(@qos.durability_compatible(Persistent, Transient))
  assert_false(@qos.durability_compatible(Volatile, TransientLocal))
  assert_false(@qos.durability_compatible(TransientLocal, Transient))
  assert_true(@qos.durability_compatible(Persistent, Persistent))

  assert_true(@qos.liveliness_compatible(ManualByTopic, ManualByParticipant))
  assert_true(@qos.liveliness_compatible(ManualByParticipant, Automatic))
  assert_true(@qos.liveliness_compatible(ManualByTopic, Automatic))
  assert_false(@qos.liveliness_compatible(Automatic, ManualByParticipant))
  assert_false(@qos.liveliness_compatible(Automatic, ManualByTopic))
  assert_false(@qos.liveliness_compatible(ManualByParticipant, ManualByTopic))
  assert_true(@qos.liveliness_compatible(Automatic, Automatic))
}

///|
test "qos spec data representation validation and intersection" {
  let empty : FixedArray[UInt16] = []
  assert_false(@qos.data_representation_is_valid(empty))
  assert_true(@qos.data_representation_is_valid([0]))
  assert_true(@qos.data_representation_is_valid([2]))
  assert_true(@qos.data_representation_is_valid([0, 2]))
  assert_false(@qos.data_representation_is_valid([1]))
  assert_false(@qos.data_representation_is_valid([0, 3]))

  assert_true(@qos.contains_representation([0, 2], 2))
  assert_false(@qos.contains_representation([0, 2], 1))
  assert_false(@qos.contains_representation(empty, 0))

  assert_true(@qos.representation_intersects([0], [0]))
  assert_false(@qos.representation_intersects([0], [2]))
  assert_true(@qos.representation_intersects([0, 2], [2]))
  assert_false(@qos.representation_intersects([0], empty))
  assert_false(@qos.representation_intersects(empty, [0]))
}

///|
test "qos spec profile composes policies and duration matches" {
  let profile = fn(
    reliability : @qos.QosReliability,
    durability : @qos.QosDurability,
    liveliness : @qos.QosLiveliness,
    representations : FixedArray[UInt16],
    deadline : @duration.DurationMatch,
    lease : @duration.DurationMatch,
  ) {
    @qos.QosMatchProfile::new(
      reliability, durability, liveliness, representations, deadline, lease,
    )
  }
  let base = profile(
    Reliable,
    Volatile,
    Automatic,
    [0],
    Unspecified,
    Unspecified,
  )
  let requested = profile(
    Reliable,
    Volatile,
    Automatic,
    [0],
    Unspecified,
    Unspecified,
  )
  assert_true(base.compatible_with(requested))
  assert_false(
    base.compatible_with(
      profile(Reliable, Volatile, Automatic, [0], Finite(1UL, 0UL), Unspecified),
    ),
  )
  assert_true(
    base.compatible_with(
      profile(
        Reliable,
        Volatile,
        Automatic,
        [0],
        AmbiguousInfinite,
        Unspecified,
      ),
    ),
  )
  assert_false(
    profile(Reliable, Volatile, Automatic, [0], AmbiguousInfinite, Unspecified).compatible_with(
      profile(Reliable, Volatile, Automatic, [0], Finite(1UL, 0UL), Unspecified),
    ),
  )
  assert_false(
    profile(Reliable, Volatile, Automatic, [0], Unspecified, Unspecified).compatible_with(
      profile(
        Reliable,
        Volatile,
        ManualByParticipant,
        [0],
        Unspecified,
        Unspecified,
      ),
    ),
  )
  assert_false(
    profile(Reliable, Volatile, Automatic, [2], Unspecified, Unspecified).compatible_with(
      requested,
    ),
  )
}
