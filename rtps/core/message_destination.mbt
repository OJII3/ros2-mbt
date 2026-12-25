///|
/// Return whether a GUID prefix is the all-zero unknown prefix.
pub fn guid_prefix_is_unknown(prefix : GuidPrefix) -> Bool {
  for byte in prefix.as_bytes() {
    if byte != 0 {
      return false
    }
  }
  true
}

///|
/// Return whether an INFO_DST destination applies to a participant prefix.
/// Messages without an INFO_DST and the unknown destination always match.
pub fn destination_matches(
  destination : GuidPrefix?,
  participant_prefix : GuidPrefix?,
) -> Bool {
  match (destination, participant_prefix) {
    (Some(destination), Some(participant_prefix)) if destination !=
      participant_prefix &&
      !guid_prefix_is_unknown(destination) => false
    _ => true
  }
}

///|
/// Return the per-submessage destination contexts for a message, or an empty
/// array when the message carries no INFO_DST.
pub fn destination_contexts(
  message : Message,
) -> Result[Array[GuidPrefix?], @errors.RosError] {
  let submessages = message.submessages_view()
  if submessages.any(fn(submessage) { submessage.id() == InfoDestination }) {
    message.destination_contexts()
  } else {
    Ok([])
  }
}
