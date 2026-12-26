///|
/// Policy for a subscription or timer callback that returns an error.
#derive(Eq, Debug)
pub(all) enum CallbackErrorPolicy {
  /// Record the error and keep the executor loop running.
  Continue
  /// Record the error and stop spinning, returning the error from `spin`.
  Stop
}

///|
/// Identify which kind of callback failed.
#derive(Eq, Debug)
pub(all) enum CallbackErrorSource {
  /// A subscription callback for the given ROS topic name.
  Subscription(String)
  /// A timer callback with the given period in milliseconds.
  Timer(Int32)
}

///|
/// One subscription or timer callback failure observed by the executor.
#derive(Eq, Debug)
pub struct CallbackError {
  priv source : CallbackErrorSource
  priv node_namespace : String
  priv node_name : String
  priv error : @errors.RosError
}

///|
fn CallbackError::new(
  source : CallbackErrorSource,
  node_namespace : String,
  node_name : String,
  error : @errors.RosError,
) -> CallbackError {
  { source, node_namespace, node_name, error, }
}

///|
/// Return the callback that failed.
pub fn CallbackError::source(self : CallbackError) -> CallbackErrorSource {
  self.source
}

///|
/// Return the ROS namespace of the node that owns the callback.
pub fn CallbackError::node_namespace(self : CallbackError) -> String {
  self.node_namespace
}

///|
/// Return the ROS name of the node that owns the callback.
pub fn CallbackError::node_name(self : CallbackError) -> String {
  self.node_name
}

///|
/// Return the structured callback error.
pub fn CallbackError::error(self : CallbackError) -> @errors.RosError {
  self.error
}

///|
/// Bounded capacity of the executor callback error queue.
const EXECUTOR_CALLBACK_ERROR_CAPACITY : Int32 = 64

///|
/// Maximum number of samples delivered to one subscription in a single
/// executor pass. A subscription with more queued samples is processed over
/// multiple passes, yielding between passes so timers and other subscriptions
/// are not starved.
const EXECUTOR_SAMPLES_PER_SUBSCRIPTION : Int32 = 8

///|
/// Drive ROS node drivers, subscription callbacks, and user timers.
///
/// `spin` starts each node's runtime participant driver in a task group and
/// runs a single loop that waits for runtime change signals, timer changes,
/// and the next user timer deadline. Subscription callbacks and timer
/// callbacks run sequentially on that loop; runtime handle operations and
/// service/action waits remain available from other tasks while it runs.
///
/// Each pass runs due user timers first and then processes at most
/// `EXECUTOR_SAMPLES_PER_SUBSCRIPTION` samples per subscription. If queued
/// samples remain, the loop yields with `@async.pause()` before the next pass.
/// Shutdown is checked at the start of every pass and between callbacks, and
/// each callback races the executor shutdown signal so a slow async callback
/// cannot block shutdown. A callback that loses that race is cancelled;
/// callbacks that must finish cleanup can wrap that work in
/// `@async.protect_from_cancel`. Callbacks still run one at a time.
pub struct Executor {
  priv nodes : Array[RosNode]
  priv mut running : Bool
  priv mut ready : Bool
  priv mut shutdown_requested : Bool
  priv shutdown_signal : RosWakeSignal
  priv mut callback_error_policy : CallbackErrorPolicy
  priv mut callback_errors : Array[CallbackError]
}

///|
/// Create an executor with no nodes attached.
pub fn Executor::new() -> Executor {
  {
    nodes: [],
    running: false,
    ready: false,
    shutdown_requested: false,
    shutdown_signal: RosWakeSignal::new(),
    callback_error_policy: Continue,
    callback_errors: [],
  }
}

///|
/// Set how the executor handles a callback error. The default is `Continue`.
pub fn Executor::set_callback_error_policy(
  self : Executor,
  policy : CallbackErrorPolicy,
) -> Unit {
  self.callback_error_policy = policy
}

