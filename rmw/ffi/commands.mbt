///|
fn RmwState::new() -> RmwState {
  {
    next_id: 1L,
    nodes: HashMap([]),
    publishers: HashMap([]),
    subscriptions: HashMap([]),
    guards: HashMap([]),
    services: HashMap([]),
    clients: HashMap([]),
    events: HashMap([]),
  }
}

///|
fn RmwState::alloc_id(self : RmwState) -> Int64 {
  let id = self.next_id
  self.next_id += 1L
  id
}

///|
fn decode_bytes(bytes : Bytes) -> String {
  @utf8.decode_lossy(bytes)
}

///|
fn set_error(cmd : Int64, message : String) -> Unit {
  cmd_set_error(cmd, @utf8.encode(message))
}

///|
fn ret_for_error(error : @errors.RosError) -> Int32 {
  match error.kind() {
    InvalidArgument => RET_INVALID_ARGUMENT
    Unsupported => RET_UNSUPPORTED
    _ => RET_ERROR
  }
}

///|
fn fail_command(cmd : Int64, error : @errors.RosError) -> Unit {
  set_error(cmd, error.to_string())
  cmd_complete(cmd, ret_for_error(error))
}

///|
fn fail_message(cmd : Int64, message : String) -> Unit {
  set_error(cmd, message)
  cmd_complete(cmd, RET_ERROR)
}

///|
/// Map a take failure to the take outcome the C shim branches on.
///
/// Only the failures that are expected outcomes of a non-blocking take are
/// encoded as an outcome; anything else returns `None` so the caller reports
/// the command as failed instead of inventing a status.
fn take_error_outcome(error : @errors.RosError) -> Int64? {
  match error.kind() {
    InvalidState => Some(TAKE_INVALID_STATE)
    Timeout => Some(TAKE_TIMEOUT)
    InvalidArgument => Some(TAKE_DISCARDED_TOKEN)
    _ => None
  }
}

///|
/// Complete a take command with an outcome code, keeping the error text for
/// the C shim to surface. The command itself succeeds because the take
/// protocol, not the command return code, carries the outcome.
fn complete_take_error(cmd : Int64, error : @errors.RosError) -> Unit {
  match take_error_outcome(error) {
    Some(outcome) => {
      set_error(cmd, error.to_string())
      cmd_set_out_i64(cmd, 0, outcome)
      cmd_complete(cmd, RET_OK)
    }
    None => fail_command(cmd, error)
  }
}

