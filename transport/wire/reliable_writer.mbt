///|
const IPV4_MTU : Int32 = 1500

///|
const IPV4_HEADER_LENGTH : Int32 = 20

///|
const UDP_HEADER_LENGTH : Int32 = 8

///|
const IPV4_UDP_PAYLOAD_BUDGET : Int32 = IPV4_MTU -
  IPV4_HEADER_LENGTH -
  UDP_HEADER_LENGTH

///|
const RTPS_INFO_DESTINATION_BODY_LENGTH : Int32 = 12

///|
const RELIABLE_WRITER_FRAGMENT_DATAGRAM_OVERHEAD : Int32 = @rtps.HEADER_LENGTH +
  @rtps.SUBMESSAGE_HEADER_LENGTH +
  @rtps.DATA_FRAG_FIXED_BODY_LENGTH +
  @rtps.SUBMESSAGE_HEADER_LENGTH +
  RTPS_INFO_DESTINATION_BODY_LENGTH

///|
const RELIABLE_WRITER_FRAGMENT_DATAGRAM_HEADROOM : Int32 = 200

///|
const RELIABLE_WRITER_DATA_DATAGRAM_OVERHEAD : Int32 = @rtps.HEADER_LENGTH +
  @rtps.SUBMESSAGE_HEADER_LENGTH

///|
/// The caller drives HEARTBEAT transmission and passes decoded ACKNACKs to
/// `handle_acknack`. This keeps scheduling and socket receive ownership in the
/// application while providing the wire-level retransmission primitive.
const RELIABLE_WRITER_FRAGMENT_SIZE : Int32 = IPV4_UDP_PAYLOAD_BUDGET -
  RELIABLE_WRITER_FRAGMENT_DATAGRAM_OVERHEAD -
  RELIABLE_WRITER_FRAGMENT_DATAGRAM_HEADROOM

///|
struct ReliableFragmentedWrite {
  sequence_number : Int64
  fragments : Array[@rtps.DataFragSubmessage]
}

///|
priv struct PreparedReliableSample {
  identity : @rtps.SampleIdentity
  data : @rtps.DataSubmessage
  fragments : Array[@rtps.DataFragSubmessage]?
}

///|
fn reliable_writer_data_fits_datagram(data : @rtps.DataSubmessage) -> Bool {
  data.to_payload().length() + RELIABLE_WRITER_DATA_DATAGRAM_OVERHEAD <=
  RELIABLE_WRITER_FRAGMENT_SIZE
}

///|
/// Reliable RTPS writer state with retransmission history.
pub struct ReliableDataWriter {
  priv socket : Udp
  priv guid_prefix : @rtps.GuidPrefix
  priv vendor_id : @rtps.VendorId
  priv reader_id : @rtps.EntityId
  priv writer_id : @rtps.EntityId
  priv destinations : Array[@socket.Addr]
  priv reader_prefix : @rtps.GuidPrefix?
  priv mut next_sequence_number : Int64
  priv mut next_heartbeat_count : UInt32
  priv mut history : Array[@rtps.DataSubmessage]
  priv mut fragmented_history : Array[ReliableFragmentedWrite]
}

///|
/// Create a reliable writer whose history is retained for retransmission.
pub fn ReliableDataWriter::new(
  config : RtpsWriterConfig,
) -> Result[ReliableDataWriter, @errors.RosError] {
  if config.first_sequence_number < 1L {
    return Err(
      @errors.RosError::protocol(
        "an RTPS DATA sequence number must be positive",
      ),
    )
  }
  Ok({
    socket: config.socket,
    guid_prefix: config.guid_prefix,
    vendor_id: config.vendor_id,
    reader_id: config.reader_id,
    writer_id: config.writer_id,
    destinations: [config.destination],
    reader_prefix: None,
    next_sequence_number: config.first_sequence_number,
    next_heartbeat_count: 1U,
    history: [],
    fragmented_history: [],
  })
}

