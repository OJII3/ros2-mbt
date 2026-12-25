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
/// Return whether an offered deadline or liveliness lease duration satisfies a
/// requested one.
///
/// This is the three-state rule of `rmw_dds_common`: an offered unspecified
/// duration only satisfies an unspecified request, a requested unspecified
/// duration accepts any valid offered duration, and otherwise the offered
/// duration must not be longer than the requested duration. The explicit
/// infinite sentinel is ordered after every finite duration and is distinct
/// from the unspecified duration `(0, 0)`.
pub fn duration_satisfies_offered(
  offered_sec : UInt64,
  offered_nsec : UInt64,
  requested_sec : UInt64,
  requested_nsec : UInt64,
) -> Bool where {
  proof_require: duration_valid_model(offered_sec, offered_nsec),
  proof_require: duration_valid_model(requested_sec, requested_nsec),
  proof_ensure: result => {
    result ==
    duration_satisfies_offered_model(
      offered_sec, offered_nsec, requested_sec, requested_nsec,
    )
  },
} {
  if offered_sec == 0UL && offered_nsec == 0UL {
    requested_sec == 0UL && requested_nsec == 0UL
  } else if requested_sec == 0UL && requested_nsec == 0UL {
    true
  } else {
    offered_sec < requested_sec ||
    (offered_sec == requested_sec && offered_nsec <= requested_nsec)
  }
}
