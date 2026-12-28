///|
/// Submessage kinds a reader acts on, decoded once by the shared dispatcher so
/// that every reader path sees the same destination filter, prefix check and
/// decode tolerance.
priv enum DecodedReaderSubmessage {
  DecodedData(DataSubmessage)
  DecodedDataFrag(DataFragSubmessage)
  DecodedGap(GapSubmessage)
  DecodedHeartbeat(HeartbeatSubmessage)
  DecodedHeartbeatFrag(HeartbeatFragSubmessage)
}

///|
/// Decode one submessage into the kind a reader acts on. Malformed payloads and
/// kinds readers ignore yield `None`, which the dispatcher treats as a skip.
fn decode_reader_submessage(
  submessage : Submessage,
) -> DecodedReaderSubmessage? {
  match submessage.id() {
    Data =>
      match DataSubmessage::from_submessage(submessage) {
        Ok(value) => Some(DecodedData(value))
        Err(_) => None
      }
    DataFrag =>
      match DataFragSubmessage::from_submessage(submessage) {
        Ok(value) => Some(DecodedDataFrag(value))
        Err(_) => None
      }
    Gap =>
      match GapSubmessage::from_submessage(submessage) {
        Ok(value) => Some(DecodedGap(value))
        Err(_) => None
      }
    Heartbeat =>
      match HeartbeatSubmessage::from_submessage(submessage) {
        Ok(value) => Some(DecodedHeartbeat(value))
        Err(_) => None
      }
    HeartbeatFrag =>
      match HeartbeatFragSubmessage::from_submessage(submessage) {
        Ok(value) => Some(DecodedHeartbeatFrag(value))
        Err(_) => None
      }
    _ => None
  }
}

///|
/// Whether a decoded submessage is addressed to the reader: its reader entity
/// id must match or be the unknown entity id, and its writer entity id must
/// match exactly. `ReliableDataReader::accept_data`, `accept_data_frag`,
/// `accept_gap`, `acknacks_for_heartbeat` and `nackfrags_for_heartbeat_frag`
/// reject the same ids with a protocol error, so a path that filters here never
/// turns a foreign submessage into an error.
fn decoded_targets_reader(
  decoded : DecodedReaderSubmessage,
  reader_id : EntityId,
  writer_id : EntityId,
) -> Bool {
  let (submessage_reader_id, submessage_writer_id) = match decoded {
    DecodedData(data) => (data.reader_id(), data.writer_id())
    DecodedDataFrag(fragment) => (fragment.reader_id(), fragment.writer_id())
    DecodedGap(gap) => (gap.reader_id(), gap.writer_id())
    DecodedHeartbeat(heartbeat) =>
      (heartbeat.reader_id(), heartbeat.writer_id())
    DecodedHeartbeatFrag(heartbeat) =>
      (heartbeat.reader_id(), heartbeat.writer_id())
  }
  (
    submessage_reader_id == reader_id ||
    submessage_reader_id == EntityId::unknown()
  ) &&
  submessage_writer_id == writer_id
}

///|
/// Walk the submessages of one RTPS message for a reader.
///
/// This is the only place that decides whether a submessage is addressed to a
/// reader: the INFO_DST destination must apply to `participant_prefix` (see
/// `destination_matches`), the message header prefix must equal `writer_prefix`
/// with `None` accepting every header, and `decoded_targets_reader` must hold.
/// Submessages that are malformed, addressed elsewhere, or of a kind readers
/// ignore are skipped.
///
/// `visit` returns true to stop the walk; callers that may deliver several
/// samples always return false so later submessages are still visited.
fn dispatch_reader_submessages(
  message : Message,
  participant_prefix : GuidPrefix?,
  writer_prefix : GuidPrefix?,
  reader_id : EntityId,
  writer_id : EntityId,
  visit : (DecodedReaderSubmessage) -> Bool,
) -> Unit {
  let destinations = match destination_contexts(message) {
    Ok(value) => value
    Err(_) => return
  }
  let prefix_matches = match writer_prefix {
    Some(prefix) => message.header().guid_prefix() == prefix
    None => true
  }
  if !prefix_matches {
    return
  }
  let submessages = message.submessages_view()
  for index in 0..<submessages.length() {
    if destinations.length() > 0 &&
      !destination_matches(destinations[index], participant_prefix) {
      continue
    }
    let decoded = match decode_reader_submessage(submessages[index]) {
      Some(value) => value
      None => continue
    }
    if !decoded_targets_reader(decoded, reader_id, writer_id) {
      continue
    }
    if visit(decoded) {
      return
    }
  }
}
