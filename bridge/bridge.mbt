///|
const BRIDGE_NODE_NAMESPACE : String = "/"

///|
const BRIDGE_NODE_NAME : String = "ros2-mbt-bridge"

///|
const BRIDGE_QUEUE_LIMIT : Int32 = 64

///|
const BRIDGE_RETRY_DELAY_MS : Int64 = 250L

///|
const BRIDGE_RENDEZVOUS_TIMEOUT_MS : UInt64 = 10000UL

///|
const BRIDGE_MAX_NOTICES_PER_ITERATION : Int32 = 64

///|
const BRIDGE_MAX_SAMPLES_PER_PUBLISHER : Int32 = 16

///|
const BRIDGE_TOPIC_SCAN_INTERVAL_MS : Int64 = 1000L

///|
const BRIDGE_TOPIC_RETRY_MS : Int64 = 5000L

///|
const BRIDGE_MAX_MOQ_TO_ROS : Int32 = 1024

///|
const BRIDGE_MAX_ROS_TO_MOQ : Int32 = 1024

///|
const BRIDGE_MAX_IN_FLIGHT : Int32 = 16

///|
const BRIDGE_MAX_PENDING_TERMINAL_STREAMS : Int32 = 1024

///|
const BRIDGE_RECONNECT_MIN_MS : Int64 = 500L

///|
const BRIDGE_RECONNECT_MAX_MS : Int64 = 30000L

///|
const BRIDGE_SHUTDOWN_DRAIN_MS : Int64 = 500L

///|
priv struct RosToMoqState {
  topic : String
  track : @protocol.TrackName
  subscription : @runtime.SubscriptionHandle
  dynamic : Bool
  queue : Array[Bytes]
  mut request_stream : @session.StreamId?
  mut publish_accepted : Bool
  mut forwarding_enabled : Bool
  mut terminal : Bool
  mut retry_after_ms : Int64
  mut republish_after_ms : Int64
}

///|
priv struct MoqToRosState {
  track_name : String
  track : @protocol.TrackName
  publisher : @runtime.PublisherHandle
  mut active : Bool
  dynamic : Bool
  queue : Array[Bytes]
  mut retry_after_ms : Int64
  mut subscribe_after_ms : Int64
  mut failure_reported : Bool
  mut drop_reported : Bool
}

///|
priv struct InFlightObject {
  publisher_index : Int32
  writer : @driver.SessionObjectGroupWriter
  payload : Bytes
  mut object_stream : @session.StreamId?
}

///|
priv struct BridgeState {
  ros_to_moq : Array[RosToMoqState]
  moq_to_ros : Array[MoqToRosState]
  publish_requests : Map[UInt64, Int32]
  subscribe_requests : Map[UInt64, Int32]
  in_flight : Array[InFlightObject]
  pending_terminal_streams : Map[Int64, Bool]
  mut next_publisher : Int32
  reported_conflicts : Map[String, Bool]
  auto_topic_retry_after : Map[String, Int64]
  mut subscribe_tracks_active : Bool
  mut subscribe_tracks_retry_after_ms : Int64
  mut ros_to_moq_capacity_reported : Bool
}

