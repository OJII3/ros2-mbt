///|
fn DdsCore::handle_discovery_events(
  self : DdsCore,
  events : Array[@rtps_discovery.DiscoveryEvent],
  now_ms : Int64,
) -> Result[Unit, @errors.RosError] {
  let mut graph_changed = false
  let mut announce_spdp = false
  let mut publishers_need_reconcile = false
  let mut subscriptions_need_reconcile = false
  let mut new_targets = false
  for event in events {
    match event {
      Participant(participant) =>
        if participant.participant_guid() != self.participant_guid() {
          let mut known = false
          for existing in self.discovery_graph.participants() {
            if existing.participant_guid() == participant.participant_guid() {
              known = true
              break
            }
          }
          if !known {
            announce_spdp = true
          }
          self.discovery_graph.ingest(Participant(participant.copy()))
          graph_changed = true
          publishers_need_reconcile = true
          subscriptions_need_reconcile = true
          match self.replay_sedp_to_participant(participant) {
            Ok(_) => ()
            Err(message) => self.emit_endpoint_error(0UL, message)
          }
        }
      Publication(publication) =>
        if publication.endpoint_guid().prefix() !=
          self.participant_guid().prefix() {
          let normalized = self.normalize_discovered_endpoint_locators(
            publication,
          )
          self.discovery_graph.ingest(Publication(normalized))
          graph_changed = true
          subscriptions_need_reconcile = true
        }
      Subscription(subscription) =>
        if subscription.endpoint_guid().prefix() !=
          self.participant_guid().prefix() {
          let normalized = self.normalize_discovered_endpoint_locators(
            subscription,
          )
          self.discovery_graph.ingest(Subscription(normalized))
          graph_changed = true
          publishers_need_reconcile = true
        }
      EndpointRemoved(kind, endpoint_guid) =>
        if endpoint_guid.prefix() != self.participant_guid().prefix() {
          self.discovery_graph.ingest(EndpointRemoved(kind, endpoint_guid))
          graph_changed = true
          match kind {
            Publication => subscriptions_need_reconcile = true
            Subscription => publishers_need_reconcile = true
          }
        }
      ParticipantRemoved(participant_guid) =>
        if participant_guid != self.participant_guid() {
          self.discovery_graph.ingest(ParticipantRemoved(participant_guid))
          self.forget_replayed_sedp(participant_guid)
          graph_changed = true
          publishers_need_reconcile = true
          subscriptions_need_reconcile = true
        }
    }
  }
  if publishers_need_reconcile {
    match self.reconcile_publishers(now_ms) {
      Ok(added) => if added { new_targets = true }
      Err(message) => self.emit_endpoint_error(0UL, message)
    }
  }
  if subscriptions_need_reconcile {
    match self.reconcile_subscriptions() {
      Ok(added) => if added { new_targets = true }
      Err(message) => self.emit_endpoint_error(0UL, message)
    }
  }
  if new_targets {
    match self.replay_pending_user_datagrams(now_ms) {
      Ok(_) => ()
      Err(message) => self.emit_endpoint_error(0UL, message)
    }
  }
  if announce_spdp && self.started {
    match self.engine.announce_spdp(false) {
      Ok(outputs) =>
        match self.apply_discovery_outputs(outputs) {
          Ok(_) => ()
          Err(message) => self.emit_endpoint_error(0UL, message)
        }
      Err(message) => self.emit_endpoint_error(0UL, message)
    }
  }
  if graph_changed {
    self.emit_graph_changed()
  }
  self.emit_service_match_changes()
  Ok(())
}

///|
fn DdsCore::forget_replayed_sedp(
  self : DdsCore,
  participant_guid : @rtps_core.Guid,
) -> Unit {
  let retained : Array[CoreReplayedSedp] = []
  for entry in self.replayed_sedp {
    if entry.participant_guid != participant_guid {
      retained.push(entry)
    }
  }
  self.replayed_sedp = retained
}

///|
fn DdsCore::replay_sedp_to_participant(
  self : DdsCore,
  participant : @rtps_discovery.SpdpParticipantData,
) -> Result[Unit, @errors.RosError] {
  let guid = participant.participant_guid()
  let metadata = participant.to_cdr_bytes()
  let mut existing_index : Int32? = None
  let mut already_replayed = false
  for index in 0..<self.replayed_sedp.length() {
    let entry = self.replayed_sedp[index]
    if entry.participant_guid == guid {
      existing_index = Some(index)
      if entry.metadata == metadata {
        already_replayed = true
      }
      break
    }
  }
  if already_replayed {
    return Ok(())
  }
  match self.engine.replay_sedp(participant) {
    Ok(outputs) =>
      match self.apply_discovery_outputs(outputs) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    Err(failure) => {
      match self.apply_discovery_outputs(failure.outputs) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
      return Err(failure.error)
    }
  }
  match existing_index {
    Some(index) =>
      self.replayed_sedp[index] = { participant_guid: guid, metadata, }
    None => self.replayed_sedp.push({ participant_guid: guid, metadata, })
  }
  Ok(())
}

///|
fn core_locator_has_unspecified_address(locator : @rtps_core.Locator) -> Bool {
  for byte in locator.address() {
    if byte != 0 {
      return false
    }
  }
  true
}

///|
fn DdsCore::normalize_discovered_endpoint_locators(
  self : DdsCore,
  endpoint : @rtps_discovery.SedpEndpointData,
) -> @rtps_discovery.SedpEndpointData {
  for participant in self.discovery_graph.participants() {
    if participant.participant_guid().prefix() !=
      endpoint.endpoint_guid().prefix() {
      continue
    }
    let endpoint_locators = endpoint.unicast_locators()
    if endpoint_locators.length() > 0 {
      let normalized : Array[@rtps_core.Locator] = []
      for locator in endpoint_locators {
        if !core_locator_has_unspecified_address(locator) {
          normalized.push(locator)
          continue
        }
        let mut replacements = 0
        for default_locator in participant.default_unicast_locators() {
          if default_locator.kind() != locator.kind() ||
            core_locator_has_unspecified_address(default_locator) {
            continue
          }
          match
            @rtps_core.Locator::new(
              locator.kind(),
              locator.port(),
              default_locator.address(),
            ) {
            Ok(value) => {
              normalized.push(value)
              replacements += 1
            }
            Err(_) => ()
          }
        }
        if replacements == 0 {
          normalized.push(locator)
        }
      }
      return endpoint.with_unicast_locators(normalized)
    }
    if endpoint.multicast_locators().length() > 0 {
      return endpoint
    }
    let unicast = participant.default_unicast_locators()
    if unicast.length() > 0 {
      endpoint.add_unicast_locator(unicast[0])
    } else {
      let multicast = participant.default_multicast_locators()
      if multicast.length() > 0 {
        endpoint.add_multicast_locator(multicast[0])
      }
    }
    break
  }
  endpoint
}
