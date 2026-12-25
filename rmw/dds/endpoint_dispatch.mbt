///|
/// A versioned condition notification used to wake tasks waiting for queued
/// endpoint traffic or graph changes without losing wakeups.
pub(all) struct RosDispatchSignal {
  mut version : UInt64
  priv changed : @async.Cond
  mut closed : Bool
}

///|
/// DDS transport API used by the ROS layer: `new`.
pub fn RosDispatchSignal::new() -> RosDispatchSignal {
  { version: 0UL, changed: Cond(), closed: false, }
}

///|
/// DDS transport API used by the ROS layer: `notify`.
pub fn RosDispatchSignal::notify(self : RosDispatchSignal) -> Unit {
  self.version += 1UL
  self.changed.broadcast()
}

///|
/// DDS transport API used by the ROS layer: `close`.
pub fn RosDispatchSignal::close(self : RosDispatchSignal) -> Unit {
  if !self.closed {
    self.closed = true
    self.notify()
  }
}

///|
/// DDS transport API used by the ROS layer: `wait_after`.
pub async fn RosDispatchSignal::wait_after(
  self : RosDispatchSignal,
  version : UInt64,
) -> Unit {
  while self.version == version && !self.closed {
    self.changed.wait()
  }
}

///|
/// Wait until the signal is closed, ignoring ordinary notifications.
async fn RosDispatchSignal::wait_until_closed(self : RosDispatchSignal) -> Unit {
  while !self.closed {
    let version = self.version
    self.wait_after(version)
  }
}

///|
/// Race one cancellable operation against a signal closing.
///
/// Returns `Some(result)` when the operation finishes first and `None` when the
/// signal closes first (the operation is then cancelled). A plain timeout must
/// not be used around socket receives: cancelling a receive at the timeout
/// boundary can discard a datagram that was already consumed.
async fn[Y] ros_await_or_close(
  signal : RosDispatchSignal,
  operation : async () -> Y,
) -> Y? {
  let mut result : Y? = None
  @async.with_task_group() <| group => {
    let watcher = group.spawn(no_wait=true, async fn() {
      signal.wait_until_closed()
      group.return_immediately()
    })
    result = Some(operation())
    watcher.cancel()
  }
  result
}

///|
/// Like `ros_await_or_close`, but also returns `None` when a second signal
/// closes (used to wake a shared participant pump when the participant closes
/// independently of the endpoint that is driving it).
async fn[Y] ros_await_or_close_pair(
  first : RosDispatchSignal,
  second : RosDispatchSignal,
  operation : async () -> Y,
) -> Y? {
  let mut mut_result : Y? = None
  @async.with_task_group() <| group => {
    let first_watcher = group.spawn(no_wait=true, async fn() {
      first.wait_until_closed()
      group.return_immediately()
    })
    let second_watcher = group.spawn(no_wait=true, async fn() {
      second.wait_until_closed()
      group.return_immediately()
    })
    mut_result = Some(operation())
    first_watcher.cancel()
    second_watcher.cancel()
  }
  mut_result
}

///|
/// Maximum number of buffered service responses per service client.
pub const ROS_SERVICE_RESPONSE_QUEUE_CAPACITY : Int32 = 64

///|
/// Maximum number of buffered service requests per service server.
pub const ROS_SERVICE_REQUEST_QUEUE_CAPACITY : Int32 = 64

///|
/// Maximum number of outstanding service request tokens retained per service
/// client or server. Unresponded or unanswered tokens are evicted oldest-first
/// once this bound is reached so `issued_requests` stays bounded.
const ROS_SERVICE_ISSUED_REQUEST_CAPACITY : Int32 = 256

///|
/// Maximum number of buffered service control notifications per endpoint.
const ROS_SERVICE_CONTROL_QUEUE_CAPACITY : Int32 = 64

///|
/// Maximum number of buffered samples per queued topic subscription.
const ROS_SUBSCRIPTION_QUEUE_CAPACITY : Int32 = 64

///|
/// Bounded capacity used for node subscriptions configured with KEEP_ALL
/// history. KEEP_ALL has no finite depth, so the backend retains at most this
/// many pending samples per subscription. The RMW subscription rejects
/// overflow with `CapacityExceeded` instead of silently dropping samples.
pub const ROS_KEEP_ALL_SUBSCRIPTION_QUEUE_CAPACITY : Int32 = 64

///|
/// Maximum number of buffered action feedback samples per action client.
pub const ROS_ACTION_FEEDBACK_QUEUE_CAPACITY : Int32 = 256

///|
/// Maximum number of buffered action status entries per action client.
pub const ROS_ACTION_STATUS_QUEUE_CAPACITY : Int32 = 512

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
pub(all) enum RosRouteDirection {
  Reader
  Writer
}

