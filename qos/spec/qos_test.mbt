///|
test "qos spec ordered compatibility follows the DDS total orders" {
  assert_true(@spec.reliability_compatible(Reliable, Reliable))
  assert_true(@spec.reliability_compatible(Reliable, BestEffort))
  assert_false(@spec.reliability_compatible(BestEffort, Reliable))
  assert_true(@spec.reliability_compatible(BestEffort, BestEffort))

  assert_true(@spec.durability_compatible(Persistent, Volatile))
  assert_true(@spec.durability_compatible(TransientLocal, Volatile))
  assert_true(@spec.durability_compatible(Transient, TransientLocal))
  assert_true(@spec.durability_compatible(Persistent, Transient))
  assert_false(@spec.durability_compatible(Volatile, TransientLocal))
  assert_false(@spec.durability_compatible(TransientLocal, Transient))
  assert_true(@spec.durability_compatible(Persistent, Persistent))

  assert_true(@spec.liveliness_compatible(ManualByTopic, ManualByParticipant))
  assert_true(@spec.liveliness_compatible(ManualByParticipant, Automatic))
  assert_true(@spec.liveliness_compatible(ManualByTopic, Automatic))
  assert_false(@spec.liveliness_compatible(Automatic, ManualByParticipant))
  assert_false(@spec.liveliness_compatible(Automatic, ManualByTopic))
  assert_false(@spec.liveliness_compatible(ManualByParticipant, ManualByTopic))
  assert_true(@spec.liveliness_compatible(Automatic, Automatic))
}

///|
test "qos spec data representation validation and intersection" {
  let empty : FixedArray[UInt16] = []
  assert_false(@spec.data_representation_is_valid(empty))
  assert_true(@spec.data_representation_is_valid([0]))
  assert_true(@spec.data_representation_is_valid([2]))
  assert_true(@spec.data_representation_is_valid([0, 2]))
  assert_false(@spec.data_representation_is_valid([1]))
  assert_false(@spec.data_representation_is_valid([0, 3]))

  assert_true(@spec.contains_representation([0, 2], 2))
  assert_false(@spec.contains_representation([0, 2], 1))
  assert_false(@spec.contains_representation(empty, 0))

  assert_true(@spec.representation_intersects([0], [0]))
  assert_false(@spec.representation_intersects([0], [2]))
  assert_true(@spec.representation_intersects([0, 2], [2]))
  assert_false(@spec.representation_intersects([0], empty))
  assert_false(@spec.representation_intersects(empty, [0]))
}

///|
test "qos spec profile composes policies and duration matches" {
  let profile = fn(
    reliability : @spec.QosReliability,
    durability : @spec.QosDurability,
    liveliness : @spec.QosLiveliness,
    representations : FixedArray[UInt16],
    deadline : @duration_spec.DurationMatch,
    lease : @duration_spec.DurationMatch,
  ) {
    @spec.QosMatchProfile::new(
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
  // An unspecified offered deadline does not satisfy a finite request.
  assert_false(
    base.compatible_with(
      profile(Reliable, Volatile, Automatic, [0], Finite(1UL, 0UL), Unspecified),
    ),
  )
  // A remote ambiguous infinite request accepts an unspecified local offer.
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
  // A remote ambiguous infinite offer does not satisfy a finite local request.
  assert_false(
    profile(Reliable, Volatile, Automatic, [0], AmbiguousInfinite, Unspecified).compatible_with(
      profile(Reliable, Volatile, Automatic, [0], Finite(1UL, 0UL), Unspecified),
    ),
  )
  // Liveliness ordering is enforced.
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
  // Disjoint data representations are incompatible.
  assert_false(
    profile(Reliable, Volatile, Automatic, [2], Unspecified, Unspecified).compatible_with(
      requested,
    ),
  )
}
