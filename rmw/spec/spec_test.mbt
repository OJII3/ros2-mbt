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
test "rmw duration match applies the three-state rule" {
  let compatible = fn(
    offered_sec : UInt64,
    offered_nsec : UInt64,
    requested_sec : UInt64,
    requested_nsec : UInt64,
  ) -> Bool {
    @spec.duration_match(offered_sec, offered_nsec).matches_offered(
      @spec.duration_match(requested_sec, requested_nsec),
    )
  }
  // Unspecified offered only satisfies unspecified requested.
  assert_true(compatible(0UL, 0UL, 0UL, 0UL))
  assert_false(compatible(0UL, 0UL, 1UL, 0UL))
  assert_false(compatible(0UL, 0UL, 9223372036UL, 854775807UL))
  // Unspecified requested accepts every valid offered duration.
  assert_true(compatible(1UL, 0UL, 0UL, 0UL))
  assert_true(compatible(9223372036UL, 854775807UL, 0UL, 0UL))
  // Both specified: the offered duration must not be longer.
  assert_true(compatible(1UL, 0UL, 1UL, 0UL))
  assert_true(compatible(1UL, 0UL, 2UL, 0UL))
  assert_false(compatible(2UL, 0UL, 1UL, 0UL))
  assert_true(compatible(1UL, 0UL, 9223372036UL, 854775807UL))
  assert_false(compatible(9223372036UL, 854775807UL, 1UL, 0UL))
  assert_true(compatible(9223372036UL, 854775807UL, 9223372036UL, 854775807UL))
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
test "rmw data representation validation delegates to qos/spec" {
  let empty : FixedArray[UInt16] = []
  assert_false(@spec.data_representation_is_valid(empty))
  assert_true(@spec.data_representation_is_valid([0]))
  assert_true(@spec.data_representation_is_valid([2]))
  assert_true(@spec.data_representation_is_valid([0, 2]))
  assert_false(@spec.data_representation_is_valid([1]))
  assert_false(@spec.data_representation_is_valid([0, 3]))
}

///|
test "rmw duration match distinguishes unspecified and infinite sentinels" {
  assert_eq(@spec.duration_match(0UL, 0UL), Unspecified)
  assert_eq(@spec.duration_match(1UL, 0UL), Finite(1UL, 0UL))
  assert_eq(@spec.duration_match(9223372036UL, 854775807UL), Infinite)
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
