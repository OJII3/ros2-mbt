///|
/// Decode one datagram into effects, advancing the clock to `now_ms` first.
///
/// A submessage the engine rejects is recorded in `errors` and the remaining
/// submessages still run, so events and outgoing messages collected earlier in
/// the same call always reach the caller.
pub fn DiscoveryEngine::receive(
  self : DiscoveryEngine,
  message : @core.Message,
  source : @core.Locator,
  now_ms : Int64,
) -> DiscoveryEffects {
  let effects = self.advance(now_ms)
  let events = effects.events
  let outgoing = effects.outgoing
  let errors = effects.errors
  let mut addressed = true
  for submessage in message.submessages() {
    if submessage.id() == InfoDestination {
      match @core.InfoDestinationSubmessage::from_submessage(submessage) {
        Ok(info) =>
          addressed = info.guid_prefix() ==
            self.participant.participant_guid().prefix() ||
            discovery_guid_prefix_is_unknown(info.guid_prefix())
        Err(_) => addressed = false
      }
      continue
    }
    if !addressed {
      continue
    }
    match submessage.id() {
      Data => {
        if (submessage.flags() & (@core.DATA_FLAG_DATA | @core.DATA_FLAG_KEY)) ==
          0x00 {
          continue
        }
        let data = match @core.DataSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        match SedpEndpointKind::from_builtin_writer_id(data.writer_id()) {
          Ok(kind) => {
            if data.reader_id() != kind.builtin_reader_id() &&
              data.reader_id() != @core.EntityId::unknown() {
              continue
            }
            match
              self.dispatch_sedp_data(
                events,
                message.header().guid_prefix(),
                kind,
                data,
                false,
              ) {
              Ok(_) => ()
              Err(error) => errors.push(error)
            }
          }
          Err(_) => {
            if data.writer_id() != self.writer_id ||
              (
                data.reader_id() != self.reader_id &&
                data.reader_id() != @core.EntityId::unknown()
              ) {
              continue
            }
            self.dispatch_spdp_data(
              events,
              outgoing,
              message.header().guid_prefix(),
              data,
              now_ms,
            )
          }
        }
      }
      DataFrag => {
        let fragment = match
          @core.DataFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if !self.state.can_receive_discovery_fragment(
            message.header().guid_prefix(),
            fragment,
          ) {
          continue
        }
        match SedpEndpointKind::from_builtin_writer_id(fragment.writer_id()) {
          Ok(kind) => {
            if fragment.reader_id() != kind.builtin_reader_id() &&
              fragment.reader_id() != @core.EntityId::unknown() {
              continue
            }
            let (state, reader_index) = match
              self.state.sedp_reader_index(
                message.header().guid_prefix(),
                fragment.writer_id(),
              ) {
              Ok(value) => value
              Err(error) => {
                errors.push(error)
                continue
              }
            }
            self.state = state
            let data = match
              self.state.sedp_readers[reader_index].reader.accept_data_frag(
                fragment,
              ) {
              Ok(value) => value
              Err(_) => continue
            }
            match data {
              Some(data) =>
                match
                  self.dispatch_sedp_data(
                    events,
                    message.header().guid_prefix(),
                    kind,
                    data,
                    true,
                  ) {
                  Ok(_) => ()
                  Err(error) => errors.push(error)
                }
              None => ()
            }
          }
          Err(_) => {
            if fragment.writer_id() != self.writer_id ||
              (
                fragment.reader_id() != self.reader_id &&
                fragment.reader_id() != @core.EntityId::unknown()
              ) {
              continue
            }
            let (state, reader_index) = match
              self.state.spdp_fragment_reader_index(
                message.header().guid_prefix(),
                now_ms,
                self.reader_id,
                self.writer_id,
              ) {
              Ok(value) => value
              Err(error) => {
                errors.push(error)
                continue
              }
            }
            self.state = state
            let data = match
              self.state.spdp_fragment_readers[reader_index].reader.accept_best_effort_fragment(
                fragment,
              ) {
              Ok(value) => value
              Err(_) => continue
            }
            match data {
              Some(data) =>
                self.dispatch_spdp_data(
                  events,
                  outgoing,
                  message.header().guid_prefix(),
                  data,
                  now_ms,
                )
              None => ()
            }
          }
        }
      }
      Heartbeat => {
        let heartbeat = match
          @core.HeartbeatSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if SedpEndpointKind::from_builtin_writer_id(heartbeat.writer_id())
          is Ok(_) {
          let kind = match
            SedpEndpointKind::from_builtin_writer_id(heartbeat.writer_id()) {
            Ok(value) => value
            Err(_) => continue
          }
          if heartbeat.reader_id() != kind.builtin_reader_id() &&
            heartbeat.reader_id() != @core.EntityId::unknown() {
            continue
          }
          match
            self.acknowledge_sedp_heartbeat(
              message.header().guid_prefix(),
              heartbeat,
              source,
              outgoing,
            ) {
            Ok(_) => ()
            Err(error) => errors.push(error)
          }
        }
      }
      HeartbeatFrag => {
        let heartbeat = match
          @core.HeartbeatFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        match
          self.acknowledge_sedp_heartbeat_frag(
            message.header().guid_prefix(),
            heartbeat,
            source,
            outgoing,
          ) {
          Ok(_) => ()
          Err(error) => errors.push(error)
        }
      }
      Gap => {
        let gap = match @core.GapSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        if SedpEndpointKind::from_builtin_writer_id(gap.writer_id()) is Ok(_) {
          let kind = match
            SedpEndpointKind::from_builtin_writer_id(gap.writer_id()) {
            Ok(value) => value
            Err(_) => continue
          }
          if gap.reader_id() != kind.builtin_reader_id() &&
            gap.reader_id() != @core.EntityId::unknown() {
            continue
          }
          match self.record_sedp_gap(message.header().guid_prefix(), gap) {
            Ok(_) => ()
            Err(error) => errors.push(error)
          }
        }
      }
      AckNack => {
        let acknack = match
          @core.AckNackSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        let authenticated = self.state.spdp.has_participant_prefix(
          message.header().guid_prefix(),
        )
        match
          self.sender.retransmit_acknack_from_peer(
            message.header().guid_prefix(),
            acknack,
            self.acknowledgement_destination(
              message.header().guid_prefix(),
              source,
            ),
            authenticated,
          ) {
          Ok(outputs) =>
            for output in outputs {
              outgoing.push(output)
            }
          Err(error) => errors.push(error)
        }
      }
      NackFrag => {
        let nackfrag = match
          @core.NackFragSubmessage::from_submessage(submessage) {
          Ok(value) => value
          Err(_) => continue
        }
        let authenticated = self.state.spdp.has_participant_prefix(
          message.header().guid_prefix(),
        )
        match
          self.sender.retransmit_nackfrag_from_peer(
            message.header().guid_prefix(),
            nackfrag,
            self.acknowledgement_destination(
              message.header().guid_prefix(),
              source,
            ),
            authenticated,
          ) {
          Ok(outputs) =>
            for output in outputs {
              outgoing.push(output)
            }
          Err(error) => errors.push(error)
        }
      }
      _ => ()
    }
  }
  effects
}
