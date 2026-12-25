///|
/// IPv4 MTU used to size RTPS datagrams.
pub const IPV4_MTU : Int32 = 1500

///|
/// IPv4 header length in bytes.
pub const IPV4_HEADER_LENGTH : Int32 = 20

///|
/// UDP header length in bytes.
pub const UDP_HEADER_LENGTH : Int32 = 8

///|
/// Maximum UDP payload carried by one IPv4 datagram.
pub const IPV4_UDP_PAYLOAD_BUDGET : Int32 = IPV4_MTU -
  IPV4_HEADER_LENGTH -
  UDP_HEADER_LENGTH

///|
/// Length of the INFO_DST submessage body in bytes.
pub const RTPS_INFO_DESTINATION_BODY_LENGTH : Int32 = 12

///|
/// Per-datagram overhead of a fragmented RTPS DATA_FRAG message.
pub const RELIABLE_WRITER_FRAGMENT_DATAGRAM_OVERHEAD : Int32 = HEADER_LENGTH +
  SUBMESSAGE_HEADER_LENGTH +
  DATA_FRAG_FIXED_BODY_LENGTH +
  SUBMESSAGE_HEADER_LENGTH +
  RTPS_INFO_DESTINATION_BODY_LENGTH

///|
/// Safety headroom reserved below the IPv4 UDP payload budget.
pub const RELIABLE_WRITER_FRAGMENT_DATAGRAM_HEADROOM : Int32 = 200

///|
/// Per-datagram overhead of an unfragmented RTPS DATA message.
pub const RELIABLE_WRITER_DATA_DATAGRAM_OVERHEAD : Int32 = HEADER_LENGTH +
  SUBMESSAGE_HEADER_LENGTH

///|
/// Default fragment size for writers that fill an IPv4 UDP datagram.
pub const RELIABLE_WRITER_FRAGMENT_SIZE : Int32 = IPV4_UDP_PAYLOAD_BUDGET -
  RELIABLE_WRITER_FRAGMENT_DATAGRAM_OVERHEAD -
  RELIABLE_WRITER_FRAGMENT_DATAGRAM_HEADROOM

///|
/// Return whether one DATA payload fits an unfragmented datagram.
pub fn reliable_writer_data_fits_datagram(data : DataSubmessage) -> Bool {
  data.to_payload_length() + RELIABLE_WRITER_DATA_DATAGRAM_OVERHEAD <=
  RELIABLE_WRITER_FRAGMENT_SIZE
}
