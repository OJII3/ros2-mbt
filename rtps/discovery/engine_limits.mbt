///|
fn DiscoveryEngineBookkeeping::can_add_discovery_reader(
  self : DiscoveryEngineBookkeeping,
) -> Bool {
  self.sedp_readers.length() + self.spdp_fragment_readers.length() <
  self.policy.max_receive_writers
}

///|
fn DiscoveryEngineBookkeeping::fragment_receive_usage(
  self : DiscoveryEngineBookkeeping,
) -> (Int32, Int32) {
  let mut count = 0
  let mut bytes = 0
  for readers in [self.sedp_readers, self.spdp_fragment_readers] {
    for remote in readers {
      let (reader_count, reader_bytes) = remote.reader.fragment_receive_usage()
      count += reader_count
      bytes += reader_bytes
    }
  }
  (count, bytes)
}

///|
fn DiscoveryEngineBookkeeping::can_receive_discovery_fragment(
  self : DiscoveryEngineBookkeeping,
  prefix : @core.GuidPrefix,
  fragment : @core.DataFragSubmessage,
) -> Bool {
  if fragment.sample_size() > self.policy.max_sample_bytes {
    return false
  }
  let size = fragment.sample_size().reinterpret_as_int()
  let fragment_size = fragment.fragment_size().to_int()
  let fragments = (size + fragment_size - 1) / fragment_size
  if fragments > self.policy.max_fragments {
    return false
  }
  for readers in [self.sedp_readers, self.spdp_fragment_readers] {
    for remote in readers {
      if remote.writer_prefix == prefix &&
        remote.writer_id == fragment.writer_id() {
        if remote.reader.has_received_sequence(
            fragment.writer_sequence_number(),
          ) ||
          remote.reader.has_incomplete_fragment(
            fragment.writer_sequence_number(),
          ) {
          return true
        }
      }
    }
  }
  let (count, bytes) = self.fragment_receive_usage()
  count < self.policy.max_incomplete_samples &&
  bytes + size + fragments * 8 <= self.policy.max_fragment_bytes
}
