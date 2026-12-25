///|
const RUNTIME_INBOX_CAPACITY : Int32 = 1024

///|
const RUNTIME_MAX_TIMEOUT_MS : Int64 = 2147483647L

///|
/// Dedicated receive loop for one socket. Datagrams are read from the socket
/// and handed to the bounded inbox; the coordinator never cancels a socket
/// receive at a timeout boundary, so a datagram cannot be dropped by timeout
/// cancellation.
async fn RuntimeShared::receive_loop(
  self : RuntimeShared,
  socket : @rtps_wire.Udp,
  core_socket : @dds_core.CoreSocket,
) -> Unit {
  while true {
    if self.closed || @async.is_being_cancelled() {
      return
    }
    let received = Some(socket.receive()) catch { _ => None }
    let (bytes, address) = match received {
      Some(value) => value
      None => return
    }
    if self.closed || @async.is_being_cancelled() {
      return
    }
    if bytes.length() == 0 {
      continue
    }
    let source = match @rtps_wire.ddsi_udp_locator(address) {
      Ok(value) => value
      Err(_) => continue
    }
    let datagram = InboundDatagram::{ socket: core_socket, source, bytes, }
    match (Some(self.inbox.put(datagram)) catch { _ => None }) {
      Some(_) => ()
      None => return
    }
  }
}

///|
/// Send every pending effect in FIFO order. Sends are serialized by
/// `send_lock` so a single logical sender order is preserved even when close
/// flushes dispose effects concurrently with the driver. New effects produced
/// while a send is in flight are drained by the next loop iteration.
async fn RuntimeShared::flush_outbox(
  self : RuntimeShared,
) -> Result[Unit, @errors.RosError] {
  self.send_lock.acquire()
  defer self.send_lock.release()
  let mut first_error : @errors.RosError? = None
  while true {
    let effects = self.outbox
    if effects.length() == 0 {
      break
    }
    self.outbox = []
    for effect in effects {
      match effect.kind() {
        SendDatagram(socket, destination, bytes) => {
          let address = match @rtps_wire.udp_locator_to_addr(destination) {
            Ok(value) => value
            Err(error) => {
              self.last_send_error = Some(error)
              match first_error {
                None => first_error = Some(error)
                Some(_) => ()
              }
              continue
            }
          }
          let target = match socket {
            Discovery => self.sockets.discovery_send
            User => self.sockets.user
          }
          match @rtps_wire.Udp::send_to(target, bytes, address) {
            Ok(_) => ()
            Err(error) => {
              self.last_send_error = Some(error)
              match first_error {
                None => first_error = Some(error)
                Some(_) => ()
              }
            }
          }
        }
      }
    }
  }
  match first_error {
    Some(error) => Err(error)
    None => Ok(())
  }
}

///|
/// Process one inbound datagram through the core and flush any resulting
/// effects.
async fn RuntimeShared::process_datagram(
  self : RuntimeShared,
  datagram : InboundDatagram,
) -> Unit {
  let now = @async.now()
  self.core_gate.acquire()
  match
    self.core.on_datagram(datagram.socket, datagram.source, datagram.bytes, now) {
    Ok(_) => ()
    Err(error) => self.last_endpoint_error = Some(error)
  }
  self.drain_core_locked()
  self.core_gate.release()
  match self.flush_outbox() {
    Ok(_) => ()
    Err(_) => ()
  }
}

///|
/// Advance deadlines when due, flush effects, and wait for either the next
/// inbound datagram or the next core deadline. No polling is used: when a
/// deadline exists the inbox wait is bounded by the remaining time, otherwise
/// the wait is unbounded until data or close arrives.
async fn RuntimeShared::coordinator_loop(self : RuntimeShared) -> Unit {
  while true {
    if self.closed {
      break
    }
    let now = @async.now()
    let mut due = false
    self.core_gate.acquire()
    match self.core.next_deadline_ms() {
      Some(deadline) => if deadline <= now { due = true }
      None => ()
    }
    if due {
      match self.core.on_deadline(now) {
        Ok(_) => ()
        Err(error) => self.last_endpoint_error = Some(error)
      }
    }
    self.drain_core_locked()
    self.core_gate.release()
    match self.flush_outbox() {
      Ok(_) => ()
      Err(_) => ()
    }
    if self.closed {
      break
    }
    let mut next_deadline : Int64? = None
    self.core_gate.acquire()
    next_deadline = self.core.next_deadline_ms()
    self.core_gate.release()
    let timeout : Int32? = match next_deadline {
      Some(deadline) => {
        let remaining = deadline - @async.now()
        if remaining <= 0L {
          Some(0)
        } else if remaining > RUNTIME_MAX_TIMEOUT_MS {
          Some(RUNTIME_MAX_TIMEOUT_MS.to_int())
        } else {
          Some(remaining.to_int())
        }
      }
      None => None
    }
    match timeout {
      Some(0) => continue
      Some(milliseconds) => {
        let received : InboundDatagram? = @async.with_timeout_opt(
          milliseconds,
          async fn() { self.inbox.get() },
        ) catch {
          _ => None
        }
        if self.closed {
          break
        }
        match received {
          Some(datagram) => self.process_datagram(datagram)
          None => ()
        }
      }
      None => {
        let received : InboundDatagram? = Some(self.inbox.get()) catch {
          _ => None
        }
        if self.closed {
          break
        }
        match received {
          Some(datagram) => self.process_datagram(datagram)
          None => ()
        }
      }
    }
  }
}

///|
fn RuntimeShared::close_sockets(self : RuntimeShared) -> Unit {
  if self.sockets_closed {
    return
  }
  self.sockets_closed = true
  self.sockets.close()
}

///|
/// Close or dispose the participant once. Serialized by `close_lock`, so a
/// concurrent or repeated call observes `closed` and returns `Ok(())`.
async fn RuntimeShared::shutdown(
  self : RuntimeShared,
  dispose : Bool,
) -> Result[Unit, @errors.RosError] {
  self.close_lock.acquire()
  defer self.close_lock.release()
  if self.closed {
    return Ok(())
  }
  let now = @async.now()
  self.core_gate.acquire()
  let core_result = if dispose {
    self.core.dispose_and_close(now)
  } else {
    self.core.close(now)
  }
  self.drain_core_locked()
  self.closed = true
  self.core_gate.release()
  let mut first_error : @errors.RosError? = None
  match core_result {
    Ok(_) => ()
    Err(error) => first_error = Some(error)
  }
  // Send SEDP/SPDP disposal effects while the sockets are still open.
  match self.flush_outbox() {
    Ok(_) => ()
    Err(error) =>
      match first_error {
        None => first_error = Some(error)
        Some(_) => ()
      }
  }
  // Wake blocked receive tasks, the coordinator, and all waiters.
  self.inbox.close(clear=true)
  self.close_sockets()
  self.change.close()
  while self.driver_running {
    let version = self.driver_done.version
    self.driver_done.wait_after(version)
  }
  self.driver_started = false
  match first_error {
    Some(error) => Err(error)
    None => Ok(())
  }
}
