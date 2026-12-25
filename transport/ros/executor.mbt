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
/// Drive ROS node drivers, subscription callbacks, and user timers.
///
/// `spin` starts each node's runtime participant driver in a task group and
/// runs a single loop that waits for runtime change signals, timer changes,
/// and the next user timer deadline. Subscription callbacks and timer
/// callbacks run sequentially on that loop; runtime handle operations and
/// service/action waits remain available from other tasks while it runs.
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
        if !node.closed {
          node.participant.spawn_driver(group)
        }
      }
      self.wait_for_drivers_ready()
      if !self.shutdown_requested && !self.all_nodes_closed() {
        self.ready = true
      }
      loop_result = self.spin_loop()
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
/// A node that is closed, whose participant is closed, or an executor that was
/// shut down during startup can never satisfy the wait; return instead of
/// spinning forever so the executor loop can observe the shutdown or close.
async fn Executor::wait_for_drivers_ready(self : Executor) -> Unit {
  while true {
    let mut all_ready = true
    let mut any_open = false
    for node in self.nodes {
      if node.closed || node.participant.is_closed() {
        continue
      }
      any_open = true
      if !node.participant.is_driver_running() {
        all_ready = false
        break
      }
    }
    if all_ready || !any_open || self.shutdown_requested {
      return
    }
    @async.pause()
  }
}

///|
/// Execute all queued subscription callbacks and due timers.
async fn Executor::process_ready(
  self : Executor,
) -> Result[Unit, @errors.RosError] {
  for node_index in 0..<self.nodes.length() {
    let node = self.nodes[node_index]
    if node.closed {
      continue
    }
    let mut index = 0
    while index < node.subscriptions.length() {
      let state = node.subscriptions[index]
      index += 1
      while state.active && !state.direct_take && !node.closed {
        let sample = match state.handle.try_take() {
          Ok(value) => value
          Err(message) =>
            if !state.active || node.closed || !state.handle.is_active() {
              break
            } else {
              return Err(message)
            }
        }
        match sample {
          Some(payload) => {
            match (state.callback)(payload) {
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
            if self.shutdown_requested || node.closed {
              return Ok(())
            }
          }
          None => break
        }
      }
    }
  }
  self.process_timers()
}

///|
/// Run all user timers whose deadline has elapsed and reschedule them.
async fn Executor::process_timers(
  self : Executor,
) -> Result[Unit, @errors.RosError] {
  for node_index in 0..<self.nodes.length() {
    let node = self.nodes[node_index]
    if node.closed {
      continue
    }
    let mut index = 0
    while index < node.timers.length() {
      let timer = node.timers[index]
      index += 1
      if !timer.active || node.closed {
        continue
      }
      if timer.next_deadline_ms <= @async.now() {
        match (timer.callback)() {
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
        if timer.active && !node.closed {
          timer.next_deadline_ms = @async.now() + timer.period_ms.to_int64()
        }
        if self.shutdown_requested || node.closed {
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
    if node.closed {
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
/// Return whether every attached node has been closed.
fn Executor::all_nodes_closed(self : Executor) -> Bool {
  for node in self.nodes {
    if !node.closed {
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
    match self.process_ready() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    if self.shutdown_requested || self.all_nodes_closed() {
      return Ok(())
    }
    let waits : Array[async () -> Unit] = []
    let shutdown_version = self.shutdown_signal.version
    waits.push(async fn() { self.shutdown_signal.wait_after(shutdown_version) })
    let mut node_index = 0
    while node_index < self.nodes.length() {
      let node = self.nodes[node_index]
      node_index += 1
      if node.closed {
        continue
      }
      let timer_version = node.timer_changes.version
      waits.push(async fn() { node.timer_changes.wait_after(timer_version) })
      let participant = node.participant
      let participant_version = participant.change_version()
      waits.push(async fn() { participant.wait_for_change(participant_version) })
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
