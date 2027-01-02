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
}

///|
priv struct MoqToRosState {
  track_name : String
  track : @protocol.TrackName
  publisher : @runtime.PublisherHandle
  mut active : Bool
  dynamic : Bool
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
  mut in_flight : InFlightObject?
  pending_terminal_streams : Map[Int64, Bool]
  mut next_publisher : Int32
  reported_conflicts : Map[String, Bool]
  auto_topic_retry_after : Map[String, Int64]
}

///|
priv struct BridgeResources {
  subscriptions : Array[@runtime.SubscriptionHandle]
  publishers : Array[@runtime.PublisherHandle]
  mut client : @native_transport.NativeClient[@native_transport.Connection]?
}

///|
fn BridgeResources::close(self : BridgeResources) -> Unit {
  for subscription in self.subscriptions {
    ignore(subscription.close())
  }
  for publisher in self.publishers {
    ignore(publisher.close())
  }
  match self.client {
    Some(client) => client.close()
    None => ()
  }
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
    if publisher.topic == topic {
      return true
    }
  }
  false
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
fn requeue_if_active(state : BridgeState, in_flight : InFlightObject) -> Unit {
  let publisher = state.ros_to_moq[in_flight.publisher_index]
  if !publisher.terminal {
    publisher.queue.insert(0, in_flight.payload)
  }
}

///|
fn clear_in_flight(state : BridgeState) -> Unit {
  state.in_flight = None
  state.pending_terminal_streams.clear()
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
fn mark_publisher_terminal(state : BridgeState, index : Int32) -> Unit {
  let publisher = state.ros_to_moq[index]
  publisher.terminal = true
  publisher.publish_accepted = false
  publisher.request_stream = None
  publisher.queue.clear()
  match state.in_flight {
    Some(in_flight) =>
      if in_flight.publisher_index == index {
        ignore(in_flight.writer.abort(@protocol.stream_reset_cancelled))
        clear_in_flight(state)
      }
    None => ()
  }
}

///|
fn handle_stream_terminal(
  state : BridgeState,
  stream : @session.StreamId,
  reset : Bool,
) -> Unit {
  let mut is_request_stream = false
  if reset {
    for index in 0..<state.ros_to_moq.length() {
      let publisher = state.ros_to_moq[index]
      match publisher.request_stream {
        Some(value) if value == stream => {
          is_request_stream = true
          mark_publisher_terminal(state, index)
        }
        _ => ()
      }
    }
  }
  match state.in_flight {
    Some(in_flight) =>
      match in_flight.object_stream {
        Some(value) if value == stream => {
          if reset {
            ignore(in_flight.writer.abort(@protocol.stream_reset_cancelled))
            requeue_if_active(state, in_flight)
          }
          clear_in_flight(state)
        }
        None =>
          if !is_request_stream {
            state.pending_terminal_streams.set(stream.to_int64(), true)
          }
        _ => ()
      }
    None => ()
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
          clear_in_flight(state)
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
        clear_in_flight(state)
        Ok(())
      } else if is_object_stream_not_ready(error) {
        requeue_if_active(state, in_flight)
        state.ros_to_moq[in_flight.publisher_index].retry_after_ms = now +
          BRIDGE_RETRY_DELAY_MS
        clear_in_flight(state)
        Ok(())
      } else {
        requeue_if_active(state, in_flight)
        clear_in_flight(state)
        Err(session_operation_error("could not send a MoQ Object", error))
      }
    }
  }
}

