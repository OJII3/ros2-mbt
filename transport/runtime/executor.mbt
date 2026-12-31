///|
#derive(Eq, Debug)
pub(all) enum CallbackErrorPolicy {
  /// Record the error and keep the executor loop running.
  Continue
  /// Record the error and stop spinning, returning the error from `spin`.
  Stop
}

///|
#derive(Eq, Debug)
pub(all) enum CallbackErrorSource {
  /// A subscription callback for the given ROS topic name.
  Subscription(String)
  /// A timer callback with the given period in milliseconds.
  Timer(Int32)
  /// A handler registered with `Executor::add_handler`, carrying its name.
  Handler(String)
  /// A service handler registered with `Executor::add_service_handler`,
  /// carrying the ROS service name.
  Service(String)
}

///|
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
pub fn CallbackError::source(self : CallbackError) -> CallbackErrorSource {
  self.source
}

///|
pub fn CallbackError::node_namespace(self : CallbackError) -> String {
  self.node_namespace
}

///|
pub fn CallbackError::node_name(self : CallbackError) -> String {
  self.node_name
}

///|
pub fn CallbackError::error(self : CallbackError) -> @errors.RosError {
  self.error
}

///|
const EXECUTOR_CALLBACK_ERROR_CAPACITY : Int32 = 64

///|
const EXECUTOR_SAMPLES_PER_SUBSCRIPTION : Int32 = 8

///|
/// Subscription callbacks and timer callbacks run sequentially on the executor
/// loop, and so do handlers registered with `Executor::add_handler` and
/// `Executor::add_service_handler`; runtime handle operations and
/// service/action waits remain available from other tasks while it runs.
///
/// Shutdown is checked between callbacks, and each callback races the executor
/// shutdown signal so a slow async callback cannot block shutdown. A callback
/// that loses that race is cancelled; callbacks that must finish cleanup can
/// wrap that work in `@async.protect_from_cancel`. Callbacks still run one at a
/// time.
pub struct Executor {
  priv nodes : Array[RosNode]
  priv handlers : Array[RosExecutorHandler]
  priv mut running : Bool
  priv mut ready : Bool
  priv mut shutdown_requested : Bool
  priv mut shutdown_signal : @dds_runtime.ChangeSignal
  priv mut callback_error_policy : CallbackErrorPolicy
  priv mut callback_errors : Array[CallbackError]
}

///|
pub fn Executor::new() -> Executor {
  {
    nodes: [],
    handlers: [],
    running: false,
    ready: false,
    shutdown_requested: false,
    shutdown_signal: @dds_runtime.ChangeSignal::new(),
    callback_error_policy: Continue,
    callback_errors: [],
  }
}

///|
/// The default is `Continue`.
pub fn Executor::set_callback_error_policy(
  self : Executor,
  policy : CallbackErrorPolicy,
) -> Unit {
  self.callback_error_policy = policy
}

///|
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
/// Add a node before spinning the executor. A node cannot be added while the
/// executor is spinning or after `shutdown`; call `reset` to clear the shutdown
/// request before reusing the executor.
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
/// Request a running executor to stop. Idempotent. The request stays set until
/// `reset`, so `spin` returns immediately and `add_node` is rejected until then.
/// Nodes attached while the executor is not spinning are released immediately;
/// a spinning executor releases them when `spin` returns.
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
/// Clear a previous shutdown request so the executor can be used again: after
/// `reset`, `add_node` and `spin` work as on a fresh executor. Attached nodes
/// are released, so re-add them with `add_node`; nodes released by `shutdown`
/// or by the end of `spin` are already detached. The callback error policy and
/// any buffered callback errors are kept; drain them with
/// `take_callback_errors`. Fails while a `spin` is in progress.
pub fn Executor::reset(self : Executor) -> Result[Unit, @errors.RosError] {
  if self.running {
    return Err(
      @errors.RosError::invalid_state(
        "cannot reset a ROS executor while it is spinning",
      ),
    )
  }
  self.release_nodes()
  self.shutdown_requested = false
  self.shutdown_signal = @dds_runtime.ChangeSignal::new()
  Ok(())
}

///|
fn Executor::release_nodes(self : Executor) -> Unit {
  for node in self.nodes {
    node.executor_attached = false
  }
  self.nodes.clear()
}

///|
/// Run the node drivers and execute subscription and timer callbacks until
/// shutdown is requested or all attached nodes are closed.
/// A shutdown request makes this return `Ok(())` without spinning.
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
      match self.ensure_drivers_running() {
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
async fn Executor::ensure_drivers_running(
  self : Executor,
) -> Result[Unit, @errors.RosError] {
  while true {
    let shutdown_version = self.shutdown_signal.version()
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
priv enum CallbackOutcome {
  CallbackDone(Result[Unit, @errors.RosError])
  CallbackCancelled
}

///|
async fn Executor::run_callback(
  self : Executor,
  callback : async () -> Result[Unit, @errors.RosError],
) -> CallbackOutcome {
  let shutdown_version = self.shutdown_signal.version()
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
  match self.process_handlers() {
    Ok(value) => more_work = value
    Err(message) => return Err(message)
  }
  if self.should_stop() {
    return Ok(false)
  }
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
        match subscription_may_have_queued_samples(state) {
          Ok(true) => more_work = true
          Ok(false) => ()
          Err(message) => return Err(message)
        }
      }
    }
  }
  if !more_work && !self.should_stop() {
    for node in self.nodes {
      if executor_node_unavailable(node) {
        continue
      }
      for state in node.subscriptions {
        if !state.active || state.direct_take {
          continue
        }
        match subscription_may_have_queued_samples(state) {
          Ok(true) => more_work = true
          Ok(false) => ()
          Err(message) => return Err(message)
        }
      }
    }
  }
  Ok(more_work)
}

///|
fn subscription_may_have_queued_samples(
  state : RosNodeSubscriptionState,
) -> Result[Bool, @errors.RosError] {
  match state.handle.queue_length() {
    Ok(length) => Ok(length > 0)
    Err(message) => Err(message)
  }
}

///|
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
fn executor_node_unavailable(node : RosNode) -> Bool {
  node.closed || node.participant.is_closed()
}

///|
fn Executor::should_stop(self : Executor) -> Bool {
  self.shutdown_requested || self.all_nodes_closed()
}

///|
fn Executor::all_nodes_closed(self : Executor) -> Bool {
  for node in self.nodes {
    if !executor_node_unavailable(node) {
      return false
    }
  }
  true
}

///|
async fn Executor::spin_loop(self : Executor) -> Result[Unit, @errors.RosError] {
  while true {
    let shutdown_version = self.shutdown_signal.version()
    let versions : Array[(UInt64, UInt64)] = []
    for node in self.nodes {
      versions.push(
        (node.timer_changes.version(), node.participant.change_version()),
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
