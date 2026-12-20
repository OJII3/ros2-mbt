///|
fn discovered_endpoint_destinations(
  locators : Array[@core.Locator],
  missing_message : String,
) -> Result[Array[@socket.Addr], @errors.RosError] {
  if locators.length() == 0 {
    return Err(@errors.RosError::not_found(missing_message))
  }
  @wire.udp_locators_to_addrs(locators)
}

///|
/// Convert a discovered SEDP publication into a raw best-effort reader config.
pub fn wire_reader_config_for_publication(
  socket : @wire.Udp,
  reader_id : @core.EntityId,
  publication : @participant_discovery.SedpEndpointData,
  participant_prefix? : @core.GuidPrefix,
) -> Result[@wire.RtpsReaderConfig, @errors.RosError] {
  if publication.kind() != Publication {
    return Err(
      @errors.RosError::invalid_argument(
        "a DataReader target must be an SEDP publication",
      ),
    )
  }
  let endpoint_guid = publication.endpoint_guid()
  Ok({
    socket,
    reader_id,
    writer_id: endpoint_guid.entity_id(),
    writer_prefix: Some(endpoint_guid.prefix()),
    participant_prefix,
  })
}

///|
/// Convert a discovered SEDP publication into a raw reliable reader config.
/// Unicast locators are preferred over multicast locators.
pub fn wire_reader_session_config_for_publication(
  socket : @wire.Udp,
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  reader_id : @core.EntityId,
  publication : @participant_discovery.SedpEndpointData,
) -> Result[@wire.RtpsReaderSessionConfig, @errors.RosError] {
  if publication.kind() != Publication {
    return Err(
      @errors.RosError::invalid_argument(
        "a reliable reader target must be an SEDP publication",
      ),
    )
  }
  let unicast_locators = publication.unicast_locators()
  let locators = if unicast_locators.length() > 0 {
    unicast_locators
  } else {
    publication.multicast_locators()
  }
  let destinations = match
    discovered_endpoint_destinations(
      locators, "the discovered publication has no UDP locators",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint_guid = publication.endpoint_guid()
  Ok({
    socket,
    guid_prefix,
    vendor_id,
    reader_id,
    writer_id: endpoint_guid.entity_id(),
    writer_prefix: endpoint_guid.prefix(),
    destinations,
  })
}

///|
/// Convert a discovered SEDP subscription into a raw writer config.
/// Unicast locators are preferred over multicast locators.
pub fn wire_writer_config_for_subscription(
  socket : @wire.Udp,
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  writer_id : @core.EntityId,
  subscription : @participant_discovery.SedpEndpointData,
  first_sequence_number : Int64,
) -> Result[@wire.RtpsWriterConfig, @errors.RosError] {
  if subscription.kind() != Subscription {
    return Err(
      @errors.RosError::invalid_argument(
        "a DataWriter target must be an SEDP subscription",
      ),
    )
  }
  let unicast_locators = subscription.unicast_locators()
  let locators = if unicast_locators.length() > 0 {
    unicast_locators
  } else {
    subscription.multicast_locators()
  }
  let destinations = match
    discovered_endpoint_destinations(
      locators, "the discovered subscription has no UDP locators",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint_guid = subscription.endpoint_guid()
  Ok({
    socket,
    guid_prefix,
    vendor_id,
    reader_id: endpoint_guid.entity_id(),
    writer_id,
    destinations,
    reader_prefix: Some(endpoint_guid.prefix()),
    first_sequence_number,
  })
}