///|
/// Return the current callback error policy.
pub fn Executor::callback_error_policy(self : Executor) -> CallbackErrorPolicy {
  self.callback_error_policy
}

///|
/// Take all buffered callback errors, oldest first, and clear the queue.
pub fn Executor::take_callback_errors(self : Executor) -> Array[CallbackError] {
  let errors = self.callback_errors
  self.callback_errors = []
  errors
}

///|
/// Record a callback error in the bounded queue, dropping the oldest entry on
/// overflow.
fn Executor::record_callback_error(
  self : Executor,
  error : CallbackError,
) -> Unit {
  if self.callback_errors.length() >= EXECUTOR_CALLBACK_ERROR_CAPACITY {
    ignore(self.callback_errors.remove(0))
  }
  self.callback_errors.push(error)
}

///|
/// Add a node before spinning the executor.
pub fn Executor::add_node(
  self : Executor,
  node : RosNode,
) -> Result[Unit, @errors.RosError] {
  if self.running {
    return Err(
      @errors.RosError::invalid_state(
        "cannot add a ROS node while the executor is spinning",
      ),
    )
  }
  if self.shutdown_requested {
    return Err(
      @errors.RosError::invalid_state(
        "cannot add a ROS node after the executor was shut down",
      ),
    )
  }
  if node.closed {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  if node.executor_attached {
    return Err(
      @errors.RosError::invalid_state(
        "a ROS node can only belong to one executor",
      ),
    )
  }
  if self.nodes.any(fn(existing) {
      existing.participant.participant_guid() ==
      node.participant.participant_guid()
    }) {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS node is already attached to this executor",
      ),
    )
  }
  node.executor_attached = true
  self.nodes.push(node)
  Ok(())
}

///|
/// Return whether this executor is currently spinning with every open
/// attached node's participant driver running.
pub fn Executor::is_running(self : Executor) -> Bool {
  self.running && self.ready
}

///|
/// Request a running executor to stop. Idempotent.
pub fn Executor::shutdown(self : Executor) -> Unit {
  if self.shutdown_requested {
    return
  }
  self.shutdown_requested = true
  self.shutdown_signal.notify()
  if !self.running {
    self.release_nodes()
  }
}

///|
/// Detach all nodes so they can be attached to another executor.
fn Executor::release_nodes(self : Executor) -> Unit {
  for node in self.nodes {
    node.executor_attached = false
  }
  self.nodes.clear()
}

///|
/// Run the node drivers and execute subscription and timer callbacks until
/// shutdown is requested or all attached nodes are closed.
pub async fn Executor::spin(self : Executor) -> Result[Unit, @errors.RosError] {
  if self.running {
    return Err(
      @errors.RosError::invalid_state("the ROS executor is already spinning"),
    )
  }
  if self.shutdown_requested {
    return Ok(())
  }
  if self.nodes.length() == 0 {
    return Err(
      @errors.RosError::invalid_state(
        "cannot spin an executor with no ROS nodes",
      ),
    )
  }
  self.running = true
  self.ready = false
  defer {
    self.running = false
    self.ready = false
    self.release_nodes()
  }
  let mut loop_result : Result[Unit, @errors.RosError] = Ok(())
  let cancellation = @async.handle_cancellation(async fn() {
    let _ = @async.with_task_group() <| group => {
      for node in self.nodes {
        if !node.closed && !node.participant.is_closed() {
          node.participant.spawn_driver(group)
        }
      }
      let mut driver_wait_failed = false
      match self.wait_for_drivers_ready() {
        Ok(_) => ()
        Err(error) => {
          loop_result = Err(error)
          driver_wait_failed = true
        }
      }
      if !driver_wait_failed {
        if !self.shutdown_requested && !self.all_nodes_closed() {
          self.ready = true
        }
        loop_result = self.spin_loop()
      }
    }
  }) catch {
    error =>
      return Err(
        @errors.RosError::invalid_state(
          "unexpected ROS executor failure: " + @debug.to_string(error),
        ),
      )
  }
  match cancellation {
    Some(_) => loop_result
    None => Ok(())
  }
}

