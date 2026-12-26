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
/// A duration as seen by the QoS compatibility matcher.
///
/// `Unspecified`, `Finite`, and `Infinite` are exact states.
/// `AmbiguousInfinite` represents a remote DDS infinite wire value, which may
/// be either an unspecified duration or an explicit infinite duration. The
/// matcher treats a pair as compatible when some resolution of an ambiguous
/// state is compatible.
#derive(Eq, Debug)
pub(all) enum DurationMatch {
  Unspecified
  Finite(UInt64, UInt64)
  Infinite
  AmbiguousInfinite
}

///|
/// Return whether this is the exact unspecified state.
#proof_pure
fn DurationMatch::is_unspecified(self : DurationMatch) -> Bool {
  match self {
    Unspecified => true
    _ => false
  }
}

///|
/// Return whether this is the exact infinite state.
#proof_pure
fn DurationMatch::is_infinite(self : DurationMatch) -> Bool {
  match self {
    Infinite => true
    _ => false
  }
}

///|
/// Return whether this is the ambiguous remote infinite state.
#proof_pure
fn DurationMatch::is_ambiguous_infinite(self : DurationMatch) -> Bool {
  match self {
    AmbiguousInfinite => true
    _ => false
  }
}

///|
/// Return the finite seconds component, or zero for non-finite states.
#proof_pure
fn DurationMatch::seconds(self : DurationMatch) -> UInt64 {
  match self {
    Finite(seconds, _) => seconds
    _ => 0UL
  }
}

///|
/// Return the finite fraction component, or zero for non-finite states.
#proof_pure
fn DurationMatch::fraction(self : DurationMatch) -> UInt64 {
  match self {
    Finite(_, fraction) => fraction
    _ => 0UL
  }
}

///|
/// Build an exact duration match value from a state and its components.
pub fn DurationMatch::from_state(
  state : DurationState,
  seconds : UInt64,
  fraction : UInt64,
) -> DurationMatch {
  match state {
    Unspecified => Unspecified
    Finite => Finite(seconds, fraction)
    Infinite => Infinite
  }
}

///|
/// Build a duration match value for a remote wire value.
///
/// The DDS infinite sentinel is ambiguous on the wire because ROS 2 also
/// encodes an unspecified duration as that sentinel, so it maps to
/// `AmbiguousInfinite`.
pub fn DurationMatch::from_remote_state(
  state : DurationState,
  seconds : UInt64,
  fraction : UInt64,
) -> DurationMatch {
  match state {
    Unspecified => Unspecified
    Finite => Finite(seconds, fraction)
    Infinite => AmbiguousInfinite
  }
}

///|
/// Return whether an offered duration match satisfies a requested duration
/// match.
///
/// The pair is compatible when some resolution of the ambiguous states is
/// compatible. In particular, a local unspecified offered duration satisfies
/// a remote ambiguous infinite request, a remote ambiguous infinite offered
/// duration satisfies a local infinite request, and a remote ambiguous
/// infinite offered duration does not satisfy a local finite request.
pub fn DurationMatch::matches_offered(
  self : DurationMatch,
  requested : DurationMatch,
) -> Bool where {
  proof_ensure: result => {
    result ==
    duration_match_satisfies_offered_model(
      self.is_unspecified(),
      self.is_infinite(),
      self.is_ambiguous_infinite(),
      self.seconds(),
      self.fraction(),
      requested.is_unspecified(),
      requested.is_infinite(),
      requested.is_ambiguous_infinite(),
      requested.seconds(),
      requested.fraction(),
    )
  },
} {
  duration_match_matches_offered_encoded(
    self.is_unspecified(),
    self.is_infinite(),
    self.is_ambiguous_infinite(),
    self.seconds(),
    self.fraction(),
    requested.is_unspecified(),
    requested.is_infinite(),
    requested.is_ambiguous_infinite(),
    requested.seconds(),
    requested.fraction(),
  )
}

///|
/// Prove the encoded form of `DurationMatch::matches_offered` against the
/// shared existential model. The public wrapper derives the state flags from
/// `DurationMatch`.
fn duration_match_matches_offered_encoded(
  offered_unspecified : Bool,
  offered_infinite : Bool,
  offered_ambiguous : Bool,
  offered_seconds : UInt64,
  offered_fraction : UInt64,
  requested_unspecified : Bool,
  requested_infinite : Bool,
  requested_ambiguous : Bool,
  requested_seconds : UInt64,
  requested_fraction : UInt64,
) -> Bool where {
  proof_require: !(offered_unspecified && offered_infinite),
  proof_require: !(offered_unspecified && offered_ambiguous),
  proof_require: !(offered_infinite && offered_ambiguous),
  proof_require: !(requested_unspecified && requested_infinite),
  proof_require: !(requested_unspecified && requested_ambiguous),
  proof_require: !(requested_infinite && requested_ambiguous),
  proof_ensure: result => {
    result ==
    duration_match_satisfies_offered_model(
      offered_unspecified, offered_infinite, offered_ambiguous, offered_seconds,
      offered_fraction, requested_unspecified, requested_infinite, requested_ambiguous,
      requested_seconds, requested_fraction,
    )
  },
} {
  if offered_ambiguous {
    requested_unspecified || requested_infinite || requested_ambiguous
  } else if offered_unspecified {
    requested_unspecified || requested_ambiguous
  } else if offered_infinite {
    requested_unspecified || requested_infinite || requested_ambiguous
  } else if requested_unspecified || requested_infinite || requested_ambiguous {
    true
  } else {
    offered_seconds < requested_seconds ||
    (
      offered_seconds == requested_seconds &&
      offered_fraction <= requested_fraction
    )
  }
}
