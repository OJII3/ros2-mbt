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
/// Lifecycle state of a participant's runtime driver task.
///
/// Every transition notifies the participant `change` signal, so waits and the
/// executor can observe driver progress without polling.
#derive(Eq, Debug)
pub(all) enum DriverState {
  /// No driver task has been spawned. `run()` may be called directly.
  NotSpawned
  /// `spawn_driver` was called but the spawned task has not entered `run()`
  /// yet.
  Spawned
  /// The driver loop is executing.
  Running
  /// The driver stopped after being cancelled, after returning from `run()`,
  /// or because the participant closed before a spawned driver started.
  Stopped
}

///|
/// One datagram received by a dedicated socket receive task.
priv struct InboundDatagram {
  socket : @dds_core.CoreSocket
  source : @rtps_core.Locator
  bytes : Bytes
}

///|
/// One endpoint-scoped or participant-scoped runtime error.
///
/// `entity_id` is the core publisher, subscription, client, or server id. An
/// id of 0 denotes a participant-level failure such as a receive, send, or
/// protocol error.
#derive(Eq, Debug)
pub struct EndpointErrorInfo {
  priv entity_id : UInt64
  priv error : @errors.RosError
}

///|
/// Return the core entity id that produced the error, or 0 for a
/// participant-level failure.
pub fn EndpointErrorInfo::entity_id(self : EndpointErrorInfo) -> UInt64 {
  self.entity_id
}

///|
/// Return the structured error.
pub fn EndpointErrorInfo::error(self : EndpointErrorInfo) -> @errors.RosError {
  self.error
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
/// Bounded capacity of the endpoint error queue. The oldest error is dropped
/// when the queue is full.
const RUNTIME_ENDPOINT_ERROR_CAPACITY : Int32 = 64

///|
/// Bounded capacity of the semantic event queue. The oldest event is dropped
/// when the queue is full.
const RUNTIME_EVENT_CAPACITY : Int32 = 1024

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
  mut driver_state : DriverState
  mut next_internal_entity_key : UInt32
  mut last_send_error : @errors.RosError?
  mut last_endpoint_error : @errors.RosError?
  mut endpoint_errors : Array[EndpointErrorInfo]
  mut events : Array[@dds_core.Event]
  mut dropped_endpoint_errors : UInt64
  mut dropped_events : UInt64
}

///|
/// Record one endpoint or participant error without overwriting earlier
/// errors. `last_endpoint_error` still tracks the most recent failure for
/// debugging and backwards compatibility.
fn RuntimeShared::record_endpoint_error(
  self : RuntimeShared,
  entity_id : UInt64,
  error : @errors.RosError,
) -> Unit {
  self.last_endpoint_error = Some(error)
  if self.endpoint_errors.length() >= RUNTIME_ENDPOINT_ERROR_CAPACITY {
    ignore(self.endpoint_errors.remove(0))
    self.dropped_endpoint_errors += 1UL
  }
  self.endpoint_errors.push({ entity_id, error, })
}

///|
/// Append one semantic event to the bounded event queue, and mirror endpoint
/// errors into the error queue. The caller is responsible for notifying
/// waiters when an event is produced by a path that does not already drain the
/// core.
fn RuntimeShared::push_event(
  self : RuntimeShared,
  event : @dds_core.Event,
) -> Unit {
  if self.events.length() >= RUNTIME_EVENT_CAPACITY {
    ignore(self.events.remove(0))
    self.dropped_events += 1UL
  }
  self.events.push(event)
  match event {
    EndpointError(entity_id, error) =>
      self.record_endpoint_error(entity_id, error)
    _ => ()
  }
}

///|
/// Record a participant-level runtime failure and wake waiters so observers can
/// drain the event queue.
fn RuntimeShared::record_participant_error(
  self : RuntimeShared,
  error : @errors.RosError,
) -> Unit {
  self.push_event(EndpointError(0UL, error))
  self.notify()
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
      self.push_event(event)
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
      self.push_event(event)
    }
    self.change.notify()
  }
}

