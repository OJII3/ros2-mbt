///|
pub struct DataReaderState {
  priv reader_id : EntityId
  priv writer_id : EntityId
  priv writer_prefix : GuidPrefix?
  priv participant_prefix : GuidPrefix?
  priv state : ReliableDataReader
}

///|
pub(all) struct RtpsReaderStateConfig {
  reader_id : EntityId
  writer_id : EntityId
  writer_prefix : GuidPrefix?
  participant_prefix : GuidPrefix?
}

///|
pub fn DataReaderState::new(config : RtpsReaderStateConfig) -> DataReaderState {
  {
    reader_id: config.reader_id,
    writer_id: config.writer_id,
    writer_prefix: config.writer_prefix,
    participant_prefix: config.participant_prefix,
    state: ReliableDataReader::new(config.reader_id, config.writer_id),
  }
}

///|
/// Upper bound on samples that `handle_message` may deliver for `message`.
/// `handle_message` stops at the first accepted sample, so the walk stops at
/// the first addressed DATA or DATA_FRAG and returns 1; whether acceptance
/// would later reject that sample is not inspected.
pub fn DataReaderState::incoming_sample_upper_bound(
  self : DataReaderState,
  message : Message,
) -> Int32 {
  let mut found = false
  dispatch_reader_submessages(
    message,
    self.participant_prefix,
    self.writer_prefix,
    self.reader_id,
    self.writer_id,
    fn(decoded) {
      match decoded {
        DecodedData(_) | DecodedDataFrag(_) => {
          found = true
          true
        }
        _ => false
      }
    },
  )
  if found {
    1
  } else {
    0
  }
}

///|
/// Deliver the first accepted sample of `message`. A DATA that was already
/// received and a DATA_FRAG that does not complete a sample are skipped, so
/// later submessages of the same message are still considered.
pub fn DataReaderState::handle_message(
  self : DataReaderState,
  message : Message,
) -> Result[DataSubmessage?, @errors.RosError] {
  let delivered : Array[DataSubmessage] = []
  dispatch_reader_submessages(
    message,
    self.participant_prefix,
    self.writer_prefix,
    self.reader_id,
    self.writer_id,
    fn(decoded) {
      match decoded {
        DecodedData(data) =>
          match self.state.accept_data(data) {
            Ok(Accepted) => {
              self.state.prune_best_effort_receive_state(
                data.writer_sequence_number(),
              )
              delivered.push(data)
              true
            }
            Ok(_) | Err(_) => false
          }
        DecodedDataFrag(fragment) =>
          match self.state.accept_best_effort_fragment(fragment) {
            Ok(Some(value)) => {
              delivered.push(value)
              true
            }
            Ok(_) | Err(_) => false
          }
        _ => false
      }
    },
  )
  Ok(if delivered.length() > 0 { Some(delivered[0]) } else { None })
}
