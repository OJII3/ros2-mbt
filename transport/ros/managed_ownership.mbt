///|
/// Endpoints and dedicated sockets owned by one managed high-level handle.
///
/// Registrations are tracked before they are attempted so failed construction
/// can roll back admission even when a SEDP send partially failed. `close`
/// unregisters every tracked endpoint and closes only sockets created by the
/// managed factory.
priv struct RosOwnedResources {
  participant : RosParticipant
  endpoints : Array[@rtps.Guid]
  sockets : Array[@wire.Udp]
}

///|
fn RosOwnedResources::new(participant : RosParticipant) -> RosOwnedResources {
  { participant, endpoints: [], sockets: [], }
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
fn RosOwnedResources::track_socket(
  self : RosOwnedResources,
  socket : @wire.Udp,
) -> Unit {
  self.sockets.push(socket)
}

///|
fn RosOwnedResources::close_sockets(self : RosOwnedResources) -> Unit {
  let sockets = self.sockets.copy()
  self.sockets.clear()
  for socket in sockets {
    socket.close()
  }
}

///|
async fn RosOwnedResources::rollback(self : RosOwnedResources) -> Unit {
  let endpoints = self.endpoints.copy()
  self.endpoints.clear()
  for guid in endpoints {
    self.participant.rollback_endpoint_registration(guid)
  }
  self.close_sockets()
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
  self.close_sockets()
  match first_error {
    Some(message) => Err(message)
    None => Ok(())
  }
}

///|
async fn RosParticipant::bind_auxiliary_socket(
  self : RosParticipant,
) -> Result[@wire.Udp, @errors.RosError] {
  match self.user_socket.socket().local_addr().ip {
    Ipv4(ip) => @wire.Udp::bind(@wire.udp_ipv4_addr(ip, 0))
    Ipv6(_, ..) =>
      Err(
        @errors.RosError::unsupported(
          "auxiliary ROS action sockets require an IPv4 user socket",
        ),
      )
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
    topic.to_sedp(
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