///|
fn normalize_topic(name : String) -> Result[String, @errors.RosError] {
  let ros_name = match @ros.RosName::new(name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(ros_name.normalize().value())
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
fn has_ros_topic(state : BridgeState, topic : String) -> Bool {
  for publisher in state.ros_to_moq {
    if !publisher.terminal && publisher.topic == topic {
      return true
    }
  }
  false
}

///|
fn find_inactive_ros_to_moq_index(state : BridgeState) -> Int32? {
  for index in 0..<state.ros_to_moq.length() {
    if state.ros_to_moq[index].terminal {
      return Some(index)
    }
  }
  None
}

///|
fn find_moq_to_ros_index(state : BridgeState, track_name : String) -> Int32? {
  for index in 0..<state.moq_to_ros.length() {
    let entry = state.moq_to_ros[index]
    if entry.active && entry.track_name == track_name {
      return Some(index)
    }
  }
  None
}

///|
fn find_inactive_moq_to_ros_index(state : BridgeState) -> Int32? {
  for index in 0..<state.moq_to_ros.length() {
    if !state.moq_to_ros[index].active {
      return Some(index)
    }
  }
  None
}

///|
fn publish_requests_has_index(state : BridgeState, target : Int32) -> Bool {
  for (_, mapped) in state.publish_requests.to_array() {
    if mapped == target {
      return true
    }
  }
  false
}

///|
fn remove_publish_requests_for_index(
  state : BridgeState,
  target : Int32,
) -> Unit {
  for (request_id, mapped) in state.publish_requests.to_array() {
    if mapped == target {
      state.publish_requests.remove(request_id)
    }
  }
}

///|
fn publish_request_for_index(state : BridgeState, target : Int32) -> UInt64? {
  for (request_id, mapped) in state.publish_requests.to_array() {
    if mapped == target {
      return Some(request_id)
    }
  }
  None
}

///|
fn subscribe_requests_has_index(state : BridgeState, target : Int32) -> Bool {
  for (_, mapped) in state.subscribe_requests.to_array() {
    if mapped == target {
      return true
    }
  }
  false
}

///|
fn discover_publication(
  participant : @runtime.DdsParticipant,
  ros_name : String,
) -> Result[@rtps.SedpEndpointData, @errors.RosError] {
  let dds_name = match @ros.ros_topic_to_dds(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut first_publication : @rtps.SedpEndpointData? = None
  for publication in participant.ros_discovery_graph().publications() {
    if publication.topic_name() != dds_name {
      continue
    }
    match first_publication {
      None => first_publication = Some(publication)
      Some(first) if first.type_name() != publication.type_name() =>
        return Err(
          @errors.RosError::protocol(
            "topic has publishers with different message types: " + ros_name,
          ),
        )
      Some(_) => ()
    }
  }
  match first_publication {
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
fn first_matching_endpoint(
  endpoints : Array[@rtps.SedpEndpointData],
  dds_name : String,
  ros_name : String,
) -> Result[@rtps.SedpEndpointData?, @errors.RosError] {
  let mut first : @rtps.SedpEndpointData? = None
  for endpoint in endpoints {
    if endpoint.topic_name() != dds_name {
      continue
    }
    match first {
      None => first = Some(endpoint)
      Some(previous) if previous.type_name() != endpoint.type_name() =>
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
fn discover_topic_endpoint(
  participant : @runtime.DdsParticipant,
  ros_name : String,
) -> Result[@rtps.SedpEndpointData, @errors.RosError] {
  let dds_name = match @ros.ros_topic_to_dds(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let graph = participant.ros_discovery_graph()
  let publication = match
    first_matching_endpoint(graph.publications(), dds_name, ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match publication {
    Some(value) => Ok(value)
    None =>
      match first_matching_endpoint(graph.subscriptions(), dds_name, ros_name) {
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
fn bridge_setup(config : BridgeConfig) -> @protocol.Setup {
  let authority = if config.relay_host.contains(":") {
    "[\{config.relay_host}]:\{config.relay_port}"
  } else {
    "\{config.relay_host}:\{config.relay_port}"
  }
  {
    options: [
      {
        kind: @protocol.setup_option_path,
        value: Data(@utf8.encode(config.path)),
      },
      {
        kind: @protocol.setup_option_authority,
        value: Data(@utf8.encode(authority)),
      },
      {
        kind: @protocol.setup_option_moqt_implementation,
        value: Data(@protocol.implementation_name_bytes("ros2-mbt-bridge")),
      },
    ],
  }
}

///|
fn session_operation_error(
  context : String,
  error : @driver.SessionOperationError,
) -> @errors.RosError {
  @errors.RosError::protocol(context + ": " + error.message())
}

///|
fn is_subscription_not_accepted(error : @driver.SessionOperationError) -> Bool {
  match error {
    Session(inner) =>
      match inner {
        SubscriptionNotAccepted => true
        _ => false
      }
    _ => false
  }
}

///|
fn is_object_stream_not_ready(error : @driver.SessionOperationError) -> Bool {
  match error {
    Session(inner) =>
      match inner {
        ObjectStreamNotReady => true
        _ => false
      }
    _ => false
  }
}

///|
fn enqueue_payload(queue : Array[Bytes], payload : Bytes) -> Unit {
  if queue.length() >= BRIDGE_QUEUE_LIMIT {
    ignore(queue.remove(0))
  }
  queue.push(payload)
}

///|
fn insert_front_bounded(queue : Array[Bytes], payload : Bytes) -> Unit {
  queue.insert(0, payload)
  if queue.length() > BRIDGE_QUEUE_LIMIT {
    ignore(queue.remove(queue.length() - 1))
  }
}

///|
fn requeue_if_active(state : BridgeState, in_flight : InFlightObject) -> Unit {
  let publisher = state.ros_to_moq[in_flight.publisher_index]
  if !publisher.terminal {
    insert_front_bounded(publisher.queue, in_flight.payload)
  }
}

///|
fn abort_in_flight_for_publisher(
  state : BridgeState,
  publisher_index : Int32,
  requeue : Bool,
) -> Unit {
  let mut index = state.in_flight.length() - 1
  while index >= 0 {
    let in_flight = state.in_flight[index]
    if in_flight.publisher_index == publisher_index {
      ignore(in_flight.writer.abort(@protocol.stream_reset_cancelled))
      if requeue {
        requeue_if_active(state, in_flight)
      }
      ignore(state.in_flight.remove(index))
    }
    index -= 1
  }
}

///|
fn reset_publication(
  state : BridgeState,
  index : Int32,
  now : Int64,
  delay_ms : Int64,
  push_out : Bool,
) -> Unit {
  let publisher = state.ros_to_moq[index]
  if publisher.terminal {
    return
  }
  let already_idle = !publisher.publish_accepted &&
    publisher.request_stream is None &&
    publisher.republish_after_ms > 0L
  publisher.publish_accepted = false
  publisher.request_stream = None
  publisher.forwarding_enabled = true
  remove_publish_requests_for_index(state, index)
  abort_in_flight_for_publisher(state, index, true)
  if !already_idle || push_out {
    publisher.republish_after_ms = now + delay_ms
  }
}

///|
fn retire_ros_to_moq(
  state : BridgeState,
  index : Int32,
  operations : @driver.SessionOperations,
) -> Unit {
  let publisher = state.ros_to_moq[index]
  ignore(publisher.subscription.close())
  abort_in_flight_for_publisher(state, index, false)
  publisher.queue.clear()
  publisher.request_stream = None
  publisher.publish_accepted = false
  publisher.terminal = true
  publisher.retry_after_ms = 0L
  publisher.republish_after_ms = 0L
  match publish_request_for_index(state, index) {
    Some(request_id) =>
      match operations.cancel_request(RequestId(request_id)) {
        Ok(_) => ()
        Err(error) =>
          eprintln(
            "bridge: could not cancel a MoQ publish request for " +
            publisher.topic +
            ": " +
            error.message(),
          )
      }
    None => ()
  }
  remove_publish_requests_for_index(state, index)
  state.reported_conflicts.remove(publisher.topic)
  state.auto_topic_retry_after.remove(publisher.topic)
}

///|
fn put_ros_to_moq(
  state : BridgeState,
  slot : Int32,
  entry : RosToMoqState,
) -> Unit {
  if slot < state.ros_to_moq.length() {
    ignore(state.ros_to_moq[slot].subscription.close())
    state.ros_to_moq[slot] = entry
  } else {
    state.ros_to_moq.push(entry)
  }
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
fn qos_from_sedp(profile : @rtps.SedpQos) -> @rmw.Qos {
  let reliability : @rmw.Reliability = if profile.reliability() ==
    @rtps.RELIABILITY_RELIABLE {
    Reliable
  } else {
    BestEffort
  }
  let durability : @rmw.Durability = if profile.durability() ==
    @rtps.DURABILITY_TRANSIENT_LOCAL {
    TransientLocal
  } else {
    Volatile
  }
  let history : @rmw.History = if profile.history() == @rtps.HISTORY_KEEP_ALL {
    KeepAll
  } else {
    KeepLast
  }
  let depth = if profile.depth() > 0 { profile.depth() } else { 10 }
  @rmw.Qos::new(reliability, durability, history, depth)
}

///|
fn handle_stream_terminal(
  state : BridgeState,
  stream : @session.StreamId,
  reset : Bool,
  now : Int64,
) -> Unit {
  let mut is_request_stream = false
  for index in 0..<state.ros_to_moq.length() {
    let publisher = state.ros_to_moq[index]
    match publisher.request_stream {
      Some(value) if value == stream => {
        is_request_stream = true
        reset_publication(state, index, now, BRIDGE_RETRY_DELAY_MS, false)
      }
      _ => ()
    }
  }
  let mut matched_object = false
  let mut index = 0
  while index < state.in_flight.length() {
    let in_flight = state.in_flight[index]
    match in_flight.object_stream {
      Some(value) if value == stream => {
        matched_object = true
        if reset {
          ignore(in_flight.writer.abort(@protocol.stream_reset_cancelled))
          requeue_if_active(state, in_flight)
        }
        ignore(state.in_flight.remove(index))
        break
      }
      _ => ()
    }
    index += 1
  }
  if !is_request_stream && !matched_object {
    if state.pending_terminal_streams.to_array().length() >=
      BRIDGE_MAX_PENDING_TERMINAL_STREAMS {
      state.pending_terminal_streams.clear()
    }
    state.pending_terminal_streams.set(stream.to_int64(), true)
  }
}

///|
fn remove_in_flight_for_publisher(
  state : BridgeState,
  publisher_index : Int32,
) -> Unit {
  let mut index = 0
  while index < state.in_flight.length() {
    if state.in_flight[index].publisher_index == publisher_index {
      ignore(state.in_flight.remove(index))
      break
    }
    index += 1
  }
}

///|
fn send_in_flight_object(
  state : BridgeState,
  in_flight : InFlightObject,
  now : Int64,
) -> Result[Unit, @errors.RosError] {
  match in_flight.writer.send(in_flight.payload) {
    Ok(_) =>
      match in_flight.writer.finish() {
        Ok(_) => Ok(())
        Err(error) => {
          ignore(in_flight.writer.abort(@protocol.stream_reset_internal_error))
          requeue_if_active(state, in_flight)
          remove_in_flight_for_publisher(state, in_flight.publisher_index)
          Err(
            session_operation_error(
              "could not finish a MoQ Object stream", error,
            ),
          )
        }
      }
    Err(error) => {
      ignore(in_flight.writer.abort(@protocol.stream_reset_cancelled))
      if is_subscription_not_accepted(error) {
        requeue_if_active(state, in_flight)
        let publisher = state.ros_to_moq[in_flight.publisher_index]
        publisher.forwarding_enabled = false
        publisher.retry_after_ms = 0L
        remove_in_flight_for_publisher(state, in_flight.publisher_index)
        Ok(())
      } else if is_object_stream_not_ready(error) {
        requeue_if_active(state, in_flight)
        state.ros_to_moq[in_flight.publisher_index].retry_after_ms = now +
          BRIDGE_RETRY_DELAY_MS
        remove_in_flight_for_publisher(state, in_flight.publisher_index)
        Ok(())
      } else {
        requeue_if_active(state, in_flight)
        remove_in_flight_for_publisher(state, in_flight.publisher_index)
        Err(session_operation_error("could not send a MoQ Object", error))
      }
    }
  }
}

///|
fn cancel_publish_request(
  operations : @driver.SessionOperations,
  request_id : @session.RequestId,
) -> Unit {
  match operations.cancel_request(request_id) {
    Ok(_) => ()
    Err(error) =>
      eprintln(
        "bridge: could not cancel a MoQ publish request: " + error.message(),
      )
  }
}

///|
fn abort_unused_object_stream(
  operations : @driver.SessionOperations,
  stream : @session.StreamId,
) -> Unit {
  match
    operations.abort_object_stream(stream, @protocol.stream_reset_cancelled) {
    Ok(_) => ()
    Err(error) =>
      eprintln(
        "bridge: could not abort an unused MoQ Object stream: " +
        error.message(),
      )
  }
}

///|
fn handle_opened_stream(
  state : BridgeState,
  operations : @driver.SessionOperations,
  purpose : @session.StreamPurpose,
  stream : @session.StreamId,
  now : Int64,
) -> Result[Unit, @errors.RosError] {
  match purpose {
    Request(request_id) =>
      match state.publish_requests.get(request_id.to_uint64()) {
        Some(index) => {
          let publisher = state.ros_to_moq[index]
          if publisher.terminal {
            cancel_publish_request(operations, request_id)
          } else if state.pending_terminal_streams.get(stream.to_int64())
            is Some(_) {
            state.pending_terminal_streams.remove(stream.to_int64())
            reset_publication(state, index, now, BRIDGE_RETRY_DELAY_MS, false)
            cancel_publish_request(operations, request_id)
          } else if publisher.request_stream is None {
            publisher.request_stream = Some(stream)
          }
        }
        None => cancel_publish_request(operations, request_id)
      }
    Object(token) => {
      let mut matched = false
      let mut index = 0
      while index < state.in_flight.length() {
        let in_flight = state.in_flight[index]
        if in_flight.writer.token() == token {
          if in_flight.object_stream is None {
            matched = true
            if state.pending_terminal_streams.get(stream.to_int64()) is Some(_) {
              state.pending_terminal_streams.remove(stream.to_int64())
              ignore(in_flight.writer.abort(@protocol.stream_reset_cancelled))
              requeue_if_active(state, in_flight)
              remove_in_flight_for_publisher(state, in_flight.publisher_index)
            } else {
              in_flight.object_stream = Some(stream)
              match send_in_flight_object(state, in_flight, now) {
                Ok(_) => ()
                Err(message) => return Err(message)
              }
            }
          }
          break
        }
        index += 1
      }
      if !matched {
        abort_unused_object_stream(operations, stream)
      }
    }
    _ => ()
  }
  Ok(())
}

///|
fn publisher_has_in_flight(
  state : BridgeState,
  publisher_index : Int32,
) -> Bool {
  for in_flight in state.in_flight {
    if in_flight.publisher_index == publisher_index {
      return true
    }
  }
  false
}

///|
fn publisher_ready_for_object(
  state : BridgeState,
  index : Int32,
  now : Int64,
) -> Bool {
  let publisher = state.ros_to_moq[index]
  if publisher.terminal ||
    !publisher.publish_accepted ||
    !publisher.forwarding_enabled {
    return false
  }
  if now < publisher.retry_after_ms || publisher.queue.is_empty() {
    return false
  }
  if publisher.request_stream is None {
    return false
  }
  !publisher_has_in_flight(state, index)
}

///|
fn start_next_object(
  state : BridgeState,
  operations : @driver.SessionOperations,
  now : Int64,
) -> Result[Unit, @errors.RosError] {
  let count = state.ros_to_moq.length()
  if count == 0 {
    return Ok(())
  }
  while state.in_flight.length() < BRIDGE_MAX_IN_FLIGHT &&
        !operations.backpressured() &&
        !operations.failed() {
    let mut selected : Int32? = None
    for offset in 0..<count {
      let index = round_robin_index(state.next_publisher, count, offset)
      if publisher_ready_for_object(state, index, now) {
        selected = Some(index)
        break
      }
    }
    let index = match selected {
      Some(value) => value
      None => break
    }
    let publisher = state.ros_to_moq[index]
    let stream = match publisher.request_stream {
      Some(value) => value
      None => break
    }
    let payload = publisher.queue.remove(0)
    match operations.open_next_object_group(stream, end_of_group=true) {
      Ok(writer) => {
        state.in_flight.push({
          publisher_index: index,
          writer,
          payload,
          object_stream: None,
        })
        state.next_publisher = round_robin_index(index, count, 1)
      }
      Err(error) => {
        publisher.queue.insert(0, payload)
        if is_subscription_not_accepted(error) {
          publisher.forwarding_enabled = false
          publisher.retry_after_ms = 0L
        } else if is_object_stream_not_ready(error) {
          publisher.retry_after_ms = now + BRIDGE_RETRY_DELAY_MS
        } else {
          return Err(
            session_operation_error("could not open a MoQ Object stream", error),
          )
        }
      }
    }
  }
  Ok(())
}

///|
fn enqueue_moq_to_ros(
  state : BridgeState,
  request_id : UInt64,
  payload : Bytes,
) -> Unit {
  if payload.length() == 0 {
    return
  }
  match state.subscribe_requests.get(request_id) {
    Some(index) => {
      let entry = state.moq_to_ros[index]
      if entry.active {
        if entry.queue.length() >= BRIDGE_QUEUE_LIMIT {
          ignore(entry.queue.remove(0))
          if !entry.drop_reported {
            entry.drop_reported = true
            eprintln(
              "bridge: dropping the oldest queued MoQ-to-ROS payload for " +
              entry.track_name,
            )
          }
        }
        entry.queue.push(payload)
      }
    }
    None => ()
  }
}

///|
fn drain_moq_to_ros(state : BridgeState, now : Int64) -> Unit {
  for index in 0..<state.moq_to_ros.length() {
    let entry = state.moq_to_ros[index]
    if !entry.active || entry.queue.is_empty() || now < entry.retry_after_ms {
      continue
    }
    let mut sent = 0
    while sent < BRIDGE_MAX_SAMPLES_PER_PUBLISHER && !entry.queue.is_empty() {
      let payload = entry.queue[0]
      match entry.publisher.publish(payload.exact_view()) {
        Ok(_) => {
          ignore(entry.queue.remove(0))
          entry.failure_reported = false
          sent += 1
        }
        Err(error) => {
          if !entry.failure_reported {
            entry.failure_reported = true
            eprintln(
              "bridge: could not publish a MoQ Object to ROS: " +
              error.to_string(),
            )
          }
          entry.retry_after_ms = now + BRIDGE_RETRY_DELAY_MS
          break
        }
      }
    }
    if entry.queue.is_empty() {
      entry.drop_reported = false
    }
  }
}

///|
fn reject_publication_with(
  operations : @driver.SessionOperations,
  request : @session.InboundRequest,
  error : @protocol.RequestErrorMessage,
) -> Unit {
  match operations.reject_publication(request, error) {
    Ok(_) => ()
    Err(error) =>
      eprintln(
        "bridge: could not reject a MoQ publication request: " + error.message(),
      )
  }
}

///|
fn reject_publication_request(
  operations : @driver.SessionOperations,
  request : @session.InboundRequest,
) -> Unit {
  reject_publication_with(
    operations,
    request,
    @protocol.RequestErrorMessage::does_not_exist(),
  )
}

///|
fn discover_new_topics(
  participant : @runtime.DdsParticipant,
  state : BridgeState,
  operations : @driver.SessionOperations,
  config : BridgeConfig,
  now : Int64,
) -> Unit {
  let graph = participant.ros_discovery_graph()
  let publications = graph.publications()
  let types : Map[String, String] = Map([])
  let conflicted : Map[String, Bool] = Map([])
  let published : Map[String, Bool] = Map([])
  for publication in publications {
    let ros_name = match @ros.dds_topic_to_ros_name(publication.topic_name()) {
      Ok(name) => name.normalize().value()
      Err(_) => continue
    }
    published.set(ros_name, true)
    match types.get(ros_name) {
      None => types.set(ros_name, publication.type_name())
      Some(existing) =>
        if existing != publication.type_name() {
          conflicted.set(ros_name, true)
        }
    }
  }
  for index in 0..<state.ros_to_moq.length() {
    let publisher = state.ros_to_moq[index]
    if publisher.dynamic &&
      !publisher.terminal &&
      published.get(publisher.topic) is None {
      retire_ros_to_moq(state, index, operations)
    }
  }
  for (topic, _) in state.reported_conflicts.to_array() {
    if published.get(topic) is None {
      state.reported_conflicts.remove(topic)
    }
  }
  for (topic, _) in state.auto_topic_retry_after.to_array() {
    if published.get(topic) is None {
      state.auto_topic_retry_after.remove(topic)
    }
  }
  for publication in publications {
    if operations.backpressured() || operations.failed() {
      break
    }
    let ros_name = match @ros.dds_topic_to_ros_name(publication.topic_name()) {
      Ok(name) => name.normalize().value()
      Err(_) => continue
    }
    if conflicted.get(ros_name) is Some(_) {
      if state.reported_conflicts.get(ros_name) is None {
        state.reported_conflicts.set(ros_name, true)
        eprintln(
          "bridge: skipping ROS topic with conflicting message types: " +
          ros_name,
        )
      }
      continue
    }
    if has_ros_topic(state, ros_name) {
      continue
    }
    match state.auto_topic_retry_after.get(ros_name) {
      Some(retry_after) => if now < retry_after { continue }
      None => ()
    }
    let track = match track_name_for_topic(config.namespace_field, ros_name) {
      Ok(value) => value
      Err(error) => {
        state.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
        eprintln(
          "bridge: skipping ROS topic " + ros_name + ": " + error.to_string(),
        )
        continue
      }
    }
    let track_name = @utf8.decode_lossy(track.name)
    if find_moq_to_ros_index(state, track_name) is Some(_) {
      continue
    }
    let ros_topic = match
      @ros.RosTopic::from_dds(
        ros_name,
        publication.topic_name(),
        publication.type_name(),
      ) {
      Ok(value) => value
      Err(error) => {
        state.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
        eprintln(
          "bridge: skipping ROS topic " + ros_name + ": " + error.to_string(),
        )
        continue
      }
    }
    let qos = match publication.qos() {
      Ok(profile) => qos_from_sedp(profile)
      Err(error) => {
        state.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
        eprintln(
          "bridge: skipping ROS topic " + ros_name + ": " + error.to_string(),
        )
        continue
      }
    }
    let type_hash = match publication.type_hash() {
      Ok(Some(value)) => value
      Ok(None) => ""
      Err(error) => {
        state.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
        eprintln(
          "bridge: skipping ROS topic " + ros_name + ": " + error.to_string(),
        )
        continue
      }
    }
    let options = @rmw.SubscriptionOptions::new(
      ros_topic.ros_name(),
      ros_topic.type_identity().to_type_path(),
      type_hash,
      qos,
    )
    let slot = match find_inactive_ros_to_moq_index(state) {
      Some(index) => index
      None =>
        if state.ros_to_moq.length() >= BRIDGE_MAX_ROS_TO_MOQ {
          if !state.ros_to_moq_capacity_reported {
            state.ros_to_moq_capacity_reported = true
            eprintln(
              "bridge: skipping ROS topic " +
              ros_name +
              ": too many ROS-to-MoQ subscriptions",
            )
          }
          continue
        } else {
          state.ros_to_moq.length()
        }
    }
    let subscription = match participant.create_subscription(options) {
      Ok(value) => value
      Err(error) => {
        state.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
        eprintln(
          "bridge: skipping ROS topic " + ros_name + ": " + error.to_string(),
        )
        continue
      }
    }
    put_ros_to_moq(state, slot, {
      topic: ros_name,
      track,
      subscription,
      dynamic: true,
      queue: [],
      request_stream: None,
      publish_accepted: false,
      forwarding_enabled: true,
      terminal: false,
      retry_after_ms: 0L,
      republish_after_ms: 0L,
    })
    state.auto_topic_retry_after.remove(ros_name)
  }
}

///|
fn handle_publication_requested(
  participant : @runtime.DdsParticipant,
  state : BridgeState,
  operations : @driver.SessionOperations,
  config : BridgeConfig,
  request : @session.InboundRequest,
  track : @protocol.TrackName,
) -> Result[Unit, @errors.RosError] {
  if !track_matches_namespace(track, config.namespace_field) {
    reject_publication_request(operations, request)
    return Ok(())
  }
  let track_name = @utf8.decode_lossy(track.name)
  match find_moq_to_ros_index(state, track_name) {
    Some(index) => {
      match operations.accept_publication(request) {
        Ok(_) =>
          state.subscribe_requests[request.request_id().to_uint64()] = index
        Err(error) =>
          eprintln(
            "bridge: could not accept a reused MoQ publication for " +
            track_name +
            ": " +
            error.message(),
          )
      }
      return Ok(())
    }
    None => ()
  }
  let ros_name = match ros_topic_for_track(track_name) {
    Ok(value) => value
    Err(error) => {
      eprintln(
        "bridge: skipping MoQ track " + track_name + ": " + error.to_string(),
      )
      reject_publication_request(operations, request)
      return Ok(())
    }
  }
  if has_ros_topic(state, ros_name) {
    eprintln(
      "bridge: skipping MoQ track " +
      track_name +
      ": ROS topic is already bridged ROS-to-MoQ",
    )
    reject_publication_request(operations, request)
    return Ok(())
  }
  let endpoint = match discover_topic_endpoint(participant, ros_name) {
    Ok(value) => value
    Err(error) => {
      eprintln(
        "bridge: skipping MoQ track " + track_name + ": " + error.to_string(),
      )
      reject_publication_request(operations, request)
      return Ok(())
    }
  }
  let ros_topic = match
    @ros.RosTopic::from_dds(
      ros_name,
      endpoint.topic_name(),
      endpoint.type_name(),
    ) {
    Ok(value) => value
    Err(error) => {
      eprintln(
        "bridge: skipping MoQ track " + track_name + ": " + error.to_string(),
      )
      reject_publication_request(operations, request)
      return Ok(())
    }
  }
  let type_hash = match endpoint.type_hash() {
    Ok(Some(value)) => value
    Ok(None) => ""
    Err(error) => {
      eprintln(
        "bridge: skipping MoQ track " + track_name + ": " + error.to_string(),
      )
      reject_publication_request(operations, request)
      return Ok(())
    }
  }
  let qos = match endpoint.qos() {
    Ok(profile) => qos_from_sedp(profile)
    Err(error) => {
      eprintln(
        "bridge: skipping MoQ track " + track_name + ": " + error.to_string(),
      )
      reject_publication_request(operations, request)
      return Ok(())
    }
  }
  let slot = match find_inactive_moq_to_ros_index(state) {
    Some(index) => Some(index)
    None =>
      if state.moq_to_ros.length() >= BRIDGE_MAX_MOQ_TO_ROS {
        eprintln(
          "bridge: skipping MoQ track " +
          track_name +
          ": too many MoQ-to-ROS publishers",
        )
        reject_publication_with(
          operations,
          request,
          @protocol.RequestErrorMessage::excessive_load(),
        )
        return Ok(())
      } else {
        Some(state.moq_to_ros.length())
      }
  }
  let options = @rmw.PublisherOptions::new(
    ros_topic.ros_name(),
    ros_topic.type_identity().to_type_path(),
    type_hash,
    qos,
  )
  let publisher = match participant.create_publisher(options) {
    Ok(value) => value
    Err(error) => {
      eprintln(
        "bridge: skipping MoQ track " + track_name + ": " + error.to_string(),
      )
      reject_publication_request(operations, request)
      return Ok(())
    }
  }
  match operations.accept_publication(request) {
    Ok(_) => ()
    Err(error) => {
      ignore(publisher.close())
      eprintln(
        "bridge: could not accept a MoQ publication for " +
        track_name +
        ": " +
        error.message(),
      )
      return Ok(())
    }
  }
  let index = match slot {
    Some(value) => value
    None => return Ok(())
  }
  let entry = MoqToRosState::{
    track_name,
    track,
    publisher,
    active: true,
    dynamic: true,
    queue: [],
    retry_after_ms: 0L,
    subscribe_after_ms: 0L,
    failure_reported: false,
    drop_reported: false,
  }
  if index < state.moq_to_ros.length() {
    ignore(state.moq_to_ros[index].publisher.close())
    state.moq_to_ros[index] = entry
  } else {
    state.moq_to_ros.push(entry)
  }
  state.subscribe_requests[request.request_id().to_uint64()] = index
  Ok(())
}

///|
fn handle_bridge_notice(
  participant : @runtime.DdsParticipant,
  state : BridgeState,
  operations : @driver.SessionOperations,
  config : BridgeConfig,
  notice : @session.SessionNotice,
  now : Int64,
) -> Result[Unit, @errors.RosError] {
  match notice {
    Publish(LocalPublishAcceptedNotice(request_id, _, _)) =>
      match state.publish_requests.get(request_id.to_uint64()) {
        Some(index) =>
          if !state.ros_to_moq[index].terminal {
            state.ros_to_moq[index].publish_accepted = true
            state.ros_to_moq[index].republish_after_ms = 0L
          }
        None => ()
      }
    Publish(LocalPublishRejectedNotice(request_id, error)) =>
      match state.publish_requests.get(request_id.to_uint64()) {
        Some(index) => {
          eprintln(
            "bridge: MoQ publish rejected for " +
            state.ros_to_moq[index].topic +
            ": \{error.to_repr()}",
          )
          reset_publication(state, index, now, BRIDGE_TOPIC_RETRY_MS, true)
        }
        None =>
          eprintln(
            "bridge: MoQ publish request was rejected: \{error.to_repr()}",
          )
      }
    Subscribe(LocalSubscribeEstablishedNotice(_, _)) => ()
    Subscribe(LocalSubscribeRejectedNotice(request_id, error)) => {
      let request_id = request_id.to_uint64()
      eprintln("bridge: MoQ subscribe request was rejected: \{error.to_repr()}")
      match state.subscribe_requests.get(request_id) {
        Some(index) => {
          state.subscribe_requests.remove(request_id)
          let entry = state.moq_to_ros[index]
          if !entry.dynamic && entry.active {
            entry.subscribe_after_ms = now + BRIDGE_TOPIC_RETRY_MS
          }
        }
        None => ()
      }
    }
    Subscribe(LocalSubscriptionEndedNotice(request_id, _, _)) => {
      let request_id = request_id.to_uint64()
      match state.subscribe_requests.get(request_id) {
        Some(index) => {
          state.subscribe_requests.remove(request_id)
          let entry = state.moq_to_ros[index]
          if entry.active && !entry.dynamic {
            entry.subscribe_after_ms = now + BRIDGE_TOPIC_RETRY_MS
          }
        }
        None => state.subscribe_requests.remove(request_id)
      }
    }
    SubscribeTracks(LocalSubscribeTracksEstablishedNotice(_)) => {
      state.subscribe_tracks_active = true
      state.subscribe_tracks_retry_after_ms = 0L
    }
    SubscribeTracks(LocalSubscribeTracksRejectedNotice(_, error)) => {
      eprintln(
        "bridge: MoQ subscribe-tracks request was rejected: \{error.to_repr()}",
      )
      state.subscribe_tracks_active = false
      state.subscribe_tracks_retry_after_ms = now + BRIDGE_TOPIC_RETRY_MS
    }
    Publish(PeerPublicationRequestedNotice(request, track, _, _)) =>
      match
        handle_publication_requested(
          participant, state, operations, config, request, track,
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    Publish(PeerPublicationEndedNotice(request)) => {
      let request_id = request.request_id().to_uint64()
      match state.subscribe_requests.get(request_id) {
        Some(index) => {
          state.subscribe_requests.remove(request_id)
          let entry = state.moq_to_ros[index]
          if entry.dynamic && !subscribe_requests_has_index(state, index) {
            ignore(entry.publisher.close())
            entry.active = false
            entry.queue.clear()
            entry.retry_after_ms = 0L
            entry.subscribe_after_ms = 0L
            entry.failure_reported = false
            entry.drop_reported = false
          }
        }
        None => state.subscribe_requests.remove(request_id)
      }
    }
    Subscribe(
      PeerSubscriptionUpdateRequestedNotice(update, _, effective_parameters),
    ) => {
      let response = @protocol.RequestOkMessage::{
        parameters: [],
        properties: b"",
      }
      match operations.accept_subscription_update(update, response) {
        Ok(_) =>
          match state.publish_requests.get(update.request_id().to_uint64()) {
            Some(index) =>
              state.ros_to_moq[index].forwarding_enabled = @protocol.forward_requested(
                effective_parameters,
              )
            None => ()
          }
        Err(error) =>
          eprintln(
            "bridge: could not accept a MoQ subscription update: " +
            error.message(),
          )
      }
    }
    Publish(PublishStateNotifyReceivedNotice(request_id, message)) =>
      match state.publish_requests.get(request_id.to_uint64()) {
        Some(index) =>
          match forwarding_parameter(message.parameters) {
            Some(enabled) =>
              state.ros_to_moq[index].forwarding_enabled = enabled
            None => ()
          }
        None => ()
      }
    Object(ObjectReceivedNotice(request_id, _, _, _, frames)) =>
      for frame in frames {
        if object_status_is_normal(frame.status) {
          enqueue_moq_to_ros(state, request_id.to_uint64(), frame.payload)
        }
      }
    Datagram(ObjectDatagramReceivedNotice(request_id, _, datagram)) =>
      if object_status_is_normal(datagram.status) {
        enqueue_moq_to_ros(state, request_id.to_uint64(), datagram.payload)
      }
    Stream(ObjectStreamSendFinishedNotice(stream)) =>
      handle_stream_terminal(state, stream, false, now)
    Stream(StreamSendFinishedNotice(stream, completion)) =>
      handle_stream_terminal(state, stream, completion is Reset, now)
    Stream(StreamDroppedNotice(stream, _)) =>
      handle_stream_terminal(state, stream, true, now)
    Publish(PublishDoneNotice(request_id, _)) =>
      match state.publish_requests.get(request_id.to_uint64()) {
        Some(index) =>
          reset_publication(state, index, now, BRIDGE_RETRY_DELAY_MS, false)
        None => ()
      }
    Lifecycle(SessionEndedNotice(end)) =>
      return Err(@errors.RosError::io("MoQ session ended: \{end.to_repr()}"))
    _ => ()
  }
  Ok(())
}

///|
fn drain_ros_subscriptions(
  state : BridgeState,
) -> Result[Unit, @errors.RosError] {
  for index in 0..<state.ros_to_moq.length() {
    let publisher = state.ros_to_moq[index]
    if publisher.terminal {
      continue
    }
    let mut drained = 0
    while drained < BRIDGE_MAX_SAMPLES_PER_PUBLISHER {
      let payload = match publisher.subscription.try_take() {
        Ok(Some(value)) => value
        Ok(None) => break
        Err(message) => return Err(message)
      }
      drained += 1
      enqueue_payload(publisher.queue, payload)
    }
  }
  Ok(())
}

///|
fn close_bridge_state(state : BridgeState) -> Unit {
  for in_flight in state.in_flight {
    ignore(in_flight.writer.abort(@protocol.stream_reset_cancelled))
  }
  for publisher in state.ros_to_moq {
    if !publisher.terminal {
      ignore(publisher.subscription.close())
    }
  }
  for entry in state.moq_to_ros {
    if entry.active {
      ignore(entry.publisher.close())
    }
  }
}

///|
fn ensure_publications(
  state : BridgeState,
  operations : @driver.SessionOperations,
  now : Int64,
) -> Unit {
  for index in 0..<state.ros_to_moq.length() {
    let publisher = state.ros_to_moq[index]
    if publisher.terminal ||
      publisher.publish_accepted ||
      publisher.request_stream is Some(_) ||
      publish_requests_has_index(state, index) ||
      now < publisher.republish_after_ms {
      continue
    }
    if operations.backpressured() || operations.failed() {
      break
    }
    let track_alias = match operations.allocate_track_alias() {
      Ok(value) => value
      Err(error) => {
        eprintln(
          "bridge: could not allocate a track alias for " +
          publisher.topic +
          ": " +
          error.message(),
        )
        publisher.republish_after_ms = now + BRIDGE_TOPIC_RETRY_MS
        continue
      }
    }
    match operations.publish_track(publisher.track, track_alias) {
      Ok(request_id) => {
        state.publish_requests[request_id.to_uint64()] = index
        publisher.republish_after_ms = 0L
      }
      Err(error) => {
        eprintln(
          "bridge: could not publish a MoQ track for " +
          publisher.topic +
          ": " +
          error.message(),
        )
        publisher.republish_after_ms = now + BRIDGE_TOPIC_RETRY_MS
      }
    }
  }
}

///|
fn ensure_subscriptions(
  state : BridgeState,
  operations : @driver.SessionOperations,
  now : Int64,
) -> Unit {
  for index in 0..<state.moq_to_ros.length() {
    let entry = state.moq_to_ros[index]
    if !entry.active ||
      entry.dynamic ||
      subscribe_requests_has_index(state, index) ||
      now < entry.subscribe_after_ms {
      continue
    }
    if operations.backpressured() || operations.failed() {
      break
    }
    match
      operations.subscribe_track(entry.track, parameters=[
        @protocol.rendezvous_timeout_parameter(BRIDGE_RENDEZVOUS_TIMEOUT_MS),
      ]) {
      Ok(request_id) => {
        state.subscribe_requests[request_id.to_uint64()] = index
        entry.subscribe_after_ms = 0L
      }
      Err(error) => {
        eprintln(
          "bridge: could not subscribe to a MoQ track for " +
          entry.track_name +
          ": " +
          error.message(),
        )
        entry.subscribe_after_ms = now + BRIDGE_TOPIC_RETRY_MS
      }
    }
  }
}

///|
fn ensure_subscribe_tracks(
  state : BridgeState,
  operations : @driver.SessionOperations,
  config : BridgeConfig,
  now : Int64,
) -> Unit {
  if !config.all_tracks || state.subscribe_tracks_active {
    return
  }
  if now < state.subscribe_tracks_retry_after_ms {
    return
  }
  if operations.backpressured() || operations.failed() {
    return
  }
  match
    operations.subscribe_tracks(
      track_namespace_for_field(config.namespace_field),
    ) {
    Ok(_) => {
      state.subscribe_tracks_active = true
      state.subscribe_tracks_retry_after_ms = 0L
    }
    Err(error) => {
      eprintln(
        "bridge: could not subscribe to MoQ tracks under the namespace: " +
        error.message(),
      )
      state.subscribe_tracks_retry_after_ms = now + BRIDGE_TOPIC_RETRY_MS
    }
  }
}

///|
fn reconnect_delay_ms(attempt : Int32, min_ms : Int64, max_ms : Int64) -> Int64 {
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
fn bridge_drain_complete(state : BridgeState) -> Bool {
  for publisher in state.ros_to_moq {
    if !publisher.terminal && !publisher.queue.is_empty() {
      return false
    }
  }
  for entry in state.moq_to_ros {
    if entry.active && !entry.queue.is_empty() {
      return false
    }
  }
  state.in_flight.is_empty()
}

///|
async fn drain_bridge_on_shutdown(
  participant : @runtime.DdsParticipant,
  state : BridgeState,
  operations : @driver.SessionOperations,
  client : @native_transport.NativeClient[@native_transport.Connection],
  config : BridgeConfig,
) -> Unit {
  let deadline = @async.now() + BRIDGE_SHUTDOWN_DRAIN_MS
  while @async.now() < deadline {
    client.tick()
    let now = @async.now()
    let mut notice_count = 0
    while notice_count < BRIDGE_MAX_NOTICES_PER_ITERATION {
      match client.next_notice(timeout_ms=0) {
        Ok(Value(notice)) => {
          notice_count += 1
          ignore(
            handle_bridge_notice(
              participant, state, operations, config, notice, now,
            ),
          )
        }
        _ => break
      }
    }
    for (purpose, stream) in client.take_opened_streams() {
      ignore(handle_opened_stream(state, operations, purpose, stream, now))
    }
    ignore(drain_ros_subscriptions(state))
    drain_moq_to_ros(state, now)
    ignore(start_next_object(state, operations, now))
    if bridge_drain_complete(state) {
      break
    }
    @async.sleep(1)
  }
}

///|
async fn run_bridge_session(
  participant : @runtime.DdsParticipant,
  config : BridgeConfig,
) -> Result[Unit, @errors.RosError] {
  @async.sleep(config.discovery_ms.to_int())
  let state = BridgeState::{
    ros_to_moq: [],
    moq_to_ros: [],
    publish_requests: {},
    subscribe_requests: {},
    in_flight: [],
    pending_terminal_streams: {},
    next_publisher: 0,
    reported_conflicts: {},
    auto_topic_retry_after: {},
    subscribe_tracks_active: false,
    subscribe_tracks_retry_after_ms: 0L,
    ros_to_moq_capacity_reported: false,
  }
  defer close_bridge_state(state)
  for index in 0..<config.ros_topics.length() {
    let ros_name = config.ros_topics[index]
    let track = match track_name_for_topic(config.namespace_field, ros_name) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let publication = match discover_publication(participant, ros_name) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let ros_topic = match
      @ros.RosTopic::from_dds(
        ros_name,
        publication.topic_name(),
        publication.type_name(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let qos = match publication.qos() {
      Ok(profile) => qos_from_sedp(profile)
      Err(message) => return Err(message)
    }
    let advertised_type_hash = match publication.type_hash() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let type_hash = match advertised_type_hash {
      Some(value) => value
      None => ""
    }
    let options = @rmw.SubscriptionOptions::new(
      ros_topic.ros_name(),
      ros_topic.type_identity().to_type_path(),
      type_hash,
      qos,
    )
    let subscription = match participant.create_subscription(options) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let slot = match find_inactive_ros_to_moq_index(state) {
      Some(value) => value
      None => state.ros_to_moq.length()
    }
    put_ros_to_moq(state, slot, {
      topic: ros_name,
      track,
      subscription,
      dynamic: false,
      queue: [],
      request_stream: None,
      publish_accepted: false,
      forwarding_enabled: true,
      terminal: false,
      retry_after_ms: 0L,
      republish_after_ms: 0L,
    })
  }
  for index in 0..<config.moq_tracks.length() {
    let track_name = config.moq_tracks[index]
    let ros_name = match ros_topic_for_track(track_name) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let endpoint = match discover_topic_endpoint(participant, ros_name) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let ros_topic = match
      @ros.RosTopic::from_dds(
        ros_name,
        endpoint.topic_name(),
        endpoint.type_name(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let type_hash = match endpoint.type_hash() {
      Ok(Some(value)) => value
      Ok(None) => ""
      Err(message) => return Err(message)
    }
    let qos = match endpoint.qos() {
      Ok(profile) => qos_from_sedp(profile)
      Err(message) => return Err(message)
    }
    let options = @rmw.PublisherOptions::new(
      ros_topic.ros_name(),
      ros_topic.type_identity().to_type_path(),
      type_hash,
      qos,
    )
    let publisher = match participant.create_publisher(options) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    state.moq_to_ros.push({
      track_name,
      track: @protocol.TrackName::from_utf8_field(
        config.namespace_field,
        track_name,
      ),
      publisher,
      active: true,
      dynamic: false,
      queue: [],
      retry_after_ms: 0L,
      subscribe_after_ms: 0L,
      failure_reported: false,
      drop_reported: false,
    })
  }
  let setup = bridge_setup(config)
  let client = match
    @native_transport.NativeClient::connect(
      config.relay_host,
      config.relay_port,
      setup,
      trust=config.trust,
    ) {
    Ok(value) => value
    Err(error) =>
      return Err(
        @errors.RosError::io(
          "could not connect to the MoQ relay: " + error.message(),
        ),
      )
  }
  defer client.close()
  let operations = client.operations()
  if config.all_topics {
    discover_new_topics(participant, state, operations, config, @async.now())
  }
  let mut next_topic_scan_ms = @async.now() + BRIDGE_TOPIC_SCAN_INTERVAL_MS
  while true {
    client.tick()
    let mut notice_count = 0
    while notice_count < BRIDGE_MAX_NOTICES_PER_ITERATION {
      match client.next_notice(timeout_ms=0) {
        Ok(Value(notice)) => {
          notice_count += 1
          match
            handle_bridge_notice(
              participant,
              state,
              operations,
              config,
              notice,
              @async.now(),
            ) {
            Ok(_) => ()
            Err(message) => return Err(message)
          }
        }
        Ok(Timeout) => break
        Ok(Ended) => return Err(@errors.RosError::io("the MoQ session ended"))
        Ok(@native_transport.NativeClientWait::..) => break
        Err(error) =>
          return Err(
            @errors.RosError::io("the MoQ client failed: " + error.message()),
          )
      }
    }
    for (purpose, stream) in client.take_opened_streams() {
      match
        handle_opened_stream(state, operations, purpose, stream, @async.now()) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
    match drain_ros_subscriptions(state) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    let now = @async.now()
    drain_moq_to_ros(state, now)
    ensure_publications(state, operations, now)
    ensure_subscriptions(state, operations, now)
    ensure_subscribe_tracks(state, operations, config, now)
    match start_next_object(state, operations, now) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    if config.all_topics && now >= next_topic_scan_ms {
      discover_new_topics(participant, state, operations, config, now)
      next_topic_scan_ms = now + BRIDGE_TOPIC_SCAN_INTERVAL_MS
    }
    match @async.handle_cancellation(async fn() { @async.sleep(1) }) {
      Some(_) => ()
      None => {
        @async.protect_from_cancel(async fn() {
          drain_bridge_on_shutdown(
            participant, state, operations, client, config,
          )
        })
        return Ok(())
      }
    }
  }
  Ok(())
}

///|
/// Run the ROS 2 <-> MoQ bridge until its async task is cancelled, or until a
/// session error ends the bridge when `reconnect` is false. ROS-to-MoQ samples
/// are published as one Object per group; MoQ-to-ROS Objects and datagrams are
/// forwarded as raw CDR payloads. Cancellation drains queued payloads for a
/// bounded time and returns `Ok(())`.
pub async fn BridgeConfig::run(
  self : BridgeConfig,
) -> Result[Unit, @errors.RosError] {
  run_bridge(self)
}

///|
/// Run the ROS 2 <-> MoQ bridge. With `reconnect` enabled (the default), a
/// failed MoQ session is retried with exponential backoff while the DDS
/// participant stays alive; with `reconnect` disabled, the session error is
/// returned. Cancellation drains queued payloads for a bounded time and returns
/// `Ok(())`. See `BridgeConfig::run` for the embedding contract.
pub async fn run_bridge(
  config : BridgeConfig,
) -> Result[Unit, @errors.RosError] {
  if config.ros_topics.is_empty() &&
    config.moq_tracks.is_empty() &&
    !config.all_topics &&
    !config.all_tracks {
    return Err(
      @errors.RosError::invalid_argument(
        "the bridge requires at least one ROS topic, MoQ track, or enabled automatic discovery",
      ),
    )
  }
  if config.discovery_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument("the discovery time must be positive"),
    )
  }
  if config.relay_host.length() == 0 ||
    config.relay_port <= 0 ||
    config.relay_port > 65535 {
    return Err(
      @errors.RosError::invalid_argument(
        "the relay endpoint must be a non-empty host and a port between 1 and 65535",
      ),
    )
  }
  let ros_topics = match
    validate_bridge_mappings(
      config.namespace_field,
      config.ros_topics,
      config.moq_tracks,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let env = match @env_config.load() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let multicast_interface = match env.multicast_interface {
    Some(ip) => ip
    None => env.ip
  }
  let participant = match
    @runtime.DdsParticipant::new_ddsi(
      BRIDGE_NODE_NAMESPACE,
      BRIDGE_NODE_NAME,
      domain_id=env.domain_id,
      ip=env.ip,
      multicast_interface~,
      lease_seconds=60,
      first_sequence_number=1L,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let normalized_config = BridgeConfig::{
    relay_host: config.relay_host,
    relay_port: config.relay_port,
    path: config.path,
    namespace_field: config.namespace_field,
    ros_topics,
    moq_tracks: config.moq_tracks,
    all_topics: config.all_topics,
    all_tracks: config.all_tracks,
    discovery_ms: config.discovery_ms,
    trust: config.trust,
    reconnect: config.reconnect,
  }
  let mut result : Result[Unit, @errors.RosError] = Err(
    @errors.RosError::invalid_state("the bridge session did not run"),
  )
  @async.with_task_group() <| group => {
    participant.spawn_driver(group)
    let mut attempt = 0
    let mut session_result : Result[Unit, @errors.RosError] = Ok(())
    while true {
      let started = @async.now()
      let outcome = match
        @async.handle_cancellation(async fn() {
          run_bridge_session(participant, normalized_config)
        }) {
        Some(value) => value
        None => Ok(())
      }
      match outcome {
        Ok(_) => {
          session_result = Ok(())
          break
        }
        Err(error) => {
          if !normalized_config.reconnect {
            session_result = Err(error)
            break
          }
          eprintln(
            "bridge: MoQ session failed: " +
            error.to_string() +
            "; reconnecting",
          )
          if @async.now() - started >= BRIDGE_RECONNECT_MAX_MS {
            attempt = 0
          }
          let delay = reconnect_delay_ms(
            attempt,
            BRIDGE_RECONNECT_MIN_MS,
            BRIDGE_RECONNECT_MAX_MS,
          )
          attempt += 1
          match
            @async.handle_cancellation(async fn() {
              @async.sleep(delay.to_int())
            }) {
            Some(_) => ()
            None => {
              session_result = Ok(())
              break
            }
          }
        }
      }
    }
    result = session_result
    @async.protect_from_cancel(async fn() {
      match participant.close() {
        Ok(_) => ()
        Err(message) =>
          match result {
            Ok(_) => result = Err(message)
            Err(_) => ()
          }
      }
    })
  }
  result
}