///|
/// Wait until every open attached node's participant driver is running.
///
/// The wait is event-driven. It captures the shutdown version and each open
/// participant's change version, inspects the driver state, and waits for the
/// shutdown signal or any participant change. Driver transitions notify the
/// participant change signal, so no polling is needed.
///
/// A closed node is skipped. An open node whose participant is closed, or
/// whose driver is `NotSpawned` or `Stopped`, can never become ready and
/// returns `InvalidState` instead of spinning. An executor that was shut down
/// during startup returns `Ok` so the loop can observe the shutdown.
async fn Executor::wait_for_drivers_ready(
  self : Executor,
) -> Result[Unit, @errors.RosError] {
  while true {
    let shutdown_version = self.shutdown_signal.version
    if self.shutdown_requested {
      return Ok(())
    }
    let waits : Array[async () -> Unit] = []
    waits.push(async fn() { self.shutdown_signal.wait_after(shutdown_version) })
    let mut all_running = true
    let mut any_open = false
    for node in self.nodes {
      if node.closed {
        continue
      }
      if node.participant.is_closed() {
        return Err(
          @errors.RosError::invalid_state(
            "the DDS runtime participant is closed",
          ),
        )
      }
      any_open = true
      let version = node.participant.change_version()
      match node.participant.driver_state() {
        Running => ()
        Spawned => {
          all_running = false
          waits.push(async fn() { node.participant.wait_for_change(version) })
        }
        NotSpawned | Stopped =>
          return Err(
            @errors.RosError::invalid_state(
              "the ROS executor could not start the runtime driver for node " +
              node.participant.node_namespace() +
              "/" +
              node.participant.node_name(),
            ),
          )
      }
    }
    if all_running || !any_open {
      return Ok(())
    }
    ignore(@async.any(waits))
  } nobreak {
    Err(
      @errors.RosError::invalid_state(
        "the ROS executor driver readiness wait stopped unexpectedly",
      ),
    )
  }
}

///|
/// Outcome of racing one callback against the executor shutdown signal.
priv enum CallbackOutcome {
  /// The callback returned its result before shutdown was requested.
  CallbackDone(Result[Unit, @errors.RosError])
  /// Shutdown won the race and the callback task was cancelled.
  CallbackCancelled
}

///|
/// Run one subscription or timer callback while racing the executor shutdown
/// signal. If shutdown wins, `@async.any` cancels the callback task so a slow
/// callback cannot delay shutdown. Callbacks still run one at a time; a
/// callback that must finish cleanup can wrap it in
/// `@async.protect_from_cancel`.
async fn Executor::run_callback(
  self : Executor,
  callback : async () -> Result[Unit, @errors.RosError],
) -> CallbackOutcome {
  let shutdown_version = self.shutdown_signal.version
  if self.shutdown_requested {
    return CallbackCancelled
  }
  @async.any([
    async fn() { CallbackDone(callback()) },
    async fn() {
      self.shutdown_signal.wait_after(shutdown_version)
      CallbackCancelled
    },
  ])
}

