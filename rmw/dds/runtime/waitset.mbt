///|
/// A triggerable condition that wakes every wait set waiting on it.
///
/// A trigger is latched: `trigger` sets the condition and wakes waiters, and
/// the next wait that observes it reports it ready and clears the latch.
/// Triggering an already triggered condition is idempotent.
pub struct GuardCondition {
  priv mut triggered : Bool
  priv change : ChangeSignal
}

///|
pub fn GuardCondition::new() -> GuardCondition {
  { triggered: false, change: ChangeSignal::new(), }
}

///|
/// Trigger the condition and wake waiters. Does nothing once closed.
pub fn GuardCondition::trigger(self : GuardCondition) -> Unit {
  if self.change.closed {
    return
  }
  self.triggered = true
  self.change.notify()
}

///|
/// Destroy the condition: clear the latch, wake waiters, and ignore later
/// triggers. Closing is idempotent.
pub fn GuardCondition::close(self : GuardCondition) -> Unit {
  self.triggered = false
  self.change.close()
}

///|
/// Return whether the condition is currently latched as triggered.
pub fn GuardCondition::is_triggered(self : GuardCondition) -> Bool {
  self.triggered && !self.change.closed
}

///|
pub fn GuardCondition::is_closed(self : GuardCondition) -> Bool {
  self.change.closed
}

///|
/// A set of runtime entities and guard conditions waited on together.
///
/// Registration order defines the slot index reported by `WaitSetResult`.
/// Entity readiness is level-triggered: an entity whose queue is non-empty is
/// ready on every call until its queue is drained. Guard condition readiness is
/// latched: the wait that observes a trigger clears it.
pub struct WaitSet {
  priv mut subscriptions : Array[SubscriptionHandle]
  priv mut services : Array[ServiceHandle]
  priv mut clients : Array[ClientHandle]
  priv mut guard_conditions : Array[GuardCondition]
}

///|
pub fn WaitSet::new() -> WaitSet {
  { subscriptions: [], services: [], clients: [], guard_conditions: [], }
}

///|
/// Register a subscription and return its slot index.
pub fn WaitSet::add_subscription(
  self : WaitSet,
  subscription : SubscriptionHandle,
) -> Int32 {
  let index = self.subscriptions.length()
  self.subscriptions.push(subscription)
  index
}

///|
/// Register a service server and return its slot index.
pub fn WaitSet::add_service(self : WaitSet, service : ServiceHandle) -> Int32 {
  let index = self.services.length()
  self.services.push(service)
  index
}

///|
/// Register a service client and return its slot index.
pub fn WaitSet::add_client(self : WaitSet, client : ClientHandle) -> Int32 {
  let index = self.clients.length()
  self.clients.push(client)
  index
}

///|
/// Register a guard condition and return its slot index.
pub fn WaitSet::add_guard_condition(
  self : WaitSet,
  condition : GuardCondition,
) -> Int32 {
  let index = self.guard_conditions.length()
  self.guard_conditions.push(condition)
  index
}

///|
/// Remove every registered entity and guard condition.
pub fn WaitSet::clear(self : WaitSet) -> Unit {
  self.subscriptions = []
  self.services = []
  self.clients = []
  self.guard_conditions = []
}

///|
pub fn WaitSet::subscription_count(self : WaitSet) -> Int32 {
  self.subscriptions.length()
}

///|
pub fn WaitSet::service_count(self : WaitSet) -> Int32 {
  self.services.length()
}

///|
pub fn WaitSet::client_count(self : WaitSet) -> Int32 {
  self.clients.length()
}

///|
pub fn WaitSet::guard_condition_count(self : WaitSet) -> Int32 {
  self.guard_conditions.length()
}

///|
/// Readiness of each registered wait set entry when `WaitSet::wait` returned.
///
/// A guard condition entry reports ready exactly once per trigger: the wait
/// that observes it clears the latch.
#derive(Eq, Debug)
pub struct WaitSetResult {
  priv subscriptions : Array[Bool]
  priv services : Array[Bool]
  priv clients : Array[Bool]
  priv guard_conditions : Array[Bool]
  priv timed_out : Bool
}

///|
fn waitset_bool_at(values : Array[Bool], index : Int32) -> Bool {
  if index >= 0 && index < values.length() {
    values[index]
  } else {
    false
  }
}

///|
pub fn WaitSetResult::subscription_ready(
  self : WaitSetResult,
  index : Int32,
) -> Bool {
  waitset_bool_at(self.subscriptions, index)
}

///|
pub fn WaitSetResult::service_ready(
  self : WaitSetResult,
  index : Int32,
) -> Bool {
  waitset_bool_at(self.services, index)
}

///|
pub fn WaitSetResult::client_ready(self : WaitSetResult, index : Int32) -> Bool {
  waitset_bool_at(self.clients, index)
}

///|
pub fn WaitSetResult::guard_condition_ready(
  self : WaitSetResult,
  index : Int32,
) -> Bool {
  waitset_bool_at(self.guard_conditions, index)
}

///|
/// Return whether the wait ended because its timeout elapsed. A timed out wait
/// reports every entry as not ready.
pub fn WaitSetResult::timed_out(self : WaitSetResult) -> Bool {
  self.timed_out
}

///|
/// Return whether any registered entry is ready.
pub fn WaitSetResult::any_ready(self : WaitSetResult) -> Bool {
  self.subscriptions.any(fn(value) { value }) ||
  self.services.any(fn(value) { value }) ||
  self.clients.any(fn(value) { value }) ||
  self.guard_conditions.any(fn(value) { value })
}

///|
priv struct WaitSetParticipant {
  participant : DdsParticipant
  version : UInt64
}

