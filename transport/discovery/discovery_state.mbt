///|
/// Receive one RTPS datagram while deliberately discarding malformed input.
async fn receive_discovery_rtps_message(
  socket : @wire.Udp,
) -> Result[(@rtps.Message, @socket.Addr), @errors.RosError] {
  while true {
    let (datagram, source) = match @wire.receive_rtps_datagram(socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match datagram {
      Decoded(message) => return Ok((message, source))
      Malformed(_) => continue
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("discovery RTPS receive loop stopped"))
  }
}

///|
/// Return the receive result from one of the session's discovery sockets.
async fn DiscoverySession::receive_message(
  self : DiscoverySession,
) -> Result[(@rtps.Message, @socket.Addr), @errors.RosError] {
  if self.receive_sockets.length() == 0 {
    return receive_discovery_rtps_message(self.socket)
  }
  let tasks : Array[
    async () -> Result[(@rtps.Message, @socket.Addr), @errors.RosError],
  ] = []
  tasks.push(async fn() { receive_discovery_rtps_message(self.socket) })
  for receive_socket in self.receive_sockets {
    tasks.push(async fn() { receive_discovery_rtps_message(receive_socket) })
  }
  @async.any(tasks)
}

///|
async fn DiscoverySession::receive_message_or_lease_expiry(
  self : DiscoverySession,
) -> Result[DiscoveryReceiveOutcome, @errors.RosError] {
  let tasks : Array[
    async () -> Result[DiscoveryReceiveOutcome, @errors.RosError],
  ] = []
  tasks.push(async fn() {
    self.receive_message().map(fn(pair) { Message(pair.0, pair.1) })
  })
  tasks.push(async fn() {
    self.deadline_changes.get()
    Ok(DeadlineChanged)
  })
  match self.engine.next_deadline() {
    Some(deadline) => {
      let delay = deadline - self.clock.now_ms()
      let delay = if delay < 0L { 0L } else { delay }
      tasks.push(async fn() {
        @async.sleep(discovery_lease_timer_segment(delay))
        Ok(ParticipantLeaseExpired)
      })
    }
    None => ()
  }
  @async.any(tasks, allow_failure=true)
}

///|
fn discovery_lease_timer_segment(remaining_ms : Int64) -> Int32 {
  if remaining_ms > DISCOVERY_MAX_TIMER_MILLISECONDS.to_int64() {
    DISCOVERY_MAX_TIMER_MILLISECONDS
  } else {
    remaining_ms.to_int()
  }
}

///|
fn DiscoverySession::enqueue_outgoing(
  self : DiscoverySession,
  outgoing : Array[@participant_discovery.DiscoveryOutput],
) -> Unit {
  for output in outgoing {
    self.outgoing.push(output)
  }
}

///|
/// Commit accepted datagrams; retain send failures for retry. Destinations
/// this adapter can never deliver are kept separately for caller inspection.
async fn DiscoverySession::flush_outgoing_on(
  self : DiscoverySession,
  socket : @wire.Udp,
) -> Result[Unit, @errors.RosError] {
  self.send_lock.acquire()
  defer self.send_lock.release()
  // Attempt each queued effect once. A failed destination must not prevent
  // delivery to independent peers. New effects enqueued during a send are
  // handled by the next flush, without changing the current retry set.
  let mut remaining = self.outgoing.length()
  let mut index = 0
  let mut first_error : @errors.RosError? = None
  while remaining > 0 {
    remaining -= 1
    let output = self.outgoing[index]
    let destination = match @wire.udp_locator_to_addr(output.destination) {
      Ok(value) => value
      Err(message) => {
        self.rejected_outgoing.push(output)
        self.outgoing.remove(index) |> ignore
        if first_error is None {
          first_error = Some(message)
        }
        continue
      }
    }
    let sent = @wire.send_rtps_message(socket, output.message, destination) catch {
      _ => Err(@errors.RosError::io("could not send discovery datagram"))
    }
    match sent {
      Ok(_) => self.outgoing.remove(index) |> ignore
      Err(message) => {
        index += 1
        if first_error is None {
          first_error = Some(message)
        }
      }
    }
  }
  match first_error {
    Some(message) => Err(message)
    None => Ok(())
  }
}

///|
/// Retry queued discovery datagrams without allocating new sequence numbers.
pub async fn DiscoverySession::flush_outgoing(
  self : DiscoverySession,
) -> Result[Unit, @errors.RosError] {
  self.flush_outgoing_on(self.socket)
}

///|
fn DiscoverySession::enqueue_effects(
  self : DiscoverySession,
  effects : @participant_discovery.DiscoveryEffects,
  source : @socket.Addr,
) -> Unit {
  self.enqueue_outgoing(effects.outgoing)
  for event in effects.events {
    self.pending_events.push((event, source))
  }
}

///|
fn DiscoverySession::queue_expired_participants(
  self : DiscoverySession,
) -> Unit {
  self.enqueue_effects(
    self.engine.advance(self.clock.now_ms()),
    @wire.udp_ipv4_addr(0, 0),
  )
}

///|
/// Wake a receive already waiting without a heartbeat timer. Notifications are
/// coalesced and remain pending even if there is no active receive yet.
fn DiscoverySession::notify_deadline_change(self : DiscoverySession) -> Unit {
  ignore(self.deadline_changes.try_put(()) catch { _ => false })
}

///|
/// Take permanently rejected destinations, preserving their original messages
/// so the caller can inspect or reroute them. They never block the send queue.
pub fn DiscoverySession::take_rejected_outgoing(
  self : DiscoverySession,
) -> Array[@participant_discovery.DiscoveryOutput] {
  let rejected = self.rejected_outgoing
  self.rejected_outgoing = []
  rejected
}
