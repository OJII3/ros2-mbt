///|
/// DDSI-RTPS default port base.
pub const DDSI_PORT_BASE : Int32 = 7400

///|
/// DDSI-RTPS port gain between domain IDs.
pub const DDSI_DOMAIN_ID_GAIN : Int32 = 250

///|
/// DDSI-RTPS port gain between participant IDs.
pub const DDSI_PARTICIPANT_ID_GAIN : Int32 = 2

///|
/// DDSI-RTPS SPDP multicast port offset.
pub const DDSI_SPDP_MULTICAST_OFFSET : Int32 = 0

///|
/// DDSI-RTPS SPDP unicast port offset.
pub const DDSI_SPDP_UNICAST_OFFSET : Int32 = 10

///|
/// Default DDSI-RTPS IPv4 multicast address, 239.255.0.1.
pub const DDSI_DEFAULT_MULTICAST_IP : UInt32 = 0xEFFF0001

///|
/// DDSI-RTPS user-data multicast port offset.
pub const DDSI_USER_MULTICAST_OFFSET : Int32 = 1

///|
/// DDSI-RTPS user-data unicast port offset.
pub const DDSI_USER_UNICAST_OFFSET : Int32 = 11

///|
/// Convert a UDP address into an RTPS UDP locator.
pub fn ddsi_udp_locator(
  address : @socket.Addr,
) -> Result[@core.Locator, @errors.RosError] {
  let ip = match address.ip {
    Ipv4(ip) => ip
    Ipv6(_, ..) =>
      return Err(
        @errors.RosError::unsupported(
          "only UDP/IPv4 RTPS locators are supported",
        ),
      )
  }
  @core.Locator::udp_v4(
    Bytes::from_array([
      (ip >> 24).to_byte(),
      (ip >> 16).to_byte(),
      (ip >> 8).to_byte(),
      ip.to_byte(),
    ]),
    address.port.to_uint(),
  )
}

///|
fn ddsi_port(
  domain_id : UInt32,
  offset : Int32,
) -> Result[Int32, @errors.RosError] {
  let domain = domain_id.reinterpret_as_int()
  if domain < 0 || offset < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDSI-RTPS domain or participant ID is out of range",
      ),
    )
  }
  let port = DDSI_PORT_BASE + domain * DDSI_DOMAIN_ID_GAIN + offset
  if port < 1 || port > 65535 {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDSI-RTPS port is outside the UDP port range",
      ),
    )
  }
  Ok(port)
}

///|
/// Return the default SPDP multicast port for a DDS domain.
pub fn ddsi_spdp_multicast_port(
  domain_id : UInt32,
) -> Result[Int32, @errors.RosError] {
  ddsi_port(domain_id, DDSI_SPDP_MULTICAST_OFFSET)
}

///|
/// Return the default SPDP unicast port for a domain and participant ID.
pub fn ddsi_spdp_unicast_port(
  domain_id : UInt32,
  participant_id : UInt32,
) -> Result[Int32, @errors.RosError] {
  let participant = participant_id.reinterpret_as_int()
  if participant < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDSI-RTPS participant ID is out of range",
      ),
    )
  }
  ddsi_port(
    domain_id,
    DDSI_SPDP_UNICAST_OFFSET + participant * DDSI_PARTICIPANT_ID_GAIN,
  )
}

///|
/// Return the default user-data multicast port for a DDS domain.
pub fn ddsi_user_multicast_port(
  domain_id : UInt32,
) -> Result[Int32, @errors.RosError] {
  ddsi_port(domain_id, DDSI_USER_MULTICAST_OFFSET)
}

///|
/// Return the default user-data unicast port for a domain and participant ID.
pub fn ddsi_user_unicast_port(
  domain_id : UInt32,
  participant_id : UInt32,
) -> Result[Int32, @errors.RosError] {
  let participant = participant_id.reinterpret_as_int()
  if participant < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDSI-RTPS participant ID is out of range",
      ),
    )
  }
  ddsi_port(
    domain_id,
    DDSI_USER_UNICAST_OFFSET + participant * DDSI_PARTICIPANT_ID_GAIN,
  )
}

///|
/// Return the default SPDP multicast destination for a DDS domain.
pub fn ddsi_default_spdp_multicast_addr(
  domain_id : UInt32,
) -> Result[@socket.Addr, @errors.RosError] {
  let port = match ddsi_spdp_multicast_port(domain_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(udp_ipv4_addr(DDSI_DEFAULT_MULTICAST_IP, port))
}

///|
/// Return the default SPDP unicast address for an IPv4 participant.
pub fn ddsi_default_spdp_unicast_addr(
  domain_id : UInt32,
  participant_id : UInt32,
  ip : UInt32,
) -> Result[@socket.Addr, @errors.RosError] {
  let port = match ddsi_spdp_unicast_port(domain_id, participant_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(udp_ipv4_addr(ip, port))
}

///|
/// Return the default user-data multicast address for a DDS domain.
pub fn ddsi_default_user_multicast_addr(
  domain_id : UInt32,
) -> Result[@socket.Addr, @errors.RosError] {
  let port = match ddsi_user_multicast_port(domain_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(udp_ipv4_addr(DDSI_DEFAULT_MULTICAST_IP, port))
}

///|
/// Return the default user-data unicast address for an IPv4 participant.
pub fn ddsi_default_user_unicast_addr(
  domain_id : UInt32,
  participant_id : UInt32,
  ip : UInt32,
) -> Result[@socket.Addr, @errors.RosError] {
  let port = match ddsi_user_unicast_port(domain_id, participant_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(udp_ipv4_addr(ip, port))
}

///|
/// Bind to the DDSI-RTPS SPDP multicast port for a domain.
pub async fn Udp::ddsi_spdp_multicast(
  domain_id : UInt32,
  interface_addr? : @socket.IpAddr,
) -> Result[Udp, @errors.RosError] {
  let address = match ddsi_default_spdp_multicast_addr(domain_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Udp::multicast(address, interface_addr?)
}

///|
/// Bind to a DDSI-RTPS SPDP unicast port.
pub async fn Udp::ddsi_spdp_unicast(
  domain_id : UInt32,
  participant_id : UInt32,
  ip : UInt32,
) -> Result[Udp, @errors.RosError] {
  let address = match
    ddsi_default_spdp_unicast_addr(domain_id, participant_id, ip) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Udp::bind(address)
}

///|
/// Bind to the DDSI-RTPS user-data multicast port for a domain.
pub async fn Udp::ddsi_user_multicast(
  domain_id : UInt32,
  interface_addr? : @socket.IpAddr,
) -> Result[Udp, @errors.RosError] {
  let address = match ddsi_default_user_multicast_addr(domain_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Udp::multicast(address, interface_addr?)
}

///|
/// Bind to a DDSI-RTPS user-data unicast port.
pub async fn Udp::ddsi_user_unicast(
  domain_id : UInt32,
  participant_id : UInt32,
  ip : UInt32,
) -> Result[Udp, @errors.RosError] {
  let address = match
    ddsi_default_user_unicast_addr(domain_id, participant_id, ip) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Udp::bind(address)
}
