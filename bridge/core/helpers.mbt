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
/// Append `payload` to the back of `queue`, dropping the oldest payloads until
/// both `BRIDGE_QUEUE_LIMIT` and `BRIDGE_QUEUE_BYTE_LIMIT` are satisfied.
/// Returns true when at least one payload (including `payload` itself when it
/// exceeds the byte limit alone) was dropped.
fn enqueue_payload(queue : Array[Bytes], payload : Bytes) -> Bool {
  if payload.length() > BRIDGE_QUEUE_BYTE_LIMIT {
    return true
  }
  let mut dropped = false
  while !queue.is_empty() &&
        (
          queue.length() >= BRIDGE_QUEUE_LIMIT ||
          queue_bytes(queue) + payload.length() > BRIDGE_QUEUE_BYTE_LIMIT
        ) {
    ignore(queue.remove(0))
    dropped = true
  }
  queue.push(payload)
  dropped
}

///|
/// Insert `payload` at the front of `queue`, trimming the newest payloads from
/// the back until both `BRIDGE_QUEUE_LIMIT` and `BRIDGE_QUEUE_BYTE_LIMIT` are
/// satisfied. Returns true when at least one payload was dropped.
fn insert_front_bounded(queue : Array[Bytes], payload : Bytes) -> Bool {
  if payload.length() > BRIDGE_QUEUE_BYTE_LIMIT {
    return true
  }
  queue.insert(0, payload)
  let mut dropped = false
  while queue.length() > BRIDGE_QUEUE_LIMIT ||
        queue_bytes(queue) > BRIDGE_QUEUE_BYTE_LIMIT {
    ignore(queue.remove(queue.length() - 1))
    dropped = true
  }
  dropped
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
  for publisher in state.ros_to_moq {
    if !publisher.terminal && publisher.topic == topic {
      return true
    }
  }
  false
}

///|
fn find_moq_to_ros_index(state : BridgeCore, track_name : String) -> Int32? {
  for index in 0..<state.moq_to_ros.length() {
    let entry = state.moq_to_ros[index]
    if entry.active && entry.track_name == track_name {
      return Some(index)
    }
  }
  None
}

///|
fn publish_requests_has_index(state : BridgeCore, target : Int32) -> Bool {
  for (_, mapped) in state.publish_requests.to_array() {
    if mapped == target {
      return true
    }
  }
  false
}

///|
fn remove_publish_requests_for_index(
  state : BridgeCore,
  target : Int32,
) -> Unit {
  for (request_id, mapped) in state.publish_requests.to_array() {
    if mapped == target {
      state.publish_requests.remove(request_id)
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
  for (_, mapped) in state.subscribe_requests.to_array() {
    if mapped == target {
      return true
    }
  }
  false
}
