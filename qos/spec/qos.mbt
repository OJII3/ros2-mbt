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
      continue i + 1,
        ok &&
        (
          xs[i] == QOS_DATA_REPRESENTATION_XCDR1 ||
          xs[i] == QOS_DATA_REPRESENTATION_XCDR2
        )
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
/// DDS policy values carried by SEDP QoS parameters.
///
/// The shared QoS validation rule compares these values directly so that the
/// typed RMW QoS model and raw SEDP QoS parameters are judged by the same rule.
pub const QOS_RELIABILITY_BEST_EFFORT : UInt32 = 1

///|
pub const QOS_RELIABILITY_RELIABLE : UInt32 = 2

///|
pub const QOS_DURABILITY_VOLATILE : UInt32 = 0

///|
pub const QOS_DURABILITY_TRANSIENT_LOCAL : UInt32 = 1

///|
pub const QOS_DURABILITY_TRANSIENT : UInt32 = 2

///|
pub const QOS_DURABILITY_PERSISTENT : UInt32 = 3

///|
pub const QOS_HISTORY_KEEP_LAST : UInt32 = 0

///|
pub const QOS_HISTORY_KEEP_ALL : UInt32 = 1

///|
pub const QOS_LIVELINESS_AUTOMATIC : UInt32 = 0

///|
pub const QOS_LIVELINESS_MANUAL_BY_PARTICIPANT : UInt32 = 1

///|
pub const QOS_LIVELINESS_MANUAL_BY_TOPIC : UInt32 = 2

///|
/// Data representation identifiers carried by SEDP QoS parameters.
pub const QOS_DATA_REPRESENTATION_XCDR1 : UInt16 = 0

///|
pub const QOS_DATA_REPRESENTATION_XCDR2 : UInt16 = 2

///|
/// Return whether this library can encode and decode a data representation.
///
/// The CDR codec implements only the CDR_BE and CDR_LE encapsulations, which
/// is XCDR1. XCDR2 is a known ROS 2 representation for compatibility matching,
/// but this library cannot serialize it, so it must not be accepted or
/// advertised.
pub fn data_representation_is_supported(value : UInt16) -> Bool {
  value == QOS_DATA_REPRESENTATION_XCDR1
}

///|
/// Return whether the set contains at least one supported data representation.
///
/// Only XCDR1 is supported, so this is membership of XCDR1.
pub fn contains_supported_data_representation(
  xs : FixedArray[UInt16],
) -> Bool where {
  proof_ensure: result => {
    result == contains_representation_model(xs, QOS_DATA_REPRESENTATION_XCDR1)
  },
} {
  contains_representation(xs, QOS_DATA_REPRESENTATION_XCDR1)
}

///|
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
/// local states from the ambiguous remote DDS infinite sentinel. Lifespan is
/// not part of QoS compatibility and is not compared.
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