///|
const ROS_ROUTE_READER_TAG : Byte = 0x01

///|
const ROS_ROUTE_WRITER_TAG : Byte = 0x02

///|
fn RosRouteDirection::tag(self : RosRouteDirection) -> Byte {
  match self {
    Reader => ROS_ROUTE_READER_TAG
    Writer => ROS_ROUTE_WRITER_TAG
  }
}

///|
/// Compact routing key for one local endpoint and its remote peer.
///
/// Entity IDs and GUID prefixes are packed as wire-order big-endian words so
/// hot-path routing does not allocate byte arrays or buffers.
priv struct RosDispatchKey {
  direction : Byte
  local_id : UInt32
  remote_entity_id : UInt32
  prefix0 : UInt32
  prefix1 : UInt32
  prefix2 : UInt32
}

///|
fn ros_read_u32_be(input : Bytes, offset : Int32) -> UInt32 {
  (input[offset].to_int().reinterpret_as_uint() << 24) |
  (input[offset + 1].to_int().reinterpret_as_uint() << 16) |
  (input[offset + 2].to_int().reinterpret_as_uint() << 8) |
  input[offset + 3].to_int().reinterpret_as_uint()
}

///|
fn ros_read_u16_endian(
  input : Bytes,
  offset : Int32,
  little_endian : Bool,
) -> UInt16 {
  let value = if little_endian {
    input[offset].to_int() | (input[offset + 1].to_int() << 8)
  } else {
    (input[offset].to_int() << 8) | input[offset + 1].to_int()
  }
  value.to_uint16()
}

///|
fn ros_read_u32_endian(
  input : Bytes,
  offset : Int32,
  little_endian : Bool,
) -> UInt32 {
  if little_endian {
    input[offset].to_int().reinterpret_as_uint() |
    (input[offset + 1].to_int().reinterpret_as_uint() << 8) |
    (input[offset + 2].to_int().reinterpret_as_uint() << 16) |
    (input[offset + 3].to_int().reinterpret_as_uint() << 24)
  } else {
    (input[offset].to_int().reinterpret_as_uint() << 24) |
    (input[offset + 1].to_int().reinterpret_as_uint() << 16) |
    (input[offset + 2].to_int().reinterpret_as_uint() << 8) |
    input[offset + 3].to_int().reinterpret_as_uint()
  }
}

///|
fn ros_read_i64_endian(
  input : Bytes,
  offset : Int32,
  little_endian : Bool,
) -> Int64 {
  let high = ros_read_u32_endian(input, offset, little_endian).to_uint64()
  let low = ros_read_u32_endian(input, offset + 4, little_endian).to_uint64()
  ((high << 32) | low).reinterpret_as_int64()
}

///|
fn ros_pack_entity_id(entity_id : @core.EntityId) -> UInt32 {
  let key = entity_id.key()
  (key[0].to_int().reinterpret_as_uint() << 24) |
  (key[1].to_int().reinterpret_as_uint() << 16) |
  (key[2].to_int().reinterpret_as_uint() << 8) |
  entity_id.kind().to_int().reinterpret_as_uint()
}

///|
fn ros_dispatch_key(
  direction : RosRouteDirection,
  local_id : @core.EntityId,
  remote_guid : @core.Guid,
) -> RosDispatchKey {
  let prefix = remote_guid.prefix().as_bytes()
  {
    direction: direction.tag(),
    local_id: ros_pack_entity_id(local_id),
    remote_entity_id: ros_pack_entity_id(remote_guid.entity_id()),
    prefix0: ros_read_u32_be(prefix, 0),
    prefix1: ros_read_u32_be(prefix, 4),
    prefix2: ros_read_u32_be(prefix, 8),
  }
}

///|
fn ros_dispatch_key_reader(
  local_id : UInt32,
  remote_entity_id : UInt32,
  prefix0 : UInt32,
  prefix1 : UInt32,
  prefix2 : UInt32,
) -> RosDispatchKey {
  {
    direction: ROS_ROUTE_READER_TAG,
    local_id,
    remote_entity_id,
    prefix0,
    prefix1,
    prefix2,
  }
}

///|
fn ros_dispatch_key_writer(
  local_id : UInt32,
  remote_entity_id : UInt32,
  prefix0 : UInt32,
  prefix1 : UInt32,
  prefix2 : UInt32,
) -> RosDispatchKey {
  {
    direction: ROS_ROUTE_WRITER_TAG,
    local_id,
    remote_entity_id,
    prefix0,
    prefix1,
    prefix2,
  }
}

