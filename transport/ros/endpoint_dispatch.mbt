///|
/// A versioned condition notification used to wake tasks waiting for queued
/// endpoint traffic or graph changes without losing wakeups.
priv struct RosDispatchSignal {
  mut version : UInt64
  changed : @async.Cond
  mut closed : Bool
}

///|
fn RosDispatchSignal::new() -> RosDispatchSignal {
  { version: 0UL, changed: Cond(), closed: false, }
}

///|
fn RosDispatchSignal::notify(self : RosDispatchSignal) -> Unit {
  self.version += 1UL
  self.changed.broadcast()
}

///|
fn RosDispatchSignal::close(self : RosDispatchSignal) -> Unit {
  if !self.closed {
    self.closed = true
    self.notify()
  }
}

///|
async fn RosDispatchSignal::wait_after(
  self : RosDispatchSignal,
  version : UInt64,
) -> Unit {
  while self.version == version && !self.closed {
    self.changed.wait()
  }
}

///|
/// Maximum number of buffered service responses per service client.
const ROS_SERVICE_RESPONSE_QUEUE_CAPACITY : Int32 = 64

///|
/// Maximum number of buffered service requests per service server.
const ROS_SERVICE_REQUEST_QUEUE_CAPACITY : Int32 = 64

///|
/// Maximum number of buffered service control notifications per endpoint.
const ROS_SERVICE_CONTROL_QUEUE_CAPACITY : Int32 = 64

///|
/// Maximum number of buffered samples per queued topic subscription.
const ROS_SUBSCRIPTION_QUEUE_CAPACITY : Int32 = 64

///|
/// Bounded capacity used for node subscriptions configured with KEEP_ALL
/// history. KEEP_ALL has no finite depth, so the node retains at most this many
/// pending samples per subscription and drops newly arriving samples once full.
const ROS_KEEP_ALL_SUBSCRIPTION_QUEUE_CAPACITY : Int32 = 64

///|
/// Maximum number of buffered action feedback samples per action client.
const ROS_ACTION_FEEDBACK_QUEUE_CAPACITY : Int32 = 256

///|
/// Maximum number of buffered action status entries per action client.
const ROS_ACTION_STATUS_QUEUE_CAPACITY : Int32 = 512

///|
/// Combine multiple cleanup failures into one structured error while keeping
/// the category of the first failure.
fn ros_aggregate_errors(
  operation : String,
  errors : Array[@errors.RosError],
) -> @errors.RosError {
  if errors.length() == 0 {
    return @errors.RosError::invalid_state(operation + " failed")
  }
  let mut message = operation + " failed:"
  for index in 0..<errors.length() {
    if index > 0 {
      message += ";"
    }
    message += " " + errors[index].message()
  }
  @errors.RosError::new(errors[0].kind(), message)
}

///|
/// Direction of an endpoint route: reader routes receive DATA/HEARTBEAT/GAP
/// traffic addressed to a local reader, writer routes receive ACKNACK/NACK_FRAG
/// control addressed to a local writer.
priv enum RosRouteDirection {
  Reader
  Writer
}

///|
fn RosRouteDirection::tag(self : RosRouteDirection) -> Byte {
  match self {
    Reader => 0x01
    Writer => 0x02
  }
}

///|
/// Build the exact routing key for one local endpoint and its remote peer.
fn ros_dispatch_route_key(
  direction : RosRouteDirection,
  local_id : @core.EntityId,
  remote_guid : @core.Guid,
) -> Bytes {
  let bytes : Array[Byte] = []
  bytes.push(direction.tag())
  for byte in local_id.to_bytes() {
    bytes.push(byte)
  }
  for byte in remote_guid.to_bytes() {
    bytes.push(byte)
  }
  Bytes::from_array(bytes)
}

///|
priv struct RosDispatchTarget {
  direction : RosRouteDirection
  local_id : @core.EntityId
  remote_guid : @core.Guid
  key : Bytes
}

///|
fn ros_dispatch_target_new(
  direction : RosRouteDirection,
  local_id : @core.EntityId,
  remote_guid : @core.Guid,
) -> RosDispatchTarget {
  {
    direction,
    local_id,
    remote_guid,
    key: ros_dispatch_route_key(direction, local_id, remote_guid),
  }
}

///|
fn ros_push_dispatch_target(
  targets : Array[RosDispatchTarget],
  target : RosDispatchTarget,
) -> Unit {
  if !targets.any(fn(existing) { existing.key == target.key }) {
    targets.push(target)
  }
}

