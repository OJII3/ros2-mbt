///|
/// A minimal reliable RTPS DataWriter with an in-memory history.
///
/// The caller drives HEARTBEAT transmission and passes decoded ACKNACKs to
/// `handle_acknack`. This keeps scheduling and socket receive ownership in the
/// application while providing the wire-level retransmission primitive.
/// Keep each fragment below common UDP payload limits, including RTPS headers.
const RELIABLE_WRITER_FRAGMENT_SIZE : Int32 = 1200

///|
struct ReliableFragmentedWrite {
  sequence_number : Int64
  fragments : Array[@rtps.DataFragSubmessage]
}

///|
fn reliable_writer_data_fits_datagram(data : @rtps.DataSubmessage) -> Bool {
  data.to_payload().length() + 4 + 20 <= RELIABLE_WRITER_FRAGMENT_SIZE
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
/// Check the entity IDs before parsing a control message from a shared socket.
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
/// Add the remote participant destination when this writer targets a discovered endpoint.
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
/// Send one message to every destination, attempting all destinations even
/// after a failure and returning the first send error.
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
/// Release samples cumulatively acknowledged before the ACKNACK bitmap base.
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
/// Send one sample, retain it in the reliable writer history, and return its
/// RTPS sample identity.
///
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
/// Send a DATA sample and retain it for ACKNACK retransmission.
async fn ReliableDataWriter::write_data(
  self : ReliableDataWriter,
  data : @rtps.DataSubmessage,
) -> Result[@rtps.SampleIdentity, @errors.RosError] {
  let identity = match data.sample_identity(self.guid_prefix) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reliable_writer_data_fits_datagram(data) {
    let fragments = match data.fragment_data(RELIABLE_WRITER_FRAGMENT_SIZE) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    // Commit the complete sample before the first send attempt. A failure
    // midway still leaves every fragment retransmittable and consumes the
    // sequence number instead of reusing it for a different payload.
    self.history.push(data)
    self.fragmented_history.push({
      sequence_number: data.writer_sequence_number(),
      fragments,
    })
    self.next_sequence_number = data.writer_sequence_number() + 1L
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
      Some(error) => return Err(error)
      None => return Ok(identity)
    }
  }
  // Record the sample and advance the sequence before sending so a partial
  // send failure cannot reuse this sequence number or lose retransmission
  // state.
  self.history.push(data)
  self.next_sequence_number = data.writer_sequence_number() + 1L
  match
    self.send_to_all_destinations(
      data.to_message(self.guid_prefix, self.vendor_id),
    ) {
    Ok(_) => Ok(identity)
    Err(error) => Err(error)
  }
}

///|
/// Announce the currently retained sequence range to every destination.
///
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
/// Retransmit the sequence numbers selected by an ACKNACK bitmap to every
/// destination.
///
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
/// Retransmit fragments selected by a NACK_FRAG bitmap to every destination.
///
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
