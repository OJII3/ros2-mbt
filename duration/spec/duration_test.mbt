///|
test "duration match maps exact and remote states" {
  let unspecified = @spec.DurationMatch::Unspecified
  let finite = @spec.DurationMatch::Finite(1UL, 2UL)
  let infinite = @spec.DurationMatch::Infinite
  let ambiguous = @spec.DurationMatch::AmbiguousInfinite
  assert_eq(@spec.DurationMatch::from_state(Unspecified, 0UL, 0UL), unspecified)
  assert_eq(@spec.DurationMatch::from_state(Finite, 1UL, 2UL), finite)
  assert_eq(@spec.DurationMatch::from_state(Infinite, 1UL, 2UL), infinite)
  assert_eq(
    @spec.DurationMatch::from_remote_state(Unspecified, 0UL, 0UL),
    unspecified,
  )
  assert_eq(@spec.DurationMatch::from_remote_state(Finite, 1UL, 2UL), finite)
  assert_eq(
    @spec.DurationMatch::from_remote_state(Infinite, 1UL, 2UL),
    ambiguous,
  )
}

///|
test "duration match matches exact local states like the three-state rule" {
  let unspecified = @spec.DurationMatch::Unspecified
  let infinite = @spec.DurationMatch::Infinite
  let finite = @spec.DurationMatch::Finite(1UL, 0UL)
  let later = @spec.DurationMatch::Finite(2UL, 0UL)
  assert_true(unspecified.matches_offered(unspecified))
  assert_false(unspecified.matches_offered(finite))
  assert_false(unspecified.matches_offered(infinite))
  assert_true(finite.matches_offered(unspecified))
  assert_true(infinite.matches_offered(unspecified))
  assert_true(finite.matches_offered(later))
  assert_false(later.matches_offered(finite))
  assert_true(finite.matches_offered(infinite))
  assert_false(infinite.matches_offered(finite))
  assert_true(infinite.matches_offered(infinite))
  assert_true(
    @spec.DurationMatch::Finite(1UL, 500UL).matches_offered(Finite(1UL, 500UL)),
  )
  assert_true(
    @spec.DurationMatch::Finite(1UL, 500UL).matches_offered(Finite(1UL, 600UL)),
  )
  assert_false(
    @spec.DurationMatch::Finite(1UL, 600UL).matches_offered(Finite(1UL, 500UL)),
  )
}

///|
test "duration match resolves ambiguous remote infinite states existentially" {
  let unspecified = @spec.DurationMatch::Unspecified
  let infinite = @spec.DurationMatch::Infinite
  let ambiguous = @spec.DurationMatch::AmbiguousInfinite
  let finite = @spec.DurationMatch::Finite(1UL, 0UL)
  // Local unspecified offered against a remote infinite requested wire value.
  assert_true(unspecified.matches_offered(ambiguous))
  // Local finite offered against a remote infinite requested wire value.
  assert_true(finite.matches_offered(ambiguous))
  // Local unspecified offered against a remote finite requested value.
  assert_false(unspecified.matches_offered(finite))
  // Remote ambiguous infinite offered against local requests.
  assert_true(ambiguous.matches_offered(infinite))
  assert_true(ambiguous.matches_offered(unspecified))
  assert_true(ambiguous.matches_offered(ambiguous))
  assert_false(ambiguous.matches_offered(finite))
  // Local explicit infinite offered against remote ambiguous request.
  assert_true(infinite.matches_offered(ambiguous))
}
