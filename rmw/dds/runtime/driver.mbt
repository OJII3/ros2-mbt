///|
const RUNTIME_INBOX_CAPACITY : Int32 = 1024

///|
const RUNTIME_MAX_TIMEOUT_MS : Int64 = 2147483647L

///|
/// Delay before retrying a failed socket receive. Transient receive failures
/// must not stop the driver from receiving future datagrams.
const RUNTIME_RECEIVE_RETRY_MS : Int32 = 10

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
    let received : Result[(Bytes, @socket.Addr), Error] = Ok(socket.receive()) catch {
      err => Err(err)
    }
    let (bytes, address) = match received {
      Ok(value) => value
      Err(err) => {
        if self.closed || @async.is_being_cancelled() {
          return
        }
        self.record_participant_error(
          @errors.RosError::io(
            "could not receive a DDS runtime datagram: " + Error::to_string(err),
          ),
        )
        @async.sleep(RUNTIME_RECEIVE_RETRY_MS)
        continue
      }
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
///
/// A batch is detached from `self.outbox` before it is sent, so the send loop
/// is protected from cancellation: a driver cancelled in the middle of a
/// batch (for example when an executor shuts down) still sends the rest of the
/// batch instead of dropping the effects held in the local array. Cancellation
/// while waiting for `send_lock` is harmless because no effect has been
/// detached yet, and the `defer` guarantees the lock is released on every
/// exit path.
async fn RuntimeShared::flush_outbox(
  self : RuntimeShared,
) -> Result[Unit, @errors.RosError] {
  self.send_lock.acquire()
  defer self.send_lock.release()
  @async.protect_from_cancel(async fn() {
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
      Some(error) => {
        self.record_participant_error(error)
        Err(error)
      }
      None => Ok(())
    }
  })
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
    Err(error) => self.record_participant_error(error)
  }
  self.drain_core_locked()
  self.core_gate.release()
  match self.flush_outbox() {
    Ok(_) => ()
    Err(_) => ()
  }
}

///|
/// Advance deadlines when due, flush effects, and wait for the next inbound
/// datagram, a runtime change (for example effects queued by a synchronous
/// handle operation), or the next core deadline.
///
/// The change version is read before inspecting the outbox and core deadlines.
/// A handle operation that queues effects bumps that version, so a wakeup that
/// races with the check can never be lost: `wait_after` returns immediately
/// when the version already changed. Timeout remains bounded by the remaining
/// time to the next core deadline.
async fn RuntimeShared::coordinator_loop(self : RuntimeShared) -> Unit {
  while true {
    if self.closed {
      break
    }
    let version = self.change.version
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
        Err(error) => self.record_participant_error(error)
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
      _ => ()
    }
    let mut received : InboundDatagram? = None
    let waits : Array[async () -> Unit] = []
    waits.push(async fn() {
      // A datagram already handed to the cancelled `get` is returned by the
      // queue instead of being dropped; store it so no datagram is lost when
      // another waiter wins the race.
      let datagram = Some(self.inbox.get()) catch { _ => None }
      match datagram {
        Some(value) => received = Some(value)
        None => ()
      }
    })
    waits.push(async fn() { self.change.wait_after(version) })
    match timeout {
      Some(milliseconds) =>
        waits.push(async fn() { @async.sleep(milliseconds) })
      None => ()
    }
    ignore(@async.any(waits))
    if self.closed {
      break
    }
    match received {
      Some(datagram) => self.process_datagram(datagram)
      None => ()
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
/// Close the participant once. Serialized by `close_lock`, so a
/// concurrent or repeated call observes `shutdown_complete` and returns
/// `Ok(())`.
///
/// The cleanup is protected from cancellation: once `closed` is published, the
/// runtime must still flush disposal effects, close sockets, stop the driver,
/// and wake waiters even if the caller is cancelled midway. The
/// `shutdown_complete` flag also keeps the operation resumable/idempotent.
async fn RuntimeShared::shutdown(
  self : RuntimeShared,
) -> Result[Unit, @errors.RosError] {
  self.close_lock.acquire()
  defer self.close_lock.release()
  if self.shutdown_complete {
    return Ok(())
  }
  @async.protect_from_cancel(async fn() {
    let mut first_error : @errors.RosError? = None
    if !self.closed {
      let now = @async.now()
      self.core_gate.acquire()
      let core_result = self.core.close(now)
      self.drain_core_locked()
      self.closed = true
      self.core_gate.release()
      match core_result {
        Ok(_) => ()
        Err(error) => first_error = Some(error)
      }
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
    while self.driver_state == Running {
      let version = self.driver_done.version
      self.driver_done.wait_after(version)
    }
    if self.driver_state == Spawned {
      // A driver was spawned but never entered `run()`. The participant is
      // already closed, so the pending task will return immediately; publish
      // `Stopped` and wake any waiter observing the driver state.
      self.set_driver_state(Stopped)
    }
    self.shutdown_complete = true
    match first_error {
      Some(error) => Err(error)
      None => Ok(())
    }
  })
}
