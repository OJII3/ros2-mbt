///|
pub fn ros_endpoint_has_udp_v4_locator(
  endpoint : @rtps_discovery.SedpEndpointData,
) -> Bool {
  for locator in endpoint.unicast_locators() {
    if locator.kind() == @rtps_core.LOCATOR_KIND_UDP_V4 {
      return true
    }
  }
  for locator in endpoint.multicast_locators() {
    if locator.kind() == @rtps_core.LOCATOR_KIND_UDP_V4 {
      return true
    }
  }
  false
}
