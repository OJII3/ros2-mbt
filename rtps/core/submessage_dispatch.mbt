///|
priv enum DecodedReaderSubmessage {
  DecodedData(DataSubmessage)
  DecodedDataFrag(DataFragSubmessage)
  DecodedGap(GapSubmessage)
  DecodedHeartbeat(HeartbeatSubmessage)
  DecodedHeartbeatFrag(HeartbeatFragSubmessage)
}

///|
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
priv enum WalkDecision {
  Continue
  Stop
}

///|
fn dispatch_reader_submessages(
  message : Message,
  participant_prefix : GuidPrefix?,
  writer_prefix : GuidPrefix?,
  reader_id : EntityId,
  writer_id : EntityId,
  visit : (DecodedReaderSubmessage) -> WalkDecision,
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
    if visit(decoded) is Stop {
      return
    }
  }
}
