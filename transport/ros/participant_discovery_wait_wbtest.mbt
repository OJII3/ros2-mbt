///|
async fn wait_test_participant() -> Result[
  (
    @rmw_dds.RosParticipant,
    @rmw_dds.Udp,
    @rmw_dds.Udp,
    @socket.Addr,
    @rmw_dds.GuidPrefix,
  ),
  @errors.RosError,
] {
  let local_prefix = @rmw_dds.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @rmw_dds.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let participant_data = @rmw_dds.new_ddsi_participant({
    guid_prefix: local_prefix,
    vendor_id: @rmw_dds.VendorId::new(1, 15),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @rmw_dds.Udp::bind(
    @rmw_dds.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  let user_socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let sender = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let participant = match
    @rmw_dds.RosParticipant::from_sockets(
      @rmw_dds.RosParticipantSocketConfig::new(
        discovery_socket~,
        user_socket~,
        participant=participant_data,
        domain_id=0,
        first_sequence_number=1L,
      ),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(
    (
      participant,
      sender,
      user_socket,
      discovery_socket.local_addr(),
      remote_prefix,
    ),
  )
}

///|
async test "discovery wait times out promptly and remains usable" {
  let (participant, sender, user_socket, destination, remote_prefix) = match
    wait_test_participant() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let started = @async.now()
  match
    participant.wait_for_discovery(
      fn(graph) { graph.participant_count() > 0 },
      timeout_ms=60,
    ) {
    Ok(_) => fail("discovery wait succeeded without any peer")
    Err(message) => {
      assert_eq(message.kind(), Timeout)
      assert_true(message.to_string().contains("timed out after 60 ms"))
    }
  }
  assert_true(@async.now() - started < 1000L)
  let publication = @rmw_dds.SedpEndpointData::new(
    Publication,
    @rmw_dds.Guid::new(
      remote_prefix,
      @rmw_dds.EntityId::new(b"pub", 0xC2).unwrap(),
    ),
    "rt/after_timeout",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  send_data(
    sender,
    publication
    .to_data_submessage(
      @rmw_dds.SedpEndpointKind::Publication.builtin_reader_id(),
      @rmw_dds.SedpEndpointKind::Publication.builtin_writer_id(),
      1L,
      vendor_id=@rmw_dds.VendorId::new(1, 15),
    )
    .unwrap(),
    remote_prefix,
    @rmw_dds.VendorId::new(1, 15),
    destination,
  ).unwrap()
  let graph = match
    participant.wait_for_discovery(
      fn(graph) { graph.publication_count() > 0 },
      timeout_ms=1000,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(graph.publication_count(), 1)
  assert_eq(graph.publications()[0].topic_name(), "rt/after_timeout")
  participant.close()
  user_socket.close()
  sender.close()
}

///|
async test "concurrent discovery waiters share graph updates without stealing events" {
  let (participant, sender, user_socket, destination, remote_prefix) = match
    wait_test_participant() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let vendor_id = @rmw_dds.VendorId::new(1, 15)
  let publication = @rmw_dds.SedpEndpointData::new(
    Publication,
    @rmw_dds.Guid::new(
      remote_prefix,
      @rmw_dds.EntityId::new(b"pub", 0xC2).unwrap(),
    ),
    "rt/topic_a",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let subscription = @rmw_dds.SedpEndpointData::new(
    Subscription,
    @rmw_dds.Guid::new(
      remote_prefix,
      @rmw_dds.EntityId::new(b"sub", 0xC7).unwrap(),
    ),
    "rt/topic_b",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let mut publication_waiter_a = false
  let mut publication_waiter_b = false
  let mut subscription_waiter = false
  @async.with_task_group() <| group => {
    group.spawn_bg() <| () => {
      match
        participant.wait_for_discovery(
          fn(graph) {
            graph
            .find_publications("rt/topic_a", "std_msgs::msg::dds_::String_")
            .length() >
            0
          },
          timeout_ms=1000,
        ) {
        Ok(_) => publication_waiter_a = true
        Err(message) => fail(message.to_string())
      }
    }
    group.spawn_bg() <| () => {
      match
        participant.wait_for_discovery(
          fn(graph) {
            graph
            .find_publications("rt/topic_a", "std_msgs::msg::dds_::String_")
            .length() >
            0
          },
          timeout_ms=1000,
        ) {
        Ok(_) => publication_waiter_b = true
        Err(message) => fail(message.to_string())
      }
    }
    group.spawn_bg() <| () => {
      match
        participant.wait_for_discovery(
          fn(graph) {
            graph
            .find_subscriptions("rt/topic_b", "std_msgs::msg::dds_::String_")
            .length() >
            0
          },
          timeout_ms=1000,
        ) {
        Ok(_) => ()
        Err(message) => fail(message.to_string())
      }
      subscription_waiter = true
    }
    group.spawn_bg() <| () => {
      @async.sleep(20)
      send_data(
        sender,
        publication
        .to_data_submessage(
          @rmw_dds.SedpEndpointKind::Publication.builtin_reader_id(),
          @rmw_dds.SedpEndpointKind::Publication.builtin_writer_id(),
          1L,
          vendor_id~,
        )
        .unwrap(),
        remote_prefix,
        vendor_id,
        destination,
      ).unwrap()
      send_data(
        sender,
        subscription
        .to_data_submessage(
          @rmw_dds.SedpEndpointKind::Subscription.builtin_reader_id(),
          @rmw_dds.SedpEndpointKind::Subscription.builtin_writer_id(),
          1L,
          vendor_id~,
        )
        .unwrap(),
        remote_prefix,
        vendor_id,
        destination,
      ).unwrap()
    }
  }
  assert_true(publication_waiter_a)
  assert_true(publication_waiter_b)
  assert_true(subscription_waiter)
  assert_eq(participant.graph().publication_count(), 1)
  assert_eq(participant.graph().subscription_count(), 1)
  participant.close()
  user_socket.close()
  sender.close()
}

///|
async test "service and parameter endpoint discovery report clear timeouts" {
  let (participant, sender, user_socket, _, _) = match wait_test_participant() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let action = @ros_types.RosAction::from_name(
    "/fibonacci", "example_interfaces", "Fibonacci",
  ).unwrap()
  let started = @async.now()
  match RosActionEndpoints::discover(participant, action, timeout_ms=50) {
    Ok(_) => fail("action discovery succeeded without any peer")
    Err(message) => {
      assert_eq(message.kind(), Timeout)
      assert_true(
        message
        .to_string()
        .contains("timed out waiting for ROS action endpoints"),
      )
    }
  }
  assert_true(@async.now() - started < 1000L)
  match RosParameterEndpoints::discover(participant, "/node", timeout_ms=50) {
    Ok(_) => fail("parameter discovery succeeded without any peer")
    Err(message) => {
      assert_eq(message.kind(), Timeout)
      assert_true(
        message
        .to_string()
        .contains("timed out waiting for ROS parameter endpoints"),
      )
    }
  }
  participant.close()
  user_socket.close()
  sender.close()
}
