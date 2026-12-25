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
  @core.ddsi_udp_locator_v4(ip, address.port.to_uint())
}

///|
/// Return the default SPDP multicast address for a DDS domain.
pub fn ddsi_default_spdp_multicast_addr(
  domain_id : UInt32,
) -> Result[@socket.Addr, @errors.RosError] {
  let port = match @core.ddsi_spdp_multicast_port(domain_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(udp_ipv4_addr(@core.DDSI_DEFAULT_MULTICAST_IP, port))
}

///|
/// Return the default SPDP unicast address for an IPv4 participant.
pub fn ddsi_default_spdp_unicast_addr(
  domain_id : UInt32,
  participant_id : UInt32,
  ip : UInt32,
) -> Result[@socket.Addr, @errors.RosError] {
  let port = match @core.ddsi_spdp_unicast_port(domain_id, participant_id) {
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
  let port = match @core.ddsi_user_multicast_port(domain_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(udp_ipv4_addr(@core.DDSI_DEFAULT_MULTICAST_IP, port))
}

///|
/// Return the default user-data unicast address for an IPv4 participant.
pub fn ddsi_default_user_unicast_addr(
  domain_id : UInt32,
  participant_id : UInt32,
  ip : UInt32,
) -> Result[@socket.Addr, @errors.RosError] {
  let port = match @core.ddsi_user_unicast_port(domain_id, participant_id) {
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