///|
/// Execute due timers and one budgeted slice of queued subscription samples.
///
/// Due timers run first so a busy subscription cannot starve them. Each
/// subscription receives at most `EXECUTOR_SAMPLES_PER_SUBSCRIPTION` samples
/// per pass, and all subscriptions are visited in one pass before yielding.
/// Returns `true` when at least one subscription still has queued samples that
/// were not delivered because its budget was exhausted.
async fn Executor::process_ready(
  self : Executor,
) -> Result[Bool, @errors.RosError] {
  if self.should_stop() {
    return Ok(false)
  }
  match self.process_timers() {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  if self.should_stop() {
    return Ok(false)
  }
  let mut more_work = false
  for node_index in 0..<self.nodes.length() {
    let node = self.nodes[node_index]
    if executor_node_unavailable(node) {
      continue
    }
    let mut index = 0
    while index < node.subscriptions.length() {
      let state = node.subscriptions[index]
      index += 1
      if !state.active || state.direct_take {
        continue
      }
      let mut processed = 0
      while processed < EXECUTOR_SAMPLES_PER_SUBSCRIPTION &&
            state.active &&
            !state.direct_take &&
            !executor_node_unavailable(node) {
        let sample = match state.handle.try_take() {
          Ok(value) => value
          Err(message) =>
            if !state.active ||
              executor_node_unavailable(node) ||
              !state.handle.is_active() {
              break
            } else {
              return Err(message)
            }
        }
        match sample {
          Some(payload) => {
            processed += 1
            let outcome = self.run_callback(async fn() {
              (state.callback)(payload)
            })
            match outcome {
              CallbackCancelled => return Ok(false)
              CallbackDone(result) =>
                match result {
                  Ok(_) => ()
                  Err(message) => {
                    self.record_callback_error(
                      CallbackError::new(
                        Subscription(state.handle.topic_name()),
                        node.participant.node_namespace(),
                        node.participant.node_name(),
                        message,
                      ),
                    )
                    if self.callback_error_policy == Stop {
                      return Err(message)
                    }
                  }
                }
            }
            if self.should_stop() {
              return Ok(false)
            }
          }
          None => break
        }
      }
      if processed >= EXECUTOR_SAMPLES_PER_SUBSCRIPTION &&
        state.active &&
        !state.direct_take &&
        !executor_node_unavailable(node) {
        match state.handle.queue_length() {
          Ok(length) => if length > 0 { more_work = true }
          // Be conservative when the queue length cannot be read: run
          // another pass so queued samples are not stranded.
          Err(_) => more_work = true
        }
      }
    }
  }
  if !more_work && !self.should_stop() {
    // A sample can arrive on a subscription that was already visited while a
    // later callback in this pass was awaiting. Re-check every active
    // callback-driven subscription before reporting that no work remains so
    // such a sample is processed by the next pass instead of waiting for an
    // unrelated notification.
    for node in self.nodes {
      if executor_node_unavailable(node) {
        continue
      }
      for state in node.subscriptions {
        if !state.active || state.direct_take {
          continue
        }
        match state.handle.queue_length() {
          Ok(length) => if length > 0 { more_work = true }
          // Be conservative when the queue length cannot be read.
          Err(_) => more_work = true
        }
      }
    }
  }
  Ok(more_work)
}

///|
/// Compute the next deadline for a timer anchored to its previous deadline.
///
/// The result is `previous_deadline_ms + period_ms`, advanced by whole periods
/// until it is strictly greater than `now_ms`. Ticks that elapsed while the
/// executor was busy are skipped instead of being fired in a burst; the timer
/// callback runs at most once per executor pass.
fn executor_next_timer_deadline(
  previous_deadline_ms : Int64,
  period_ms : Int32,
  now_ms : Int64,
) -> Int64 {
  let period = period_ms.to_int64()
  if period <= 0L {
    return now_ms + 1L
  }
  let mut next = previous_deadline_ms + period
  if next <= now_ms {
    let missed = (now_ms - next) / period + 1L
    next += missed * period
  }
  next
}

///|
/// Run each user timer whose deadline has elapsed once and reschedule it.
///
/// The new deadline is anchored to the previous deadline so timer drift does
/// not accumulate. If the new deadline is already in the past, missed ticks
/// are skipped by advancing to the next future deadline; a timer never fires
/// more than once in a pass.
async fn Executor::process_timers(
  self : Executor,
) -> Result[Unit, @errors.RosError] {
  for node_index in 0..<self.nodes.length() {
    let node = self.nodes[node_index]
    if executor_node_unavailable(node) {
      continue
    }
    let mut index = 0
    while index < node.timers.length() {
      let timer = node.timers[index]
      index += 1
      if !timer.active || executor_node_unavailable(node) {
        continue
      }
      if timer.next_deadline_ms <= @async.now() {
        let outcome = self.run_callback(timer.callback)
        match outcome {
          CallbackCancelled => return Ok(())
          CallbackDone(result) =>
            match result {
              Ok(_) => ()
              Err(message) => {
                self.record_callback_error(
                  CallbackError::new(
                    Timer(timer.period_ms),
                    node.participant.node_namespace(),
                    node.participant.node_name(),
                    message,
                  ),
                )
                if self.callback_error_policy == Stop {
                  return Err(message)
                }
              }
            }
        }
        if timer.active && !executor_node_unavailable(node) {
          timer.next_deadline_ms = executor_next_timer_deadline(
            timer.next_deadline_ms,
            timer.period_ms,
            @async.now(),
          )
        }
        if self.should_stop() {
          return Ok(())
        }
      }
    }
  }
  Ok(())
}

///|
/// Return the earliest deadline among all active user timers.
fn Executor::next_timer_deadline(self : Executor) -> Int64? {
  let mut next : Int64? = None
  for node in self.nodes {
    if executor_node_unavailable(node) {
      continue
    }
    for timer in node.timers {
      if !timer.active {
        continue
      }
      match next {
        None => next = Some(timer.next_deadline_ms)
        Some(current) =>
          if timer.next_deadline_ms < current {
            next = Some(timer.next_deadline_ms)
          }
      }
    }
  }
  next
}

///|
/// Return whether a node can no longer run callbacks because the node or its
/// runtime participant is closed.
fn executor_node_unavailable(node : RosNode) -> Bool {
  node.closed || node.participant.is_closed()
}

///|
/// Return whether an executor pass must stop: shutdown was requested or no
/// open node remains.
fn Executor::should_stop(self : Executor) -> Bool {
  self.shutdown_requested || self.all_nodes_closed()
}

///|
/// Return whether every attached node has been closed or its runtime
/// participant is closed.
fn Executor::all_nodes_closed(self : Executor) -> Bool {
  for node in self.nodes {
    if !executor_node_unavailable(node) {
      return false
    }
  }
  true
}

///|
/// Wait for a runtime change, timer change, shutdown request, or the next
/// timer deadline, then process ready work again.
async fn Executor::spin_loop(self : Executor) -> Result[Unit, @errors.RosError] {
  while true {
    // Capture the change versions before the pass. Callbacks awaited during
    // the pass may let notifications (for example a sample arriving on a
    // subscription already visited) bump these versions. Recording the
    // versions first means the wait below returns immediately for such a
    // notification instead of absorbing it.
    let shutdown_version = self.shutdown_signal.version
    let versions : Array[(UInt64, UInt64)] = []
    for node in self.nodes {
      versions.push(
        (node.timer_changes.version, node.participant.change_version()),
      )
    }
    let more_work = match self.process_ready() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if self.should_stop() {
      return Ok(())
    }
    if more_work {
      // Queued samples remain beyond this pass's budget. Yield instead of
      // spinning synchronously so other tasks and timers get a chance to run.
      @async.pause()
      continue
    }
    let waits : Array[async () -> Unit] = []
    waits.push(async fn() { self.shutdown_signal.wait_after(shutdown_version) })
    let mut node_index = 0
    while node_index < self.nodes.length() {
      let node = self.nodes[node_index]
      let (timer_version, participant_version) = versions[node_index]
      node_index += 1
      if executor_node_unavailable(node) {
        continue
      }
      waits.push(async fn() { node.timer_changes.wait_after(timer_version) })
      waits.push(async fn() {
        node.participant.wait_for_change(participant_version)
      })
    }
    match self.next_timer_deadline() {
      Some(deadline) => {
        let remaining = deadline - @async.now()
        if remaining > 0L {
          let wait_ms = if remaining > 2147483647L {
            2147483647
          } else {
            remaining.to_int()
          }
          waits.push(async fn() { @async.sleep(wait_ms) })
        } else {
          continue
        }
      }
      None => ()
    }
    ignore(@async.any(waits))
  } nobreak {
    Ok(())
  }
}