///|
/// Create a reliable writer targeting a discovered SEDP subscription.
pub fn ReliableDataWriter::new_for_subscription(
  config : RtpsSubscriptionWriterConfig,
) -> Result[ReliableDataWriter, @errors.RosError] {
  let subscription = config.subscription
  if subscription.kind() != Subscription {
    return Err(
      @errors.RosError::invalid_argument(
        "a reliable writer target must be an SEDP subscription",
      ),
    )
  }
  let unicast_locators = subscription.unicast_locators()
  let locators = if unicast_locators.length() > 0 {
    unicast_locators
  } else {
    subscription.multicast_locators()
  }
  if locators.length() == 0 {
    return Err(
      @errors.RosError::not_found(
        "the discovered subscription has no UDP locators",
      ),
    )
  }
  let destinations = match udp_locator_to_addrs(locators) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer = match
    ReliableDataWriter::new({
      socket: config.socket,
      guid_prefix: config.guid_prefix,
      vendor_id: config.vendor_id,
      reader_id: subscription.endpoint_guid().entity_id(),
      writer_id: config.writer_id,
      destination: destinations[0],
      first_sequence_number: config.first_sequence_number,
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    ..writer,
    destinations,
    reader_prefix: Some(subscription.endpoint_guid().prefix()),
  })
}

///|
fn ReliableDataWriter::acknack_targets(
  self : ReliableDataWriter,
  message : @rtps.Message,
  submessage : @rtps.Submessage,
) -> Bool {
  match self.reader_prefix {
    Some(prefix) if message.header().guid_prefix() != prefix => return false
    _ => ()
  }
  if submessage.payload.length() < 8 {
    return false
  }
  let reader_id = self.reader_id.to_bytes()
  let writer_id = self.writer_id.to_bytes()
  for index in 0..<4 {
    if submessage.payload[index] != reader_id[index] ||
      submessage.payload[index + 4] != writer_id[index] {
      return false
    }
  }
  true
}

///|
/// Return the next data sequence number.
pub fn ReliableDataWriter::next_sequence_number(
  self : ReliableDataWriter,
) -> Int64 {
  self.next_sequence_number
}

///|
/// Return the vendor ID used in outgoing RTPS message headers.
pub fn ReliableDataWriter::vendor_id(
  self : ReliableDataWriter,
) -> @rtps.VendorId {
  self.vendor_id
}

///|
/// Return the next HEARTBEAT count value.
pub fn ReliableDataWriter::next_heartbeat_count(
  self : ReliableDataWriter,
) -> UInt32 {
  self.next_heartbeat_count
}

///|
/// Return the number of samples retained for retransmission.
pub fn ReliableDataWriter::history_length(self : ReliableDataWriter) -> Int32 {
  self.history.length()
}

///|
fn ReliableDataWriter::message_for_reader(
  self : ReliableDataWriter,
  message : @rtps.Message,
) -> @rtps.Message {
  match self.reader_prefix {
    Some(prefix) => message.with_destination_guid_prefix(prefix)
    None => message
  }
}

///|
async fn ReliableDataWriter::send_to_all_destinations(
  self : ReliableDataWriter,
  message : @rtps.Message,
) -> Result[Unit, @errors.RosError] {
  let message = self.message_for_reader(message)
  let mut first_error : @errors.RosError? = None
  for destination in self.destinations {
    match send_rtps_message(self.socket, message, destination) {
      Ok(_) => ()
      Err(error) =>
        match first_error {
          None => first_error = Some(error)
          Some(_) => ()
        }
    }
  }
  match first_error {
    Some(error) => Err(error)
    None => Ok(())
  }
}

///|
fn ReliableDataWriter::discard_acknowledged(
  self : ReliableDataWriter,
  bitmap_base : Int64,
) -> Unit {
  let acknowledged_before = bitmap_base.min(self.next_sequence_number)
  self.history = self.history.filter(fn(sample) {
    sample.writer_sequence_number() >= acknowledged_before
  })
  self.fragmented_history = self.fragmented_history.filter(fn(fragmented) {
    fragmented.sequence_number >= acknowledged_before
  })
}