///|
fn RosDispatchKey::same(self : RosDispatchKey, other : RosDispatchKey) -> Bool {
  self.direction == other.direction &&
  self.local_id == other.local_id &&
  self.remote_entity_id == other.remote_entity_id &&
  self.prefix0 == other.prefix0 &&
  self.prefix1 == other.prefix1 &&
  self.prefix2 == other.prefix2
}

///|
fn RosDispatchKey::matches_route_key(
  self : RosDispatchKey,
  route : RosDispatchKey,
) -> Bool {
  if self.direction != route.direction {
    return false
  }
  if self.direction == ROS_ROUTE_READER_TAG && self.local_id == 0U {
    return self.remote_entity_id == route.remote_entity_id &&
      self.prefix0 == route.prefix0 &&
      self.prefix1 == route.prefix1 &&
      self.prefix2 == route.prefix2
  }
  self.same(route)
}

///|
fn ros_data_frag_range_valid(
  fragment_starting_number : Int64,
  fragments_in_submessage : Int64,
  fragment_size : Int64,
  sample_size : Int64,
  payload_length : Int64,
) -> Bool {
  if fragment_starting_number < 1L ||
    fragments_in_submessage < 1L ||
    fragment_size < 1L ||
    sample_size < 1L ||
    payload_length < 1L {
    false
  } else {
    let total_fragments = (sample_size + fragment_size - 1L) / fragment_size
    let last_fragment = fragment_starting_number + fragments_in_submessage - 1L
    let max_payload_length = fragment_size * fragments_in_submessage
    let payload_offset = (fragment_starting_number - 1L) * fragment_size
    if last_fragment > total_fragments ||
      payload_length > max_payload_length ||
      payload_offset + payload_length > sample_size {
      false
    } else if payload_length < max_payload_length {
      last_fragment == total_fragments &&
      payload_length == sample_size - payload_offset
    } else {
      true
    }
  }
}

