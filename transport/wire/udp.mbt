///|
/// Maximum size of one UDP datagram accepted by the RTPS transport.
pub const MAX_DATAGRAM_SIZE : Int32 = 65535

///|
/// Create a UDP/IPv4 socket address from the host-order IPv4 integer used by
/// RTPS locators.
pub fn udp_ipv4_addr(ip : UInt32, port : Int32) -> @socket.Addr {
  Addr(@socket.IpAddr::v4(ip), port.to_uint16())
}

///|
/// A UDP datagram socket boundary shared by RTPS transport layers.
///
/// The wrapper exposes only socket lifecycle, addressing, and raw datagram I/O.
/// RTPS serialization and protocol policy live in the layers above it.
pub struct Udp {
  priv server : @socket.UdpServer
  priv receive_buffer : FixedArray[Byte]
  priv send_lock : @async.Mutex
}

///|
/// Bind a UDP socket to an address.
/// Return bind failures as `Err`.
pub async fn Udp::bind(addr : @socket.Addr) -> Result[Udp, @errors.RosError] {
  Ok({
    server: UdpServer(addr),
    receive_buffer: FixedArray::make(MAX_DATAGRAM_SIZE, 0),
    send_lock: Mutex(),
  }) catch {
    _ => Err(@errors.RosError::io("could not bind UDP socket"))
  }
}

///|
/// Bind a socket that receives only the specified multicast group.
/// Return bind failures as `Err`.
pub async fn Udp::multicast(
  group : @socket.Addr,
  interface_addr? : @socket.IpAddr,
) -> Result[Udp, @errors.RosError] {
  Ok({
    server: @socket.UdpServer::multicast(group, interface_addr?),
    receive_buffer: FixedArray::make(MAX_DATAGRAM_SIZE, 0),
    send_lock: Mutex(),
  }) catch {
    _ => Err(@errors.RosError::io("could not bind UDP multicast socket"))
  }
}

///|
/// Select the IPv4 interface used when sending multicast packets.
pub fn Udp::set_multicast_interface(
  self : Udp,
  interface_addr : @socket.IpAddr,
) -> Result[Unit, @errors.RosError] {
  try {
    self.server.set_multicast_interface(interface_addr)
    Ok(())
  } catch {
    _ =>
      Err(@errors.RosError::io("could not select the UDP multicast interface"))
  }
}

///|
/// Return the address selected by the operating system.
pub fn Udp::local_addr(self : Udp) -> @socket.Addr {
  self.server.local_addr()
}

///|
/// Return the bound IPv4 address as an RTPS UDP locator.
pub fn Udp::local_unicast_locator(
  self : Udp,
) -> Result[@rtps.Locator, @errors.RosError] {
  ddsi_udp_locator(self.local_addr())
}

///|
/// Join a multicast group on a regular UDP server.
pub fn Udp::join_multicast_group(
  self : Udp,
  group : @socket.IpAddr,
) -> Result[Unit, @errors.RosError] {
  try {
    self.server.join_multicast_group(group)
    Ok(())
  } catch {
    _ => Err(@errors.RosError::io("could not join UDP multicast group"))
  }
}

///|
/// Send one complete UDP datagram.
///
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
    _ => Err(@errors.RosError::io("could not send a UDP datagram"))
  }
}

///|
/// Receive one complete UDP datagram and its source address.
pub async fn Udp::receive(self : Udp) -> (Bytes, @socket.Addr) {
  let (length, source) = self.server.recv_into(self.receive_buffer.mut_view())
  (Bytes::from_array(self.receive_buffer[:length]), source)
}

///|
/// Close the underlying socket.
///
/// Only the code that bound or created the socket owns it and should call this.
/// Protocol endpoints and sessions that receive a socket borrow it and never
/// close it; `DiscoverySession`/`DiscoveryService` are the discovery-socket
/// owners and close the sockets handed to them.
pub fn Udp::close(self : Udp) -> Unit {
  self.server.close()
}

///|
/// Convert an RTPS UDP/IPv4 locator into a UDP address.
///
/// Locators of other transport kinds and locators with an invalid port
/// (zero or above 65535) are rejected.
pub fn udp_locator_to_addr(
  locator : @rtps.Locator,
) -> Result[@socket.Addr, @errors.RosError] {
  if locator.kind() != @rtps.LOCATOR_KIND_UDP_V4 {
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
/// Convert all supported UDP/IPv4 locators, ignoring other transport kinds.
fn udp_locator_to_addrs(
  locators : Array[@rtps.Locator],
) -> Result[Array[@socket.Addr], @errors.RosError] {
  let addresses : Array[@socket.Addr] = []
  for locator in locators {
    if locator.kind() != @rtps.LOCATOR_KIND_UDP_V4 {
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
