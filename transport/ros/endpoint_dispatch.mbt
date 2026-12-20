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
  local_id : @rtps.EntityId,
  remote_guid : @rtps.Guid,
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
fn ros_push_dispatch_key(keys : Array[Bytes], key : Bytes) -> Unit {
  if !keys.contains(key) {
    keys.push(key)
  }
}

///|
/// Extract the local endpoint routing keys targeted by an RTPS message
/// without decoding each endpoint's payload.
fn ros_dispatch_target_keys(message : @rtps.Message) -> Array[Bytes] {
  let keys : Array[Bytes] = []
  let prefix = message.header().guid_prefix()
  for submessage in message.submessages() {
    match submessage.id() {
      Data =>
        match @rtps.DataSubmessage::from_submessage(submessage) {
          Ok(data) =>
            ros_push_dispatch_key(
              keys,
              ros_dispatch_route_key(
                Reader,
                data.reader_id(),
                @rtps.Guid::new(prefix, data.writer_id()),
              ),
            )
          Err(_) => ()
        }
      DataFrag =>
        match @rtps.DataFragSubmessage::from_submessage(submessage) {
          Ok(data) =>
            ros_push_dispatch_key(
              keys,
              ros_dispatch_route_key(
                Reader,
                data.reader_id(),
                @rtps.Guid::new(prefix, data.writer_id()),
              ),
            )
          Err(_) => ()
        }
      Heartbeat =>
        match @rtps.HeartbeatSubmessage::from_submessage(submessage) {
          Ok(heartbeat) =>
            ros_push_dispatch_key(
              keys,
              ros_dispatch_route_key(
                Reader,
                heartbeat.reader_id(),
                @rtps.Guid::new(prefix, heartbeat.writer_id()),
              ),
            )
          Err(_) => ()
        }
      HeartbeatFrag =>
        match @rtps.HeartbeatFragSubmessage::from_submessage(submessage) {
          Ok(heartbeat) =>
            ros_push_dispatch_key(
              keys,
              ros_dispatch_route_key(
                Reader,
                heartbeat.reader_id(),
                @rtps.Guid::new(prefix, heartbeat.writer_id()),
              ),
            )
          Err(_) => ()
        }
      Gap =>
        match @rtps.GapSubmessage::from_submessage(submessage) {
          Ok(gap) =>
            ros_push_dispatch_key(
              keys,
              ros_dispatch_route_key(
                Reader,
                gap.reader_id(),
                @rtps.Guid::new(prefix, gap.writer_id()),
              ),
            )
          Err(_) => ()
        }
      AckNack =>
        match @rtps.AckNackSubmessage::from_submessage(submessage) {
          Ok(acknack) =>
            ros_push_dispatch_key(
              keys,
              ros_dispatch_route_key(
                Writer,
                acknack.writer_id(),
                @rtps.Guid::new(prefix, acknack.reader_id()),
              ),
            )
          Err(_) => ()
        }
      NackFrag =>
        match @rtps.NackFragSubmessage::from_submessage(submessage) {
          Ok(nackfrag) =>
            ros_push_dispatch_key(
              keys,
              ros_dispatch_route_key(
                Writer,
                nackfrag.writer_id(),
                @rtps.Guid::new(prefix, nackfrag.reader_id()),
              ),
            )
          Err(_) => ()
        }
      _ => ()
    }
  }
  keys
}

///|
priv struct RosDispatchRoute {
  id : UInt64
  key : Bytes
  handler : async (@rtps.Message, @socket.Addr) -> Result[
    Unit,
    @errors.RosError,
  ]
  wake : () -> Unit
}

///|
/// Central registry routing incoming user-socket datagrams to the endpoint
/// consumer matching the target local entity and remote endpoint GUID.
///
/// Registration and unregistration are synchronous and must not suspend.
/// Dispatch snapshots the route table before invoking handlers, so callbacks
/// never run while an internal registry lock would be held.
priv struct RosEndpointDispatcher {
  mut routes : Array[RosDispatchRoute]
  mut next_id : UInt64
}

///|
fn RosEndpointDispatcher::new() -> RosEndpointDispatcher {
  { routes: [], next_id: 1UL, }
}

///|
fn RosEndpointDispatcher::register(
  self : RosEndpointDispatcher,
  direction : RosRouteDirection,
  local_id : @rtps.EntityId,
  remote_guid : @rtps.Guid,
  handler : async (@rtps.Message, @socket.Addr) -> Result[
    Unit,
    @errors.RosError,
  ],
  wake : () -> Unit,
) -> UInt64 {
  let id = self.next_id
  self.next_id += 1UL
  self.routes.push({
    id,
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
}

///|
fn RosEndpointDispatcher::wake_all(self : RosEndpointDispatcher) -> Unit {
  let routes = self.routes.copy()
  for route in routes {
    (route.wake)()
  }
}

///|
async fn RosEndpointDispatcher::dispatch(
  self : RosEndpointDispatcher,
  message : @rtps.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  let routes = self.routes.copy()
  if routes.length() == 0 {
    return Ok(())
  }
  let keys = ros_dispatch_target_keys(message)
  if keys.length() == 0 {
    return Ok(())
  }
  let invoked : Array[UInt64] = []
  for key in keys {
    for route in routes {
      if route.key != key || invoked.contains(route.id) {
        continue
      }
      invoked.push(route.id)
      match (route.handler)(message, source) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
  }
  Ok(())
}

///|
/// Explicit dispatch ownership fixed at endpoint construction.
///
/// Raw `*Config` constructors create `DirectSocket` endpoints that read their
/// borrowed socket directly. Managed factories create `Dispatched` endpoints
/// that register routes with exactly one dispatcher and never read the socket
/// themselves. `pump` is present for participant-level managed endpoints that
/// can drive the participant's user socket on demand when no executor pump is
/// active; executor-bound endpoints leave it unset.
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
