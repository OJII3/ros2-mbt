///|
const TOPIC_DISCOVERY_TIMEOUT_MS : Int32 = 10_000

///|
const TOPIC_DISCOVERY_SETTLE_TIMEOUT_MS : Int32 = 5_000

///|
const TOPIC_DISCOVERY_QUIET_POLL_MS : Int32 = 250

///|
async fn discover_publication(
  participant : @transport.RosParticipant,
  topic : @ros.RosTopic,
) -> Result[@rtps.SedpEndpointData, @errors.RosError] {
  let publication = match
    participant.wait_for_topic_endpoint(
      topic,
      Publication,
      timeout_ms=TOPIC_DISCOVERY_TIMEOUT_MS,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let deadline = @async.now() + TOPIC_DISCOVERY_SETTLE_TIMEOUT_MS.to_int64()
  let mut quiet_periods = 0
  let mut graph_publisher_count = 0
  while (graph_publisher_count == 0 || quiet_periods < 12) &&
        @async.now() < deadline {
    graph_publisher_count = participant.ros_discovery_publisher_count()
    match
      @async.with_timeout_opt(TOPIC_DISCOVERY_QUIET_POLL_MS, async fn() {
        participant.receive_discovery_once()
      }) {
      None => quiet_periods += 1
      Some(Ok(_)) =>
        if participant.ros_discovery_publisher_count() > graph_publisher_count {
          quiet_periods = 0
          graph_publisher_count = participant.ros_discovery_publisher_count()
        }
      Some(Err(message)) => return Err(message)
    }
  }
  Ok(publication)
}

///|
fn decode_wide_string(payload : Bytes) -> Result[String, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  reader.read_wstring()
}

///|
async fn receive_wide_strings(
  topic : @ros.RosTopic,
  socket : @transport.Udp,
  prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  reader_id : @rtps.EntityId,
  publication : @rtps.SedpEndpointData,
) -> Unit {
  let subscription = match
    @transport.ReliableRosSubscription::new_for_publication({
      topic,
      socket,
      guid_prefix: prefix,
      vendor_id,
      reader_id,
      publication,
    }) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  for _ in 0..<5 {
    let (payload, _) = match subscription.receive() {
      Ok(value) => value
      Err(message) => {
        println(message.to_string())
        return
      }
    }
    let value = match decode_wide_string(payload) {
      Ok(value) => value
      Err(message) => {
        println(message.to_string())
        return
      }
    }
    println(value)
  }
}

///|
async fn receive_best_effort_wide_strings(
  topic : @ros.RosTopic,
  socket : @transport.Udp,
  prefix : @rtps.GuidPrefix,
  reader_id : @rtps.EntityId,
  publication : @rtps.SedpEndpointData,
) -> Unit {
  let subscription = match
    @transport.RosSubscription::new_for_publication(
      topic,
      socket,
      reader_id,
      publication,
      participant_prefix=prefix,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  for _ in 0..<5 {
    let (payload, _) = match subscription.receive() {
      Ok(value) => value
      Err(message) => {
        println(message.to_string())
        return
      }
    }
    let value = match decode_wide_string(payload) {
      Ok(value) => value
      Err(message) => {
        println(message.to_string())
        return
      }
    }
    println(value)
  }
}

///|
async fn main {
  let config = match @config.load() {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let prefix = match
    @rtps.GuidPrefix::from_array([
      0x4D, 0x42, 0x54, 0x52, 0x50, 0x53, 0, 0, 0, 0, 0, 45,
    ]) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let vendor_id = @rtps.VendorId::new(1, 15)
  let topic = match
    @ros.RosTopic::from_name(
      "/wide_chatter", "example_interfaces", "msg", "WString",
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let reader_id = match @rtps.EntityId::new(b"\x00\x00\x2D", 0x04) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let participant = match
    @transport.RosParticipant::new_ddsi(
      {
        guid_prefix: prefix,
        vendor_id,
        domain_id: config.domain_id,
        participant_id: 45U,
        ip: config.ip,
        lease_seconds: 60,
        first_sequence_number: 1L,
      },
      multicast_interface?=config.multicast_interface,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  match participant.set_ros_node_identity("/demo", "moon_wstring_listener") {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  let qos = @rtps.SedpQos::new(
    @rtps.RELIABILITY_BEST_EFFORT,
    @rtps.DURABILITY_VOLATILE,
    @rtps.HISTORY_KEEP_LAST,
    10,
  )
  match participant.register_default_ros_discovery_info() {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match
    participant.register_topic_endpoint(
      topic,
      Subscription,
      reader_id,
      qos,
      type_hash="RIHS01_32033e06d9dfe5468c5d6e1dc8b7a23c8910bad071cfd4e151a951d580e68dd8",
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  let mut discovered_publication : Result[
    @rtps.SedpEndpointData,
    @errors.RosError,
  ] = Err(@errors.RosError::invalid_state("publication discovery did not run"))
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      match participant.announce_spdp_forever(1000) {
        Ok(_) => ()
        Err(message) => fail(message.to_string())
      }
    }
    discovered_publication = discover_publication(participant, topic)
  }
  let publication = match discovered_publication {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  let graph_info = match
    participant.participant_entities_info("/demo", "moon_wstring_listener") {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  for _ in 0..<3 {
    match participant.publish_ros_discovery_info(graph_info) {
      Ok(_) => ()
      Err(message) => {
        println(message.to_string())
        participant.close()
        return
      }
    }
    @async.sleep(250)
  }
  let is_reliable = match publication.qos() {
    Ok(qos) => qos.reliability() == @rtps.RELIABILITY_RELIABLE
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  let (discovery, user_socket) = match participant.into_parts() {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  discovery.close()
  if is_reliable {
    receive_wide_strings(
      topic, user_socket, prefix, vendor_id, reader_id, publication,
    )
  } else {
    receive_best_effort_wide_strings(
      topic, user_socket, prefix, reader_id, publication,
    )
  }
  user_socket.close()
}
