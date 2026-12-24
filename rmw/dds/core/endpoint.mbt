///|
/// Return whether an endpoint advertises a UDP/IPv4 locator.
pub fn ros_endpoint_has_udp_v4_locator(
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Bool {
  let locators = if endpoint.unicast_locators().length() > 0 {
    endpoint.unicast_locators()
  } else {
    endpoint.multicast_locators()
  }
  for locator in locators {
    if locator.kind() == @rtps_core.LOCATOR_KIND_UDP_V4 {
      return true
    }
  }
  false
}
