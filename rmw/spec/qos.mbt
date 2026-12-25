///|
/// Return whether the QoS history/depth pair is valid.
pub fn qos_depth_valid(
  history_keep_last : Bool,
  depth : Int32,
) -> Bool where {
  proof_ensure: result => {
    result == qos_depth_valid_model(history_keep_last, depth)
  },
} {
  0 <= depth && (!history_keep_last || 0 < depth)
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
/// Return whether offered reliability satisfies requested reliability.
pub fn reliability_compatible(
  offered_reliable : Bool,
  requested_reliable : Bool,
) -> Bool where {
  proof_ensure: result => {
    result == reliability_compatible_model(offered_reliable, requested_reliable)
  },
} {
  offered_reliable || !requested_reliable
}

///|
/// Return whether offered durability satisfies requested durability.
pub fn durability_compatible(
  offered_transient_local : Bool,
  requested_transient_local : Bool,
) -> Bool where {
  proof_ensure: result => {
    result ==
    durability_compatible_model(
      offered_transient_local, requested_transient_local,
    )
  },
} {
  offered_transient_local || !requested_transient_local
}

///|
/// Return whether offered liveliness satisfies requested liveliness.
pub fn liveliness_compatible(
  offered_automatic : Bool,
  requested_manual_by_topic : Bool,
) -> Bool where {
  proof_ensure: result => {
    result ==
    liveliness_compatible_model(offered_automatic, requested_manual_by_topic)
  },
} {
  !(offered_automatic && requested_manual_by_topic)
}
