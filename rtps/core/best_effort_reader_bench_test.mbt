///|
test "bench best-effort reader state 512 DATA messages" (b : @bench.T) {
  let reader_id = @core.EntityId::new(b"rdr", 0x04).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0x03).unwrap()
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let payload = Bytes::make(64, 0x2A)
  let messages : Array[@core.Message] = []
  for index in 0..<512 {
    let data = @core.DataSubmessage::new(
      reader_id,
      writer_id,
      (index + 1).to_int64(),
      payload.exact_view(),
    )
    let message = @core.Message::new(
      @core.Header::new(prefix, @core.VendorId::new(1, 15)),
    )
    message.add(data.to_submessage())
    messages.push(message)
  }
  b.bench(fn() {
    let state = @core.DataReaderState::new({
      reader_id,
      writer_id,
      writer_prefix: Some(prefix),
      participant_prefix: None,
    })
    let mut accepted = 0
    for message in messages {
      if state.handle_message(message).unwrap() is Some(_) {
        accepted += 1
      }
    }
    b.keep(accepted)
  })
}