///|
fn RuntimeShared::notify(self : RuntimeShared) -> Unit {
  self.change.notify()
}

///|
/// Publish a new driver lifecycle state and notify `change` waiters.
fn RuntimeShared::set_driver_state(
  self : RuntimeShared,
  state : DriverState,
) -> Unit {
  if self.driver_state != state {
    self.driver_state = state
    self.notify()
  }
}

///|
/// Bounded wait allowed for a driver that was spawned but has not entered
/// `run()` yet.
const RUNTIME_DRIVER_START_TIMEOUT_MS : Int32 = 1000

///|
/// Wait until the participant driver is ready for blocking operations.
///
/// - `Running`: returns `Ok`.
/// - `NotSpawned`: yields once (`@async.pause()`) so a directly spawned
///   `run()` can enter its loop, then returns `InvalidState` if the driver
///   still has not started. This keeps waits bounded when no driver will
///   consume inbound data.
/// - `Stopped`: returns `InvalidState` immediately.
/// - `Spawned`: waits on the runtime change signal for up to
///   `RUNTIME_DRIVER_START_TIMEOUT_MS`, re-checking the state when notified
///   and once more at the timeout boundary. A driver that became `Running`
///   returns `Ok`; a stopped driver, closed participant, or driver that is
///   still `Spawned` at the timeout returns `InvalidState`.
/// - Closed participant: returns `InvalidState`.
///
/// Driver state transitions notify `change`, so blocked waiters in `take`,
/// `receive_response`, `take_request`, and the graph waits wake and re-check
/// this condition after a driver stops instead of hanging.
async fn RuntimeShared::ensure_driver_for_wait(
  self : RuntimeShared,
) -> Result[Unit, @errors.RosError] {
  let mut yielded_for_not_spawned = false
  while true {
    if self.closed {
      return Err(
        @errors.RosError::invalid_state("the DDS runtime participant is closed"),
      )
    }
    let version = self.change.version
    match self.driver_state {
      Running => return Ok(())
      Stopped =>
        return Err(
          @errors.RosError::invalid_state(
            "the DDS runtime driver is not running; start DdsParticipant::run() or DdsParticipant::spawn_driver() before waiting",
          ),
        )
      NotSpawned =>
        if !yielded_for_not_spawned {
          // A caller may have just spawned `run()` directly into a task
          // group. Give the scheduler one chance to enter the driver before
          // declaring it absent.
          yielded_for_not_spawned = true
          @async.pause()
          continue
        } else {
          return Err(
            @errors.RosError::invalid_state(
              "the DDS runtime driver is not running; start DdsParticipant::run() or DdsParticipant::spawn_driver() before waiting",
            ),
          )
        }
      Spawned =>
        match
          @async.with_timeout_opt(RUNTIME_DRIVER_START_TIMEOUT_MS, async fn() {
            self.change.wait_after(version)
          }) {
          Some(_) => ()
          None => {
            // The timeout can race a driver state transition. Re-check once
            // at the boundary so a driver that became `Running` (or a
            // participant that closed) is not misreported as a timeout.
            if self.closed {
              return Err(
                @errors.RosError::invalid_state(
                  "the DDS runtime participant is closed",
                ),
              )
            }
            match self.driver_state {
              Running => return Ok(())
              NotSpawned | Stopped =>
                return Err(
                  @errors.RosError::invalid_state(
                    "the DDS runtime driver is not running; start DdsParticipant::run() or DdsParticipant::spawn_driver() before waiting",
                  ),
                )
              Spawned =>
                return Err(
                  @errors.RosError::invalid_state(
                    "the DDS runtime driver did not start within " +
                    RUNTIME_DRIVER_START_TIMEOUT_MS.to_string() +
                    " ms; start DdsParticipant::run() or DdsParticipant::spawn_driver() before waiting",
                  ),
                )
            }
          }
        }
    }
  } nobreak {
    Err(
      @errors.RosError::invalid_state(
        "the DDS runtime driver wait stopped unexpectedly",
      ),
    )
  }
}
