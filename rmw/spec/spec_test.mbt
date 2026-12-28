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
  assert_true(compatible(0UL, 0UL, 0UL, 0UL))
  assert_false(compatible(0UL, 0UL, 1UL, 0UL))
  assert_false(compatible(0UL, 0UL, 9223372036UL, 854775807UL))
  assert_true(compatible(1UL, 0UL, 0UL, 0UL))
  assert_true(compatible(9223372036UL, 854775807UL, 0UL, 0UL))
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

///|
test "rmw data representation support follows the CDR codec" {
  assert_true(@spec.data_representation_is_supported(0))
  assert_false(@spec.data_representation_is_supported(2))
  assert_false(@spec.data_representation_is_supported(99))
  assert_true(@spec.contains_supported_data_representation([0]))
  assert_true(@spec.contains_supported_data_representation([2, 0]))
  assert_false(@spec.contains_supported_data_representation([2]))
  assert_false(@spec.contains_supported_data_representation([]))
}

///|
fn spec_qos_fields(
  reliability~ : UInt32 = 2,
  durability~ : UInt32 = 0,
  history~ : UInt32 = 0,
  depth~ : Int32 = 10,
  liveliness~ : UInt32 = 0,
  deadline~ : (Int64, Int64) = (0L, 0L),
  lifespan~ : (Int64, Int64) = (0L, 0L),
  liveliness_lease~ : (Int64, Int64) = (0L, 0L),
  data_representation~ : FixedArray[UInt16] = [0],
) -> @spec.QosFields {
  @spec.QosFields::new(
    reliability~,
    durability~,
    history~,
    depth~,
    liveliness~,
    deadline~,
    lifespan~,
    liveliness_lease~,
    data_representation~,
  )
}

///|
test "shared QoS rule accepts valid profiles and rejects malformed fields" {
  assert_true(@spec.validate_qos(spec_qos_fields()) is Ok(_))
  assert_true(@spec.validate_qos(spec_qos_fields(history=1, depth=0)) is Ok(_))
  assert_true(
    @spec.validate_qos(
      spec_qos_fields(
        deadline=(9223372036L, 854775807L),
        lifespan=(0L, 0L),
        liveliness_lease=(1L, 999_999_999L),
      ),
    )
    is Ok(_),
  )
  let invalid_cases : Array[(@spec.QosFields, @errors.ErrorKind)] = [
    (spec_qos_fields(reliability=99), InvalidArgument),
    (spec_qos_fields(durability=99), InvalidArgument),
    (spec_qos_fields(durability=2), Unsupported),
    (spec_qos_fields(durability=3), Unsupported),
    (spec_qos_fields(history=99), InvalidArgument),
    (spec_qos_fields(depth=-1), InvalidArgument),
    (spec_qos_fields(history=0, depth=0), InvalidArgument),
    (spec_qos_fields(liveliness=3), InvalidArgument),
    (spec_qos_fields(deadline=(-1L, 0L)), InvalidArgument),
    (spec_qos_fields(deadline=(0L, 1_000_000_000L)), InvalidArgument),
    (spec_qos_fields(lifespan=(9223372036L, 854775808L)), InvalidArgument),
    (spec_qos_fields(liveliness_lease=(0L, -1L)), InvalidArgument),
    (spec_qos_fields(data_representation=[]), InvalidArgument),
    (spec_qos_fields(data_representation=[99]), InvalidArgument),
    (spec_qos_fields(data_representation=[2]), Unsupported),
    (spec_qos_fields(data_representation=[0, 2]), Unsupported),
  ]
  for index, invalid_case in invalid_cases {
    let (fields, expected) = invalid_case
    match @spec.validate_qos(fields) {
      Err(error) => assert_eq(error.kind(), expected)
      Ok(_) => fail("invalid QoS case " + index.to_string() + " must fail")
    }
  }
}
