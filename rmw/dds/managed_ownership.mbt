///|
/// Endpoints owned by one managed high-level handle.
///
/// Registrations are tracked before they are attempted so failed construction
/// can roll back admission even when a SEDP send partially failed. `close`
/// unregisters every tracked endpoint.
pub struct RosOwnedResources {
  participant : RosParticipant
  endpoints : Array[@core.Guid]
}

///|
/// DDS transport API used by the ROS layer: `new`.
pub fn RosOwnedResources::new(
  participant : RosParticipant,
) -> RosOwnedResources {
  { participant, endpoints: [], }
}

///|
/// DDS transport API used by the ROS layer: `track_endpoint`.
pub fn RosOwnedResources::track_endpoint(
  self : RosOwnedResources,
  endpoint_id : @core.EntityId,
) -> Unit {
  let guid = @core.Guid::new(
    self.participant.local_participant_guid().prefix(),
    endpoint_id,
  )
  self.endpoints.push(guid)
}

///|
async fn RosOwnedResources::rollback(self : RosOwnedResources) -> Unit {
  let endpoints = self.endpoints.copy()
  self.endpoints.clear()
  for guid in endpoints {
    self.participant.rollback_endpoint_registration(guid)
  }
}

///|
/// DDS transport API used by the ROS layer: `complete_or_rollback`.
pub async fn[T] RosOwnedResources::complete_or_rollback(
  self : RosOwnedResources,
  operation : async () -> Result[T, @errors.RosError],
) -> Result[T, @errors.RosError] {
  match operation() {
    Ok(value) => Ok(value)
    Err(message) => {
      self.rollback()
      Err(message)
    }
  }
}

///|
/// DDS transport API used by the ROS layer: `close`.
pub async fn RosOwnedResources::close(
  self : RosOwnedResources,
) -> Result[Unit, @errors.RosError] {
  let endpoints = self.endpoints.copy()
  let remaining : Array[@core.Guid] = []
  let errors : Array[@errors.RosError] = []
  for guid in endpoints {
    if !self.participant.has_local_endpoint_registered(guid) {
      continue
    }
    match self.participant.unregister_endpoint(guid) {
      Ok(_) => ()
      Err(message) =>
        if self.participant.has_local_endpoint_registered(guid) {
          remaining.push(guid)
          errors.push(message)
        }
    }
  }
  self.endpoints.clear()
  for guid in remaining {
    self.endpoints.push(guid)
  }
  if errors.length() > 0 {
    Err(ros_aggregate_errors("releasing ROS owned endpoints", errors))
  } else {
    Ok(())
  }
}

///|
async fn RosParticipant::register_topic_endpoint_at(
  self : RosParticipant,
  topic : @ros_types.RosTopic,
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_id : @core.EntityId,
  qos : @rtps_discovery.SedpQos,
  locator : @core.Locator,
  type_hash? : String,
) -> Result[Unit, @errors.RosError] {
  let endpoint = match
    @dds_core.ros_topic_to_sedp(
      topic,
      kind,
      @core.Guid::new(self.local_participant_guid().prefix(), endpoint_id),
      qos~,
      type_hash?,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  endpoint.add_unicast_locator(locator)
  self.register_endpoint(endpoint)
}