///|
priv struct WaitSetGuard {
  condition : GuardCondition
  version : UInt64
}

///|
priv struct WaitSetSnapshot {
  result : WaitSetResult
  participants : Array[WaitSetParticipant]
  guards : Array[WaitSetGuard]
  active_endpoints : Bool
  open_guards : Bool
}

///|
fn waitset_add_participant(
  participants : Array[WaitSetParticipant],
  participant : DdsParticipant,
) -> Unit {
  let guid = participant.participant_guid()
  for entry in participants {
    if entry.participant.participant_guid() == guid {
      return
    }
  }
  participants.push({ participant, version: participant.change_version(), })
}

///|
/// Check every registered entry and capture the change versions that must be
/// awaited. No await point separates the version capture from the readiness
/// check, so a change cannot be missed between them.
fn WaitSet::inspect(self : WaitSet) -> WaitSetSnapshot {
  let subscription_ready : Array[Bool] = []
  let service_ready : Array[Bool] = []
  let client_ready : Array[Bool] = []
  let guard_ready : Array[Bool] = []
  let participants : Array[WaitSetParticipant] = []
  let guards : Array[WaitSetGuard] = []
  let mut active_endpoints = false
  let mut open_guards = false
  for subscription in self.subscriptions {
    let mut ready = false
    if subscription.is_active() {
      active_endpoints = true
      waitset_add_participant(participants, subscription.participant)
      ready = match subscription.queue_length() {
        Ok(length) => length > 0
        Err(_) => false
      }
    }
    subscription_ready.push(ready)
  }
  for service in self.services {
    let mut ready = false
    if service.is_active() {
      active_endpoints = true
      waitset_add_participant(participants, service.participant)
      ready = match service.pending_request_count() {
        Ok(count) => count > 0
        Err(_) => false
      }
    }
    service_ready.push(ready)
  }
  for client in self.clients {
    let mut ready = false
    if client.is_active() {
      active_endpoints = true
      waitset_add_participant(participants, client.participant)
      ready = match client.pending_response_count() {
        Ok(count) => count > 0
        Err(_) => false
      }
    }
    client_ready.push(ready)
  }
  for condition in self.guard_conditions {
    let mut ready = false
    if condition.change.closed {
      condition.triggered = false
    } else {
      open_guards = true
      guards.push({ condition, version: condition.change.version, })
      if condition.triggered {
        condition.triggered = false
        ready = true
      }
    }
    guard_ready.push(ready)
  }
  {
    result: {
      subscriptions: subscription_ready,
      services: service_ready,
      clients: client_ready,
      guard_conditions: guard_ready,
      timed_out: false,
    },
    participants,
    guards,
    active_endpoints,
    open_guards,
  }
}

///|
fn WaitSet::timed_out_result(self : WaitSet) -> WaitSetResult {
  {
    subscriptions: Array::make(self.subscriptions.length(), false),
    services: Array::make(self.services.length(), false),
    clients: Array::make(self.clients.length(), false),
    guard_conditions: Array::make(self.guard_conditions.length(), false),
    timed_out: true,
  }
}

///|
/// Wait until at least one registered entry is ready or `timeout_ms` elapses.
///
/// `Some(0)` checks readiness once without blocking and `None` waits without a
/// deadline; a negative timeout fails with `InvalidArgument`. A timeout returns
/// `Ok` with `timed_out()` true and every entry reported not ready. When every
/// registered endpoint is closed (or its participant is closed) and no guard
/// condition is open, the wait fails with `InvalidState` instead of blocking
/// forever. Spurious wakeups are re-checked before returning.
pub async fn WaitSet::wait(
  self : WaitSet,
  timeout_ms? : Int32,
) -> Result[WaitSetResult, @errors.RosError] {
  let deadline : Int64? = match timeout_ms {
    Some(value) =>
      if value < 0 {
        return Err(
          @errors.RosError::invalid_argument(
            "the wait set timeout must not be negative",
          ),
        )
      } else {
        Some(@async.now() + value.to_int64())
      }
    None => None
  }
  while true {
    let snapshot = self.inspect()
    if snapshot.result.any_ready() {
      return Ok(snapshot.result)
    }
    if !snapshot.active_endpoints && !snapshot.open_guards {
      return Err(
        @errors.RosError::invalid_state("every wait set entity is closed"),
      )
    }
    let remaining : Int64? = match deadline {
      Some(value) => {
        let left = value - @async.now()
        if left <= 0L {
          let recheck = self.inspect()
          if recheck.result.any_ready() {
            return Ok(recheck.result)
          }
          return Ok(self.timed_out_result())
        } else {
          Some(left)
        }
      }
      None => None
    }
    let waits : Array[async () -> Unit] = []
    for entry in snapshot.participants {
      let participant = entry.participant
      let version = entry.version
      waits.push(async fn() { participant.wait_for_change(version) })
    }
    for entry in snapshot.guards {
      let condition = entry.condition
      let version = entry.version
      waits.push(async fn() { condition.change.wait_after(version) })
    }
    match remaining {
      Some(left) => {
        let wait_ms = if left > RUNTIME_MAX_TIMEOUT_MS {
          RUNTIME_MAX_TIMEOUT_MS.to_int()
        } else {
          left.to_int()
        }
        if wait_ms > 0 {
          waits.push(async fn() { @async.sleep(wait_ms) })
        }
      }
      None => ()
    }
    if waits.length() == 0 {
      return Err(
        @errors.RosError::invalid_state("the wait set has nothing to wait on"),
      )
    }
    ignore(@async.any(waits))
  } nobreak {
    Err(@errors.RosError::invalid_state("the wait set wait stopped"))
  }
}