///|
/// When `related_sample_identity` is supplied, the DATA submessage carries it
/// as the DDS-RPC related request identity.
///
/// Once transmission is attempted, the sequence number is consumed and the
/// complete sample (including all fragments) is retained in history before any
/// socket I/O. Every destination and fragment is attempted even if an earlier
/// send fails, so an unreachable locator does not block healthy destinations.
/// `Err` reports the first send failure; partial delivery may already have
/// happened, and the retained sample remains available for retransmission. The
/// next write always uses a fresh sequence number.
pub async fn ReliableDataWriter::write(
  self : ReliableDataWriter,
  serialized_payload : Bytes,
  related_sample_identity? : @rtps.SampleIdentity,
) -> Result[@rtps.SampleIdentity, @errors.RosError] {
  let sequence_number = self.next_sequence_number
  let data = @rtps.DataSubmessage::new(
    self.reader_id,
    self.writer_id,
    sequence_number,
    serialized_payload,
  )
  let data = match related_sample_identity {
    Some(identity) => data.with_related_sample_identity(identity)
    None => data
  }
  self.write_data(data)
}

///|
fn ReliableDataWriter::prepare_sample_for_send(
  self : ReliableDataWriter,
  data : @rtps.DataSubmessage,
) -> Result[PreparedReliableSample, @errors.RosError] {
  let identity = match data.sample_identity(self.guid_prefix) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let fragments = if reliable_writer_data_fits_datagram(data) {
    None
  } else {
    let fragments = match data.fragment_data(RELIABLE_WRITER_FRAGMENT_SIZE) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    Some(fragments)
  }
  Ok({ identity, data, fragments, })
}

///|
fn ReliableDataWriter::retain_history_and_advance(
  self : ReliableDataWriter,
  sample : PreparedReliableSample,
) -> Unit {
  self.history.push(sample.data)
  match sample.fragments {
    Some(fragments) =>
      self.fragmented_history.push({
        sequence_number: sample.data.writer_sequence_number(),
        fragments,
      })
    None => ()
  }
  self.next_sequence_number = sample.data.writer_sequence_number() + 1L
}

///|
async fn ReliableDataWriter::send_sample(
  self : ReliableDataWriter,
  sample : PreparedReliableSample,
) -> Result[Unit, @errors.RosError] {
  match sample.fragments {
    Some(fragments) => {
      let mut first_error : @errors.RosError? = None
      for fragment in fragments {
        if self.send_to_all_destinations(
            fragment.to_message(self.guid_prefix, self.vendor_id),
          )
          is Err(error) {
          match first_error {
            None => first_error = Some(error)
            Some(_) => ()
          }
        }
      }
      match first_error {
        Some(error) => Err(error)
        None => Ok(())
      }
    }
    None =>
      self.send_to_all_destinations(
        sample.data.to_message(self.guid_prefix, self.vendor_id),
      )
  }
}

///|
async fn ReliableDataWriter::write_data(
  self : ReliableDataWriter,
  data : @rtps.DataSubmessage,
) -> Result[@rtps.SampleIdentity, @errors.RosError] {
  let sample = match self.prepare_sample_for_send(data) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.retain_history_and_advance(sample)
  match self.send_sample(sample) {
    Ok(_) => Ok(sample.identity)
    Err(error) => Err(error)
  }
}

