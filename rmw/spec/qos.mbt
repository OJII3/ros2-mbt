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
///
/// The predicate is defined once in `qos/spec` and re-exposed here for RMW
/// validation.
pub fn data_representation_is_valid(xs : FixedArray[UInt16]) -> Bool {
  @qos_spec.data_representation_is_valid(xs)
}
