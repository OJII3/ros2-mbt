///|
/// A versioned condition variable used to wake runtime waiters without losing
/// notifications. Waiters read `version`, inspect runtime state, then wait for
/// the version to change or the signal to close.
priv struct ChangeSignal {
  mut version : UInt64
  changed : @async.Cond
  mut closed : Bool
}

///|
fn ChangeSignal::new() -> ChangeSignal {
  { version: 0UL, changed: Cond(), closed: false, }
}

///|
fn ChangeSignal::notify(self : ChangeSignal) -> Unit {
  self.version += 1UL
  self.changed.broadcast()
}

///|
fn ChangeSignal::close(self : ChangeSignal) -> Unit {
  if !self.closed {
    self.closed = true
    self.notify()
  }
}

///|
async fn ChangeSignal::wait_after(
  self : ChangeSignal,
  version : UInt64,
) -> Unit {
  while self.version == version && !self.closed {
    self.changed.wait()
  }
}

///|
/// One datagram received by a dedicated socket receive task.
priv struct InboundDatagram {
  socket : @dds_core.CoreSocket
  source : @rtps_core.Locator
  bytes : Bytes
}

///|
/// Sockets owned by one runtime participant.
priv struct RuntimeSockets {
  spdp : @rtps_wire.Udp
  multicast : @rtps_wire.Udp
  user : @rtps_wire.Udp
  discovery_send : @rtps_wire.Udp
}

///|
fn RuntimeSockets::close(self : RuntimeSockets) -> Unit {
  self.spdp.close()
  self.multicast.close()
  self.user.close()
  self.discovery_send.close()
}

///|
/// First entity key allocated to internal runtime endpoints. User endpoints
/// consume sequential keys starting at 1, so internal endpoints use the high
/// end of the 24-bit key space and also skip any key already present in the
/// core's local endpoints.
const RUNTIME_INTERNAL_ENTITY_KEY_BASE : UInt32 = 0xFF0000U

///|
/// Last entity key available for internal runtime endpoints.
const RUNTIME_INTERNAL_ENTITY_KEY_MAX : UInt32 = 0xFFFFFFU

///|
/// Shared state between the participant handle, its endpoint handles, and the
/// driver task.
///
/// MoonBit async is cooperative and single-threaded. Core state is only
/// mutated inside synchronous sections that contain no await points, so those
/// sections are atomic with respect to other tasks. `core_gate` serializes the
/// async driver/close entry points around those sections; synchronous handle
/// operations rely on the same cooperative atomicity.
priv struct RuntimeShared {
  core : @dds_core.DdsCore
  core_gate : @async.Mutex
  send_lock : @async.Mutex
  close_lock : @async.Mutex
  sockets : RuntimeSockets
  inbox : @async.Queue[InboundDatagram]
  mut outbox : Array[@dds_core.Effect]
  change : ChangeSignal
  driver_done : ChangeSignal
  mut closed : Bool
  mut shutdown_complete : Bool
  mut sockets_closed : Bool
  mut driver_started : Bool
  mut driver_running : Bool
  mut next_internal_entity_key : UInt32
  mut last_send_error : @errors.RosError?
  mut last_endpoint_error : @errors.RosError?
}

///|
/// Move all effects and events produced by the core into the runtime outbox
/// and wake waiters. The caller must be in a synchronous section.
fn RuntimeShared::drain_core_locked(self : RuntimeShared) -> Unit {
  let mut changed = false
  let effects = self.core.take_effects()
  if effects.length() > 0 {
    changed = true
    for effect in effects {
      self.outbox.push(effect)
    }
  }
  let events = self.core.take_events()
  if events.length() > 0 {
    changed = true
    for event in events {
      match event {
        EndpointError(_, error) => self.last_endpoint_error = Some(error)
        _ => ()
      }
    }
  }
  if changed {
    self.change.notify()
  }
}

///|
/// Append effects from an operation that returned an error after producing
/// partial effects (for example a core operation that failed midway).
fn RuntimeShared::drain_core_always(self : RuntimeShared) -> Unit {
  let effects = self.core.take_effects()
  if effects.length() > 0 {
    for effect in effects {
      self.outbox.push(effect)
    }
    self.change.notify()
  }
  let events = self.core.take_events()
  if events.length() > 0 {
    for event in events {
      match event {
        EndpointError(_, error) => self.last_endpoint_error = Some(error)
        _ => ()
      }
    }
    self.change.notify()
  }
}

///|
fn RuntimeShared::notify(self : RuntimeShared) -> Unit {
  self.change.notify()
}

///|
/// Return whether a driver task has been started (or scheduled) for this
/// participant. Waiting operations use this to avoid blocking forever when
/// `run()` was never launched.
async fn RuntimeShared::ensure_driver_for_wait(
  self : RuntimeShared,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  if self.driver_started {
    return Ok(())
  }
  // A caller may have just spawned `run()` into a task group; give the
  // scheduler one chance to enter the driver before declaring it absent.
  @async.pause()
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the DDS runtime participant is closed"),
    )
  }
  if self.driver_started {
    Ok(())
  } else {
    Err(
      @errors.RosError::invalid_state(
        "the DDS runtime driver is not running; start DdsParticipant::run() before waiting",
      ),
    )
  }
}
