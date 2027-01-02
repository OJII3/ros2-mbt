///|
/// Validate the single MoQ namespace field used for every bridged track.
/// Empty fields and the reserved fields `.` and `.session` are rejected.
pub fn validate_namespace(
  namespace_field : String,
) -> Result[Unit, @errors.RosError] {
  if namespace_field.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument("the MoQ namespace must not be empty"),
    )
  }
  if namespace_field == "." || namespace_field == ".session" {
    return Err(
      @errors.RosError::invalid_argument(
        "reserved MoQ namespace field: " + namespace_field,
      ),
    )
  }
  Ok(())
}

///|
/// Validate and normalize a ROS topic name to its absolute form.
pub fn normalize_topic(name : String) -> Result[String, @errors.RosError] {
  let ros_name = match @ros.RosName::new(name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(ros_name.normalize().value())
}

///|
/// Map a ROS topic to a MoQ track in the given namespace. The track name is
/// the normalized ROS topic without its leading slash.
pub fn track_name_for_topic(
  namespace_field : String,
  ros_topic : String,
) -> Result[@protocol.TrackName, @errors.RosError] {
  match validate_namespace(namespace_field) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let normalized = match normalize_topic(ros_topic) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(
    @protocol.TrackName::from_utf8_field(
      namespace_field,
      normalized[1:].to_owned(),
    ),
  )
}

///|
/// Map a MoQ track name back to the absolute ROS topic `"/" + track`.
pub fn ros_topic_for_track(track : String) -> Result[String, @errors.RosError] {
  if track.has_prefix("/") {
    return Err(
      @errors.RosError::invalid_argument(
        "MoQ track name must not start with '/': " + track,
      ),
    )
  }
  normalize_topic(track)
}

///|
fn track_matches_namespace(
  track : @protocol.TrackName,
  namespace_field : String,
) -> Bool {
  track.namespace_fields.length() == 1 &&
  track.namespace_fields[0] == @utf8.encode(namespace_field)
}

///|
fn track_namespace_for_field(
  namespace_field : String,
) -> @protocol.TrackNamespace {
  { fields: [@utf8.encode(namespace_field)], }
}

///|
fn round_robin_index(cursor : Int32, count : Int32, offset : Int32) -> Int32 {
  if count <= 0 {
    0
  } else {
    (cursor + offset) % count
  }
}

///|
fn forwarding_parameter(
  parameters : Array[@protocol.MessageParameter],
) -> Bool? {
  for parameter in parameters {
    if parameter is Forward(enabled) {
      return Some(enabled)
    }
  }
  None
}

///|
fn object_status_is_normal(status : @protocol.ObjectStatus) -> Bool {
  match status {
    Normal => true
    _ => false
  }
}

///|
fn queue_bytes(queue : Array[Bytes]) -> Int32 {
  let mut total = 0
  for payload in queue {
    total += payload.length()
  }
  total
}

///|
/// Result of a bounded queue insertion: how many payloads and bytes entered and
/// left the queue, so callers can update global payload counters incrementally.
priv struct QueueChange {
  dropped : Bool
  added_count : Int32
  added_bytes : Int64
  dropped_count : Int32
  dropped_bytes : Int64
}

///|
fn payloads_bytes(payloads : Array[Bytes]) -> Int64 {
  let mut total = 0L
  for payload in payloads {
    total += payload.length().to_int64()
  }
  total
}

///|
/// Append `payload` to the back of `queue`, dropping the oldest payloads until
/// both `BRIDGE_QUEUE_LIMIT` and `BRIDGE_QUEUE_BYTE_LIMIT` are satisfied. The
/// queue's byte total is computed once and updated incrementally while trimming.
/// An oversized payload is reported as dropped without entering the queue.
fn enqueue_payload_trimmed(
  queue : Array[Bytes],
  payload : Bytes,
) -> QueueChange {
  if payload.length() > BRIDGE_QUEUE_BYTE_LIMIT {
    return {
      dropped: true,
      added_count: 0,
      added_bytes: 0L,
      dropped_count: 0,
      dropped_bytes: 0L,
    }
  }
  let mut bytes = queue_bytes(queue).to_int64()
  let mut dropped_count = 0
  let mut dropped_bytes = 0L
  while !queue.is_empty() &&
        (
          queue.length() >= BRIDGE_QUEUE_LIMIT ||
          bytes + payload.length().to_int64() >
          BRIDGE_QUEUE_BYTE_LIMIT.to_int64()
        ) {
    let removed = queue.remove(0)
    bytes -= removed.length().to_int64()
    dropped_bytes += removed.length().to_int64()
    dropped_count += 1
  }
  queue.push(payload)
  {
    dropped: dropped_count > 0,
    added_count: 1,
    added_bytes: payload.length().to_int64(),
    dropped_count,
    dropped_bytes,
  }
}

///|
/// Insert `payload` at the front of `queue`, trimming the newest payloads from
/// the back until both `BRIDGE_QUEUE_LIMIT` and `BRIDGE_QUEUE_BYTE_LIMIT` are
/// satisfied. Returns true when at least one payload was dropped.
fn insert_front_bounded_trimmed(
  queue : Array[Bytes],
  payload : Bytes,
) -> QueueChange {
  if payload.length() > BRIDGE_QUEUE_BYTE_LIMIT {
    return {
      dropped: true,
      added_count: 0,
      added_bytes: 0L,
      dropped_count: 0,
      dropped_bytes: 0L,
    }
  }
  let mut bytes = queue_bytes(queue).to_int64() + payload.length().to_int64()
  queue.insert(0, payload)
  let mut dropped_count = 0
  let mut dropped_bytes = 0L
  while queue.length() > BRIDGE_QUEUE_LIMIT ||
        bytes > BRIDGE_QUEUE_BYTE_LIMIT.to_int64() {
    let removed = queue.remove(queue.length() - 1)
    bytes -= removed.length().to_int64()
    dropped_bytes += removed.length().to_int64()
    dropped_count += 1
  }
  {
    dropped: dropped_count > 0,
    added_count: 1,
    added_bytes: payload.length().to_int64(),
    dropped_count,
    dropped_bytes,
  }
}

///|
/// Compute the exponential reconnect delay for the given zero-based attempt.
///
/// `min_ms` of zero returns zero, `min_ms >= max_ms` returns `max_ms`, and
/// doubling stops before overflowing `Int64`.
pub fn reconnect_delay_ms(
  attempt : Int32,
  min_ms : Int64,
  max_ms : Int64,
) -> Int64 {
  if min_ms <= 0L {
    return min_ms
  }
  if min_ms >= max_ms {
    return max_ms
  }
  let mut delay = min_ms
  let mut remaining = attempt
  while remaining > 0 && delay < max_ms {
    if delay > max_ms / 2L {
      return max_ms
    }
    delay = delay * 2L
    remaining -= 1
  }
  if delay > max_ms {
    max_ms
  } else {
    delay
  }
}

///|
fn first_matching_endpoint(
  endpoints : Array[DdsEndpointInfo],
  dds_name : String,
  ros_name : String,
) -> Result[DdsEndpointInfo?, @errors.RosError] {
  let mut first : DdsEndpointInfo? = None
  for endpoint in endpoints {
    if endpoint.topic_name != dds_name {
      continue
    }
    match first {
      None => first = Some(endpoint)
      Some(previous) if previous.type_name != endpoint.type_name =>
        return Err(
          @errors.RosError::protocol(
            "topic has endpoints with different message types: " + ros_name,
          ),
        )
      Some(_) => ()
    }
  }
  Ok(first)
}

///|
fn discover_publication(
  publications : Array[DdsEndpointInfo],
  ros_name : String,
) -> Result[DdsEndpointInfo, @errors.RosError] {
  let dds_name = match @ros.ros_topic_to_dds(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut first : DdsEndpointInfo? = None
  for publication in publications {
    if publication.topic_name != dds_name {
      continue
    }
    match first {
      None => first = Some(publication)
      Some(previous) if previous.type_name != publication.type_name =>
        return Err(
          @errors.RosError::protocol(
            "topic has publishers with different message types: " + ros_name,
          ),
        )
      Some(_) => ()
    }
  }
  match first {
    Some(value) => Ok(value)
    None =>
      Err(
        @errors.RosError::not_found(
          "no publication was discovered for " + ros_name,
        ),
      )
  }
}

///|
fn discover_topic_endpoint(
  snapshot : DdsGraphSnapshot,
  ros_name : String,
) -> Result[DdsEndpointInfo, @errors.RosError] {
  let dds_name = match @ros.ros_topic_to_dds(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let publication = match
    first_matching_endpoint(snapshot.publications, dds_name, ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match publication {
    Some(value) => Ok(value)
    None =>
      match
        first_matching_endpoint(snapshot.subscriptions, dds_name, ros_name) {
        Ok(Some(value)) => Ok(value)
        Ok(None) =>
          Err(
            @errors.RosError::not_found(
              "no publication or subscription was discovered for " + ros_name,
            ),
          )
        Err(message) => Err(message)
      }
  }
}

///|
fn has_ros_topic(state : BridgeCore, topic : String) -> Bool {
  state.ros_topic_slots.get(topic) is Some(_)
}

///|
fn find_moq_to_ros_index(state : BridgeCore, track_name : String) -> Int32? {
  state.moq_to_ros_track_slots.get(track_name)
}

///|
fn increment_int_count(map : Map[Int32, Int32], key : Int32) -> Unit {
  let count = match map.get(key) {
    Some(value) => value
    None => 0
  }
  map.set(key, count + 1)
}

///|
fn decrement_int_count(map : Map[Int32, Int32], key : Int32) -> Unit {
  match map.get(key) {
    Some(count) if count > 1 => map.set(key, count - 1)
    Some(_) => map.remove(key)
    None => ()
  }
}

///|
fn int_count_is_positive(map : Map[Int32, Int32], key : Int32) -> Bool {
  match map.get(key) {
    Some(count) => count > 0
    None => false
  }
}

///|
fn add_publish_request(
  state : BridgeCore,
  request_id : UInt64,
  index : Int32,
) -> Unit {
  remove_publish_request(state, request_id)
  state.publish_requests.set(request_id, index)
  increment_int_count(state.publish_request_slots, index)
}

///|
fn remove_publish_request(state : BridgeCore, request_id : UInt64) -> Unit {
  match state.publish_requests.get(request_id) {
    Some(index) => {
      state.publish_requests.remove(request_id)
      decrement_int_count(state.publish_request_slots, index)
    }
    None => ()
  }
}

///|
fn add_subscribe_request(
  state : BridgeCore,
  request_id : UInt64,
  index : Int32,
) -> Unit {
  remove_subscribe_request(state, request_id)
  state.subscribe_requests.set(request_id, index)
  increment_int_count(state.subscribe_request_slots, index)
}

///|
fn remove_subscribe_request(state : BridgeCore, request_id : UInt64) -> Unit {
  match state.subscribe_requests.get(request_id) {
    Some(index) => {
      state.subscribe_requests.remove(request_id)
      decrement_int_count(state.subscribe_request_slots, index)
    }
    None => ()
  }
}

///|
fn publish_requests_has_index(state : BridgeCore, target : Int32) -> Bool {
  int_count_is_positive(state.publish_request_slots, target)
}

///|
fn remove_publish_requests_for_index(
  state : BridgeCore,
  target : Int32,
) -> Unit {
  for (request_id, mapped) in state.publish_requests.to_array() {
    if mapped == target {
      remove_publish_request(state, request_id)
    }
  }
}

///|
fn publish_request_for_index(state : BridgeCore, target : Int32) -> UInt64? {
  for (request_id, mapped) in state.publish_requests.to_array() {
    if mapped == target {
      return Some(request_id)
    }
  }
  None
}

///|
fn subscribe_requests_has_index(state : BridgeCore, target : Int32) -> Bool {
  int_count_is_positive(state.subscribe_request_slots, target)
}

///|
fn add_local_subscribe_request(
  state : BridgeCore,
  request_id : UInt64,
  index : Int32,
) -> Unit {
  remove_local_subscribe_request(state, request_id)
  state.local_subscribe_requests.set(request_id, index)
  increment_int_count(state.local_subscribe_request_slots, index)
}

///|
fn remove_local_subscribe_request(
  state : BridgeCore,
  request_id : UInt64,
) -> Unit {
  match state.local_subscribe_requests.get(request_id) {
    Some(index) => {
      state.local_subscribe_requests.remove(request_id)
      decrement_int_count(state.local_subscribe_request_slots, index)
    }
    None => ()
  }
}

///|
fn remove_local_subscribe_requests_for_index(
  state : BridgeCore,
  target : Int32,
) -> Unit {
  for (request_id, mapped) in state.local_subscribe_requests.to_array() {
    if mapped == target {
      remove_local_subscribe_request(state, request_id)
    }
  }
}

///|
fn local_subscribe_requests_has_index(
  state : BridgeCore,
  target : Int32,
) -> Bool {
  int_count_is_positive(state.local_subscribe_request_slots, target)
}

///|
fn subscribe_request_index(state : BridgeCore, request_id : UInt64) -> Int32? {
  match state.subscribe_requests.get(request_id) {
    Some(index) => Some(index)
    None => state.local_subscribe_requests.get(request_id)
  }
}
