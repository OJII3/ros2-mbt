///|
const RUNTIME_INBOX_CAPACITY : Int32 = 1024

///|
const RUNTIME_MAX_TIMEOUT_MS : Int64 = 2147483647L

///|
const RUNTIME_RECEIVE_RETRY_MS : Int32 = 10

///|
/// Datagrams sent before yielding to the event loop. Fast DDS uses a UDP
/// receive buffer of roughly 200 KiB, while one 921,600-byte image fans out to
/// about 768 to 770 DATA_FRAG datagrams at the 1200-byte fragment size (about
/// 7,700 fragments for ten images, about 15,400 datagrams for two
/// destinations). Draining a large outbox without yielding overflows the peer
/// receive buffer and drops fragments. A burst of exactly this size yields
/// only when more datagrams remain.
const RUNTIME_SEND_BURST_DATAGRAMS : Int32 = 32

///|
const RUNTIME_SEND_BURST_YIELD_MS : Int32 = 1

///|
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
        self.with_core_locked(fn() {
          self.record_participant_error_locked(
            @errors.RosError::wrap(
              @errors.RosError::from_error(Io, err),
              Io,
              "could not receive a DDS runtime datagram",
            ),
          )
        })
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
async fn RuntimeShared::flush_outbox(
  self : RuntimeShared,
) -> Result[Unit, @errors.RosError] {
  self.send_lock.acquire()
  defer self.send_lock.release()
  @async.protect_from_cancel(async fn() {
    let mut first_error : @errors.RosError? = None
    let mut sent_in_burst : Int32 = 0
    while true {
      let effects = self.with_core_locked(fn() {
        let effects = self.outbox
        self.outbox = []
        effects
      })
      if effects.length() == 0 {
        break
      }
      for index in 0..<effects.length() {
        let effect = effects[index]
        match effect.kind() {
          SendDatagram(socket, destination, bytes) => {
            let outcome = match @rtps_wire.udp_locator_to_addr(destination) {
              Ok(address) => {
                let target = match socket {
                  Discovery => self.sockets.discovery_send
                  User => self.sockets.user
                }
                @rtps_wire.Udp::send_to(target, bytes, address)
              }
              Err(error) => Err(error)
            }
            match outcome {
              Ok(_) => ()
              Err(error) => {
                self.last_send_error = Some(error)
                match first_error {
                  None => first_error = Some(error)
                  Some(_) => ()
                }
              }
            }
            let now = @async.now()
            self.with_core_locked(fn() {
              self.core.on_effect_result(effect.id(), outcome, now)
              self.drain_core_locked()
            })
            sent_in_burst += 1
            if sent_in_burst >= RUNTIME_SEND_BURST_DATAGRAMS &&
              (
                index + 1 < effects.length() ||
                self.with_core_locked(fn() { self.outbox.length() > 0 })
              ) {
              sent_in_burst = 0
              @async.sleep(RUNTIME_SEND_BURST_YIELD_MS.to_int())
            }
          }
        }
      }
    }
    match first_error {
      Some(error) => {
        self.with_core_locked(fn() {
          self.record_participant_error_locked(error)
        })
        Err(error)
      }
      None => Ok(())
    }
  })
}

///|
async fn RuntimeShared::process_datagram(
  self : RuntimeShared,
  datagram : InboundDatagram,
) -> Unit {
  let now = @async.now()
  self.with_core_gate(fn() {
    match
      self.core.on_datagram(
        datagram.socket,
        datagram.source,
        datagram.bytes,
        now,
      ) {
      Ok(_) => ()
      Err(error) => self.record_participant_error_locked(error)
    }
    self.drain_core_locked()
  })
  match self.flush_outbox() {
    Ok(_) => ()
    Err(_) => ()
  }
}

///|
async fn RuntimeShared::coordinator_loop(self : RuntimeShared) -> Unit {
  while true {
    if self.closed {
      break
    }
    let version = self.change.version
    let now = @async.now()
    let mut due = false
    self.with_core_gate(fn() {
      match self.core.next_deadline_ms() {
        Some(deadline) => if deadline <= now { due = true }
        None => ()
      }
      if due {
        match self.core.on_deadline(now) {
          Ok(_) => ()
          Err(error) => self.record_participant_error_locked(error)
        }
      }
      self.drain_core_locked()
    })
    match self.flush_outbox() {
      Ok(_) => ()
      Err(_) => ()
    }
    if self.closed {
      break
    }
    let next_deadline = self.with_core_gate(fn() {
      self.core.next_deadline_ms()
    })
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
      let core_result = self.with_core_gate(fn() {
        let result = self.core.close(now)
        self.drain_core_locked()
        self.closed = true
        result
      })
      match core_result {
        Ok(_) => ()
        Err(error) => first_error = Some(error)
      }
    }
    match self.flush_outbox() {
      Ok(_) => ()
      Err(error) =>
        match first_error {
          None => first_error = Some(error)
          Some(_) => ()
        }
    }
    self.inbox.close(clear=true)
    self.close_sockets()
    self.change.close()
    self.graph_change.close()
    while self.driver_state == Running {
      let version = self.driver_done.version
      self.driver_done.wait_after(version)
    }
    if self.driver_state == Spawned {
      self.set_driver_state(Stopped)
    }
    self.shutdown_complete = true
    match first_error {
      Some(error) => Err(error)
      None => Ok(())
    }
  })
}
