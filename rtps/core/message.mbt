///|
#derive(Eq, Debug)
struct Message {
  header : Header
  submessages : Array[Submessage]
}

///|
pub extend Message with Eq::{not_equal, equal}

///|
pub extend Message with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn Message::new(header : Header) -> Message {
  { header, submessages: [], }
}

///|
pub fn Message::add(self : Message, submessage : Submessage) -> Unit {
  self.submessages.push(submessage)
}

///|
pub fn Message::header(self : Message) -> Header {
  self.header
}

///|
pub fn Message::submessages(self : Message) -> Array[Submessage] {
  self.submessages.copy()
}

///|
pub fn Message::submessages_view(self : Message) -> ArrayView[Submessage] {
  self.submessages.exact_view()
}

///|
pub fn Message::with_destination_guid_prefix(
  self : Message,
  guid_prefix : GuidPrefix,
) -> Message {
  let message = Message::new(self.header)
  message.submessages.reserve_capacity(self.submessages.length() + 1)
  message.add(InfoDestinationSubmessage::new(guid_prefix).to_submessage())
  for submessage in self.submessages {
    message.add(submessage)
  }
  message
}

///|
/// Return the INFO_DST context that applies at each submessage position.
///
/// The returned array has one entry per submessage. An entry is `None` when
/// no INFO_DST has appeared yet, and otherwise contains the most recent
/// destination prefix.
pub fn Message::destination_contexts(
  self : Message,
) -> Result[Array[GuidPrefix?], @errors.RosError] {
  let destinations : Array[GuidPrefix?] = []
  let mut destination : GuidPrefix? = None
  for submessage in self.submessages {
    if submessage.id() == InfoDestination {
      let info = match InfoDestinationSubmessage::from_submessage(submessage) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      destination = Some(info.guid_prefix())
    }
    destinations.push(destination)
  }
  Ok(destinations)
}

///|
#trust_unsafe
pub fn Message::to_bytes(self : Message) -> Result[Bytes, @errors.RosError] {
  let mut capacity = HEADER_LENGTH
  for index in 0..<self.submessages.length() {
    let payload_length = self.submessages[index].payload.length()
    if payload_length > 0xFFFF {
      return Err(
        @errors.RosError::capacity_exceeded(
          "an RTPS submessage payload cannot exceed 65535 bytes",
        ),
      )
    }
    capacity += SUBMESSAGE_HEADER_LENGTH + payload_length
    if index + 1 < self.submessages.length() {
      let remainder = (SUBMESSAGE_HEADER_LENGTH + payload_length) % 4
      if remainder != 0 {
        capacity += SUBMESSAGE_HEADER_LENGTH + 4 - remainder
      }
    }
  }
  let bytes = FixedArray::make(capacity, b'\x00')
  self.header.write_to_array(bytes, 0)
  let mut offset = HEADER_LENGTH
  for index in 0..<self.submessages.length() {
    let submessage = self.submessages[index]
    let payload_length = submessage.payload.length()
    bytes[offset] = submessage.id.to_byte()
    bytes[offset + 1] = submessage.flags
    if (submessage.flags & SUBMESSAGE_FLAG_LITTLE_ENDIAN) != 0 {
      bytes.unsafe_write_uint16_le(offset + 2, payload_length.to_uint16())
    } else {
      bytes.unsafe_write_uint16_be(offset + 2, payload_length.to_uint16())
    }
    bytes.blit_from_bytesview(
      offset + SUBMESSAGE_HEADER_LENGTH,
      submessage.payload,
    )
    offset += SUBMESSAGE_HEADER_LENGTH + payload_length
    if index + 1 < self.submessages.length() {
      let remainder = (SUBMESSAGE_HEADER_LENGTH + payload_length) % 4
      if remainder != 0 {
        let padding_length = 4 - remainder
        bytes[offset] = Pad.to_byte()
        bytes[offset + 1] = SUBMESSAGE_FLAG_LITTLE_ENDIAN
        bytes.unsafe_write_uint16_le(offset + 2, padding_length.to_uint16())
        offset += SUBMESSAGE_HEADER_LENGTH + padding_length
      }
    }
  }
  Ok(Bytes::from_array(bytes.unsafe_view(start=0, end=capacity)))
}

///|
/// Parse a datagram while keeping views into `input`. No submessage payload is
/// copied: later changes to the underlying input bytes are reflected by the
/// message, and every submessage keeps the entire input datagram alive.
pub fn Message::from_bytes(input : Bytes) -> Result[Message, @errors.RosError] {
  let header = match Header::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message = Message::new(header)
  let view = input.exact_view()
  let mut offset = HEADER_LENGTH
  while offset < view.length() {
    let parsed = match Submessage::from_bytes_at(view, offset) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (submessage, consumed) = parsed
    if consumed <= 0 {
      return Err(@errors.RosError::protocol("RTPS parser consumed no bytes"))
    }
    message.add(submessage)
    offset += consumed
  }
  Ok(message)
}
