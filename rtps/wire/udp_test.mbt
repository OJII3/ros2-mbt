///|
async test "UDP binds an ephemeral loopback port" {
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let address = socket.local_addr()
  assert_eq(address.ip, @socket.IpAddr::v4(0x7F000001U))
  assert_true(address.port > 0)
  socket.close()
}

///|
async test "UDP bind reports an address-in-use error" {
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  assert_true(@wire.Udp::bind(socket.local_addr()) is Err(_))
}

///|
async test "UDP bind error helper distinguishes collisions from other failures" {
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let collision = match @wire.Udp::bind(socket.local_addr()) {
    Err(error) => error
    Ok(other) => {
      other.close()
      fail("expected binding the same address to fail")
    }
  }
  assert_true(@wire.udp_bind_error_is_address_in_use(collision))
  assert_true(collision.message().contains("address already in use"))
  assert_true(collision.source_error() is Some(_))
  let other = match @wire.Udp::bind(@wire.udp_ipv4_addr(0xC0000201U, 0)) {
    Err(error) => error
    Ok(other) => {
      other.close()
      fail("expected binding an unassigned IPv4 address to fail")
    }
  }
  assert_false(@wire.udp_bind_error_is_address_in_use(other))
  assert_true(other.message().contains("could not bind UDP socket"))
  assert_true(other.source_error() is Some(_))
}

///|
async test "UDP exposes its bound address as an RTPS locator" {
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let locator = match socket.local_unicast_locator() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(locator.kind(), @core.LOCATOR_KIND_UDP_V4)
  assert_eq(locator.port(), socket.local_addr().port.to_uint())
  assert_eq(locator.address()[12], 0x7F)
  assert_eq(locator.address()[15], 0x01)
  socket.close()
}

///|
async test "UDP multicast sockets can use an explicit IPv4 interface" {
  let loopback = @wire.udp_ipv4_addr(0x7F000001U, 0)
  let loopback_interface = @socket.IpAddr::v4(0x7F000001U)
  let receiver = @wire.Udp::multicast(
    @wire.udp_ipv4_addr(0xEFFF2A01U, 0),
    interface_addr=loopback_interface,
  ).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(loopback).unwrap()
  defer sender.close()
  assert_eq(sender.set_multicast_interface(loopback_interface), Ok(()))
  sender.close()
  receiver.close()
}

///|
async test "UDP DDSI constructors reject invalid domains before binding" {
  assert_true(@wire.Udp::ddsi_spdp_unicast(300, 0, 0x7F000001U) is Err(_))
  assert_true(@wire.Udp::ddsi_user_unicast(300, 0, 0x7F000001U) is Err(_))
}

///|
async test "UDP sends and receives one datagram" {
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  sender.send_to(b"RTPS", receiver.local_addr()).unwrap()
  let (payload, source) = test_receive(() => receiver.receive())
  assert_eq(payload, b"RTPS")
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  sender.close()
  receiver.close()
}

///|
test "UDP locator conversion reports structured errors" {
  let unsupported = @core.Locator::new(
    @core.LOCATOR_KIND_UDP_V6,
    7400U,
    Bytes::make(16, 0),
  ).unwrap()
  match @wire.udp_locator_to_addr(unsupported) {
    Err(error) => assert_eq(error.kind(), Unsupported)
    Ok(_) => fail("expected non-UDP locator to be unsupported")
  }
  let invalid_port = @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 0U).unwrap()
  match @wire.udp_locator_to_addr(invalid_port) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("expected zero UDP port to fail")
  }
}

///|
async test "malformed RTPS datagrams preserve structured protocol errors" {
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  sender.send_to(b"not RTPS", receiver.local_addr()).unwrap()
  let (datagram, _) = match
    test_receive(() => @wire.receive_rtps_datagram(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  match datagram {
    Malformed(error) => assert_eq(error.kind(), Protocol)
    Decoded(_) => fail("expected malformed datagram to be classified")
  }
}

///|
async test "UDP sends and receives one RTPS message" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let header = @core.Header::new(prefix, @core.VendorId::new(1, 15))
  let message = @core.Message::new(header)
  message.add(@core.Submessage::new(Data, 0x05, b"payload"))
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer sender.close()
  match @wire.send_rtps_message(sender, message, receiver.local_addr()) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let (decoded, source) = match
    test_receive(() => @wire.receive_rtps_message(receiver)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded, message)
  assert_eq(source.ip, @socket.IpAddr::v4(0x7F000001U))
  sender.close()
  receiver.close()
}

///|
async test "UDP send failures return structured Io errors" {
  let receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer receiver.close()
  let sender = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  sender.close()
  let destination = receiver.local_addr()
  match sender.send_to(b"closed", destination) {
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_true(error.message().contains("UDP"))
      // The operating-system error is kept, not flattened into the message.
      assert_true(error.source_error() is Some(_))
      match error.cause() {
        Some(cause) => assert_eq(cause.kind(), Io)
        None => fail("a send failure keeps the error it wrapped")
      }
    }
    Ok(_) => fail("expected sending on a closed UDP socket to fail")
  }
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let message = @core.Message::new(
    @core.Header::new(prefix, @core.VendorId::new(1, 15)),
  )
  match @wire.send_rtps_message(sender, message, destination) {
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_true(error.message().contains("UDP"))
      assert_true(error.source_error() is Some(_))
      match error.cause() {
        Some(cause) => assert_eq(cause.kind(), Io)
        None => fail("an RTPS send failure keeps the error it wrapped")
      }
    }
    Ok(_) => fail("expected sending an RTPS message on a closed socket to fail")
  }
}
