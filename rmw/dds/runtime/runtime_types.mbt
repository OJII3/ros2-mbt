///|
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
  Running
  /// The driver stopped after being cancelled, after returning from `run()`,
  /// or because the participant closed before a spawned driver started.
  Stopped
}

///|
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
pub fn EndpointErrorInfo::entity_id(self : EndpointErrorInfo) -> UInt64 {
  self.entity_id
}

///|
pub fn EndpointErrorInfo::error(self : EndpointErrorInfo) -> @errors.RosError {
  self.error
}

///|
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
const RUNTIME_INTERNAL_ENTITY_KEY_BASE : UInt32 = 0xFF0000U

///|
const RUNTIME_INTERNAL_ENTITY_KEY_MAX : UInt32 = 0xFFFFFFU

///|
const RUNTIME_ENDPOINT_ERROR_CAPACITY : Int32 = 64

///|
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
  /// Signalled only when the participant graph changes or an endpoint match
  /// count changes, so graph guard conditions do not wake on every publish
  /// or receive.
  graph_change : ChangeSignal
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
fn RuntimeShared::record_participant_error(
  self : RuntimeShared,
  error : @errors.RosError,
) -> Unit {
  self.push_event(EndpointError(0UL, error))
  self.notify()
}

///|
fn RuntimeShared::drain_core_locked(self : RuntimeShared) -> Unit {
  let mut changed = false
  let mut graph_changed = false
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
        GraphChanged | Matched(_, _) => graph_changed = true
        _ => ()
      }
      self.push_event(event)
    }
  }
  if changed {
    self.change.notify()
  }
  if graph_changed {
    self.graph_change.notify()
  }
}

///|
fn RuntimeShared::drain_core_after_error(self : RuntimeShared) -> Unit {
  let effects = self.core.take_effects()
  if effects.length() > 0 {
    for effect in effects {
      self.outbox.push(effect)
    }
    self.change.notify()
  }
  let events = self.core.take_events()
  if events.length() > 0 {
    let mut graph_changed = false
    for event in events {
      match event {
        GraphChanged | Matched(_, _) => graph_changed = true
        _ => ()
      }
      self.push_event(event)
    }
    self.change.notify()
    if graph_changed {
      self.graph_change.notify()
    }
  }
}

///|
fn RuntimeShared::notify(self : RuntimeShared) -> Unit {
  self.change.notify()
}

///|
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
const RUNTIME_DRIVER_START_TIMEOUT_MS : Int32 = 1000

///|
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
