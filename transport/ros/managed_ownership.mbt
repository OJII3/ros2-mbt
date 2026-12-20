///|
/// Endpoints owned by one managed high-level handle.
///
/// Registrations are tracked before they are attempted so failed construction
/// can roll back admission even when a SEDP send partially failed. `close`
/// unregisters every tracked endpoint.
priv struct RosOwnedResources {
  participant : RosParticipant
  endpoints : Array[@rtps.Guid]
}

///|
fn RosOwnedResources::new(participant : RosParticipant) -> RosOwnedResources {
  { participant, endpoints: [], }
}

///|
fn RosOwnedResources::track_endpoint(
  self : RosOwnedResources,
  endpoint_id : @rtps.EntityId,
) -> Unit {
  let guid = @rtps.Guid::new(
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
async fn[T] RosOwnedResources::complete_or_rollback(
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
async fn RosOwnedResources::close(
  self : RosOwnedResources,
) -> Result[Unit, @errors.RosError] {
  let endpoints = self.endpoints.copy()
  self.endpoints.clear()
  let mut first_error : @errors.RosError? = None
  for guid in endpoints {
    match self.participant.unregister_endpoint(guid) {
      Ok(_) => ()
      Err(message) => if first_error is None { first_error = Some(message) }
    }
  }
  match first_error {
    Some(message) => Err(message)
    None => Ok(())
  }
}

///|
async fn RosParticipant::register_topic_endpoint_at(
  self : RosParticipant,
  topic : @ros_types.RosTopic,
  kind : @rtps.SedpEndpointKind,
  endpoint_id : @rtps.EntityId,
  qos : @rtps.SedpQos,
  locator : @rtps.Locator,
  type_hash? : String,
) -> Result[Unit, @errors.RosError] {
  let endpoint = match
    ros_topic_to_sedp(
      topic,
      kind,
      @rtps.Guid::new(self.local_participant_guid().prefix(), endpoint_id),
      qos~,
      type_hash?,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  endpoint.add_unicast_locator(locator)
  self.register_endpoint(endpoint)
}
