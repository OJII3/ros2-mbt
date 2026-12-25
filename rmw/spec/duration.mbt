///|
/// Return whether an rmw duration is well-formed.
///
/// The nanoseconds component must be normalized below one second, and the
/// duration must not exceed the explicit infinite sentinel. The unspecified
/// duration `(0, 0)` is valid and remains distinct from the infinite sentinel.
pub fn duration_is_valid(
  sec : UInt64,
  nsec : UInt64,
) -> Bool where {
  proof_ensure: result => result == duration_valid_model(sec, nsec),
} {
  if nsec >= 1_000_000_000UL {
    false
  } else {
    sec < 9223372036UL || (sec == 9223372036UL && nsec <= 854775807UL)
  }
}

///|
/// Classify an RMW duration into the three states shared with the SEDP
/// matcher.
fn duration_state_of(
  sec : UInt64,
  nsec : UInt64,
) -> @duration_spec.DurationState {
  if sec == 0UL && nsec == 0UL {
    Unspecified
  } else if sec == 9223372036UL && nsec == 854775807UL {
    Infinite
  } else {
    Finite
  }
}

///|
/// Scale an RMW nanosecond component into 2^-32 second units so the shared
/// duration matcher can compare it with a DDS duration fraction. The mapping
/// is monotonic for every valid nanosecond component.
fn duration_nsec_to_fraction(nsec : UInt64) -> UInt64 {
  nsec * 4294967296UL / 1_000_000_000UL
}

///|
/// Return the exact local duration match for an RMW duration.
///
/// RMW represents unspecified and infinite durations as distinct sentinels, so
/// both map to their exact states rather than the ambiguous remote state.
pub fn duration_match(
  sec : UInt64,
  nsec : UInt64,
) -> @duration_spec.DurationMatch {
  @duration_spec.DurationMatch::from_state(
    duration_state_of(sec, nsec),
    sec,
    duration_nsec_to_fraction(nsec),
  )
}
