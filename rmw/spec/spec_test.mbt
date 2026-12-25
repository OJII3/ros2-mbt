///|
test "rmw duration validity boundaries" {
  assert_true(@spec.duration_is_valid(0UL, 0UL))
  assert_true(@spec.duration_is_valid(1UL, 999_999_999UL))
  assert_true(@spec.duration_is_valid(9223372036UL, 854775807UL))
  assert_true(@spec.duration_is_valid(9223372036UL, 0UL))
  assert_false(@spec.duration_is_valid(0UL, 1_000_000_000UL))
  assert_false(@spec.duration_is_valid(9223372036UL, 854775808UL))
  assert_false(@spec.duration_is_valid(9223372037UL, 0UL))
}

///|
test "rmw offered/requested duration compatibility is three-state" {
  let finite = @spec.duration_satisfies_offered
  // Unspecified offered only satisfies unspecified requested.
  assert_true(finite(0UL, 0UL, 0UL, 0UL))
  assert_false(finite(0UL, 0UL, 1UL, 0UL))
  assert_false(finite(0UL, 0UL, 9223372036UL, 854775807UL))
  // Unspecified requested accepts every valid offered duration.
  assert_true(finite(1UL, 0UL, 0UL, 0UL))
  assert_true(finite(9223372036UL, 854775807UL, 0UL, 0UL))
  // Both specified: the offered duration must not be longer.
  assert_true(finite(1UL, 0UL, 1UL, 0UL))
  assert_true(finite(1UL, 0UL, 2UL, 0UL))
  assert_false(finite(2UL, 0UL, 1UL, 0UL))
  assert_true(finite(1UL, 0UL, 9223372036UL, 854775807UL))
  assert_false(finite(9223372036UL, 854775807UL, 1UL, 0UL))
  assert_true(finite(9223372036UL, 854775807UL, 9223372036UL, 854775807UL))
}

///|
test "rmw QoS depth validates KEEP_LAST and non-negative depth" {
  assert_true(@spec.qos_depth_valid(false, 0))
  assert_true(@spec.qos_depth_valid(false, 10))
  assert_true(@spec.qos_depth_valid(true, 1))
  assert_false(@spec.qos_depth_valid(false, -1))
  assert_false(@spec.qos_depth_valid(true, 0))
  assert_false(@spec.qos_depth_valid(true, -1))
}

///|
test "rmw data representation set validation and intersection" {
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
test "rmw policy compatibility truth tables" {
  assert_true(@spec.reliability_compatible(true, true))
  assert_true(@spec.reliability_compatible(true, false))
  assert_false(@spec.reliability_compatible(false, true))
  assert_true(@spec.reliability_compatible(false, false))

  assert_true(@spec.durability_compatible(true, true))
  assert_true(@spec.durability_compatible(true, false))
  assert_false(@spec.durability_compatible(false, true))
  assert_true(@spec.durability_compatible(false, false))

  assert_false(@spec.liveliness_compatible(true, true))
  assert_true(@spec.liveliness_compatible(true, false))
  assert_true(@spec.liveliness_compatible(false, true))
  assert_true(@spec.liveliness_compatible(false, false))
}

///|
test "rmw graph endpoint shape and GID length" {
  assert_true(@spec.gid_is_valid(16))
  assert_false(@spec.gid_is_valid(0))
  assert_false(@spec.gid_is_valid(15))
  assert_false(@spec.gid_is_valid(17))

  assert_true(@spec.service_endpoint_shape_valid(1, 1))
  assert_true(@spec.service_endpoint_shape_valid(2, 2))
  assert_false(@spec.service_endpoint_shape_valid(0, 0))
  assert_false(@spec.service_endpoint_shape_valid(3, 3))
  assert_false(@spec.service_endpoint_shape_valid(2, 1))
  assert_false(@spec.service_endpoint_shape_valid(1, 2))
}
