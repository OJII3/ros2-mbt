///|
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
/// known ROS 2 representations (XCDR1 or XCDR2).
///
/// This is the compatibility predicate: a remote endpoint may advertise XCDR2
/// even though this library cannot serialize it. The local capability rule is
/// `data_representation_is_supported`.
pub fn data_representation_is_valid(xs : FixedArray[UInt16]) -> Bool {
  @qos_spec.data_representation_is_valid(xs)
}

///|
/// Return whether this library can encode and decode a data representation.
///
/// The CDR codec implements only XCDR1; XCDR2 is a known representation that
/// this library cannot serialize.
pub fn data_representation_is_supported(value : UInt16) -> Bool {
  @qos_spec.data_representation_is_supported(value)
}

///|
/// Return whether the set contains at least one data representation that this
/// library can encode and decode.
pub fn contains_supported_data_representation(xs : FixedArray[UInt16]) -> Bool {
  @qos_spec.contains_supported_data_representation(xs)
}

///|
/// The QoS fields checked by the shared validity rule.
///
/// Policy kinds use the DDS values declared in `qos/spec`, so the typed RMW QoS
/// model and raw SEDP QoS parameters are judged by the same rule. Durations are
/// signed seconds and nanoseconds so that a raw SEDP duration with negative
/// seconds fails the same rule as a malformed RMW duration.
pub struct QosFields {
  priv reliability : UInt32
  priv durability : UInt32
  priv history : UInt32
  priv depth : Int32
  priv liveliness : UInt32
  priv deadline : (Int64, Int64)
  priv lifespan : (Int64, Int64)
  priv liveliness_lease : (Int64, Int64)
  priv data_representation : FixedArray[UInt16]
}

///|
pub fn QosFields::new(
  reliability~ : UInt32,
  durability~ : UInt32,
  history~ : UInt32,
  depth~ : Int32,
  liveliness~ : UInt32,
  deadline~ : (Int64, Int64),
  lifespan~ : (Int64, Int64),
  liveliness_lease~ : (Int64, Int64),
  data_representation~ : FixedArray[UInt16],
) -> QosFields {
  {
    reliability,
    durability,
    history,
    depth,
    liveliness,
    deadline,
    lifespan,
    liveliness_lease,
    data_representation,
  }
}

///|
fn qos_duration_valid(duration : (Int64, Int64)) -> Bool {
  let (seconds, nanoseconds) = duration
  0L <= seconds &&
  0L <= nanoseconds &&
  duration_is_valid(
    seconds.reinterpret_as_uint64(),
    nanoseconds.reinterpret_as_uint64(),
  )
}

///|
/// Validate a QoS profile with the single rule shared by the RMW QoS model and
/// the SEDP projection.
///
/// Reliability must be best-effort or reliable. Durability must be volatile or
/// transient-local, the only durabilities the ROS 2 RMW model exposes; the
/// known DDS policies transient and persistent are rejected as unsupported.
/// History must be KEEP_LAST or KEEP_ALL with a non-negative depth and a
/// positive KEEP_LAST depth. Liveliness must be automatic, manual-by-node, or
/// manual-by-topic. Deadline, lifespan, and liveliness lease durations must be
/// non-negative and well-formed, with nanoseconds below one second and seconds
/// within the ROS infinite sentinel. The data representation set must be
/// non-empty and contain only representations this library implements; only
/// XCDR1 is implemented, so XCDR2 is rejected as unsupported and unknown
/// identifiers are rejected as invalid.
pub fn validate_qos(fields : QosFields) -> Result[Unit, @errors.RosError] {
  if fields.reliability != @qos_spec.QOS_RELIABILITY_BEST_EFFORT &&
    fields.reliability != @qos_spec.QOS_RELIABILITY_RELIABLE {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS QoS reliability policy is invalid",
      ),
    )
  }
  if fields.durability != @qos_spec.QOS_DURABILITY_VOLATILE &&
    fields.durability != @qos_spec.QOS_DURABILITY_TRANSIENT_LOCAL {
    if fields.durability == @qos_spec.QOS_DURABILITY_TRANSIENT ||
      fields.durability == @qos_spec.QOS_DURABILITY_PERSISTENT {
      return Err(
        @errors.RosError::unsupported(
          "the ROS QoS durability must be volatile or transient-local",
        ),
      )
    } else {
      return Err(
        @errors.RosError::invalid_argument(
          "the ROS QoS durability policy is invalid",
        ),
      )
    }
  }
  if fields.history != @qos_spec.QOS_HISTORY_KEEP_LAST &&
    fields.history != @qos_spec.QOS_HISTORY_KEEP_ALL {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS QoS history policy is invalid",
      ),
    )
  }
  if !qos_depth_valid(
      fields.history == @qos_spec.QOS_HISTORY_KEEP_LAST,
      fields.depth,
    ) {
    if fields.depth < 0 {
      return Err(
        @errors.RosError::invalid_argument(
          "a ROS QoS history depth must not be negative",
        ),
      )
    } else {
      return Err(
        @errors.RosError::invalid_argument(
          "a ROS QoS KEEP_LAST history depth must be positive",
        ),
      )
    }
  }
  if fields.liveliness != @qos_spec.QOS_LIVELINESS_AUTOMATIC &&
    fields.liveliness != @qos_spec.QOS_LIVELINESS_MANUAL_BY_PARTICIPANT &&
    fields.liveliness != @qos_spec.QOS_LIVELINESS_MANUAL_BY_TOPIC {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS QoS liveliness policy is invalid",
      ),
    )
  }
  if !qos_duration_valid(fields.deadline) {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS QoS deadline duration is invalid",
      ),
    )
  }
  if !qos_duration_valid(fields.lifespan) {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS QoS lifespan duration is invalid",
      ),
    )
  }
  if !qos_duration_valid(fields.liveliness_lease) {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS QoS liveliness lease duration is invalid",
      ),
    )
  }
  if fields.data_representation.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS QoS data representation must not be empty",
      ),
    )
  }
  for i in 0..<fields.data_representation.length() {
    let representation = fields.data_representation[i]
    if !data_representation_is_supported(representation) {
      if data_representation_is_valid(FixedArray::from_array([representation])) {
        return Err(
          @errors.RosError::unsupported(
            "the ROS QoS data representation is unsupported: only XCDR1 is implemented",
          ),
        )
      } else {
        return Err(
          @errors.RosError::invalid_argument(
            "the ROS QoS data representation is not XCDR1 or XCDR2",
          ),
        )
      }
    }
  }
  Ok(())
}