///|
/// Extract the local endpoint routing targets addressed by an RTPS message
/// without decoding each endpoint's payload.
fn ros_dispatch_targets(message : @core.Message) -> Array[RosDispatchTarget] {
  let targets : Array[RosDispatchTarget] = []
  let prefix = message.header().guid_prefix()
  for submessage in message.submessages() {
    match submessage.id() {
      Data =>
        match @core.DataSubmessage::from_submessage(submessage) {
          Ok(data) =>
            ros_push_dispatch_target(
              targets,
              ros_dispatch_target_new(
                Reader,
                data.reader_id(),
                @core.Guid::new(prefix, data.writer_id()),
              ),
            )
          Err(_) => ()
        }
      DataFrag =>
        match @core.DataFragSubmessage::from_submessage(submessage) {
          Ok(data) =>
            ros_push_dispatch_target(
              targets,
              ros_dispatch_target_new(
                Reader,
                data.reader_id(),
                @core.Guid::new(prefix, data.writer_id()),
              ),
            )
          Err(_) => ()
        }
      Heartbeat =>
        match @core.HeartbeatSubmessage::from_submessage(submessage) {
          Ok(heartbeat) =>
            ros_push_dispatch_target(
              targets,
              ros_dispatch_target_new(
                Reader,
                heartbeat.reader_id(),
                @core.Guid::new(prefix, heartbeat.writer_id()),
              ),
            )
          Err(_) => ()
        }
      HeartbeatFrag =>
        match @core.HeartbeatFragSubmessage::from_submessage(submessage) {
          Ok(heartbeat) =>
            ros_push_dispatch_target(
              targets,
              ros_dispatch_target_new(
                Reader,
                heartbeat.reader_id(),
                @core.Guid::new(prefix, heartbeat.writer_id()),
              ),
            )
          Err(_) => ()
        }
      Gap =>
        match @core.GapSubmessage::from_submessage(submessage) {
          Ok(gap) =>
            ros_push_dispatch_target(
              targets,
              ros_dispatch_target_new(
                Reader,
                gap.reader_id(),
                @core.Guid::new(prefix, gap.writer_id()),
              ),
            )
          Err(_) => ()
        }
      AckNack =>
        match @core.AckNackSubmessage::from_submessage(submessage) {
          Ok(acknack) =>
            ros_push_dispatch_target(
              targets,
              ros_dispatch_target_new(
                Writer,
                acknack.writer_id(),
                @core.Guid::new(prefix, acknack.reader_id()),
              ),
            )
          Err(_) => ()
        }
      NackFrag =>
        match @core.NackFragSubmessage::from_submessage(submessage) {
          Ok(nackfrag) =>
            ros_push_dispatch_target(
              targets,
              ros_dispatch_target_new(
                Writer,
                nackfrag.writer_id(),
                @core.Guid::new(prefix, nackfrag.reader_id()),
              ),
            )
          Err(_) => ()
        }
      _ => ()
    }
  }
  targets
}

///|
fn RosDispatchTarget::matches_route(
  self : RosDispatchTarget,
  route : RosDispatchRoute,
) -> Bool {
  if self.direction.tag() != route.direction.tag() {
    return false
  }
  match self.direction {
    Reader =>
      if self.local_id == @core.EntityId::unknown() {
        route.remote_guid == self.remote_guid
      } else {
        route.key == self.key
      }
    Writer => route.key == self.key
  }
}

///|
priv struct RosDispatchRoute {
  id : UInt64
  direction : RosRouteDirection
  remote_guid : @core.Guid
  key : Bytes
  handler : async (@core.Message, @socket.Addr) -> Result[
    Unit,
    @errors.RosError,
  ]
  wake : () -> Unit
}

///|
/// Maximum number of unmatched datagrams retained while a newly discovered
/// endpoint route is being registered.
const ROS_DISPATCH_PENDING_MATCH_CAPACITY : Int32 = 64

///|
priv struct RosDispatchPendingMessage {
  message : @core.Message
  source : @socket.Addr
}

///|
/// Central registry routing incoming user-socket datagrams to the endpoint
/// consumer matching the target local entity and remote endpoint GUID.
///
/// Registration and unregistration are synchronous and must not suspend.
/// Dispatch snapshots the route table before invoking handlers, so callbacks
/// never run while an internal registry lock would be held.
///
/// Dispatchers created for a node can retain a bounded window of datagrams
/// that matched no route yet. Initial endpoint discovery can race with the
/// first data sample from a remote publisher, so the executor retries these
/// datagrams after discovery events create new routes.
priv struct RosEndpointDispatcher {
  mut routes : Array[RosDispatchRoute]
  mut next_id : UInt64
  buffer_unmatched : Bool
  pending_unmatched : Array[RosDispatchPendingMessage]
}

///|
fn RosEndpointDispatcher::new() -> RosEndpointDispatcher {
  { routes: [], next_id: 1UL, buffer_unmatched: false, pending_unmatched: [], }
}

///|
fn RosEndpointDispatcher::new_buffering_unmatched() -> RosEndpointDispatcher {
  { routes: [], next_id: 1UL, buffer_unmatched: true, pending_unmatched: [], }
}

