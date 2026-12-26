///|
const DISCOVERY_MAX_RECEIVE_WRITERS : Int32 = 128

///|
const DISCOVERY_MAX_SAMPLE_BYTES : UInt32 = 1024U * 1024U

///|
const DISCOVERY_MAX_FRAGMENTS : Int32 = 4096

///|
const DISCOVERY_MAX_INCOMPLETE_SAMPLES : Int32 = 16

///|
const DISCOVERY_MAX_FRAGMENT_BYTES : Int32 = 4 * 1024 * 1024

///|
fn DiscoveryEngineBookkeeping::can_add_discovery_reader(
  self : DiscoveryEngineBookkeeping,
) -> Bool {
  self.sedp_readers.length() + self.spdp_fragment_readers.length() <
  DISCOVERY_MAX_RECEIVE_WRITERS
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
  if fragment.sample_size() > DISCOVERY_MAX_SAMPLE_BYTES {
    return false
  }
  let size = fragment.sample_size().reinterpret_as_int()
  let fragment_size = fragment.fragment_size().to_int()
  let fragments = (size + fragment_size - 1) / fragment_size
  if fragments > DISCOVERY_MAX_FRAGMENTS {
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
  count < DISCOVERY_MAX_INCOMPLETE_SAMPLES &&
  bytes + size + fragments * 8 <= DISCOVERY_MAX_FRAGMENT_BYTES
}

///|
const DISCOVERY_SPDP_FRAGMENT_FIXED_LIFETIME_MS : Int64 = 5000L

///|
const DISCOVERY_UNKNOWN_WRITER_FIXED_LIFETIME_MS : Int64 = 5000L

///|
const DISCOVERY_MAX_ENDPOINT_SEQUENCES : Int32 = 4096

///|
const DISCOVERY_MAX_SPDP_WRITER_SEQUENCES : Int32 = 1024
