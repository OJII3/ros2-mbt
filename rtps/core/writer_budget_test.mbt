///|
test "reliable writer fragment size fits IPv4 UDP payload budget" {
  assert_true(
    @core.RELIABLE_WRITER_FRAGMENT_SIZE +
    @core.RELIABLE_WRITER_FRAGMENT_DATAGRAM_OVERHEAD <=
    @core.IPV4_UDP_PAYLOAD_BUDGET,
  )
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let fragment = @core.DataFragSubmessage::new(
    @core.EntityId::unknown(),
    @core.EntityId::unknown(),
    1L,
    1U,
    1U.to_uint16(),
    @core.RELIABLE_WRITER_FRAGMENT_SIZE.to_uint16(),
    @core.RELIABLE_WRITER_FRAGMENT_SIZE.reinterpret_as_uint(),
    Bytes::make(@core.RELIABLE_WRITER_FRAGMENT_SIZE, 0).exact_view(),
  ).unwrap()
  let message = fragment
    .to_message(prefix, @core.VendorId::new(1, 15))
    .with_destination_guid_prefix(prefix)
  assert_true(
    message.to_bytes().unwrap().length() <= @core.IPV4_UDP_PAYLOAD_BUDGET,
  )
}

///|
test "best-effort data fit check uses the fragment budget" {
  let reader_id = @core.EntityId::unknown()
  let writer_id = @core.EntityId::unknown()
  let max_payload = @core.RELIABLE_WRITER_FRAGMENT_SIZE -
    @core.DATA_FIXED_BODY_LENGTH -
    @core.RELIABLE_WRITER_DATA_DATAGRAM_OVERHEAD
  let fits = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    1L,
    Bytes::make(max_payload, 0).exact_view(),
  )
  assert_true(@core.reliable_writer_data_fits_datagram(fits))
  let overflows = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    1L,
    Bytes::make(max_payload + 1, 0).exact_view(),
  )
  assert_true(!@core.reliable_writer_data_fits_datagram(overflows))
}