///|
/// Extract the routing target addressed by one RTPS submessage directly from
/// its opaque payload without decoding or copying the serialized data.
/// Malformed submessages are skipped, matching the full decoders.
fn ros_dispatch_target_from_submessage(
  submessage : @core.Submessage,
  prefix0 : UInt32,
  prefix1 : UInt32,
  prefix2 : UInt32,
) -> RosDispatchKey? {
  let payload = submessage.payload
  let flags = submessage.flags()
  match submessage.id() {
    Data => {
      if (flags & 0x02) != 0 {
        return match @core.DataSubmessage::from_submessage(submessage) {
          Ok(data) =>
            Some(
              ros_dispatch_key_reader(
                ros_pack_entity_id(data.reader_id()),
                ros_pack_entity_id(data.writer_id()),
                prefix0,
                prefix1,
                prefix2,
              ),
            )
          Err(_) => None
        }
      }
      if payload.length() < 20 {
        return None
      }
      let little_endian = (flags & 0x01) != 0
      let octets_to_inline_qos = ros_read_u16_endian(payload, 2, little_endian)
      if octets_to_inline_qos.to_int() < 16 ||
        4 + octets_to_inline_qos.to_int() > payload.length() {
        return None
      }
      if ros_read_i64_endian(payload, 12, little_endian) < 1L {
        return None
      }
      let data_and_key_flags = flags & 0x0C
      if data_and_key_flags != 0x04 && data_and_key_flags != 0x08 {
        return None
      }
      Some(
        ros_dispatch_key_reader(
          ros_read_u32_be(payload, 4),
          ros_read_u32_be(payload, 8),
          prefix0,
          prefix1,
          prefix2,
        ),
      )
    }
    DataFrag => {
      if (flags & 0x02) != 0 {
        return match @core.DataFragSubmessage::from_submessage(submessage) {
          Ok(data) =>
            Some(
              ros_dispatch_key_reader(
                ros_pack_entity_id(data.reader_id()),
                ros_pack_entity_id(data.writer_id()),
                prefix0,
                prefix1,
                prefix2,
              ),
            )
          Err(_) => None
        }
      }
      if payload.length() < 32 {
        return None
      }
      let little_endian = (flags & 0x01) != 0
      let octets_to_inline_qos = ros_read_u16_endian(payload, 2, little_endian)
      if octets_to_inline_qos.to_int() < 28 ||
        4 + octets_to_inline_qos.to_int() > payload.length() {
        return None
      }
      if ros_read_i64_endian(payload, 12, little_endian) < 1L {
        return None
      }
      let fragment_starting_number = ros_read_u32_endian(
        payload, 20, little_endian,
      )
      let fragments_in_submessage = ros_read_u16_endian(
        payload, 24, little_endian,
      )
      let fragment_size = ros_read_u16_endian(payload, 26, little_endian)
      let sample_size = ros_read_u32_endian(payload, 28, little_endian)
      let payload_length = payload.length() -
        (4 + octets_to_inline_qos.to_int())
      if !ros_data_frag_range_valid(
          fragment_starting_number.to_int64(),
          fragments_in_submessage.to_int64(),
          fragment_size.to_int64(),
          sample_size.to_int64(),
          payload_length.to_int64(),
        ) {
        return None
      }
      Some(
        ros_dispatch_key_reader(
          ros_read_u32_be(payload, 4),
          ros_read_u32_be(payload, 8),
          prefix0,
          prefix1,
          prefix2,
        ),
      )
    }
    Heartbeat => {
      if payload.length() != 28 {
        return None
      }
      let little_endian = (flags & 0x01) != 0
      let first = ros_read_i64_endian(payload, 8, little_endian)
      let last = ros_read_i64_endian(payload, 16, little_endian)
      if first < 1L || last < first {
        return None
      }
      Some(
        ros_dispatch_key_reader(
          ros_read_u32_be(payload, 0),
          ros_read_u32_be(payload, 4),
          prefix0,
          prefix1,
          prefix2,
        ),
      )
    }
    HeartbeatFrag => {
      if payload.length() != 24 {
        return None
      }
      let little_endian = (flags & 0x01) != 0
      if ros_read_i64_endian(payload, 8, little_endian) < 1L ||
        ros_read_u32_endian(payload, 16, little_endian) < 1U {
        return None
      }
      Some(
        ros_dispatch_key_reader(
          ros_read_u32_be(payload, 0),
          ros_read_u32_be(payload, 4),
          prefix0,
          prefix1,
          prefix2,
        ),
      )
    }
    Gap => {
      if payload.length() < 28 {
        return None
      }
      let little_endian = (flags & 0x01) != 0
      let gap_start = ros_read_i64_endian(payload, 8, little_endian)
      let gap_list_base = ros_read_i64_endian(payload, 16, little_endian)
      let num_bits = ros_read_u32_endian(payload, 24, little_endian)
      if num_bits > 256U {
        return None
      }
      let word_count = (num_bits.reinterpret_as_int() + 31) / 32
      if payload.length() != 28 + word_count * 4 {
        return None
      }
      if gap_start < 1L || gap_list_base < 1L || gap_list_base < gap_start {
        return None
      }
      Some(
        ros_dispatch_key_reader(
          ros_read_u32_be(payload, 0),
          ros_read_u32_be(payload, 4),
          prefix0,
          prefix1,
          prefix2,
        ),
      )
    }
    AckNack => {
      if payload.length() < 24 {
        return None
      }
      let little_endian = (flags & 0x01) != 0
      let bitmap_base = ros_read_i64_endian(payload, 8, little_endian)
      let num_bits = ros_read_u32_endian(payload, 16, little_endian)
      if num_bits > 256U {
        return None
      }
      let word_count = (num_bits.reinterpret_as_int() + 31) / 32
      if payload.length() != 24 + word_count * 4 {
        return None
      }
      if bitmap_base < 0L || (bitmap_base == 0L && num_bits != 0U) {
        return None
      }
      Some(
        ros_dispatch_key_writer(
          ros_read_u32_be(payload, 4),
          ros_read_u32_be(payload, 0),
          prefix0,
          prefix1,
          prefix2,
        ),
      )
    }
    NackFrag => {
      if payload.length() < 28 {
        return None
      }
      let little_endian = (flags & 0x01) != 0
      let sequence_number = ros_read_i64_endian(payload, 8, little_endian)
      let bitmap_base = ros_read_u32_endian(payload, 16, little_endian)
      let num_bits = ros_read_u32_endian(payload, 20, little_endian)
      if sequence_number < 1L || bitmap_base < 1U {
        return None
      }
      if num_bits > 256U {
        return None
      }
      let word_count = (num_bits.reinterpret_as_int() + 31) / 32
      if payload.length() != 28 + word_count * 4 {
        return None
      }
      Some(
        ros_dispatch_key_writer(
          ros_read_u32_be(payload, 4),
          ros_read_u32_be(payload, 0),
          prefix0,
          prefix1,
          prefix2,
        ),
      )
    }
    _ => None
  }
}

///|
/// Return whether a message carries a DATA or DATA_FRAG submessage addressed
/// to the given local reader entity.
fn ros_message_has_data_for_reader(
  message : @core.Message,
  local_id : @core.EntityId,
) -> Bool {
  let prefix = message.header().guid_prefix().as_bytes()
  let prefix0 = ros_read_u32_be(prefix, 0)
  let prefix1 = ros_read_u32_be(prefix, 4)
  let prefix2 = ros_read_u32_be(prefix, 8)
  let packed = ros_pack_entity_id(local_id)
  for submessage in message.submessages_view() {
    let id = submessage.id()
    if id != Data && id != DataFrag {
      continue
    }
    match
      ros_dispatch_target_from_submessage(submessage, prefix0, prefix1, prefix2) {
      Some(target) =>
        if target.direction == ROS_ROUTE_READER_TAG && target.local_id == packed {
          return true
        }
      None => continue
    }
  }
  false
}

