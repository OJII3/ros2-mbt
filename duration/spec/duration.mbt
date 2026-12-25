///|
/// The three states of a QoS duration.
///
/// `Unspecified` mirrors `RMW_DURATION_UNSPECIFIED`, `Infinite` mirrors an
/// explicit infinite duration, and `Finite` covers every other valid value.
/// The distinction is part of the `rmw_dds_common` offered/requested rule and
/// must be preserved until the compatibility decision is made.
#derive(Eq, Debug)
pub(all) enum DurationState {
  Unspecified
  Finite
  Infinite
}

///|
/// Return whether an offered duration satisfies a requested duration.
///
/// The rule has three states:
///
/// - An offered unspecified duration only satisfies an unspecified request.
/// - A requested unspecified duration accepts any offered duration.
/// - An explicit infinite duration is ordered after every finite duration.
/// - Two finite durations compare lexicographically by seconds and fraction.
///
/// `offered_fraction` and `requested_fraction` use the same subsecond unit
/// (for example DDS 2^-32 second fractions or a scaled nanosecond count); only
/// their relative order matters.
pub fn duration_satisfies_offered(
  offered_state : DurationState,
  offered_seconds : UInt64,
  offered_fraction : UInt64,
  requested_state : DurationState,
  requested_seconds : UInt64,
  requested_fraction : UInt64,
) -> Bool {
  duration_satisfies_offered_encoded(
    offered_state is Unspecified,
    offered_state is Infinite,
    offered_seconds,
    offered_fraction,
    requested_state is Unspecified,
    requested_state is Infinite,
    requested_seconds,
    requested_fraction,
  )
}

///|
/// Prove the encoded form of `duration_satisfies_offered` against the shared
/// model. The public wrapper derives the two booleans from `DurationState`.
fn duration_satisfies_offered_encoded(
  offered_unspecified : Bool,
  offered_infinite : Bool,
  offered_seconds : UInt64,
  offered_fraction : UInt64,
  requested_unspecified : Bool,
  requested_infinite : Bool,
  requested_seconds : UInt64,
  requested_fraction : UInt64,
) -> Bool where {
  proof_require: !(offered_unspecified && offered_infinite),
  proof_require: !(requested_unspecified && requested_infinite),
  proof_ensure: result => {
    result ==
    duration_satisfies_offered_model(
      offered_unspecified, offered_infinite, offered_seconds, offered_fraction, requested_unspecified,
      requested_infinite, requested_seconds, requested_fraction,
    )
  },
} {
  if offered_unspecified {
    requested_unspecified
  } else if requested_unspecified {
    true
  } else if offered_infinite {
    requested_infinite
  } else if requested_infinite {
    true
  } else {
    offered_seconds < requested_seconds ||
    (
      offered_seconds == requested_seconds &&
      offered_fraction <= requested_fraction
    )
  }
}
