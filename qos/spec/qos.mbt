///|
/// DDS reliability kinds ordered from weakest to strongest.
#derive(Eq, Debug)
pub(all) enum QosReliability {
  BestEffort
  Reliable
}

///|
/// DDS durability kinds ordered from weakest to strongest.
#derive(Eq, Debug)
pub(all) enum QosDurability {
  Volatile
  TransientLocal
  Transient
  Persistent
}

///|
/// DDS liveliness kinds ordered from weakest to strongest.
#derive(Eq, Debug)
pub(all) enum QosLiveliness {
  Automatic
  ManualByParticipant
  ManualByTopic
}

///|
#proof_pure
fn reliability_rank(value : QosReliability) -> Int32 {
  match value {
    BestEffort => 0
    Reliable => 1
  }
}

///|
#proof_pure
fn durability_rank(value : QosDurability) -> Int32 {
  match value {
    Volatile => 0
    TransientLocal => 1
    Transient => 2
    Persistent => 3
  }
}

///|
#proof_pure
fn liveliness_rank(value : QosLiveliness) -> Int32 {
  match value {
    Automatic => 0
    ManualByParticipant => 1
    ManualByTopic => 2
  }
}

///|
/// Return whether an offered QoS kind rank satisfies a requested rank.
fn qos_rank_compatible(
  offered_rank : Int32,
  requested_rank : Int32,
) -> Bool where {
  proof_require: 0 <= offered_rank && offered_rank <= 3,
  proof_require: 0 <= requested_rank && requested_rank <= 3,
  proof_ensure: result => {
    result == qos_rank_compatible_model(offered_rank, requested_rank)
  },
} {
  offered_rank >= requested_rank
}

///|
/// Return whether offered reliability satisfies requested reliability.
pub fn reliability_compatible(
  offered : QosReliability,
  requested : QosReliability,
) -> Bool where {
  proof_ensure: result => {
    result ==
    qos_rank_compatible_model(
      reliability_rank(offered),
      reliability_rank(requested),
    )
  },
} {
  qos_rank_compatible(reliability_rank(offered), reliability_rank(requested))
}

///|
/// Return whether offered durability satisfies requested durability.
pub fn durability_compatible(
  offered : QosDurability,
  requested : QosDurability,
) -> Bool where {
  proof_ensure: result => {
    result ==
    qos_rank_compatible_model(
      durability_rank(offered),
      durability_rank(requested),
    )
  },
} {
  qos_rank_compatible(durability_rank(offered), durability_rank(requested))
}

///|
/// Return whether offered liveliness satisfies requested liveliness.
///
/// DDS orders liveliness as `AUTOMATIC < MANUAL_BY_PARTICIPANT <
/// MANUAL_BY_TOPIC`; the offered kind must be at least the requested kind.
pub fn liveliness_compatible(
  offered : QosLiveliness,
  requested : QosLiveliness,
) -> Bool where {
  proof_ensure: result => {
    result ==
    qos_rank_compatible_model(
      liveliness_rank(offered),
      liveliness_rank(requested),
    )
  },
} {
  qos_rank_compatible(liveliness_rank(offered), liveliness_rank(requested))
}

///|
/// Return whether the data representation set is non-empty and contains only
/// XCDR1 or XCDR2.
pub fn data_representation_is_valid(
  xs : FixedArray[UInt16],
) -> Bool where {
  proof_ensure: result => result == data_representation_valid_model(xs),
} {
  if xs.length() == 0 {
    false
  } else {
    for i = 0, ok = true; i < xs.length(); {
      continue i + 1, ok && (xs[i] == 0 || xs[i] == 2)
    } nobreak {
      ok
    } where {
      proof_invariant: 0 <= i,
      proof_invariant: i <= xs.length(),
      proof_invariant: ok == data_representation_prefix_valid_model(xs, i),
      proof_reasoning: (
        #| `i` starts at 0 with an empty prefix and increases by one on each
        #| iteration. `ok` is extended by the same guard for `xs[i]` that the
        #| prefix predicate conjoins, so the invariant is preserved; `i ==
        #| xs.length()` at exit makes the invariant the full model predicate.
      ),
    }
  }
}

