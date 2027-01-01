///|
pub const MAX_DATAGRAM_SIZE : Int32 = 65535

///|
/// Create a UDP/IPv4 socket address from the host-order IPv4 integer used by
/// RTPS locators.
pub fn udp_ipv4_addr(ip : UInt32, port : Int32) -> @socket.Addr {
  Addr(@socket.IpAddr::v4(ip), port.to_uint16())
}

///|
pub struct Udp {
  priv server : @socket.UdpServer
  priv receive_buffer : FixedArray[Byte]
  priv send_lock : @async.Mutex
}

///|
fn wire_io_error(context : String, err : Error) -> @errors.RosError {
  @errors.RosError::wrap(@errors.RosError::from_error(Io, err), Io, context)
}

///|
fn bind_error_is_address_in_use(err : Error) -> Bool {
  match err {
    @os_error.OsError(_, raw_code~, ..) =>
      // EADDRINUSE on Linux, macOS/BSD, and Windows respectively.
      raw_code == 98 || raw_code == 48 || raw_code == 10048
    _ => false
  }
}

///|
/// Return whether an error from `Udp::bind` indicates that the address is
/// already in use by another socket. Other bind failures (invalid addresses,
/// permissions, resource exhaustion) return `false`.
pub fn udp_bind_error_is_address_in_use(error : @errors.RosError) -> Bool {
  error.kind() == Io && error.message().contains("address already in use")
}

///|
/// Return bind failures as `Err`; address-in-use failures are reported with a
/// stable message so callers can distinguish them from other bind failures.
pub async fn Udp::bind(addr : @socket.Addr) -> Result[Udp, @errors.RosError] {
  Ok({
    server: UdpServer(addr),
    receive_buffer: FixedArray::make(MAX_DATAGRAM_SIZE, 0),
    send_lock: Mutex(),
  }) catch {
    err if bind_error_is_address_in_use(err) =>
      Err(
        @errors.RosError::wrap(
          @errors.RosError::from_error(Io, err),
          Io,
          "could not bind UDP socket: address already in use",
        ),
      )
    err =>
      Err(
        @errors.RosError::wrap(
          @errors.RosError::from_error(Io, err),
          Io,
          "could not bind UDP socket",
        ),
      )
  }
}

///|
pub async fn Udp::multicast(
  group : @socket.Addr,
  interface_addr? : @socket.IpAddr,
) -> Result[Udp, @errors.RosError] {
  Ok({
    server: @socket.UdpServer::multicast(group, interface_addr?),
    receive_buffer: FixedArray::make(MAX_DATAGRAM_SIZE, 0),
    send_lock: Mutex(),
  }) catch {
    err =>
      Err(
        @errors.RosError::wrap(
          @errors.RosError::from_error(Io, err),
          Io,
          "could not bind UDP multicast socket",
        ),
      )
  }
}

///|
pub fn Udp::set_multicast_interface(
  self : Udp,
  interface_addr : @socket.IpAddr,
) -> Result[Unit, @errors.RosError] {
  try {
    self.server.set_multicast_interface(interface_addr)
    Ok(())
  } catch {
    err =>
      Err(wire_io_error("could not select the UDP multicast interface", err))
  }
}

///|
pub fn Udp::local_addr(self : Udp) -> @socket.Addr {
  self.server.local_addr()
}

///|
pub fn Udp::local_unicast_locator(
  self : Udp,
) -> Result[@core.Locator, @errors.RosError] {
  ddsi_udp_locator(self.local_addr())
}

///|
pub fn Udp::join_multicast_group(
  self : Udp,
  group : @socket.IpAddr,
) -> Result[Unit, @errors.RosError] {
  try {
    self.server.join_multicast_group(group)
    Ok(())
  } catch {
    err => Err(wire_io_error("could not join UDP multicast group", err))
  }
}

///|
/// Sends on the same socket are serialized. Operating-system or socket send
/// failures are returned as structured `Io` errors.
pub async fn Udp::send_to(
  self : Udp,
  payload : Bytes,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  self.send_lock.acquire()
  defer self.send_lock.release()
  try {
    self.server.send(payload, destination)
    Ok(())
  } catch {
    err => Err(wire_io_error("could not send a UDP datagram", err))
  }
}

///|
pub async fn Udp::receive(self : Udp) -> (Bytes, @socket.Addr) {
  let (length, source) = self.server.recv_into(self.receive_buffer.mut_view())
  (Bytes::from_array(self.receive_buffer[:length]), source)
}

///|
/// Only the code that bound or created the socket owns it and should call this.
/// Protocol endpoints and sessions that receive a socket borrow it and never
/// close it.
pub fn Udp::close(self : Udp) -> Unit {
  self.server.close()
}

///|
/// Locators of other transport kinds and locators with an invalid port
/// (zero or above 65535) are rejected.
pub fn udp_locator_to_addr(
  locator : @core.Locator,
) -> Result[@socket.Addr, @errors.RosError] {
  if locator.kind() != @core.LOCATOR_KIND_UDP_V4 {
    return Err(
      @errors.RosError::unsupported("only UDP/IPv4 RTPS locators are supported"),
    )
  }
  if locator.port() == 0U || locator.port() > 65535U {
    return Err(
      @errors.RosError::invalid_argument("invalid UDP destination port"),
    )
  }
  let address = locator.address()
  let ip : UInt32 = (address[12].to_int().reinterpret_as_uint() << 24) |
    (address[13].to_int().reinterpret_as_uint() << 16) |
    (address[14].to_int().reinterpret_as_uint() << 8) |
    address[15].to_int().reinterpret_as_uint()
  Ok(udp_ipv4_addr(ip, locator.port().reinterpret_as_int()))
}

///|
/// Convert every supported UDP/IPv4 locator to a socket address. Unsupported
/// locator kinds are skipped; invalid ports are rejected.
pub fn udp_locators_to_addrs(
  locators : Array[@core.Locator],
) -> Result[Array[@socket.Addr], @errors.RosError] {
  let addresses : Array[@socket.Addr] = []
  for locator in locators {
    if locator.kind() != @core.LOCATOR_KIND_UDP_V4 {
      continue
    }
    addresses.push(
      match udp_locator_to_addr(locator) {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    )
  }
  if addresses.length() == 0 {
    return Err(
      @errors.RosError::not_found(
        "no supported UDP/IPv4 locators were advertised",
      ),
    )
  }
  Ok(addresses)
}