///|
/// Resolve the IPv4 address and multicast interface for a new DDS
/// participant. `localhost_only` pins both to loopback and ignores the
/// environment. Otherwise the values come from `ROS2_MBT_IP` and
/// `ROS2_MBT_MULTICAST_IP`, and a malformed address fails the node creation
/// instead of falling back to loopback.
fn resolve_network(
  localhost_only : Bool,
) -> Result[(UInt32, UInt32), @errors.RosError] {
  if localhost_only {
    return Ok((0x7F000001U, 0x7F000001U))
  }
  let config = match @config.load() {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let multicast = match config.multicast_interface {
    Some(value) => value
    None => config.ip
  }
  Ok((config.ip, multicast))
}

///|
fn read_qos_fields(cmd : Int64, base : Int32) -> @c_api.QosFields {
  {
    reliability: cmd_arg(cmd, base).to_int(),
    durability: cmd_arg(cmd, base + 1).to_int(),
    history: cmd_arg(cmd, base + 2).to_int(),
    depth: cmd_arg(cmd, base + 3).to_int(),
    deadline_sec: cmd_arg(cmd, base + 4).reinterpret_as_uint64(),
    deadline_nsec: cmd_arg(cmd, base + 5).reinterpret_as_uint64(),
    lifespan_sec: cmd_arg(cmd, base + 6).reinterpret_as_uint64(),
    lifespan_nsec: cmd_arg(cmd, base + 7).reinterpret_as_uint64(),
    liveliness: cmd_arg(cmd, base + 8).to_int(),
    lease_sec: cmd_arg(cmd, base + 9).reinterpret_as_uint64(),
    lease_nsec: cmd_arg(cmd, base + 10).reinterpret_as_uint64(),
    avoid: cmd_arg(cmd, base + 11) != 0L,
  }
}

///|
async fn watch_graph(
  participant : @runtime.DdsParticipant,
  condition : @runtime.GuardCondition,
) -> Unit {
  let mut version = participant.graph_change_version()
  while !participant.is_closed() && !condition.is_closed() {
    participant.wait_for_graph_change(version)
    version = participant.graph_change_version()
    if !participant.is_closed() && !condition.is_closed() {
      condition.trigger()
    }
  }
}

///|
fn fd_from_int(raw : Int32) -> @types.Fd = "%identity"

///|
async fn cmd_create_node(
  state : RmwState,
  group : @async.TaskGroup,
  cmd : Int64,
) -> Unit {
  let context_id = cmd_arg(cmd, 0)
  let domain_id = cmd_arg(cmd, 1).to_uint()
  let localhost_only = cmd_arg(cmd, 4) != 0L
  let (ip, multicast) = match resolve_network(localhost_only) {
    Ok(value) => value
    Err(error) => {
      fail_command(cmd, error)
      return
    }
  }
  let name = decode_bytes(cmd_in_str(cmd, 0))
  let node_namespace = decode_bytes(cmd_in_str(cmd, 1))
  let participant = match
    @runtime.DdsParticipant::new_ddsi(
      node_namespace,
      name,
      domain_id~,
      ip~,
      multicast_interface=multicast,
      lease_seconds=60,
      first_sequence_number=1L,
      spdp_announce_interval_ms=200L,
      heartbeat_interval_ms=100L,
      group~,
    ) {
    Ok(value) => value
    Err(error) => {
      fail_command(cmd, error)
      return
    }
  }
  let graph_guard = @runtime.GuardCondition::new()
  let node_id = state.alloc_id()
  let guard_id = state.alloc_id()
  state.nodes.set(node_id, {
    participant,
    graph_guard,
    graph_guard_id: guard_id,
    context_id,
    closed: false,
  })
  state.guards.set(guard_id, { condition: graph_guard, closed: false, })
  group.spawn_bg(no_wait=true) <| () => {
    watch_graph(participant, graph_guard)
  }
  cmd_set_out_i64(cmd, 0, node_id)
  cmd_set_out_i64(cmd, 1, guard_id)
  cmd_complete(cmd, RET_OK)
}

///|
async fn close_node(state : RmwState, node_id : Int64) -> Unit {
  match state.nodes.get(node_id) {
    Some(node) => {
      if node.closed {
        return
      }
      node.closed = true
      node.graph_guard.close()
      state.guards.remove(node.graph_guard_id)
      ignore(node.participant.close())
    }
    None => ()
  }
  state.nodes.remove(node_id)
  let publisher_ids : Array[Int64] = []
  state.publishers.each(fn(id, entry) {
    if entry.node_id == node_id {
      publisher_ids.push(id)
    }
  })
  for id in publisher_ids {
    match state.publishers.get(id) {
      Some(entry) =>
        if !entry.closed {
          entry.closed = true
          ignore(entry.handle.close())
        }
      None => ()
    }
    state.publishers.remove(id)
  }
  let subscription_ids : Array[Int64] = []
  state.subscriptions.each(fn(id, entry) {
    if entry.node_id == node_id {
      subscription_ids.push(id)
    }
  })
  for id in subscription_ids {
    match state.subscriptions.get(id) {
      Some(entry) =>
        if !entry.closed {
          entry.closed = true
          ignore(entry.handle.close())
        }
      None => ()
    }
    state.subscriptions.remove(id)
  }
  let service_ids : Array[Int64] = []
  state.services.each(fn(id, entry) {
    if entry.node_id == node_id {
      service_ids.push(id)
    }
  })
  for id in service_ids {
    match state.services.get(id) {
      Some(entry) =>
        if !entry.closed {
          entry.closed = true
          ignore(entry.handle.close())
        }
      None => ()
    }
    state.services.remove(id)
  }
  let client_ids : Array[Int64] = []
  state.clients.each(fn(id, entry) {
    if entry.node_id == node_id {
      client_ids.push(id)
    }
  })
  for id in client_ids {
    match state.clients.get(id) {
      Some(entry) =>
        if !entry.closed {
          entry.closed = true
          ignore(entry.handle.close())
        }
      None => ()
    }
    state.clients.remove(id)
  }
  let event_ids : Array[Int64] = []
  state.events.each(fn(id, entry) {
    if entry.node_id == node_id {
      event_ids.push(id)
    }
  })
  for id in event_ids {
    state.events.remove(id)
  }
}

///|
fn cmd_create_publisher(state : RmwState, cmd : Int64) -> Unit {
  let node = match state.nodes.get(cmd_arg(cmd, 0)) {
    Some(value) => value
    None => {
      fail_message(cmd, "unknown node")
      return
    }
  }
  if node.closed {
    fail_message(cmd, "the node is closed")
    return
  }
  let qos = match read_qos_fields(cmd, 1).to_qos() {
    Ok(value) => value
    Err(error) => {
      fail_command(cmd, error)
      return
    }
  }
  let topic = decode_bytes(cmd_in_str(cmd, 0))
  let type_name = decode_bytes(cmd_in_str(cmd, 1))
  let type_hash = decode_bytes(cmd_in_str(cmd, 2))
  let options = @rmw.PublisherOptions::new(topic, type_name, type_hash, qos)
  match node.participant.create_publisher(options) {
    Ok(handle) => {
      let id = state.alloc_id()
      state.publishers.set(id, {
        node_id: cmd_arg(cmd, 0),
        handle,
        closed: false,
      })
      cmd_set_out_i64(cmd, 0, id)
      cmd_set_out_bytes(cmd, 0, handle.gid().to_bytes())
      cmd_complete(cmd, RET_OK)
    }
    Err(error) => fail_command(cmd, error)
  }
}

///|
fn cmd_destroy_publisher(state : RmwState, cmd : Int64) -> Unit {
  let id = cmd_arg(cmd, 0)
  match state.publishers.get(id) {
    Some(publisher) =>
      if !publisher.closed {
        publisher.closed = true
        ignore(publisher.handle.close())
      }
    None => ()
  }
  state.publishers.remove(id)
  cmd_complete(cmd, RET_OK)
}

///|
fn cmd_publish(state : RmwState, cmd : Int64) -> Unit {
  match state.publishers.get(cmd_arg(cmd, 0)) {
    Some(publisher) => {
      if publisher.closed {
        fail_message(cmd, "the publisher is closed")
        return
      }
      let payload = cmd_in_bytes(cmd, 0)
      match publisher.handle.publish(payload) {
        Ok(_) => cmd_complete(cmd, RET_OK)
        Err(error) => fail_command(cmd, error)
      }
    }
    None => fail_message(cmd, "unknown publisher")
  }
}

///|
fn cmd_create_subscription(state : RmwState, cmd : Int64) -> Unit {
  let node = match state.nodes.get(cmd_arg(cmd, 0)) {
    Some(value) => value
    None => {
      fail_message(cmd, "unknown node")
      return
    }
  }
  if node.closed {
    fail_message(cmd, "the node is closed")
    return
  }
  let qos = match read_qos_fields(cmd, 1).to_qos() {
    Ok(value) => value
    Err(error) => {
      fail_command(cmd, error)
      return
    }
  }
  let topic = decode_bytes(cmd_in_str(cmd, 0))
  let type_name = decode_bytes(cmd_in_str(cmd, 1))
  let type_hash = decode_bytes(cmd_in_str(cmd, 2))
  let options = @rmw.SubscriptionOptions::new(topic, type_name, type_hash, qos)
  match node.participant.create_subscription(options) {
    Ok(handle) => {
      let id = state.alloc_id()
      state.subscriptions.set(id, {
        node_id: cmd_arg(cmd, 0),
        handle,
        closed: false,
      })
      cmd_set_out_i64(cmd, 0, id)
      cmd_complete(cmd, RET_OK)
    }
    Err(error) => fail_command(cmd, error)
  }
}

///|
fn cmd_destroy_subscription(state : RmwState, cmd : Int64) -> Unit {
  let id = cmd_arg(cmd, 0)
  match state.subscriptions.get(id) {
    Some(subscription) =>
      if !subscription.closed {
        subscription.closed = true
        ignore(subscription.handle.close())
      }
    None => ()
  }
  state.subscriptions.remove(id)
  cmd_complete(cmd, RET_OK)
}

///|
fn cmd_take(state : RmwState, cmd : Int64) -> Unit {
  match state.subscriptions.get(cmd_arg(cmd, 0)) {
    Some(subscription) => {
      if subscription.closed {
        set_error(cmd, "the subscription is closed")
        cmd_set_out_i64(cmd, 0, TAKE_INVALID_STATE)
        cmd_complete(cmd, RET_OK)
        return
      }
      match subscription.handle.try_take_with_info() {
        Ok(None) => {
          cmd_set_out_i64(cmd, 0, TAKE_NO_DATA)
          cmd_complete(cmd, RET_OK)
        }
        Ok(Some(sample)) => {
          let info = sample.info()
          cmd_set_out_i64(cmd, 0, TAKE_DATA)
          cmd_set_out_i64(cmd, 1, info.sequence_number())
          cmd_set_out_i64(cmd, 2, info.source_timestamp_ns())
          cmd_set_out_i64(cmd, 3, info.reception_timestamp_ns())
          cmd_set_out_bytes(cmd, 0, sample.payload())
          cmd_set_out_bytes(cmd, 1, info.writer_gid().to_bytes())
          cmd_complete(cmd, RET_OK)
        }
        Err(error) => complete_take_error(cmd, error)
      }
    }
    None => fail_message(cmd, "unknown subscription")
  }
}

///|
fn cmd_create_service(state : RmwState, cmd : Int64) -> Unit {
  let node = match state.nodes.get(cmd_arg(cmd, 0)) {
    Some(value) => value
    None => {
      fail_message(cmd, "unknown node")
      return
    }
  }
  if node.closed {
    fail_message(cmd, "the node is closed")
    return
  }
  let qos = match read_qos_fields(cmd, 1).to_qos() {
    Ok(value) => value
    Err(error) => {
      fail_command(cmd, error)
      return
    }
  }
  let options = @rmw.ServiceOptions::new(
    decode_bytes(cmd_in_str(cmd, 0)),
    decode_bytes(cmd_in_str(cmd, 1)),
    decode_bytes(cmd_in_str(cmd, 2)),
    decode_bytes(cmd_in_str(cmd, 3)),
    qos,
    service_type_hash=decode_bytes(cmd_in_str(cmd, 4)),
  )
  match node.participant.create_service(options) {
    Ok(handle) => {
      let id = state.alloc_id()
      state.services.set(id, {
        node_id: cmd_arg(cmd, 0),
        handle,
        closed: false,
      })
      cmd_set_out_i64(cmd, 0, id)
      cmd_set_out_bytes(cmd, 0, handle.gid().to_bytes())
      cmd_complete(cmd, RET_OK)
    }
    Err(error) => fail_command(cmd, error)
  }
}

///|
fn cmd_destroy_service(state : RmwState, cmd : Int64) -> Unit {
  let id = cmd_arg(cmd, 0)
  match state.services.get(id) {
    Some(entry) =>
      if !entry.closed {
        entry.closed = true
        ignore(entry.handle.close())
      }
    None => ()
  }
  state.services.remove(id)
  cmd_complete(cmd, RET_OK)
}

///|
fn cmd_create_client(state : RmwState, cmd : Int64) -> Unit {
  let node = match state.nodes.get(cmd_arg(cmd, 0)) {
    Some(value) => value
    None => {
      fail_message(cmd, "unknown node")
      return
    }
  }
  if node.closed {
    fail_message(cmd, "the node is closed")
    return
  }
  let qos = match read_qos_fields(cmd, 1).to_qos() {
    Ok(value) => value
    Err(error) => {
      fail_command(cmd, error)
      return
    }
  }
  let options = @rmw.ServiceOptions::new(
    decode_bytes(cmd_in_str(cmd, 0)),
    decode_bytes(cmd_in_str(cmd, 1)),
    decode_bytes(cmd_in_str(cmd, 2)),
    decode_bytes(cmd_in_str(cmd, 3)),
    qos,
    service_type_hash=decode_bytes(cmd_in_str(cmd, 4)),
  )
  match node.participant.create_client(options) {
    Ok(handle) => {
      let id = state.alloc_id()
      state.clients.set(id, { node_id: cmd_arg(cmd, 0), handle, closed: false, })
      cmd_set_out_i64(cmd, 0, id)
      cmd_set_out_bytes(cmd, 0, handle.gid().to_bytes())
      cmd_complete(cmd, RET_OK)
    }
    Err(error) => fail_command(cmd, error)
  }
}

///|
fn cmd_destroy_client(state : RmwState, cmd : Int64) -> Unit {
  let id = cmd_arg(cmd, 0)
  match state.clients.get(id) {
    Some(entry) =>
      if !entry.closed {
        entry.closed = true
        ignore(entry.handle.close())
      }
    None => ()
  }
  state.clients.remove(id)
  cmd_complete(cmd, RET_OK)
}

///|
fn cmd_send_request(state : RmwState, cmd : Int64) -> Unit {
  match state.clients.get(cmd_arg(cmd, 0)) {
    Some(client) => {
      if client.closed {
        fail_message(cmd, "the client is closed")
        return
      }
      let payload = cmd_in_bytes(cmd, 0)
      match client.handle.request_relaxed(payload) {
        Ok(token) =>
          match @runtime.request_token_sequence_number(token) {
            Some(sequence) => {
              cmd_set_out_i64(cmd, 0, sequence)
              cmd_set_out_bytes(cmd, 0, token.to_bytes())
              cmd_complete(cmd, RET_OK)
            }
            None => fail_message(cmd, "the request token is malformed")
          }
        Err(error) => fail_command(cmd, error)
      }
    }
    None => fail_message(cmd, "unknown client")
  }
}

///|
fn cmd_take_request(state : RmwState, cmd : Int64) -> Unit {
  match state.services.get(cmd_arg(cmd, 0)) {
    Some(service) => {
      if service.closed {
        set_error(cmd, "the service is closed")
        cmd_set_out_i64(cmd, 0, TAKE_INVALID_STATE)
        cmd_complete(cmd, RET_OK)
        return
      }
      match service.handle.try_take_request_with_info() {
        Ok(None) => {
          cmd_set_out_i64(cmd, 0, TAKE_NO_DATA)
          cmd_complete(cmd, RET_OK)
        }
        Ok(Some(sample)) => {
          let info = sample.info()
          let request_id = sample.request_id()
          cmd_set_out_i64(cmd, 0, TAKE_DATA)
          cmd_set_out_i64(cmd, 1, request_id.sequence_number())
          cmd_set_out_i64(cmd, 2, info.source_timestamp_ns())
          cmd_set_out_i64(cmd, 3, info.reception_timestamp_ns())
          cmd_set_out_bytes(cmd, 0, sample.request().payload())
          cmd_set_out_bytes(cmd, 1, request_id.writer_gid().to_bytes())
          cmd_set_out_bytes(cmd, 2, sample.request().token().to_bytes())
          cmd_complete(cmd, RET_OK)
        }
        Err(error) => complete_take_error(cmd, error)
      }
    }
    None => fail_message(cmd, "unknown service")
  }
}

///|
fn cmd_send_response(state : RmwState, cmd : Int64) -> Unit {
  match state.services.get(cmd_arg(cmd, 0)) {
    Some(service) => {
      if service.closed {
        fail_message(cmd, "the service is closed")
        return
      }
      let token = @rmw.RequestToken::new(cmd_in_bytes(cmd, 0))
      let request = @rmw.ServiceRequest::new(b"", token)
      match service.handle.respond(request, cmd_in_bytes(cmd, 1)) {
        Ok(_) => cmd_complete(cmd, RET_OK)
        Err(error) => fail_command(cmd, error)
      }
    }
    None => fail_message(cmd, "unknown service")
  }
}

///|
fn cmd_take_response(state : RmwState, cmd : Int64) -> Unit {
  match state.clients.get(cmd_arg(cmd, 0)) {
    Some(client) => {
      if client.closed {
        set_error(cmd, "the client is closed")
        cmd_set_out_i64(cmd, 0, TAKE_INVALID_STATE)
        cmd_complete(cmd, RET_OK)
        return
      }
      let token = @rmw.RequestToken::new(cmd_in_bytes(cmd, 0))
      match client.handle.try_receive_response_with_info(token) {
        Ok(None) => {
          cmd_set_out_i64(cmd, 0, TAKE_NO_DATA)
          cmd_complete(cmd, RET_OK)
        }
        Ok(Some(response)) => {
          let info = response.sample_info()
          let request_id = response.request_id()
          cmd_set_out_i64(cmd, 0, TAKE_DATA)
          cmd_set_out_i64(cmd, 1, info.source_timestamp_ns())
          cmd_set_out_i64(cmd, 2, info.reception_timestamp_ns())
          cmd_set_out_i64(cmd, 3, request_id.sequence_number())
          cmd_set_out_bytes(cmd, 0, response.payload())
          cmd_set_out_bytes(cmd, 1, request_id.writer_gid().to_bytes())
          cmd_complete(cmd, RET_OK)
        }
        Err(error) => complete_take_error(cmd, error)
      }
    }
    None => fail_message(cmd, "unknown client")
  }
}

///|
fn cmd_client_matched_count(state : RmwState, cmd : Int64) -> Unit {
  match state.clients.get(cmd_arg(cmd, 0)) {
    Some(client) =>
      match client.handle.matched_server_count() {
        Ok(count) => {
          cmd_set_out_i64(cmd, 0, count.to_int64())
          cmd_complete(cmd, RET_OK)
        }
        Err(error) => fail_command(cmd, error)
      }
    None => fail_message(cmd, "unknown client")
  }
}

///|
fn event_current_count(state : RmwState, event : EventState) -> Int32? {
  if event.closed {
    return None
  }
  match event.kind {
    EVENT_KIND_PUBLISHER =>
      match state.publishers.get(event.entity_id) {
        Some(publisher) =>
          if publisher.closed {
            None
          } else {
            match publisher.handle.subscriber_count() {
              Ok(count) => Some(count)
              Err(_) => None
            }
          }
        None => None
      }
    EVENT_KIND_SUBSCRIPTION =>
      match state.subscriptions.get(event.entity_id) {
        Some(subscription) =>
          if subscription.closed {
            None
          } else {
            match subscription.handle.matched_publication_count() {
              Ok(count) => Some(count)
              Err(_) => None
            }
          }
        None => None
      }
    _ => None
  }
}

///|
fn event_is_ready(state : RmwState, event_id : Int64) -> Bool {
  match state.events.get(event_id) {
    Some(event) =>
      match event_current_count(state, event) {
        Some(current) => current != event.last_count
        None => false
      }
    None => false
  }
}

///|
/// Create an event that reports match count changes. Only the matched event of
/// each entity kind is accepted: EVENT_TYPE_PUBLICATION_MATCHED for
/// EVENT_KIND_PUBLISHER and EVENT_TYPE_SUBSCRIPTION_MATCHED for
/// EVENT_KIND_SUBSCRIPTION.
fn cmd_create_event(state : RmwState, cmd : Int64) -> Unit {
  let node_id = cmd_arg(cmd, 0)
  let kind = cmd_arg(cmd, 1).to_int()
  let entity_id = cmd_arg(cmd, 2)
  let event_type = cmd_arg(cmd, 3).to_int()
  let supported = (
      kind == EVENT_KIND_PUBLISHER &&
      event_type == EVENT_TYPE_PUBLICATION_MATCHED
    ) ||
    (
      kind == EVENT_KIND_SUBSCRIPTION &&
      event_type == EVENT_TYPE_SUBSCRIPTION_MATCHED
    )
  if !supported {
    fail_message(cmd, "unsupported event type")
    return
  }
  match state.nodes.get(node_id) {
    Some(node) =>
      if node.closed {
        fail_message(cmd, "the node is closed")
        return
      }
    None => {
      fail_message(cmd, "unknown node")
      return
    }
  }
  let event = EventState::{
    node_id,
    kind,
    entity_id,
    last_count: 0,
    total_count: 0,
    closed: false,
  }
  let count = match event_current_count(state, event) {
    Some(value) => value
    None => {
      fail_message(cmd, "the event entity is not available")
      return
    }
  }
  event.last_count = count
  event.total_count = count
  let id = state.alloc_id()
  state.events.set(id, event)
  cmd_set_out_i64(cmd, 0, id)
  cmd_complete(cmd, RET_OK)
}

///|
fn cmd_destroy_event(state : RmwState, cmd : Int64) -> Unit {
  let id = cmd_arg(cmd, 0)
  match state.events.get(id) {
    Some(event) => event.closed = true
    None => ()
  }
  state.events.remove(id)
  cmd_complete(cmd, RET_OK)
}

///|
fn cmd_take_event(state : RmwState, cmd : Int64) -> Unit {
  match state.events.get(cmd_arg(cmd, 0)) {
    Some(event) =>
      match event_current_count(state, event) {
        Some(current) =>
          if current != event.last_count {
            let delta = current - event.last_count
            let increase = if delta > 0 { delta } else { 0 }
            event.total_count += increase
            event.last_count = current
            cmd_set_out_i64(cmd, 0, 1L)
            cmd_set_out_i64(cmd, 1, current.to_int64())
            cmd_set_out_i64(cmd, 2, delta.to_int64())
            cmd_set_out_i64(cmd, 3, event.total_count.to_int64())
            cmd_set_out_i64(cmd, 4, increase.to_int64())
          } else {
            cmd_set_out_i64(cmd, 0, 0L)
          }
        None => cmd_set_out_i64(cmd, 0, 0L)
      }
    None => {
      fail_message(cmd, "unknown event")
      return
    }
  }
  cmd_complete(cmd, RET_OK)
}

///|
fn cmd_create_guard(state : RmwState, cmd : Int64) -> Unit {
  let condition = @runtime.GuardCondition::new()
  let id = state.alloc_id()
  state.guards.set(id, { condition, closed: false, })
  cmd_set_out_i64(cmd, 0, id)
  cmd_complete(cmd, RET_OK)
}

///|
fn cmd_destroy_guard(state : RmwState, cmd : Int64) -> Unit {
  let id = cmd_arg(cmd, 0)
  match state.guards.get(id) {
    Some(entry) =>
      if !entry.closed {
        entry.closed = true
        entry.condition.close()
      }
    None => ()
  }
  state.guards.remove(id)
  cmd_complete(cmd, RET_OK)
}

///|
fn cmd_trigger_guard(state : RmwState, cmd : Int64) -> Unit {
  match state.guards.get(cmd_arg(cmd, 0)) {
    Some(entry) => if !entry.closed { entry.condition.trigger() }
    None => ()
  }
  cmd_complete(cmd, RET_OK)
}

///|
fn cmd_publisher_count(state : RmwState, cmd : Int64) -> Unit {
  match state.publishers.get(cmd_arg(cmd, 0)) {
    Some(publisher) =>
      match publisher.handle.subscriber_count() {
        Ok(count) => {
          cmd_set_out_i64(cmd, 0, count.to_int64())
          cmd_complete(cmd, RET_OK)
        }
        Err(error) => fail_command(cmd, error)
      }
    None => fail_message(cmd, "unknown publisher")
  }
}

///|
fn cmd_subscription_count(state : RmwState, cmd : Int64) -> Unit {
  match state.subscriptions.get(cmd_arg(cmd, 0)) {
    Some(subscription) =>
      match subscription.handle.matched_publication_count() {
        Ok(count) => {
          cmd_set_out_i64(cmd, 0, count.to_int64())
          cmd_complete(cmd, RET_OK)
        }
        Err(error) => fail_command(cmd, error)
      }
    None => fail_message(cmd, "unknown subscription")
  }
}

///|
fn emit_qos_record(cmd : Int64, qos : @rmw.Qos) -> Unit {
  let fields = @c_api.QosFields::from_qos(qos)
  record_i64(cmd, 1, fields.reliability.to_int64())
  record_i64(cmd, 2, fields.durability.to_int64())
  record_i64(cmd, 3, fields.history.to_int64())
  record_i64(cmd, 4, fields.depth.to_int64())
  record_i64(cmd, 5, fields.deadline_sec.reinterpret_as_int64())
  record_i64(cmd, 6, fields.deadline_nsec.reinterpret_as_int64())
  record_i64(cmd, 7, fields.lifespan_sec.reinterpret_as_int64())
  record_i64(cmd, 8, fields.lifespan_nsec.reinterpret_as_int64())
  record_i64(cmd, 9, fields.liveliness.to_int64())
  record_i64(cmd, 10, fields.lease_sec.reinterpret_as_int64())
  record_i64(cmd, 11, fields.lease_nsec.reinterpret_as_int64())
  record_i64(cmd, 12, if fields.avoid { 1L } else { 0L })
}

///|
fn emit_endpoint_record(cmd : Int64, endpoint : @rmw.EndpointInfo) -> Unit {
  record_begin(cmd, RECORD_ENDPOINT)
  record_str(cmd, 0, @utf8.encode(endpoint.node_name()))
  record_str(cmd, 1, @utf8.encode(endpoint.node_namespace()))
  record_str(cmd, 2, @utf8.encode(endpoint.type_name()))
  record_str(cmd, 3, @utf8.encode(endpoint.type_hash()))
  record_bytes(cmd, 0, endpoint.gid())
  let kind : Int32 = match endpoint.kind() {
    Publisher => 1
    Subscription => 2
    Client => 3
    Service => 4
  }
  record_i64(cmd, 0, kind.to_int64())
  emit_qos_record(cmd, endpoint.qos())
}

///|
fn cmd_graph_node_names(state : RmwState, cmd : Int64) -> Unit {
  match state.nodes.get(cmd_arg(cmd, 0)) {
    Some(node) => {
      let graph = node.participant.graph()
      for info in graph.node_names() {
        record_begin(cmd, RECORD_NODE)
        record_str(cmd, 0, @utf8.encode(info.name()))
        record_str(cmd, 1, @utf8.encode(info.node_namespace()))
      }
      cmd_complete(cmd, RET_OK)
    }
    None => fail_message(cmd, "unknown node")
  }
}

///|
fn emit_names_and_types_records(
  cmd : Int64,
  entries : Array[(String, Array[String])],
  kind : Int32,
) -> Unit {
  for entry in entries {
    let types = entry.1
    if types.length() == 0 {
      record_begin(cmd, kind)
      record_str(cmd, 0, @utf8.encode(entry.0))
      record_str(cmd, 1, b"")
    } else {
      for type_name in types {
        record_begin(cmd, kind)
        record_str(cmd, 0, @utf8.encode(entry.0))
        record_str(cmd, 1, @utf8.encode(type_name))
      }
    }
  }
}

///|
fn cmd_graph_topics(state : RmwState, cmd : Int64) -> Unit {
  match state.nodes.get(cmd_arg(cmd, 0)) {
    Some(node) => {
      let graph = node.participant.graph()
      let entries : Array[(String, Array[String])] = []
      for topic in graph.topic_names_and_types() {
        entries.push((topic.name(), topic.types()))
      }
      emit_names_and_types_records(cmd, entries, RECORD_TOPIC)
      cmd_complete(cmd, RET_OK)
    }
    None => fail_message(cmd, "unknown node")
  }
}

///|
fn cmd_graph_services(state : RmwState, cmd : Int64) -> Unit {
  match state.nodes.get(cmd_arg(cmd, 0)) {
    Some(node) => {
      let graph = node.participant.graph()
      let entries : Array[(String, Array[String])] = []
      for service in graph.service_names_and_types() {
        entries.push((service.name(), service.types()))
      }
      emit_names_and_types_records(cmd, entries, RECORD_SERVICE)
      cmd_complete(cmd, RET_OK)
    }
    None => fail_message(cmd, "unknown node")
  }
}

///|
fn cmd_topic_endpoints(state : RmwState, cmd : Int64) -> Unit {
  match state.nodes.get(cmd_arg(cmd, 0)) {
    Some(node) => {
      let graph = node.participant.graph()
      let topic = decode_bytes(cmd_in_str(cmd, 0))
      let kind = cmd_arg(cmd, 1).to_int()
      let endpoints = if kind == 0 {
        graph.publishers_info_by_topic(topic)
      } else {
        graph.subscriptions_info_by_topic(topic)
      }
      for endpoint in endpoints {
        emit_endpoint_record(cmd, endpoint)
      }
      cmd_complete(cmd, RET_OK)
    }
    None => fail_message(cmd, "unknown node")
  }
}

///|
fn cmd_count_endpoints(state : RmwState, cmd : Int64) -> Unit {
  match state.nodes.get(cmd_arg(cmd, 0)) {
    Some(node) => {
      let graph = node.participant.graph()
      let name = decode_bytes(cmd_in_str(cmd, 0))
      let kind = cmd_arg(cmd, 1).to_int()
      let count : Int32 = match kind {
        0 => graph.count_publishers(name)
        1 => graph.count_subscribers(name)
        2 => graph.count_services(name)
        _ => graph.count_clients(name)
      }
      cmd_set_out_i64(cmd, 0, count.to_int64())
      cmd_complete(cmd, RET_OK)
    }
    None => fail_message(cmd, "unknown node")
  }
}

///|
fn cmd_topics_by_node(state : RmwState, cmd : Int64) -> Unit {
  match state.nodes.get(cmd_arg(cmd, 0)) {
    Some(node) => {
      let graph = node.participant.graph()
      let kind = cmd_arg(cmd, 1).to_int()
      let node_name = decode_bytes(cmd_in_str(cmd, 0))
      let node_namespace = decode_bytes(cmd_in_str(cmd, 1))
      let entries : Array[(String, Array[String])] = []
      for endpoint in graph.endpoints() {
        let matches = match endpoint.kind() {
          Publisher => kind == 0
          Subscription => kind == 1
          _ => false
        }
        if matches &&
          endpoint.node_name() == node_name &&
          endpoint.node_namespace() == node_namespace {
          entries.push((endpoint.name(), [endpoint.type_name()]))
        }
      }
      emit_names_and_types_records(cmd, entries, RECORD_TOPIC)
      cmd_complete(cmd, RET_OK)
    }
    None => fail_message(cmd, "unknown node")
  }
}

///|
fn cmd_services_by_node(state : RmwState, cmd : Int64) -> Unit {
  match state.nodes.get(cmd_arg(cmd, 0)) {
    Some(node) => {
      let graph = node.participant.graph()
      let kind = cmd_arg(cmd, 1).to_int()
      let node_name = decode_bytes(cmd_in_str(cmd, 0))
      let node_namespace = decode_bytes(cmd_in_str(cmd, 1))
      let entries : Array[(String, Array[String])] = []
      for endpoint in graph.service_endpoints() {
        let matches = match endpoint.kind() {
          Service => kind == 0
          Client => kind == 1
          _ => false
        }
        if matches &&
          endpoint.node_name() == node_name &&
          endpoint.node_namespace() == node_namespace {
          entries.push((endpoint.name(), [endpoint.type_name()]))
        }
      }
      emit_names_and_types_records(cmd, entries, RECORD_SERVICE)
      cmd_complete(cmd, RET_OK)
    }
    None => fail_message(cmd, "unknown node")
  }
}

///|
async fn cmd_shutdown_context(state : RmwState, cmd : Int64) -> Unit {
  let context_id = cmd_arg(cmd, 0)
  let ids : Array[Int64] = []
  state.nodes.each(fn(id, node) {
    if node.context_id == context_id && !node.closed {
      ids.push(id)
    }
  })
  for id in ids {
    close_node(state, id)
  }
  cmd_complete(cmd, RET_OK)
}

///|
fn fill_wait_none(cmd : Int64) -> Unit {
  for i in 0..<cmd_wait_sub_count(cmd) {
    cmd_wait_sub_ready(cmd, i, 0)
  }
  for i in 0..<cmd_wait_guard_count(cmd) {
    cmd_wait_guard_ready(cmd, i, 0)
  }
  for i in 0..<cmd_wait_service_count(cmd) {
    cmd_wait_service_ready(cmd, i, 0)
  }
  for i in 0..<cmd_wait_client_count(cmd) {
    cmd_wait_client_ready(cmd, i, 0)
  }
  for i in 0..<cmd_wait_event_count(cmd) {
    cmd_wait_event_ready(cmd, i, 0)
  }
}

///|
fn fill_wait_outputs(
  cmd : Int64,
  ready : @runtime.WaitSetResult,
  sub_slots : Array[Int32],
  guard_slots : Array[Int32],
  service_slots : Array[Int32],
  client_slots : Array[Int32],
  event_ready : Array[Bool],
) -> Bool {
  let mut any = false
  for i in 0..<sub_slots.length() {
    let slot = sub_slots[i]
    let is_ready = slot >= 0 && ready.subscription_ready(slot)
    if is_ready {
      any = true
    }
    cmd_wait_sub_ready(cmd, i, if is_ready { 1 } else { 0 })
  }
  for i in 0..<guard_slots.length() {
    let slot = guard_slots[i]
    let is_ready = slot >= 0 && ready.guard_condition_ready(slot)
    if is_ready {
      any = true
    }
    cmd_wait_guard_ready(cmd, i, if is_ready { 1 } else { 0 })
  }
  for i in 0..<service_slots.length() {
    let slot = service_slots[i]
    let is_ready = slot >= 0 && ready.service_ready(slot)
    if is_ready {
      any = true
    }
    cmd_wait_service_ready(cmd, i, if is_ready { 1 } else { 0 })
  }
  for i in 0..<client_slots.length() {
    let slot = client_slots[i]
    let is_ready = slot >= 0 && ready.client_ready(slot)
    if is_ready {
      any = true
    }
    cmd_wait_client_ready(cmd, i, if is_ready { 1 } else { 0 })
  }
  for i in 0..<event_ready.length() {
    let is_ready = event_ready[i]
    if is_ready {
      any = true
    }
    cmd_wait_event_ready(cmd, i, if is_ready { 1 } else { 0 })
  }
  any
}

///|
fn handle_wait(state : RmwState, group : @async.TaskGroup, cmd : Int64) -> Unit {
  let timeout_ms = @c_api.wait_timeout_ms(
    cmd_arg(cmd, 0).reinterpret_as_uint64(),
    cmd_arg(cmd, 1).reinterpret_as_uint64(),
  )
  let waitset = @runtime.WaitSet::new()
  let sub_count = cmd_wait_sub_count(cmd)
  let sub_slots = Array::make(sub_count, -1)
  for i in 0..<sub_count {
    let id = cmd_wait_sub_id(cmd, i)
    match state.subscriptions.get(id) {
      Some(subscription) =>
        sub_slots[i] = waitset.add_subscription(subscription.handle)
      None => ()
    }
  }
  let service_count = cmd_wait_service_count(cmd)
  let service_slots = Array::make(service_count, -1)
  for i in 0..<service_count {
    let id = cmd_wait_service_id(cmd, i)
    match state.services.get(id) {
      Some(service) => service_slots[i] = waitset.add_service(service.handle)
      None => ()
    }
  }
  let client_count = cmd_wait_client_count(cmd)
  let client_slots = Array::make(client_count, -1)
  for i in 0..<client_count {
    let id = cmd_wait_client_id(cmd, i)
    match state.clients.get(id) {
      Some(client) => client_slots[i] = waitset.add_client(client.handle)
      None => ()
    }
  }
  let guard_count = cmd_wait_guard_count(cmd)
  let guard_slots = Array::make(guard_count, -1)
  for i in 0..<guard_count {
    let id = cmd_wait_guard_id(cmd, i)
    match state.guards.get(id) {
      Some(entry) =>
        guard_slots[i] = waitset.add_guard_condition(entry.condition)
      None => ()
    }
  }
  let event_count = cmd_wait_event_count(cmd)
  let event_ids = Array::make(event_count, 0L)
  let internal_nodes : Array[Int64] = []
  for i in 0..<event_count {
    let id = cmd_wait_event_id(cmd, i)
    event_ids[i] = id
    match state.events.get(id) {
      Some(event) => {
        let mut known = false
        for node_id in internal_nodes {
          if node_id == event.node_id {
            known = true
          }
        }
        if !known {
          match state.nodes.get(event.node_id) {
            Some(node) => {
              internal_nodes.push(event.node_id)
              ignore(waitset.add_guard_condition(node.graph_guard))
            }
            None => ()
          }
        }
      }
      None => ()
    }
  }
  let has_target = waitset.subscription_count() > 0 ||
    waitset.service_count() > 0 ||
    waitset.client_count() > 0 ||
    waitset.guard_condition_count() > 0 ||
    event_count > 0
  if !has_target {
    fill_wait_none(cmd)
    if timeout_ms < 0 {
      cmd_complete(cmd, RET_TIMEOUT)
    } else {
      group.spawn_bg(no_wait=true) <| () => {
        @async.sleep(timeout_ms)
        cmd_complete(cmd, RET_TIMEOUT)
      }
    }
    return
  }
  if event_count == 0 {
    group.spawn_bg(no_wait=true) <| () => {
      run_wait(
        cmd, waitset, sub_slots, guard_slots, service_slots, client_slots, timeout_ms,
      ) catch {
        err => {
          set_error(cmd, "RMW wait task failed: " + @debug.to_string(err))
          cmd_complete(cmd, RET_ERROR)
        }
      }
    }
  } else {
    group.spawn_bg(no_wait=true) <| () => {
      run_wait_with_events(
        state, cmd, waitset, sub_slots, guard_slots, service_slots, client_slots,
        event_ids, timeout_ms,
      ) catch {
        err => {
          set_error(cmd, "RMW wait task failed: " + @debug.to_string(err))
          cmd_complete(cmd, RET_ERROR)
        }
      }
    }
  }
}

///|
async fn run_wait(
  cmd : Int64,
  waitset : @runtime.WaitSet,
  sub_slots : Array[Int32],
  guard_slots : Array[Int32],
  service_slots : Array[Int32],
  client_slots : Array[Int32],
  timeout_ms : Int32,
) -> Unit {
  let result = if timeout_ms < 0 {
    waitset.wait()
  } else {
    waitset.wait(timeout_ms~)
  }
  match result {
    Ok(ready) => {
      let any = fill_wait_outputs(
        cmd,
        ready,
        sub_slots,
        guard_slots,
        service_slots,
        client_slots,
        [],
      )
      if any {
        cmd_complete(cmd, RET_OK)
      } else if ready.timed_out() {
        cmd_complete(cmd, RET_TIMEOUT)
      } else {
        cmd_complete(cmd, RET_OK)
      }
    }
    Err(error) =>
      match error.kind() {
        InvalidState => {
          fill_wait_none(cmd)
          cmd_complete(cmd, RET_TIMEOUT)
        }
        _ => fail_command(cmd, error)
      }
  }
}

///|
async fn run_wait_with_events(
  state : RmwState,
  cmd : Int64,
  waitset : @runtime.WaitSet,
  sub_slots : Array[Int32],
  guard_slots : Array[Int32],
  service_slots : Array[Int32],
  client_slots : Array[Int32],
  event_ids : Array[Int64],
  timeout_ms : Int32,
) -> Unit {
  let deadline : Int64? = if timeout_ms < 0 {
    None
  } else {
    Some(@async.now() + timeout_ms.to_int64())
  }
  while true {
    let event_ready : Array[Bool] = []
    for id in event_ids {
      event_ready.push(event_is_ready(state, id))
    }
    let check = match waitset.wait(timeout_ms=0) {
      Ok(result) => result
      Err(error) =>
        match error.kind() {
          InvalidState => {
            fill_wait_none(cmd)
            let mut any_event = false
            for i in 0..<event_ready.length() {
              if event_ready[i] {
                any_event = true
              }
              cmd_wait_event_ready(cmd, i, if event_ready[i] { 1 } else { 0 })
            }
            cmd_complete(cmd, if any_event { RET_OK } else { RET_TIMEOUT })
            return
          }
          _ => {
            fail_command(cmd, error)
            return
          }
        }
    }
    if fill_wait_outputs(
        cmd, check, sub_slots, guard_slots, service_slots, client_slots, event_ready,
      ) {
      cmd_complete(cmd, RET_OK)
      return
    }
    let wait_result = match deadline {
      Some(value) => {
        let left = value - @async.now()
        if left <= 0L {
          fill_wait_none(cmd)
          cmd_complete(cmd, RET_TIMEOUT)
          return
        }
        let wait_ms = if left > 2147483647L {
          2147483647
        } else {
          left.to_int()
        }
        waitset.wait(timeout_ms=wait_ms)
      }
      None => waitset.wait()
    }
    match wait_result {
      Ok(result) =>
        if result.timed_out() {
          let mut ready_now = false
          for id in event_ids {
            if event_is_ready(state, id) {
              ready_now = true
            }
          }
          if !ready_now {
            fill_wait_none(cmd)
            cmd_complete(cmd, RET_TIMEOUT)
            return
          }
        }
      Err(error) =>
        match error.kind() {
          InvalidState => {
            fill_wait_none(cmd)
            cmd_complete(cmd, RET_TIMEOUT)
            return
          }
          _ => {
            fail_command(cmd, error)
            return
          }
        }
    }
  }
}

///|
async fn handle_command(
  state : RmwState,
  group : @async.TaskGroup,
  cmd : Int64,
) -> Unit {
  match cmd_op(cmd) {
    OP_CREATE_NODE => cmd_create_node(state, group, cmd)
    OP_DESTROY_NODE => {
      close_node(state, cmd_arg(cmd, 0))
      cmd_complete(cmd, RET_OK)
    }
    OP_CREATE_PUBLISHER => cmd_create_publisher(state, cmd)
    OP_DESTROY_PUBLISHER => cmd_destroy_publisher(state, cmd)
    OP_PUBLISH => cmd_publish(state, cmd)
    OP_CREATE_SUBSCRIPTION => cmd_create_subscription(state, cmd)
    OP_DESTROY_SUBSCRIPTION => cmd_destroy_subscription(state, cmd)
    OP_TAKE => cmd_take(state, cmd)
    OP_CREATE_GUARD => cmd_create_guard(state, cmd)
    OP_DESTROY_GUARD => cmd_destroy_guard(state, cmd)
    OP_TRIGGER_GUARD => cmd_trigger_guard(state, cmd)
    OP_WAIT => handle_wait(state, group, cmd)
    OP_PUBLISHER_COUNT => cmd_publisher_count(state, cmd)
    OP_SUBSCRIPTION_COUNT => cmd_subscription_count(state, cmd)
    OP_GRAPH_NODE_NAMES => cmd_graph_node_names(state, cmd)
    OP_GRAPH_TOPICS => cmd_graph_topics(state, cmd)
    OP_GRAPH_SERVICES => cmd_graph_services(state, cmd)
    OP_TOPIC_ENDPOINTS => cmd_topic_endpoints(state, cmd)
    OP_COUNT_ENDPOINTS => cmd_count_endpoints(state, cmd)
    OP_TOPICS_BY_NODE => cmd_topics_by_node(state, cmd)
    OP_SERVICES_BY_NODE => cmd_services_by_node(state, cmd)
    OP_SHUTDOWN_CONTEXT => cmd_shutdown_context(state, cmd)
    OP_CREATE_SERVICE => cmd_create_service(state, cmd)
    OP_DESTROY_SERVICE => cmd_destroy_service(state, cmd)
    OP_CREATE_CLIENT => cmd_create_client(state, cmd)
    OP_DESTROY_CLIENT => cmd_destroy_client(state, cmd)
    OP_SEND_REQUEST => cmd_send_request(state, cmd)
    OP_TAKE_REQUEST => cmd_take_request(state, cmd)
    OP_SEND_RESPONSE => cmd_send_response(state, cmd)
    OP_TAKE_RESPONSE => cmd_take_response(state, cmd)
    OP_CLIENT_MATCHED_COUNT => cmd_client_matched_count(state, cmd)
    OP_CREATE_EVENT => cmd_create_event(state, cmd)
    OP_DESTROY_EVENT => cmd_destroy_event(state, cmd)
    OP_TAKE_EVENT => cmd_take_event(state, cmd)
    _ => fail_message(cmd, "unsupported RMW command")
  }
}

///|
async fn drain_commands(state : RmwState, group : @async.TaskGroup) -> Unit {
  while true {
    let cmd = pop_command()
    if cmd == 0L {
      break
    }
    handle_command(state, group, cmd) catch {
      err => {
        set_error(cmd, "RMW command failed: " + @debug.to_string(err))
        cmd_complete(cmd, RET_ERROR)
      }
    }
  }
}

///|
async fn loop_main() -> Unit {
  let fd = @raw_fd.RawFd(fd_from_int(wake_fd()))
  let buffer = FixedArray::make(64, b'\x00')
  let state = RmwState::new()
  defer loop_failed()
  @async.with_task_group(async fn(group) {
    loop_ready()
    while true {
      drain_commands(state, group)
      let n = fd.read_into_once(buffer.mut_view()) catch {
        _ => {
          @async.sleep(1)
          continue
        }
      }
      if n < 0 {
        continue
      }
      if n == 0 {
        break
      }
    }
  })
}