///|
/// Return whether a message carries any submessage that synchronous DATA-only
/// reader processing does not handle for the target reader.
///
/// Synchronous flush handles only DATA, DATA_FRAG, and GAP addressed to the
/// target reader. Control submessages (HEARTBEAT, ACKNACK, ...) and DATA for
/// other readers must remain available to the asynchronous dispatch path.
fn ros_message_needs_async_processing(
  message : @core.Message,
  local_reader_id : @core.EntityId,
) -> Bool {
  let prefix = message.header().guid_prefix().as_bytes()
  let prefix0 = ros_read_u32_be(prefix, 0)
  let prefix1 = ros_read_u32_be(prefix, 4)
  let prefix2 = ros_read_u32_be(prefix, 8)
  let packed = ros_pack_entity_id(local_reader_id)
  for submessage in message.submessages_view() {
    let id = submessage.id()
    if id == Data || id == DataFrag || id == Gap {
      match
        ros_dispatch_target_from_submessage(
          submessage, prefix0, prefix1, prefix2,
        ) {
        Some(target) =>
          if target.direction == ROS_ROUTE_READER_TAG &&
            target.local_id == packed {
            continue
          }
        None => ()
      }
      return true
    }
    return true
  }
  false
}

///|
priv struct RosDispatchRoute {
  id : UInt64
  key : RosDispatchKey
  handler : async (@core.Message, @socket.Addr) -> Result[
    Unit,
    @errors.RosError,
  ]
  wake : () -> Unit
}

///|
/// A lazily registered endpoint that resolves its remote peer when the first
/// datagram for its local entity arrives.
///
/// Resolvers match by local entity ID and direction only, so a managed service
/// can accept traffic before its remote peer (and therefore its concrete
/// route key) is known. They are not routes and are not counted by
/// `route_count`.
priv struct RosDispatchResolver {
  id : UInt64
  group : UInt64
  direction : Byte
  local_id : UInt32
  handler : async (@core.Message, @socket.Addr) -> Result[
    Unit,
    @errors.RosError,
  ]
}

///|
/// Maximum number of unmatched datagrams retained while a newly discovered
/// endpoint route is being registered.
const ROS_DISPATCH_PENDING_MATCH_CAPACITY : Int32 = 64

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
pub struct RosEndpointDispatcher {
  priv mut routes : Array[RosDispatchRoute]
  priv mut resolvers : Array[RosDispatchResolver]
  priv mut next_id : UInt64
  priv buffer_unmatched : Bool
  priv mut pending_unmatched : Array[(@core.Message, @socket.Addr)]
  priv mut closed : Bool
  priv mut signals : Array[RosDispatchSignal]
}

///|
/// DDS transport API used by the ROS layer: `new`.
pub fn RosEndpointDispatcher::new() -> RosEndpointDispatcher {
  {
    routes: [],
    resolvers: [],
    next_id: 1UL,
    buffer_unmatched: false,
    pending_unmatched: [],
    closed: false,
    signals: [],
  }
}

///|
/// DDS transport API used by the ROS layer: `new_buffering_unmatched`.
pub fn RosEndpointDispatcher::new_buffering_unmatched() -> RosEndpointDispatcher {
  {
    routes: [],
    resolvers: [],
    next_id: 1UL,
    buffer_unmatched: true,
    pending_unmatched: [],
    closed: false,
    signals: [],
  }
}

///|
/// DDS transport API used by the ROS layer: `register`.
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
    key: ros_dispatch_key(direction, local_id, remote_guid),
    handler,
    wake,
  })
  id
}

///|
/// DDS transport API used by the ROS layer: `unregister`.
fn RosEndpointDispatcher::unregister(
  self : RosEndpointDispatcher,
  id : UInt64,
) -> Unit {
  self.routes = self.routes.filter(fn(route) { route.id != id })
}

///|
/// Register a lazy-endpoint resolver that matches by local entity ID and
/// direction. Returns the resolver ID for later removal.
fn RosEndpointDispatcher::register_resolver(
  self : RosEndpointDispatcher,
  direction : RosRouteDirection,
  local_id : @core.EntityId,
  handler : async (@core.Message, @socket.Addr) -> Result[
    Unit,
    @errors.RosError,
  ],
  group? : UInt64,
) -> UInt64 {
  let id = self.next_id
  self.next_id += 1UL
  let group_id = match group {
    Some(value) => value
    None => id
  }
  self.resolvers.push({
    id,
    group: group_id,
    direction: direction.tag(),
    local_id: ros_pack_entity_id(local_id),
    handler,
  })
  id
}

