///|
/// In-memory view of participants and SEDP endpoints seen during discovery.
pub struct DiscoveryGraph {
  priv mut participants : Array[@participant_discovery.SpdpParticipantData]
  priv mut publications : Array[@participant_discovery.SedpEndpointData]
  priv mut subscriptions : Array[@participant_discovery.SedpEndpointData]
}

///|
/// Return a snapshot that shares no mutable arrays with this graph.
pub fn DiscoveryGraph::snapshot(self : DiscoveryGraph) -> DiscoveryGraph {
  {
    participants: self.participants.map(fn(participant) { participant.copy() }),
    publications: self.publications.map(fn(publication) { publication.copy() }),
    subscriptions: self.subscriptions.map(fn(subscription) {
      subscription.copy()
    }),
  }
}

///|
fn DiscoveryGraph::participants_for_read(
  self : DiscoveryGraph,
) -> Array[@participant_discovery.SpdpParticipantData] {
  self.participants
}

///|
fn DiscoveryGraph::publications_for_read(
  self : DiscoveryGraph,
) -> Array[@participant_discovery.SedpEndpointData] {
  self.publications
}

///|
fn DiscoveryGraph::subscriptions_for_read(
  self : DiscoveryGraph,
) -> Array[@participant_discovery.SedpEndpointData] {
  self.subscriptions
}

///|
/// Create an empty discovery graph.
pub fn DiscoveryGraph::new() -> DiscoveryGraph {
  { participants: [], publications: [], subscriptions: [], }
}

///|
/// Insert or replace one participant or endpoint discovery event.
pub fn DiscoveryGraph::ingest(
  self : DiscoveryGraph,
  event : @participant_discovery.DiscoveryEvent,
) -> Unit {
  match event {
    Participant(participant) =>
      match
        self.participants.search_by(fn(existing) {
          existing.participant_guid() == participant.participant_guid()
        }) {
        Some(index) => self.participants[index] = participant.copy()
        None => self.participants.push(participant.copy())
      }
    Publication(publication) =>
      match
        self.publications.search_by(fn(existing) {
          existing.endpoint_guid() == publication.endpoint_guid()
        }) {
        Some(index) => self.publications[index] = publication.copy()
        None => self.publications.push(publication.copy())
      }
    Subscription(subscription) =>
      match
        self.subscriptions.search_by(fn(existing) {
          existing.endpoint_guid() == subscription.endpoint_guid()
        }) {
        Some(index) => self.subscriptions[index] = subscription.copy()
        None => self.subscriptions.push(subscription.copy())
      }
    EndpointRemoved(kind, endpoint_guid) =>
      match kind {
        Publication =>
          self.publications = self.publications.filter(fn(publication) {
            publication.endpoint_guid() != endpoint_guid
          })
        Subscription =>
          self.subscriptions = self.subscriptions.filter(fn(subscription) {
            subscription.endpoint_guid() != endpoint_guid
          })
      }
    ParticipantRemoved(participant_guid) => {
      self.participants = self.participants.filter(fn(participant) {
        participant.participant_guid() != participant_guid
      })
      self.publications = self.publications.filter(fn(publication) {
        publication.endpoint_guid().prefix() != participant_guid.prefix()
      })
      self.subscriptions = self.subscriptions.filter(fn(subscription) {
        subscription.endpoint_guid().prefix() != participant_guid.prefix()
      })
    }
  }
}

///|
/// Return the number of discovered participants.
pub fn DiscoveryGraph::participant_count(self : DiscoveryGraph) -> Int32 {
  self.participants.length()
}

///|
/// Return the number of discovered publications.
pub fn DiscoveryGraph::publication_count(self : DiscoveryGraph) -> Int32 {
  self.publications.length()
}

///|
/// Return the number of discovered subscriptions.
pub fn DiscoveryGraph::subscription_count(self : DiscoveryGraph) -> Int32 {
  self.subscriptions.length()
}

///|
/// Return the discovered participants.
pub fn DiscoveryGraph::participants(
  self : DiscoveryGraph,
) -> Array[@participant_discovery.SpdpParticipantData] {
  self.participants.map(fn(participant) { participant.copy() })
}

///|
/// Return the vendor ID of the participant owning an endpoint GUID prefix.
pub fn DiscoveryGraph::participant_vendor_id(
  self : DiscoveryGraph,
  participant_guid : @core.Guid,
) -> @core.VendorId? {
  for participant in self.participants {
    if participant.participant_guid().prefix() == participant_guid.prefix() {
      return Some(participant.vendor_id())
    }
  }
  None
}

///|
/// Return the discovered publications.
pub fn DiscoveryGraph::publications(
  self : DiscoveryGraph,
) -> Array[@participant_discovery.SedpEndpointData] {
  self.publications.map(fn(publication) { publication.copy() })
}

///|
/// Return the discovered subscriptions.
pub fn DiscoveryGraph::subscriptions(
  self : DiscoveryGraph,
) -> Array[@participant_discovery.SedpEndpointData] {
  self.subscriptions.map(fn(subscription) { subscription.copy() })
}

///|
/// Return all discovered publications matching a DDS topic/type identity.
pub fn DiscoveryGraph::find_publications(
  self : DiscoveryGraph,
  topic_name : String,
  type_name : String,
) -> Array[@participant_discovery.SedpEndpointData] {
  let result : Array[@participant_discovery.SedpEndpointData] = []
  for publication in self.publications_for_read() {
    if publication.topic_name() == topic_name &&
      publication.type_name() == type_name {
      result.push(publication.copy())
    }
  }
  result
}

///|
/// Return all discovered subscriptions matching a DDS topic/type identity.
pub fn DiscoveryGraph::find_subscriptions(
  self : DiscoveryGraph,
  topic_name : String,
  type_name : String,
) -> Array[@participant_discovery.SedpEndpointData] {
  let result : Array[@participant_discovery.SedpEndpointData] = []
  for subscription in self.subscriptions_for_read() {
    if subscription.topic_name() == topic_name &&
      subscription.type_name() == type_name {
      result.push(subscription.copy())
    }
  }
  result
}

///|
/// Return publications matching a subscription's topic, type, and basic QoS.
pub fn DiscoveryGraph::find_compatible_publications(
  self : DiscoveryGraph,
  subscription : @participant_discovery.SedpEndpointData,
) -> Result[Array[@participant_discovery.SedpEndpointData], @errors.RosError] {
  let result : Array[@participant_discovery.SedpEndpointData] = []
  for publication in self.publications_for_read() {
    if publication.topic_name() != subscription.topic_name() ||
      publication.type_name() != subscription.type_name() {
      continue
    }
    let compatible = match publication.qos_compatible_with(subscription) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if compatible {
      result.push(publication.copy())
    }
  }
  Ok(result)
}
