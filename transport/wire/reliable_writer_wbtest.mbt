///|
test "reliable writer fragment size fits IPv4 UDP payload budget" {
  assert_true(
    RELIABLE_WRITER_FRAGMENT_SIZE + RELIABLE_WRITER_FRAGMENT_DATAGRAM_OVERHEAD <=
    IPV4_UDP_PAYLOAD_BUDGET,
  )
  let prefix = @rtps.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let fragment = @rtps.DataFragSubmessage::new(
    @rtps.EntityId::unknown(),
    @rtps.EntityId::unknown(),
    1L,
    1U,
    1U.to_uint16(),
    RELIABLE_WRITER_FRAGMENT_SIZE.to_uint16(),
    RELIABLE_WRITER_FRAGMENT_SIZE.reinterpret_as_uint(),
    Bytes::make(RELIABLE_WRITER_FRAGMENT_SIZE, 0),
  ).unwrap()
  let message = fragment
    .to_message(prefix, @rtps.VendorId::new(1, 15))
    .with_destination_guid_prefix(prefix)
  assert_true(message.to_bytes().unwrap().length() <= IPV4_UDP_PAYLOAD_BUDGET)
}