///|
/// Remove one lazy-endpoint resolver.
fn RosEndpointDispatcher::unregister_resolver(
  self : RosEndpointDispatcher,
  id : UInt64,
) -> Unit {
  self.resolvers = self.resolvers.filter(fn(resolver) { resolver.id != id })
}

///|
/// DDS transport API used by the ROS layer: `clear`.
pub fn RosEndpointDispatcher::clear(self : RosEndpointDispatcher) -> Unit {
  self.routes.clear()
  self.resolvers.clear()
  self.pending_unmatched = []
}

///|
/// Track a signal owned by an endpoint registered with this dispatcher.
///
/// Closing the dispatcher closes every tracked signal so pending endpoint
/// waits wake with an error instead of blocking on a route that no longer
/// exists.
fn RosEndpointDispatcher::track_signal(
  self : RosEndpointDispatcher,
  signal : RosDispatchSignal,
) -> Unit {
  self.signals.push(signal)
}

///|
/// Stop tracking an endpoint signal when its endpoint closes or aborts, so a
/// long-lived dispatcher does not retain signals from closed endpoints.
fn RosEndpointDispatcher::untrack_signal(
  self : RosEndpointDispatcher,
  signal : RosDispatchSignal,
) -> Unit {
  self.signals = self.signals.filter(fn(entry) {
    !physical_equal(entry, signal)
  })
}

///|
/// Stop dispatching, wake every registered endpoint, close all tracked
/// endpoint signals, and clear routes and buffered unmatched datagrams.
///
/// Closing is idempotent.
pub fn RosEndpointDispatcher::close(self : RosEndpointDispatcher) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.wake_all()
  for signal in self.signals {
    signal.close()
  }
  self.signals.clear()
  self.routes.clear()
  self.resolvers.clear()
  self.pending_unmatched = []
}

///|
/// Return whether this dispatcher was closed.
pub fn RosEndpointDispatcher::is_closed(self : RosEndpointDispatcher) -> Bool {
  self.closed
}

///|
/// DDS transport API used by the ROS layer: `take_pending_unmatched`.
fn RosEndpointDispatcher::take_pending_unmatched(
  self : RosEndpointDispatcher,
) -> Array[(@core.Message, @socket.Addr)] {
  let pending = self.pending_unmatched
  self.pending_unmatched = []
  pending
}

///|
/// DDS transport API used by the ROS layer: `buffer_pending_unmatched`.
fn RosEndpointDispatcher::buffer_pending_unmatched(
  self : RosEndpointDispatcher,
  message : @core.Message,
  source : @socket.Addr,
) -> Unit {
  if self.pending_unmatched.length() >= ROS_DISPATCH_PENDING_MATCH_CAPACITY {
    ignore(self.pending_unmatched.remove(0))
  }
  self.pending_unmatched.push((message, source))
}

///|
/// DDS transport API used by the ROS layer: `wake_all`.
fn RosEndpointDispatcher::wake_all(self : RosEndpointDispatcher) -> Unit {
  let routes = self.routes.copy()
  for route in routes {
    (route.wake)()
  }
}

///|
priv struct RosDispatchMatches {
  routes : Array[RosDispatchRoute]
  had_targets : Bool
}

///|
/// Match a message against a route snapshot without invoking handlers.
///
/// Targets are extracted in submessage order and matched against routes in
/// registration order, deduplicating a route that matches multiple targets.
fn ros_dispatch_route_matches(
  routes : Array[RosDispatchRoute],
  message : @core.Message,
) -> RosDispatchMatches {
  let matched : Array[RosDispatchRoute] = []
  let mut had_targets = false
  let prefix = message.header().guid_prefix().as_bytes()
  let prefix0 = ros_read_u32_be(prefix, 0)
  let prefix1 = ros_read_u32_be(prefix, 4)
  let prefix2 = ros_read_u32_be(prefix, 8)
  let mut seen_mask : UInt64 = 0UL
  let mut seen_large : Array[Bool]? = None
  for submessage in message.submessages_view() {
    let target = match
      ros_dispatch_target_from_submessage(submessage, prefix0, prefix1, prefix2) {
      Some(value) => value
      None => continue
    }
    had_targets = true
    for index in 0..<routes.length() {
      let already_seen = if index < 64 {
        (seen_mask & (1UL << index)) != 0UL
      } else {
        match seen_large {
          Some(flags) => flags[index]
          None => false
        }
      }
      if already_seen {
        continue
      }
      let route = routes[index]
      if !target.matches_route_key(route.key) {
        continue
      }
      if index < 64 {
        seen_mask = seen_mask | (1UL << index)
      } else {
        let flags = match seen_large {
          Some(value) => value
          None => {
            let value = Array::make(routes.length(), false)
            seen_large = Some(value)
            value
          }
        }
        flags[index] = true
      }
      matched.push(route)
    }
  }
  { routes: matched, had_targets, }
}

