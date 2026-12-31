///|
test "duration match maps exact and remote states" {
  let unspecified = @duration.DurationMatch::Unspecified
  let finite = @duration.DurationMatch::Finite(1UL, 2UL)
  let infinite = @duration.DurationMatch::Infinite
  let ambiguous = @duration.DurationMatch::AmbiguousInfinite
  assert_eq(
    @duration.DurationMatch::from_state(Unspecified, 0UL, 0UL),
    unspecified,
  )
  assert_eq(@duration.DurationMatch::from_state(Finite, 1UL, 2UL), finite)
  assert_eq(@duration.DurationMatch::from_state(Infinite, 1UL, 2UL), infinite)
  assert_eq(
    @duration.DurationMatch::from_remote_state(Unspecified, 0UL, 0UL),
    unspecified,
  )
  assert_eq(
    @duration.DurationMatch::from_remote_state(Finite, 1UL, 2UL),
    finite,
  )
  assert_eq(
    @duration.DurationMatch::from_remote_state(Infinite, 1UL, 2UL),
    ambiguous,
  )
}

///|
test "duration match matches exact local states like the three-state rule" {
  let unspecified = @duration.DurationMatch::Unspecified
  let infinite = @duration.DurationMatch::Infinite
  let finite = @duration.DurationMatch::Finite(1UL, 0UL)
  let later = @duration.DurationMatch::Finite(2UL, 0UL)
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
    @duration.DurationMatch::Finite(1UL, 500UL).matches_offered(
      Finite(1UL, 500UL),
    ),
  )
  assert_true(
    @duration.DurationMatch::Finite(1UL, 500UL).matches_offered(
      Finite(1UL, 600UL),
    ),
  )
  assert_false(
    @duration.DurationMatch::Finite(1UL, 600UL).matches_offered(
      Finite(1UL, 500UL),
    ),
  )
}

///|
test "duration match resolves ambiguous remote infinite states existentially" {
  let unspecified = @duration.DurationMatch::Unspecified
  let infinite = @duration.DurationMatch::Infinite
  let ambiguous = @duration.DurationMatch::AmbiguousInfinite
  let finite = @duration.DurationMatch::Finite(1UL, 0UL)
  assert_true(unspecified.matches_offered(ambiguous))
  assert_true(finite.matches_offered(ambiguous))
  assert_false(unspecified.matches_offered(finite))
  assert_true(ambiguous.matches_offered(infinite))
  assert_true(ambiguous.matches_offered(unspecified))
  assert_true(ambiguous.matches_offered(ambiguous))
  assert_false(ambiguous.matches_offered(finite))
  assert_true(infinite.matches_offered(ambiguous))
}