///|
/// All destinations and fragment heartbeats are attempted even if an earlier
/// send fails; the first send error is returned.
pub async fn ReliableDataWriter::send_heartbeat(
  self : ReliableDataWriter,
) -> Result[Unit, @errors.RosError] {
  if self.history.length() == 0 {
    return Ok(())
  }
  let first_sequence_number = self.history[0].writer_sequence_number()
  let last_sequence_number = self.history[self.history.length() - 1].writer_sequence_number()
  let heartbeat = match
    @rtps.HeartbeatSubmessage::new(
      self.reader_id,
      self.writer_id,
      first_sequence_number,
      last_sequence_number,
      self.next_heartbeat_count,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut first_error : @errors.RosError? = None
  if self.send_to_all_destinations(
      heartbeat.to_message(self.guid_prefix, self.vendor_id),
    )
    is Err(error) {
    first_error = Some(error)
  }
  for fragmented in self.fragmented_history {
    let heartbeat_frag = match
      @rtps.HeartbeatFragSubmessage::new(
        self.reader_id,
        self.writer_id,
        fragmented.sequence_number,
        fragmented.fragments.length().reinterpret_as_uint(),
        self.next_heartbeat_count,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if self.send_to_all_destinations(
        heartbeat_frag.to_message(self.guid_prefix, self.vendor_id),
      )
      is Err(error) {
      match first_error {
        None => first_error = Some(error)
        Some(_) => ()
      }
    }
  }
  match first_error {
    Some(error) => Err(error)
    None => {
      self.next_heartbeat_count += 1U
      Ok(())
    }
  }
}

///|
/// All requested retransmissions are attempted even if an earlier send fails;
/// the first send error is returned without releasing acknowledged history.
pub async fn ReliableDataWriter::handle_acknack(
  self : ReliableDataWriter,
  acknack : @rtps.AckNackSubmessage,
) -> Result[Unit, @errors.RosError] {
  if acknack.writer_id() != self.writer_id {
    return Err(
      @errors.RosError::protocol("the ACKNACK targets a different RTPS writer"),
    )
  }
  if acknack.reader_id() != self.reader_id {
    return Err(
      @errors.RosError::protocol("the ACKNACK targets a different RTPS reader"),
    )
  }
  let bitmap = acknack.bitmap()
  let num_bits = acknack.num_bits().reinterpret_as_int()
  let mut first_error : @errors.RosError? = None
  for offset in 0..<num_bits {
    if !@rtps.bitmap_contains(bitmap, offset) {
      continue
    }
    let requested_sequence = acknack.bitmap_base() + offset.to_int64()
    if self.fragmented_history.search_by(fn(fragmented) {
        fragmented.sequence_number == requested_sequence
      })
      is Some(index) {
      for fragment in self.fragmented_history[index].fragments {
        if self.send_to_all_destinations(
            fragment.to_message(self.guid_prefix, self.vendor_id),
          )
          is Err(error) {
          match first_error {
            None => first_error = Some(error)
            Some(_) => ()
          }
        }
      }
      continue
    }
    for sample in self.history {
      if sample.writer_sequence_number() != requested_sequence {
        continue
      }
      if self.send_to_all_destinations(
          sample.to_message(self.guid_prefix, self.vendor_id),
        )
        is Err(error) {
        match first_error {
          None => first_error = Some(error)
          Some(_) => ()
        }
      }
    }
  }
  match first_error {
    Some(error) => Err(error)
    None => {
      self.discard_acknowledged(acknack.bitmap_base())
      Ok(())
    }
  }
}

///|
/// All requested retransmissions are attempted even if an earlier send fails;
/// the first send error is returned.
pub async fn ReliableDataWriter::handle_nackfrag(
  self : ReliableDataWriter,
  nackfrag : @rtps.NackFragSubmessage,
) -> Result[Unit, @errors.RosError] {
  if nackfrag.writer_id() != self.writer_id {
    return Err(
      @errors.RosError::protocol(
        "the NACK_FRAG targets a different RTPS writer",
      ),
    )
  }
  if nackfrag.reader_id() != self.reader_id {
    return Err(
      @errors.RosError::protocol(
        "the NACK_FRAG targets a different RTPS reader",
      ),
    )
  }
  let bitmap = nackfrag.bitmap()
  let num_bits = nackfrag.num_bits().reinterpret_as_int()
  let mut first_error : @errors.RosError? = None
  for fragmented in self.fragmented_history {
    if fragmented.sequence_number != nackfrag.writer_sequence_number() {
      continue
    }
    for offset in 0..<num_bits {
      if !@rtps.bitmap_contains(bitmap, offset) {
        continue
      }
      let fragment_number = nackfrag.bitmap_base().reinterpret_as_int() + offset
      if fragment_number < 1 || fragment_number > fragmented.fragments.length() {
        continue
      }
      let fragment = fragmented.fragments[fragment_number - 1]
      if self.send_to_all_destinations(
          fragment.to_message(self.guid_prefix, self.vendor_id),
        )
        is Err(error) {
        match first_error {
          None => first_error = Some(error)
          Some(_) => ()
        }
      }
    }
  }
  match first_error {
    Some(error) => Err(error)
    None => Ok(())
  }
}

///|
/// Receive one ACKNACK from the socket and retransmit its requested samples.
pub async fn ReliableDataWriter::receive_acknack(
  self : ReliableDataWriter,
) -> Result[(@rtps.AckNackSubmessage, @socket.Addr), @errors.RosError] {
  while true {
    let (message, source) = match receive_rtps_message(self.socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let destinations = match message.destination_contexts() {
      Ok(value) => value
      Err(_) => continue
    }
    let submessages = message.submessages()
    for index in 0..<submessages.length() {
      let submessage = submessages[index]
      if !transport_destination_matches(
          destinations[index],
          Some(self.guid_prefix),
        ) {
        continue
      }
      if submessage.id() != AckNack ||
        !self.acknack_targets(message, submessage) {
        continue
      }
      let acknack = match @rtps.AckNackSubmessage::from_submessage(submessage) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let prefix_matches = match self.reader_prefix {
        Some(prefix) => message.header().guid_prefix() == prefix
        None => true
      }
      if acknack.writer_id() != self.writer_id ||
        acknack.reader_id() != self.reader_id ||
        !prefix_matches {
        continue
      }
      match self.handle_acknack(acknack) {
        Ok(_) => return Ok((acknack, source))
        Err(message) => return Err(message)
      }
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("reliable writer stopped"))
  }
}

///|
/// Receive one NACK_FRAG and retransmit its requested fragments.
pub async fn ReliableDataWriter::receive_nackfrag(
  self : ReliableDataWriter,
) -> Result[(@rtps.NackFragSubmessage, @socket.Addr), @errors.RosError] {
  while true {
    let (message, source) = match receive_rtps_message(self.socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let destinations = match message.destination_contexts() {
      Ok(value) => value
      Err(_) => continue
    }
    let submessages = message.submessages()
    for index in 0..<submessages.length() {
      let submessage = submessages[index]
      if !transport_destination_matches(
          destinations[index],
          Some(self.guid_prefix),
        ) {
        continue
      }
      if submessage.id() != NackFrag {
        continue
      }
      let nackfrag = match
        @rtps.NackFragSubmessage::from_submessage(submessage) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let prefix_matches = match self.reader_prefix {
        Some(prefix) => message.header().guid_prefix() == prefix
        None => true
      }
      if nackfrag.writer_id() != self.writer_id ||
        nackfrag.reader_id() != self.reader_id ||
        !prefix_matches {
        continue
      }
      match self.handle_nackfrag(nackfrag) {
        Ok(_) => return Ok((nackfrag, source))
        Err(message) => return Err(message)
      }
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("reliable writer stopped"))
  }
}

///|
/// Receive either reliable-reader control message and retransmit its requests.
///
/// This is useful for an application task that shares one socket with the
/// writer: a fragmented sample may require both ACKNACK and NACK_FRAG handling.
pub async fn ReliableDataWriter::receive_control(
  self : ReliableDataWriter,
) -> Result[Unit, @errors.RosError] {
  while true {
    let (message, _) = match receive_rtps_message(self.socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match self.handle_control_message(message) {
      Ok(true) => return Ok(())
      Ok(false) => ()
      Err(message) => return Err(message)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("reliable writer stopped"))
  }
}

///|
/// Handle one control datagram when the caller owns socket dispatch.
pub async fn ReliableDataWriter::handle_control_message(
  self : ReliableDataWriter,
  message : @rtps.Message,
) -> Result[Bool, @errors.RosError] {
  let destinations = match message.destination_contexts() {
    Ok(value) => value
    Err(_) => return Ok(false)
  }
  let mut handled = false
  let submessages = message.submessages()
  for index in 0..<submessages.length() {
    let submessage = submessages[index]
    if !transport_destination_matches(
        destinations[index],
        Some(self.guid_prefix),
      ) {
      continue
    }
    match submessage.id() {
      AckNack => {
        if !self.acknack_targets(message, submessage) {
          continue
        }
        let acknack = match
          @rtps.AckNackSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        match self.handle_acknack(acknack) {
          Ok(_) => handled = true
          Err(message) => return Err(message)
        }
      }
      NackFrag => {
        let nackfrag = match
          @rtps.NackFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        let prefix_matches = match self.reader_prefix {
          Some(prefix) => message.header().guid_prefix() == prefix
          None => true
        }
        if nackfrag.writer_id() != self.writer_id ||
          nackfrag.reader_id() != self.reader_id ||
          !prefix_matches {
          continue
        }
        match self.handle_nackfrag(nackfrag) {
          Ok(_) => handled = true
          Err(message) => return Err(message)
        }
      }
      _ => ()
    }
  }
  Ok(handled)
}