///|
/// Return whether `value` occurs in the data representation set.
pub fn contains_representation(
  xs : FixedArray[UInt16],
  value : UInt16,
) -> Bool where {
  proof_ensure: result => result == contains_representation_model(xs, value),
} {
  for i = 0, found = false; i < xs.length(); {
    continue i + 1, found || xs[i] == value
  } nobreak {
    found
  } where {
    proof_invariant: 0 <= i,
    proof_invariant: i <= xs.length(),
    proof_invariant: found == contains_representation_prefix_model(xs, value, i),
    proof_reasoning: (
      #| `found` is the disjunction of `xs[k] == value` over the processed
      #| prefix. Each step adds the next entry; at exit the prefix is the
      #| whole array, matching the membership predicate.
    ),
  }
}

///|
/// Return whether offered and requested data representation sets intersect.
pub fn representation_intersects(
  offered : FixedArray[UInt16],
  requested : FixedArray[UInt16],
) -> Bool where {
  proof_ensure: result => {
    result == representation_intersects_model(offered, requested)
  },
} {
  for i = 0, found = false; i < offered.length(); {
    continue i + 1, found || contains_representation(requested, offered[i])
  } nobreak {
    found
  } where {
    proof_invariant: 0 <= i,
    proof_invariant: i <= offered.length(),
    proof_invariant: found ==
    representation_intersects_prefix_model(offered, requested, i),
    proof_reasoning: (
      #| `found` records whether any offered entry in the processed prefix is
      #| also present in `requested`. Each step checks the next entry through
      #| the proven membership function; at exit the prefix covers the whole
      #| offered set.
    ),
  }
}

///|
/// The offered or requested QoS fields that participate in QoS compatibility
/// matching.
///
/// Reliability, durability, and liveliness are ordered DDS kinds. The data
/// representation sets must intersect. Deadline and liveliness lease
/// durations use the shared duration match model, which distinguishes exact
/// local states from the ambiguous remote DDS infinite sentinel.
#derive(Eq, Debug)
pub struct QosMatchProfile {
  priv reliability : QosReliability
  priv durability : QosDurability
  priv liveliness : QosLiveliness
  priv data_representation : FixedArray[UInt16]
  priv deadline : @duration_spec.DurationMatch
  priv liveliness_lease : @duration_spec.DurationMatch
}

///|
/// Create a QoS match profile.
pub fn QosMatchProfile::new(
  reliability : QosReliability,
  durability : QosDurability,
  liveliness : QosLiveliness,
  data_representation : FixedArray[UInt16],
  deadline : @duration_spec.DurationMatch,
  liveliness_lease : @duration_spec.DurationMatch,
) -> QosMatchProfile {
  {
    reliability,
    durability,
    liveliness,
    data_representation,
    deadline,
    liveliness_lease,
  }
}

///|
/// Return whether offered policy and data representation fields satisfy the
/// requested ones.
///
/// Reliability, durability, and liveliness use the DDS offered/requested
/// total order and the data representation sets must intersect. Lifespan is
/// not part of QoS compatibility and is not compared.
fn qos_policy_compatible_encoded(
  offered_reliability : QosReliability,
  requested_reliability : QosReliability,
  offered_durability : QosDurability,
  requested_durability : QosDurability,
  offered_liveliness : QosLiveliness,
  requested_liveliness : QosLiveliness,
  offered_representations : FixedArray[UInt16],
  requested_representations : FixedArray[UInt16],
) -> Bool where {
  proof_ensure: result => {
    result ==
    qos_policy_compatible_model(
      reliability_rank(offered_reliability),
      reliability_rank(requested_reliability),
      durability_rank(offered_durability),
      durability_rank(requested_durability),
      liveliness_rank(offered_liveliness),
      liveliness_rank(requested_liveliness),
      offered_representations,
      requested_representations,
    )
  },
} {
  reliability_compatible(offered_reliability, requested_reliability) &&
  durability_compatible(offered_durability, requested_durability) &&
  liveliness_compatible(offered_liveliness, requested_liveliness) &&
  representation_intersects(offered_representations, requested_representations)
}

///|
/// Return whether an offered QoS profile satisfies a requested QoS profile.
///
/// Reliability, durability, and liveliness use the DDS offered/requested
/// total order, deadline and liveliness lease use the shared duration match
/// rule, and the data representation sets must intersect. Lifespan is not
/// part of QoS compatibility and is not compared.
pub fn QosMatchProfile::compatible_with(
  self : QosMatchProfile,
  requested : QosMatchProfile,
) -> Bool {
  qos_policy_compatible_encoded(
    self.reliability,
    requested.reliability,
    self.durability,
    requested.durability,
    self.liveliness,
    requested.liveliness,
    self.data_representation,
    requested.data_representation,
  ) &&
  self.deadline.matches_offered(requested.deadline) &&
  self.liveliness_lease.matches_offered(requested.liveliness_lease)
}
