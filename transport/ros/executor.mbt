///|
priv enum RosExecutorPumpGateState {
  ReadyForNextRead
  AwaitingEventProcessing
}

///|
priv struct RosExecutorPumpGate {
  mut state : RosExecutorPumpGateState
  state_changed : @aqueue.Queue[RosExecutorPumpGateState]
}

///|
fn RosExecutorPumpGate::new() -> RosExecutorPumpGate {
  { state: ReadyForNextRead, state_changed: Queue(kind=DiscardLatest(1)), }
}

///|
async fn RosExecutorPumpGate::wait_for_read_turn(
  self : RosExecutorPumpGate,
) -> Unit {
  while self.state is AwaitingEventProcessing {
    ignore(self.state_changed.get())
  }
  self.state = AwaitingEventProcessing
}

///|
fn RosExecutorPumpGate::mark_event_processed(
  self : RosExecutorPumpGate,
) -> Unit {
  match self.state {
    AwaitingEventProcessing => {
      self.state = ReadyForNextRead
      ignore(self.state_changed.try_put(ReadyForNextRead)) catch {
        _ => ()
      }
    }
    ReadyForNextRead => ()
  }
}

///|
const ROS_EXECUTOR_EVENT_CAPACITY : Int32 = 1

///|
priv enum RosExecutorEvent {
  Discovery(Int32, @rmw_dds.MiddlewareDiscovery, RosExecutorPumpGate)
  Datagram(RosExecutorPumpGate)
  Timer(Int32, UInt64)
  Failure(@errors.RosError)
  Shutdown
}

///|
priv enum RosTimerPumpSignal {
  Fired(UInt64)
  Removed
  TimersChanged
}

///|
async fn enqueue_executor_event(
  events : @aqueue.Queue[RosExecutorEvent],
  event : RosExecutorEvent,
) -> Unit {
  events.put(event)
}

///|
priv struct RosNodeExecutorInterface {
  node : RosNode
}

///|
fn RosNode::executor_interface(self : RosNode) -> RosNodeExecutorInterface {
  { node: self, }
}

///|
fn RosNodeExecutorInterface::participant_guid(
  self : RosNodeExecutorInterface,
) -> @rmw_dds.Guid {
  self.node.middleware.participant_guid()
}

///|
fn RosNodeExecutorInterface::try_attach(
  self : RosNodeExecutorInterface,
) -> Bool {
  if self.node.executor_attached || self.node.closed {
    return false
  }
  self.node.executor_attached = true
  true
}

///|
fn RosNodeExecutorInterface::is_closed(self : RosNodeExecutorInterface) -> Bool {
  self.node.closed
}

///|
fn RosNodeExecutorInterface::detach(self : RosNodeExecutorInterface) -> Unit {
  self.node.executor_attached = false
  self.node.share_dispatch_callback_state(RosDispatchCallbackState::new())
}

///|
async fn RosNodeExecutorInterface::announce_spdp_forever(
  self : RosNodeExecutorInterface,
  period_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  self.node.middleware.announce_spdp_forever(period_ms)
}

///|
fn RosNodeExecutorInterface::begin_discovery_pump(
  self : RosNodeExecutorInterface,
) -> Unit {
  self.node.middleware.begin_external_discovery_pump()
  self.node.middleware.begin_external_user_pump()
}

///|
fn RosNodeExecutorInterface::end_discovery_pump(
  self : RosNodeExecutorInterface,
) -> Unit {
  self.node.middleware.end_external_user_pump()
  self.node.middleware.end_external_discovery_pump()
}

///|
async fn RosNodeExecutorInterface::send_heartbeats(
  self : RosNodeExecutorInterface,
) -> Result[Unit, @errors.RosError] {
  match self.node.middleware.send_discovery_heartbeats() {
    Ok(_) => self.node.send_publisher_heartbeats()
    Err(message) => Err(message)
  }
}

///|
async fn RosNodeExecutorInterface::receive_discovery(
  self : RosNodeExecutorInterface,
) -> Result[@rmw_dds.MiddlewareDiscovery, @errors.RosError] {
  self.node.middleware.receive_discovery_once()
}

///|
async fn RosNodeExecutorInterface::receive_datagram(
  self : RosNodeExecutorInterface,
) -> Result[@rmw_dds.MiddlewareIncoming, @errors.RosError] {
  self.node.middleware.wait_datagram()
}

///|
async fn RosNodeExecutorInterface::pump_discovery(
  self : RosNodeExecutorInterface,
  node_index : Int32,
  events : @aqueue.Queue[RosExecutorEvent],
) -> Unit {
  let gate = RosExecutorPumpGate::new()
  while true {
    gate.wait_for_read_turn()
    match self.receive_discovery() {
      Ok(event) =>
        enqueue_executor_event(events, Discovery(node_index, event, gate))
      Err(message) => {
        enqueue_executor_event(events, Failure(message))
        return
      }
    }
  }
}

