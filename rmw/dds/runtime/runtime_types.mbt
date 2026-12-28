///|
/// A change signal: a monotonically increasing version together with the
/// waiters woken whenever it advances.
///
/// The waiting contract is: read `version()`, inspect the state guarded by the
/// signal, then `wait_after(version)`. `notify` bumps the version and wakes
/// every waiter, so a change made between the inspection and the wait is never
/// missed. `wait_after` returns as soon as the version differs from the given
/// one or the signal is closed. `close` is idempotent and makes every later
/// wait return immediately.
pub struct ChangeSignal {
  priv mut version : UInt64
  priv changed : @async.Cond
  priv mut closed : Bool
}

///|
pub fn ChangeSignal::new() -> ChangeSignal {
  { version: 0UL, changed: Cond(), closed: false, }
}

///|
pub fn ChangeSignal::version(self : ChangeSignal) -> UInt64 {
  self.version
}

///|
pub fn ChangeSignal::notify(self : ChangeSignal) -> Unit {
  self.version += 1UL
  self.changed.broadcast()
}

///|
pub fn ChangeSignal::close(self : ChangeSignal) -> Unit {
  if !self.closed {
    self.closed = true
    self.notify()
  }
}

///|
pub async fn ChangeSignal::wait_after(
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
/// The kind of a core event, used to break down the runtime's dropped-event
/// counters.
#derive(Eq, Debug)
pub(all) enum EventKind {
  SampleAvailable
  RequestAvailable
  ResponseAvailable
  RequestExpired
  LateResponseDropped
  Matched
  GraphChanged
  Closed
  EndpointError
}

///|
/// The runtime's per-kind treatment of one core event.
///
/// Every core event variant is listed explicitly by `event_treatment`, one
/// variant per arm: a variant the runtime only buffers is still named instead
/// of being covered by a wildcard, so adding a core event is a compile error
/// until the runtime states what it does with it. The kind travels with the
/// treatment because the dropped-event counters are keyed by it.
priv enum EventTreatment {
  /// Buffered for `DdsParticipant::take_events` and otherwise ignored; the
  /// high-level API observes samples and requests by polling the endpoint.
  Buffered(EventKind)
  /// Buffered, and wakes graph waiters because the graph or a match count
  /// changed.
  AffectsGraph(EventKind)
  /// Buffered, and recorded in the endpoint error queue.
  RecordsEndpointError(UInt64, @errors.RosError)
}

///|
/// Decide the runtime's treatment of one core event.
///
/// The match lists every core event variant without a wildcard so a new
/// variant fails to compile here instead of being buffered silently as
/// something else.
fn event_treatment(event : @dds_core.Event) -> EventTreatment {
  match event {
    SampleAvailable(_) => Buffered(SampleAvailable)
    RequestAvailable(_) => Buffered(RequestAvailable)
    ResponseAvailable(_, _) => Buffered(ResponseAvailable)
    RequestExpired(_, _) => Buffered(RequestExpired)
    LateResponseDropped(_, _) => Buffered(LateResponseDropped)
    Matched(_, _) => AffectsGraph(Matched)
    GraphChanged => AffectsGraph(GraphChanged)
    Closed => Buffered(Closed)
    EndpointError(entity_id, error) => RecordsEndpointError(entity_id, error)
  }
}

///|
/// Return the kind counted when the runtime drops `event` because the event
/// queue was full.
fn event_kind(event : @dds_core.Event) -> EventKind {
  match event_treatment(event) {
    Buffered(kind) | AffectsGraph(kind) => kind
    RecordsEndpointError(_, _) => EndpointError
  }
}

///|
/// Return whether an event signals a graph or match-count change, so the
/// runtime wakes graph waiters when it drains the event.
fn event_affects_graph(event : @dds_core.Event) -> Bool {
  match event_treatment(event) {
    AffectsGraph(_) => true
    Buffered(_) | RecordsEndpointError(_, _) => false
  }
}

///|
/// Shared state between the participant handle, its endpoint handles, and the
/// driver task.
///
/// MoonBit async is cooperative and single-threaded: a task only yields at an
/// await point, so a section without an await is atomic with respect to every
/// other task. The core state machine and every queue derived from it are only
/// touched inside `with_core_locked`, whose body is a synchronous closure: an
/// await cannot be written into such a body, so the atomicity is enforced by
/// the type instead of a convention. `core_gate` serializes the asynchronous
/// driver and shutdown entry points; `with_core_gate` holds it across exactly
/// one `with_core_locked` body.
priv struct RuntimeShared {
  core : @dds_core.DdsCore
  core_gate : @async.Mutex
  mut core_locked : Bool
  send_lock : @async.Mutex
  close_lock : @async.Mutex
  sockets : RuntimeSockets
  inbox : @async.Queue[InboundDatagram]
  mut outbox : Array[@dds_core.Effect]
  change : ChangeSignal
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
  dropped_events_by_kind : Array[(EventKind, UInt64)]
}

///|
/// Run `body` as one synchronous critical section over the core state.
///
/// The critical section covers the `DdsCore` state machine and the runtime
/// fields derived from it: `outbox`, `events`, `endpoint_errors`, and the
/// dropped-event counters. Those fields may only be read or written inside
/// `body`.
///
/// `body` is a synchronous closure, so it cannot call an async function and
/// therefore cannot await. A section can never yield, which is what makes it
/// atomic with respect to the driver task and every other task. Adding an
/// await to a section is a compile error rather than a review comment.
///
/// Synchronous handle operations call this directly: they cannot take
/// `core_gate`, and they do not need to, because the driver holds the gate
/// only across one of these sections and so never yields while holding it.
/// Asynchronous entry points use `with_core_gate`, which brackets one call to
/// this function with the gate.
///
/// Sections are not reentrant: `body` must not call a handle operation or
/// another `with_core_locked` section.
fn[T] RuntimeShared::with_core_locked(
  self : RuntimeShared,
  body : () -> T,
) -> T {
  if self.core_locked {
    abort(
      "the DDS runtime core critical section is not reentrant: a handle operation must not be called from inside with_core_locked",
    )
  }
  self.core_locked = true
  let result = body()
  self.core_locked = false
  result
}

///|
/// Run `body` as one synchronous critical section while holding `core_gate`.
///
/// This is the only place `core_gate` is acquired. `body` is synchronous, so
/// the gate is held across exactly one `with_core_locked` body with no await
/// point between the acquire and the release. The gate therefore serializes
/// the asynchronous entry points (driver datagram processing, deadline
/// handling, shutdown) against each other, and a synchronous handle operation
/// can never observe it held.
async fn[T] RuntimeShared::with_core_gate(
  self : RuntimeShared,
  body : () -> T,
) -> T {
  self.core_gate.acquire()
  defer self.core_gate.release()
  self.with_core_locked(body)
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
/// Must be called from inside a `with_core_locked` section.
fn RuntimeShared::push_event(
  self : RuntimeShared,
  event : @dds_core.Event,
) -> Unit {
  let treatment = event_treatment(event)
  if self.events.length() >= RUNTIME_EVENT_CAPACITY {
    let dropped = self.events.remove(0)
    self.dropped_events += 1UL
    self.record_dropped_event(event_kind(dropped))
  }
  self.events.push(event)
  match treatment {
    Buffered(_) | AffectsGraph(_) => ()
    RecordsEndpointError(entity_id, error) =>
      self.record_endpoint_error(entity_id, error)
  }
}

///|
fn RuntimeShared::record_dropped_event(
  self : RuntimeShared,
  kind : EventKind,
) -> Unit {
  for index in 0..<self.dropped_events_by_kind.length() {
    if self.dropped_events_by_kind[index].0 == kind {
      let (_, count) = self.dropped_events_by_kind[index]
      self.dropped_events_by_kind[index] = (kind, count + 1UL)
      return
    }
  }
  self.dropped_events_by_kind.push((kind, 1UL))
}

///|
/// Must be called from inside a `with_core_locked` section.
fn RuntimeShared::record_participant_error(
  self : RuntimeShared,
  error : @errors.RosError,
) -> Unit {
  self.push_event(EndpointError(0UL, error))
  self.notify()
}

///|
/// Must be called from inside a `with_core_locked` section.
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
      if event_affects_graph(event) {
        graph_changed = true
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
/// Must be called from inside a `with_core_locked` section.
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
      if event_affects_graph(event) {
        graph_changed = true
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
