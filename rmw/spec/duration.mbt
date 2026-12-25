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
/// Return whether an offered deadline or liveliness lease duration satisfies a
/// requested one.
///
/// The three-state rule (`Unspecified`, `Finite`, `Infinite`) is implemented
/// once in `duration/spec` and shared with the SEDP matcher. An offered
/// unspecified duration only satisfies an unspecified request, a requested
/// unspecified duration accepts any valid offered duration, and the explicit
/// infinite sentinel is ordered after every finite duration.
pub fn duration_satisfies_offered(
  offered_sec : UInt64,
  offered_nsec : UInt64,
  requested_sec : UInt64,
  requested_nsec : UInt64,
) -> Bool {
  @duration_spec.duration_satisfies_offered(
    duration_state_of(offered_sec, offered_nsec),
    offered_sec,
    duration_nsec_to_fraction(offered_nsec),
    duration_state_of(requested_sec, requested_nsec),
    requested_sec,
    duration_nsec_to_fraction(requested_nsec),
  )
}