///|
fn RosEndpointDispatcher::register(
  self : RosEndpointDispatcher,
  direction : RosRouteDirection,
  local_id : @core.EntityId,
  remote_guid : @core.Guid,
  handler : async (@core.Message, @socket.Addr) -> Result[
    Unit,
    @errors.RosError,
  ],
  wake : () -> Unit,
) -> UInt64 {
  let id = self.next_id
  self.next_id += 1UL
  self.routes.push({
    id,
    direction,
    remote_guid,
    key: ros_dispatch_route_key(direction, local_id, remote_guid),
    handler,
    wake,
  })
  id
}

///|
fn RosEndpointDispatcher::unregister(
  self : RosEndpointDispatcher,
  id : UInt64,
) -> Unit {
  self.routes = self.routes.filter(fn(route) { route.id != id })
}

///|
fn RosEndpointDispatcher::clear(self : RosEndpointDispatcher) -> Unit {
  self.routes.clear()
  self.pending_unmatched.clear()
}

///|
fn RosEndpointDispatcher::take_pending_unmatched(
  self : RosEndpointDispatcher,
) -> Array[(@core.Message, @socket.Addr)] {
  let pending = self.pending_unmatched.copy()
  self.pending_unmatched.clear()
  pending.map(fn(entry) { (entry.message, entry.source) })
}

///|
fn RosEndpointDispatcher::buffer_unmatched(
  self : RosEndpointDispatcher,
  message : @core.Message,
  source : @socket.Addr,
) -> Unit {
  if !self.buffer_unmatched || ros_dispatch_targets(message).length() == 0 {
    return
  }
  if self.pending_unmatched.length() >= ROS_DISPATCH_PENDING_MATCH_CAPACITY {
    ignore(self.pending_unmatched.remove(0))
  }
  self.pending_unmatched.push({ message, source, })
}

///|
fn RosEndpointDispatcher::wake_all(self : RosEndpointDispatcher) -> Unit {
  let routes = self.routes.copy()
  for route in routes {
    (route.wake)()
  }
}

///|
async fn RosEndpointDispatcher::dispatch_to_routes(
  self : RosEndpointDispatcher,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Bool, @errors.RosError] {
  let routes = self.routes.copy()
  if routes.length() == 0 {
    return Ok(false)
  }
  let targets = ros_dispatch_targets(message)
  if targets.length() == 0 {
    return Ok(false)
  }
  let invoked : Array[UInt64] = []
  let mut first_error : @errors.RosError? = None
  for target in targets {
    for route in routes {
      if invoked.contains(route.id) || !target.matches_route(route) {
        continue
      }
      invoked.push(route.id)
      match (route.handler)(message, source) {
        Ok(_) => ()
        Err(error) =>
          match first_error {
            None => first_error = Some(error)
            Some(_) => ()
          }
      }
    }
  }
  match first_error {
    Some(error) => Err(error)
    None => Ok(invoked.length() > 0)
  }
}

///|
async fn RosEndpointDispatcher::dispatch(
  self : RosEndpointDispatcher,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  match self.dispatch_to_routes(message, source) {
    Ok(true) => Ok(())
    Ok(false) => {
      self.buffer_unmatched(message, source)
      Ok(())
    }
    Err(error) => Err(error)
  }
}

///|
/// Explicit dispatch ownership fixed at endpoint construction.
///
/// Internal direct-socket constructors create `DirectSocket` endpoints that
/// read their borrowed socket directly. Managed factories create `Dispatched`
/// endpoints that register routes with exactly one dispatcher and never read
/// the socket themselves. `pump` is present for participant-level managed
/// endpoints that can drive the participant's user socket on demand when no
/// executor pump is active; executor-bound endpoints leave it unset.
priv enum RosDispatchOwnership {
  DirectSocket
  Dispatched(RosEndpointDispatcher, RosParticipant?)
}

///|
fn RosDispatchOwnership::is_dispatched(self : RosDispatchOwnership) -> Bool {
  match self {
    DirectSocket => false
    Dispatched(_, _) => true
  }
}

///|
fn RosDispatchOwnership::pump(self : RosDispatchOwnership) -> RosParticipant? {
  match self {
    DirectSocket => None
    Dispatched(_, pump) => pump
  }
}

///|
fn RosDispatchOwnership::unregister_route(
  self : RosDispatchOwnership,
  route_id : UInt64?,
) -> Unit {
  match (self, route_id) {
    (Dispatched(dispatcher, _), Some(id)) => dispatcher.unregister(id)
    _ => ()
  }
}

///|
fn RosDispatchOwnership::unregister_routes(
  self : RosDispatchOwnership,
  route_ids : Array[UInt64],
) -> Unit {
  for route_id in route_ids {
    self.unregister_route(Some(route_id))
  }
  route_ids.clear()
}