///|
/// Match a message against lazy-endpoint resolvers by target local entity ID
/// and direction, deduplicating resolvers that match multiple targets.
fn ros_dispatch_resolver_matches(
  resolvers : Array[RosDispatchResolver],
  message : @core.Message,
) -> Array[RosDispatchResolver] {
  let matched : Array[RosDispatchResolver] = []
  let prefix = message.header().guid_prefix().as_bytes()
  let prefix0 = ros_read_u32_be(prefix, 0)
  let prefix1 = ros_read_u32_be(prefix, 4)
  let prefix2 = ros_read_u32_be(prefix, 8)
  let mut seen_mask : UInt64 = 0UL
  let mut seen_large : Array[Bool]? = None
  for submessage in message.submessages_view() {
    let target = match
      ros_dispatch_target_from_submessage(submessage, prefix0, prefix1, prefix2) {
      Some(value) => value
      None => continue
    }
    for index in 0..<resolvers.length() {
      let already_seen = if index < 64 {
        (seen_mask & (1UL << index)) != 0UL
      } else {
        match seen_large {
          Some(flags) => flags[index]
          None => false
        }
      }
      if already_seen {
        continue
      }
      let resolver = resolvers[index]
      if target.direction != resolver.direction ||
        target.local_id != resolver.local_id {
        continue
      }
      if index < 64 {
        seen_mask = seen_mask | (1UL << index)
      } else {
        let flags = match seen_large {
          Some(value) => value
          None => {
            let value = Array::make(resolvers.length(), false)
            seen_large = Some(value)
            value
          }
        }
        flags[index] = true
      }
      let mut duplicate_group = false
      for existing in matched {
        if existing.group == resolver.group {
          duplicate_group = true
          break
        }
      }
      if !duplicate_group {
        matched.push(resolver)
      }
    }
  }
  matched
}

///|
priv struct RosDispatchOutcome {
  matched : Bool
  had_targets : Bool
}

///|
/// Return the number of registered routes.
pub fn RosEndpointDispatcher::route_count(
  self : RosEndpointDispatcher,
) -> Int32 {
  self.routes.length()
}

