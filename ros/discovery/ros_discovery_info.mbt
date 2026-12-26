///|
pub const ROS_DISCOVERY_INFO_TOPIC_NAME : String = "ros_discovery_info"

///|
pub const ROS_DISCOVERY_INFO_TYPE_NAME : String = "rmw_dds_common::msg::dds_::ParticipantEntitiesInfo_"

///|
pub const ROS_DISCOVERY_INFO_TYPE_HASH : String = "RIHS01_91a0593bacdcc50ea9bdcf849a938b128412cc1ea821245c663bcd26f83c295e"

///|
pub const ROS_GRAPH_PUBLICATION_ENTITY_KIND : Byte = 0x03

///|
pub const ROS_GRAPH_SUBSCRIPTION_ENTITY_KIND : Byte = 0x04

///|
pub fn gid_from_guid(
  guid : @rtps_core.Guid,
) -> Result[@rmw_dds_common.Gid, @errors.RosError] {
  Ok(@rmw_dds_common.Gid::new(guid.to_bytes()))
}

///|
pub fn ros_discovery_info_to_sedp(
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_guid : @rtps_core.Guid,
) -> Result[@rtps_discovery.SedpEndpointData, @errors.RosError] {
  let endpoint = match
    @rtps_discovery.SedpEndpointData::new(
      kind,
      endpoint_guid,
      ROS_DISCOVERY_INFO_TOPIC_NAME,
      ROS_DISCOVERY_INFO_TYPE_NAME,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  endpoint.add_parameter(
    @rtps_discovery.qos_reliability(@rtps_discovery.RELIABILITY_RELIABLE, 0, 0),
  )
  endpoint.add_parameter(
    @rtps_discovery.qos_durability(@rtps_discovery.DURABILITY_TRANSIENT_LOCAL),
  )
  endpoint.add_parameter(
    @rtps_discovery.qos_data_representation([
      @rtps_discovery.DATA_REPRESENTATION_XCDR1,
    ]),
  )
  match kind {
    Publication =>
      endpoint.add_parameter(
        @rtps_discovery.qos_history(@rtps_discovery.HISTORY_KEEP_LAST, 1),
      )
    Subscription =>
      endpoint.add_parameter(
        @rtps_discovery.qos_history(@rtps_discovery.HISTORY_KEEP_ALL, 1),
      )
  }
  endpoint.add_parameter(
    @rtps_discovery.qos_user_data_type_hash(ROS_DISCOVERY_INFO_TYPE_HASH),
  )
  Ok(endpoint)
}