///|
fn handle_opened_stream(
  state : BridgeState,
  purpose : @session.StreamPurpose,
  stream : @session.StreamId,
  now : Int64,
) -> Result[Unit, @errors.RosError] {
  match purpose {
    Request(request_id) =>
      match state.publish_requests.get(request_id.to_uint64()) {
        Some(index) => {
          let publisher = state.ros_to_moq[index]
          if !publisher.terminal && publisher.request_stream is None {
            publisher.request_stream = Some(stream)
          }
        }
        None => ()
      }
    Object(token) =>
      match state.in_flight {
        Some(in_flight) =>
          if in_flight.object_stream is None &&
            in_flight.writer.token() == token {
            if state.pending_terminal_streams.get(stream.to_int64()) is Some(_) {
              ignore(in_flight.writer.abort(@protocol.stream_reset_cancelled))
              requeue_if_active(state, in_flight)
              clear_in_flight(state)
            } else {
              in_flight.object_stream = Some(stream)
              match send_in_flight_object(state, in_flight, now) {
                Ok(_) => ()
                Err(message) => return Err(message)
              }
            }
          }
        None => ()
      }
    _ => ()
  }
  Ok(())
}

///|
fn start_next_object(
  state : BridgeState,
  operations : @driver.SessionOperations,
  now : Int64,
) -> Result[Unit, @errors.RosError] {
  if state.in_flight is Some(_) || operations.backpressured() {
    return Ok(())
  }
  let count = state.ros_to_moq.length()
  if count == 0 {
    return Ok(())
  }
  for offset in 0..<count {
    let index = round_robin_index(state.next_publisher, count, offset)
    let publisher = state.ros_to_moq[index]
    if publisher.terminal ||
      !publisher.publish_accepted ||
      !publisher.forwarding_enabled {
      continue
    }
    if now < publisher.retry_after_ms || publisher.queue.is_empty() {
      continue
    }
    let stream = match publisher.request_stream {
      Some(value) => value
      None => continue
    }
    let payload = publisher.queue.remove(0)
    match operations.open_next_object_group(stream, end_of_group=true) {
      Ok(writer) => {
        state.in_flight = Some({
          publisher_index: index,
          writer,
          payload,
          object_stream: None,
        })
        state.next_publisher = round_robin_index(index, count, 1)
        return Ok(())
      }
      Err(error) => {
        publisher.queue.insert(0, payload)
        if is_subscription_not_accepted(error) {
          publisher.forwarding_enabled = false
          publisher.retry_after_ms = 0L
          continue
        } else if is_object_stream_not_ready(error) {
          publisher.retry_after_ms = now + BRIDGE_RETRY_DELAY_MS
          continue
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
fn publish_to_ros(
  state : BridgeState,
  request_id : UInt64,
  payload : Bytes,
) -> Unit {
  if payload.length() == 0 {
    return
  }
  match state.subscribe_requests.get(request_id) {
    Some(index) =>
      if state.moq_to_ros[index].active {
        match state.moq_to_ros[index].publisher.publish(payload.exact_view()) {
          Ok(_) => ()
          Err(error) =>
            eprintln(
              "bridge: could not publish a MoQ Object to ROS: " +
              error.to_string(),
            )
        }
      }
    None => ()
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
  resources : BridgeResources,
  now : Int64,
) -> Unit {
  let graph = participant.ros_discovery_graph()
  let publications = graph.publications()
  let types : Map[String, String] = Map([])
  let conflicted : Map[String, Bool] = Map([])
  for publication in publications {
    let ros_name = match @ros.dds_topic_to_ros_name(publication.topic_name()) {
      Ok(name) => name.normalize().value()
      Err(_) => continue
    }
    match types.get(ros_name) {
      None => types.set(ros_name, publication.type_name())
      Some(existing) =>
        if existing != publication.type_name() {
          conflicted.set(ros_name, true)
        }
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
    let track_alias = match operations.allocate_track_alias() {
      Ok(value) => value
      Err(error) => {
        ignore(subscription.close())
        state.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
        eprintln(
          "bridge: skipping ROS topic " +
          ros_name +
          ": could not allocate a track alias: " +
          error.message(),
        )
        continue
      }
    }
    let request_id = match operations.publish_track(track, track_alias) {
      Ok(value) => value
      Err(error) => {
        ignore(subscription.close())
        state.auto_topic_retry_after.set(ros_name, now + BRIDGE_TOPIC_RETRY_MS)
        eprintln(
          "bridge: skipping ROS topic " +
          ros_name +
          ": could not publish a MoQ track: " +
          error.message(),
        )
        continue
      }
    }
    let index = state.ros_to_moq.length()
    resources.subscriptions.push(subscription)
    state.ros_to_moq.push({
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
    })
    state.publish_requests[request_id.to_uint64()] = index
    state.auto_topic_retry_after.remove(ros_name)
  }
}

///|
fn handle_publication_requested(
  participant : @runtime.DdsParticipant,
  state : BridgeState,
  operations : @driver.SessionOperations,
  config : BridgeConfig,
  resources : BridgeResources,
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
  resources.publishers.push(publisher)
  let entry = MoqToRosState::{
    track_name,
    track,
    publisher,
    active: true,
    dynamic: true,
  }
  if index < state.moq_to_ros.length() {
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
  resources : BridgeResources,
  notice : @session.SessionNotice,
) -> Result[Unit, @errors.RosError] {
  match notice {
    Publish(LocalPublishAcceptedNotice(request_id, _, _)) =>
      match state.publish_requests.get(request_id.to_uint64()) {
        Some(index) =>
          if !state.ros_to_moq[index].terminal {
            state.ros_to_moq[index].publish_accepted = true
          }
        None => ()
      }
    Publish(LocalPublishRejectedNotice(request_id, error)) =>
      match state.publish_requests.get(request_id.to_uint64()) {
        Some(index) =>
          if state.ros_to_moq[index].dynamic {
            eprintln(
              "bridge: auto-discovered publish rejected for " +
              state.ros_to_moq[index].topic +
              ": \{error.to_repr()}",
            )
            ignore(state.ros_to_moq[index].subscription.close())
            mark_publisher_terminal(state, index)
          } else {
            return Err(
              @errors.RosError::protocol(
                "MoQ publish request was rejected: \{error.to_repr()}",
              ),
            )
          }
        None =>
          return Err(
            @errors.RosError::protocol(
              "MoQ publish request was rejected: \{error.to_repr()}",
            ),
          )
      }
    Subscribe(LocalSubscribeEstablishedNotice(_, _)) => ()
    Subscribe(LocalSubscribeRejectedNotice(_, error)) =>
      return Err(
        @errors.RosError::protocol(
          "MoQ subscribe request was rejected: \{error.to_repr()}",
        ),
      )
    SubscribeTracks(LocalSubscribeTracksEstablishedNotice(_)) => ()
    SubscribeTracks(LocalSubscribeTracksRejectedNotice(_, error)) =>
      return Err(
        @errors.RosError::protocol(
          "MoQ subscribe-tracks request was rejected: \{error.to_repr()}",
        ),
      )
    Publish(PeerPublicationRequestedNotice(request, track, _, _)) =>
      match
        handle_publication_requested(
          participant, state, operations, config, resources, request, track,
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
          publish_to_ros(state, request_id.to_uint64(), frame.payload)
        }
      }
    Datagram(ObjectDatagramReceivedNotice(request_id, _, datagram)) =>
      if object_status_is_normal(datagram.status) {
        publish_to_ros(state, request_id.to_uint64(), datagram.payload)
      }
    Stream(ObjectStreamSendFinishedNotice(stream)) =>
      handle_stream_terminal(state, stream, false)
    Stream(StreamSendFinishedNotice(stream, completion)) =>
      handle_stream_terminal(state, stream, completion is Reset)
    Stream(StreamDroppedNotice(stream, _)) =>
      handle_stream_terminal(state, stream, true)
    Publish(PublishDoneNotice(request_id, _)) =>
      match state.publish_requests.get(request_id.to_uint64()) {
        Some(index) => mark_publisher_terminal(state, index)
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
async fn run_bridge_session(
  participant : @runtime.DdsParticipant,
  config : BridgeConfig,
) -> Result[Unit, @errors.RosError] {
  @async.sleep(config.discovery_ms.to_int())
  let resources = BridgeResources::{
    subscriptions: [],
    publishers: [],
    client: None,
  }
  defer resources.close()
  let state = BridgeState::{
    ros_to_moq: [],
    moq_to_ros: [],
    publish_requests: {},
    subscribe_requests: {},
    in_flight: None,
    pending_terminal_streams: {},
    next_publisher: 0,
    reported_conflicts: {},
    auto_topic_retry_after: {},
  }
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
    resources.subscriptions.push(subscription)
    state.ros_to_moq.push({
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
    resources.publishers.push(publisher)
    state.moq_to_ros.push({
      track_name,
      track: @protocol.TrackName::from_utf8_field(
        config.namespace_field,
        track_name,
      ),
      publisher,
      active: true,
      dynamic: false,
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
  resources.client = Some(client)
  let operations = client.operations()
  for index in 0..<state.ros_to_moq.length() {
    let publisher = state.ros_to_moq[index]
    let track_alias = match operations.allocate_track_alias() {
      Ok(value) => value
      Err(error) =>
        return Err(
          session_operation_error("could not allocate a track alias", error),
        )
    }
    let request_id = match
      operations.publish_track(publisher.track, track_alias) {
      Ok(value) => value
      Err(error) =>
        return Err(
          session_operation_error("could not publish a MoQ track", error),
        )
    }
    state.publish_requests[request_id.to_uint64()] = index
  }
  for index in 0..<state.moq_to_ros.length() {
    let subscriber = state.moq_to_ros[index]
    let request_id = match
      operations.subscribe_track(subscriber.track, parameters=[
        @protocol.rendezvous_timeout_parameter(BRIDGE_RENDEZVOUS_TIMEOUT_MS),
      ]) {
      Ok(value) => value
      Err(error) =>
        return Err(
          session_operation_error("could not subscribe to a MoQ track", error),
        )
    }
    state.subscribe_requests[request_id.to_uint64()] = index
  }
  if config.all_tracks {
    match
      operations.subscribe_tracks(
        track_namespace_for_field(config.namespace_field),
      ) {
      Ok(_) => ()
      Err(error) =>
        return Err(
          session_operation_error(
            "could not subscribe to MoQ tracks under the namespace", error,
          ),
        )
    }
  }
  if config.all_topics {
    discover_new_topics(
      participant,
      state,
      operations,
      config,
      resources,
      @async.now(),
    )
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
              participant, state, operations, config, resources, notice,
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
      match handle_opened_stream(state, purpose, stream, @async.now()) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    }
    match drain_ros_subscriptions(state) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    match start_next_object(state, operations, @async.now()) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    if config.all_topics {
      let now = @async.now()
      if now >= next_topic_scan_ms {
        discover_new_topics(
          participant, state, operations, config, resources, now,
        )
        next_topic_scan_ms = now + BRIDGE_TOPIC_SCAN_INTERVAL_MS
      }
    }
    @async.sleep(1)
  }
  Ok(())
}

///|
/// Run the ROS 2 <-> MoQ bridge until the MoQ session ends or an error occurs.
/// ROS-to-MoQ samples are published as one Object per group; MoQ-to-ROS Objects
/// and datagrams are forwarded as raw CDR payloads. The bridge owns its DDS
/// participant, so callers can run it alongside other async tasks and stop it by
/// cancelling the task that awaits it.
pub async fn BridgeConfig::run(
  self : BridgeConfig,
) -> Result[Unit, @errors.RosError] {
  run_bridge(self)
}

///|
/// Run the ROS 2 <-> MoQ bridge until the MoQ session ends or an error occurs.
/// See `BridgeConfig::run` for the embedding contract.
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
  }
  let mut result : Result[Unit, @errors.RosError] = Err(
    @errors.RosError::invalid_state("the bridge session did not run"),
  )
  @async.with_task_group() <| group => {
    participant.spawn_driver(group)
    result = run_bridge_session(participant, normalized_config)
    match participant.close() {
      Ok(_) => ()
      Err(message) =>
        match result {
          Ok(_) => result = Err(message)
          Err(_) => ()
        }
    }
  }
  result
}