///|
/// DDS transport API used by the ROS layer: `dispatch_to_routes`.
async fn RosEndpointDispatcher::dispatch_to_routes(
  self : RosEndpointDispatcher,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[RosDispatchOutcome, @errors.RosError] {
  let routes = self.routes.copy()
  let matches = ros_dispatch_route_matches(routes, message)
  let resolver_matches = ros_dispatch_resolver_matches(
    self.resolvers.copy(),
    message,
  )
  if matches.routes.length() == 0 && resolver_matches.length() == 0 {
    return Ok({ matched: false, had_targets: matches.had_targets, })
  }
  let mut first_error : @errors.RosError? = None
  for route in matches.routes {
    match (route.handler)(message, source) {
      Ok(_) => ()
      Err(error) =>
        match first_error {
          None => first_error = Some(error)
          Some(_) => ()
        }
    }
  }
  for resolver in resolver_matches {
    match (resolver.handler)(message, source) {
      Ok(_) => ()
      Err(error) =>
        match first_error {
          None => first_error = Some(error)
          Some(_) => ()
        }
    }
  }
  match first_error {
    Some(error) => Err(error)
    None => Ok({ matched: true, had_targets: true, })
  }
}

///|
/// DDS transport API used by the ROS layer: `dispatch`.
pub async fn RosEndpointDispatcher::dispatch(
  self : RosEndpointDispatcher,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Err(
      @errors.RosError::invalid_state("the ROS endpoint dispatcher is closed"),
    )
  }
  if self.routes.length() == 0 &&
    self.resolvers.length() == 0 &&
    !self.buffer_unmatched {
    return Ok(())
  }
  match self.dispatch_to_routes(message, source) {
    Ok(outcome) => {
      if !outcome.matched && outcome.had_targets && self.buffer_unmatched {
        self.buffer_pending_unmatched(message, source)
      }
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
pub(all) enum RosDispatchOwnership {
  DirectSocket
  Dispatched(RosEndpointDispatcher, RosParticipant?)
}

///|
/// DDS transport API used by the ROS layer: `is_dispatched`.
fn RosDispatchOwnership::is_dispatched(self : RosDispatchOwnership) -> Bool {
  match self {
    DirectSocket => false
    Dispatched(_, _) => true
  }
}

///|
/// DDS transport API used by the ROS layer: `pump`.
fn RosDispatchOwnership::pump(self : RosDispatchOwnership) -> RosParticipant? {
  match self {
    DirectSocket => None
    Dispatched(_, pump) => pump
  }
}

///|
/// Maximum wait slice used by on-demand endpoint pump loops so close and
/// discovery changes are observed even while the user socket is idle.
const ROS_DISPATCH_PUMP_WAIT_SLICE_MS : Int32 = 10

///|
/// Drive the participant user socket once for a dispatched endpoint when no
/// external pump is active, routing the datagram to the ownership dispatcher.
///
/// The wait is bounded so an endpoint close or participant close wakes the
/// caller promptly. Any datagram accepted from the socket is dispatched
/// atomically under cancellation protection before the bounded wait can
/// return, so a timeout never drops an accepted message.
async fn RosDispatchOwnership::pump_user_message_once(
  self : RosDispatchOwnership,
  signal : RosDispatchSignal,
) -> Result[Unit, @errors.RosError] {
  match self {
    DirectSocket => Ok(())
    Dispatched(dispatcher, Some(participant)) =>
      if participant.has_external_user_pump() {
        Ok(())
      } else {
        let operation = async fn() {
          participant.pump_user_message_once_to(dispatcher)
        }
        match
          ros_await_or_close_pair(signal, participant.close_signal, operation) {
          Some(result) => result
          None =>
            Err(
              @errors.RosError::invalid_state(
                "the endpoint was closed while pumping the user socket",
              ),
            )
        }
      }
    Dispatched(_, None) => Ok(())
  }
}

///|
/// DDS transport API used by the ROS layer: `take_pending_unmatched`.
fn RosDispatchOwnership::take_pending_unmatched(
  self : RosDispatchOwnership,
) -> Array[(@core.Message, @socket.Addr)] {
  match self {
    DirectSocket => []
    Dispatched(dispatcher, _) => dispatcher.take_pending_unmatched()
  }
}

///|
/// Re-buffer one datagram that could not be resolved yet so a later discovery
/// reconciliation can route it.
fn RosDispatchOwnership::buffer_pending_unmatched(
  self : RosDispatchOwnership,
  message : @core.Message,
  source : @socket.Addr,
) -> Unit {
  match self {
    DirectSocket => ()
    Dispatched(dispatcher, _) =>
      dispatcher.buffer_pending_unmatched(message, source)
  }
}

///|
/// Route one datagram through this ownership's dispatcher.
async fn RosDispatchOwnership::dispatch_incoming(
  self : RosDispatchOwnership,
  message : @core.Message,
  source : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  match self {
    DirectSocket => Ok(())
    Dispatched(dispatcher, _) => dispatcher.dispatch(message, source)
  }
}

///|
/// DDS transport API used by the ROS layer: `register_resolver`.
fn RosDispatchOwnership::register_resolver(
  self : RosDispatchOwnership,
  direction : RosRouteDirection,
  local_id : @core.EntityId,
  handler : async (@core.Message, @socket.Addr) -> Result[
    Unit,
    @errors.RosError,
  ],
  group? : UInt64,
) -> UInt64? {
  match self {
    DirectSocket => None
    Dispatched(dispatcher, _) =>
      Some(dispatcher.register_resolver(direction, local_id, handler, group?))
  }
}

///|
/// DDS transport API used by the ROS layer: `unregister_resolver`.
fn RosDispatchOwnership::unregister_resolver(
  self : RosDispatchOwnership,
  resolver_id : UInt64?,
) -> Unit {
  match (self, resolver_id) {
    (Dispatched(dispatcher, _), Some(id)) => dispatcher.unregister_resolver(id)
    _ => ()
  }
}

///|
/// DDS transport API used by the ROS layer: `untrack_signal`.
fn RosDispatchOwnership::untrack_signal(
  self : RosDispatchOwnership,
  signal : RosDispatchSignal,
) -> Unit {
  match self {
    DirectSocket => ()
    Dispatched(dispatcher, _) => dispatcher.untrack_signal(signal)
  }
}

///|
/// DDS transport API used by the ROS layer: `unregister_route`.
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
/// DDS transport API used by the ROS layer: `unregister_routes`.
fn RosDispatchOwnership::unregister_routes(
  self : RosDispatchOwnership,
  route_ids : Array[UInt64],
) -> Unit {
  for route_id in route_ids {
    self.unregister_route(Some(route_id))
  }
  route_ids.clear()
}