///|
async fn RosNodeExecutorInterface::pump_datagrams(
  self : RosNodeExecutorInterface,
  events : @aqueue.Queue[RosExecutorEvent],
) -> Unit {
  let gate = RosExecutorPumpGate::new()
  while true {
    gate.wait_for_read_turn()
    match self.receive_datagram() {
      Ok(incoming) =>
        // Dispatch the datagram to this node's route registry immediately so
        // take queues are populated even while the executor is blocked inside
        // another node's callback. Subscription callbacks still run on the
        // executor loop when the queued event is processed.
        match self.node.dispatch_incoming_message(incoming) {
          Ok(_) => enqueue_executor_event(events, Datagram(gate))
          Err(message) => {
            enqueue_executor_event(events, Failure(message))
            return
          }
        }
      Err(message) => {
        enqueue_executor_event(events, Failure(message))
        return
      }
    }
  }
}

///|
async fn RosNodeExecutorInterface::run_timer_pump(
  self : RosNodeExecutorInterface,
  node_index : Int32,
  events : @aqueue.Queue[RosExecutorEvent],
) -> Unit {
  while true {
    let waits : Array[async () -> RosTimerPumpSignal] = []
    for index in 0..<self.node.timers.length() {
      let timer = self.node.timers[index]
      if timer.active {
        waits.push(async fn() {
          let active = try {
            timer.timer.wait()
            timer.active
          } catch {
            _ => false
          }
          if active {
            Fired(timer.id)
          } else {
            Removed
          }
        })
      }
    }
    let changes = self.node.timer_changes
    waits.push(async fn() {
      changes.get()
      TimersChanged
    })
    match @async.any(waits) {
      Fired(timer_id) => {
        let timer = match self.node.find_active_timer(timer_id) {
          Some(value) => value
          None => continue
        }
        enqueue_executor_event(events, Timer(node_index, timer_id))
        timer.processed.get()
      }
      Removed | TimersChanged => ()
    }
  }
}

///|
async fn RosNodeExecutorInterface::run_timer(
  self : RosNodeExecutorInterface,
  timer_id : UInt64,
) -> Result[Unit, @errors.RosError] {
  let timer = match self.node.find_active_timer(timer_id) {
    Some(value) => value
    None => return Ok(())
  }
  self.node.dispatch_callback_state.depth += 1
  defer {
    self.node.dispatch_callback_state.depth -= 1
  }
  match (timer.callback)() {
    Ok(_) => {
      if timer.active && self.node.has_active_timer(timer_id) {
        timer.timer.refresh()
        ignore(timer.processed.try_put(())) catch {
          _ => ()
        }
      }
      Ok(())
    }
    Err(message) => Err(message)
  }
}

///|
async fn RosNodeExecutorInterface::handle_discovery_event(
  self : RosNodeExecutorInterface,
  event : @rmw_dds.MiddlewareDiscovery,
) -> Result[Unit, @errors.RosError] {
  self.node.lock.acquire()
  defer self.node.lock.release()
  self.node.handle_discovery_event(event.event())
}

///|
async fn RosNodeExecutorInterface::flush_pending_callbacks(
  self : RosNodeExecutorInterface,
) -> Result[Unit, @errors.RosError] {
  self.node.flush_pending_subscription_callbacks()
}

///|
/// Retry datagrams that arrived before a discovery event registered a matching
/// node route. Still-unmatched datagrams re-enter the bounded pending queue.
async fn RosNodeExecutorInterface::flush_pending_incoming(
  self : RosNodeExecutorInterface,
) -> Result[Unit, @errors.RosError] {
  let pending = self.node.middleware.take_pending_incoming()
  for incoming in pending {
    match self.node.handle_message(incoming) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  Ok(())
}

///|
/// Drive ROS node discovery, best-effort topic traffic, timers, and callbacks.
pub struct Executor {
  priv nodes : Array[RosNodeExecutorInterface]
  priv shutdown_queue : @aqueue.Queue[Unit]
  priv callback_state : RosDispatchCallbackState
  priv mut running : Bool
  priv mut shutdown_requested : Bool
}

///|
/// Create an executor with no nodes attached.
pub fn Executor::new() -> Executor {
  {
    nodes: [],
    shutdown_queue: Queue(kind=Unbounded),
    callback_state: RosDispatchCallbackState::new(),
    running: false,
    shutdown_requested: false,
  }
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
  let node_interface = node.executor_interface()
  if node_interface.is_closed() {
    return Err(@errors.RosError::invalid_state("the ROS node is closed"))
  }
  if self.nodes.any(fn(existing) {
      existing.participant_guid() == node_interface.participant_guid()
    }) {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS node is already attached to this executor",
      ),
    )
  }
  if !node_interface.try_attach() {
    return Err(
      @errors.RosError::invalid_state(
        "a ROS node can only belong to one executor",
      ),
    )
  }
  node_interface.node.share_dispatch_callback_state(self.callback_state)
  self.nodes.push(node_interface)
  Ok(())
}

///|
/// Return whether this executor is currently spinning.
pub fn Executor::is_running(self : Executor) -> Bool {
  self.running
}

///|
/// Request a running executor to stop.
pub fn Executor::shutdown(self : Executor) -> Unit {
  if self.shutdown_requested {
    return
  }
  self.shutdown_requested = true
  if !self.running {
    self.release_nodes()
  }
  ignore(self.shutdown_queue.try_put(())) catch {
    _ => ()
  }
}

///|
/// Release all nodes owned by this executor: detach each so it can be added to
/// another executor, and clear the membership list so a later spin cannot
/// double-pump nodes that moved elsewhere.
fn Executor::release_nodes(self : Executor) -> Unit {
  for node in self.nodes {
    node.detach()
  }
  self.nodes.clear()
}

///|
/// Wait for input and execute callbacks until shutdown is requested.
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
  for node in self.nodes {
    node.begin_discovery_pump()
  }
  defer {
    for node in self.nodes {
      node.end_discovery_pump()
    }
    self.running = false
    self.release_nodes()
  }
  let result = @async.handle_cancellation(async fn() {
    let mut result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      let events : @aqueue.Queue[RosExecutorEvent] = Queue(
        kind=Blocking(ROS_EXECUTOR_EVENT_CAPACITY),
      )
      group.spawn_bg(no_wait=true) <| () => {
        self.shutdown_queue.get()
        enqueue_executor_event(events, Shutdown)
      }
      for node_index in 0..<self.nodes.length() {
        let node = self.nodes[node_index]
        group.spawn_bg(no_wait=true) <| () => {
          match node.announce_spdp_forever(1000) {
            Ok(_) => ()
            Err(message) => enqueue_executor_event(events, Failure(message))
          }
        }
        group.spawn_bg(no_wait=true) <| () => {
          let heartbeat_timer = @async.Timer(1000)
          while !self.shutdown_requested {
            heartbeat_timer.wait()
            heartbeat_timer.refresh()
            match node.send_heartbeats() {
              Ok(_) => ()
              Err(message) => {
                enqueue_executor_event(events, Failure(message))
                return
              }
            }
          }
        }
        group.spawn_bg(no_wait=true) <| () => {
          node.pump_discovery(node_index, events)
        }
        group.spawn_bg(no_wait=true) <| () => { node.pump_datagrams(events) }
        group.spawn_bg(no_wait=true) <| () => {
          node.run_timer_pump(node_index, events)
        }
      }
      result = self.spin_loop(events)
    }
    result
  }) catch {
    Failure(message) =>
      return Err(
        @errors.RosError::invalid_state(
          "unexpected ROS executor failure: " + message,
        ),
      )
    error =>
      return Err(
        @errors.RosError::invalid_state(
          "unexpected ROS executor failure: " + @debug.to_string(error),
        ),
      )
  }
  match result {
    Some(value) => value
    None => Ok(())
  }
}

///|
/// Run subscription callbacks that an on-demand `take` staged while a callback
/// was blocking the executor loop.
async fn Executor::flush_pending_callbacks(
  self : Executor,
) -> Result[Unit, @errors.RosError] {
  for node in self.nodes {
    if node.is_closed() {
      continue
    }
    match node.flush_pending_callbacks() {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  Ok(())
}

///|
async fn Executor::spin_loop(
  self : Executor,
  events : @aqueue.Queue[RosExecutorEvent],
) -> Result[Unit, @errors.RosError] {
  while !self.shutdown_requested {
    let event = events.get()
    match event {
      Shutdown => return Ok(())
      Failure(message) => return Err(message)
      Discovery(node_index, discovery, gate) =>
        match self.nodes[node_index].handle_discovery_event(discovery) {
          Ok(_) =>
            match self.nodes[node_index].flush_pending_incoming() {
              Ok(_) =>
                match self.flush_pending_callbacks() {
                  Ok(_) => gate.mark_event_processed()
                  Err(message) => return Err(message)
                }
              Err(message) => return Err(message)
            }
          Err(message) => return Err(message)
        }
      Datagram(gate) =>
        match self.flush_pending_callbacks() {
          Ok(_) => gate.mark_event_processed()
          Err(message) => return Err(message)
        }
      Timer(node_index, timer_id) =>
        match self.nodes[node_index].run_timer(timer_id) {
          Ok(_) =>
            match self.flush_pending_callbacks() {
              Ok(_) => ()
              Err(message) => return Err(message)
            }
          Err(message) => return Err(message)
        }
    }
  }
  Ok(())
}
