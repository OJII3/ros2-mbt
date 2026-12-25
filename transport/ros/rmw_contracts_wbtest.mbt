///|
priv struct RmwContractNode {
  node : RosNode
  participant : @rmw_dds.RosParticipant
  discovery_socket : @rmw_dds.Udp
  user_socket : @rmw_dds.Udp
}

///|
async fn rmw_contract_node(
  prefix_bytes : Array[Byte],
  name : String,
) -> RmwContractNode {
  let prefix = @rmw_dds.GuidPrefix::from_array(prefix_bytes).unwrap()
  let participant_data = @rmw_dds.new_ddsi_participant({
    guid_prefix: prefix,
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
  let participant = @rmw_dds.RosParticipant::from_sockets(
    @rmw_dds.RosParticipantSocketConfig::new(
      discovery_socket~,
      user_socket~,
      participant=participant_data,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  let node = RosNode::new(participant, "/rmw_contract", name).unwrap()
  { node, participant, discovery_socket, user_socket, }
}

///|
fn RmwContractNode::close(self : RmwContractNode) -> Unit {
  self.node.close()
  self.user_socket.close()
  self.discovery_socket.close()
}

///|
async fn rmw_contract_create_publisher(
  node : &@rmw.Node,
  options : @rmw.PublisherOptions,
) -> Result[&@rmw.Publisher, @errors.RosError] {
  @rmw.NodeFactory::create_publisher(node, options)
}

///|
async fn rmw_contract_create_subscription(
  node : &@rmw.Node,
  options : @rmw.SubscriptionOptions,
) -> Result[&@rmw.Subscription, @errors.RosError] {
  @rmw.NodeFactory::create_subscription(node, options)
}

///|
async fn rmw_contract_create_client(
  node : &@rmw.Node,
  options : @rmw.ServiceOptions,
) -> Result[&@rmw.Client, @errors.RosError] {
  @rmw.NodeFactory::create_client(node, options)
}

///|
async fn rmw_contract_create_service(
  node : &@rmw.Node,
  options : @rmw.ServiceOptions,
) -> Result[&@rmw.Service, @errors.RosError] {
  @rmw.NodeFactory::create_service(node, options)
}

///|
async test "generic RMW contracts create endpoints, move payloads, and close" {
  let talker = rmw_contract_node(
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11],
    "talker",
  )
  defer talker.close()
  let listener = rmw_contract_node(
    [11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0],
    "listener",
  )
  defer listener.close()
  let talker_node : &@rmw.Node = talker.node
  let listener_node : &@rmw.Node = listener.node

  let topic_name = "/rmw_contract_chatter"
  let type_name = "std_msgs/msg/String"
  let qos = @rmw.Qos::reliable(depth=4)
  let publisher = rmw_contract_create_publisher(
    talker_node,
    @rmw.PublisherOptions::new(topic_name, type_name, "", qos),
  ).unwrap()
  assert_eq(@rmw.Publisher::topic_name(publisher), topic_name)
  assert_eq(@rmw.Publisher::type_name(publisher), type_name)
  assert_eq(@rmw.Publisher::type_hash(publisher), "")
  assert_eq(@rmw.Publisher::qos(publisher), qos)

  let subscription = rmw_contract_create_subscription(
    listener_node,
    @rmw.SubscriptionOptions::new(topic_name, type_name, "", qos),
  ).unwrap()
  assert_eq(@rmw.Subscription::topic_name(subscription), topic_name)
  assert_eq(@rmw.Subscription::type_name(subscription), type_name)
  assert_eq(@rmw.Subscription::type_hash(subscription), "")
  assert_eq(@rmw.Subscription::qos(subscription), qos)

  for endpoint in talker.participant.local_endpoints() {
    if endpoint.topic_name() == "rt/rmw_contract_chatter" {
      listener.node.handle_discovery_event(Publication(endpoint)).unwrap()
    }
  }
  for endpoint in listener.participant.local_endpoints() {
    if endpoint.topic_name() == "rt/rmw_contract_chatter" {
      talker.node.handle_discovery_event(Subscription(endpoint)).unwrap()
    }
  }

  let executor = Executor::new()
  executor.add_node(talker.node).unwrap()
  executor.add_node(listener.node).unwrap()
  let mut received : Bytes? = None
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => { ignore(executor.spin()) }
      while !executor.is_running() {
        @async.sleep(1)
      }
      @rmw.Publisher::publish(publisher, b"contract-payload").unwrap()
      received = @rmw.Subscription::take(subscription).unwrap()
      executor.shutdown()
    }
  })
  assert_eq(received, Some(b"contract-payload"))

  let service_name = "/rmw_contract_service"
  let service_type = "std_srvs/srv/Empty"
  let service_qos = @rmw.Qos::services_default()
  let client = rmw_contract_create_client(
    talker_node,
    @rmw.ServiceOptions::new(service_name, service_type, "", "", service_qos),
  ).unwrap()
  assert_eq(@rmw.Client::service_name(client), service_name)
  assert_eq(@rmw.Client::type_name(client), service_type)
  assert_eq(@rmw.Client::qos(client), service_qos)
  let server = rmw_contract_create_service(
    listener_node,
    @rmw.ServiceOptions::new(service_name, service_type, "", "", service_qos),
  ).unwrap()
  assert_eq(@rmw.Service::service_name(server), service_name)
  assert_eq(@rmw.Service::type_name(server), service_type)
  assert_eq(@rmw.Service::qos(server), service_qos)

  @rmw.Node::set_node_identity(talker_node, "renamed_talker", "/rmw_contract").unwrap()
  let graph = @rmw.Node::graph(talker_node)
  assert_true(
    graph
    .node_names()
    .any(fn(node) {
      node.name() == "renamed_talker" &&
      node.node_namespace() == "/rmw_contract"
    }),
  )

  @rmw.Publisher::close(publisher).unwrap()
  @rmw.Subscription::close(subscription).unwrap()
  @rmw.Client::close(client).unwrap()
  @rmw.Service::close(server).unwrap()

  let closed_take = @async.with_timeout(500, () => {
    @rmw.Subscription::take(subscription)
  })
  match closed_take {
    Err(_) => ()
    Ok(_) => fail("expected take after close to fail")
  }

  let pending_subscription = rmw_contract_create_subscription(
    listener_node,
    @rmw.SubscriptionOptions::new("/rmw_contract_pending", type_name, "", qos),
  ).unwrap()
  @rmw.Node::close(talker_node).unwrap()
  @rmw.Node::close(listener_node).unwrap()
  let node_closed_take = @async.with_timeout(500, () => {
    @rmw.Subscription::take(pending_subscription)
  })
  match node_closed_take {
    Err(_) => ()
    Ok(_) => fail("expected take after node close to fail")
  }
}

///|
async test "generic RMW subscription take pumps the participant without an Executor" {
  let talker = rmw_contract_node(
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11],
    "pump_talker",
  )
  defer talker.close()
  let listener = rmw_contract_node(
    [11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0],
    "pump_listener",
  )
  defer listener.close()
  let talker_node : &@rmw.Node = talker.node
  let listener_node : &@rmw.Node = listener.node

  let topic_name = "/rmw_contract_pump"
  let type_name = "std_msgs/msg/String"
  let qos = @rmw.Qos::reliable(depth=4)
  let publisher = rmw_contract_create_publisher(
    talker_node,
    @rmw.PublisherOptions::new(topic_name, type_name, "", qos),
  ).unwrap()
  let subscription = rmw_contract_create_subscription(
    listener_node,
    @rmw.SubscriptionOptions::new(topic_name, type_name, "", qos),
  ).unwrap()
  for endpoint in talker.participant.local_endpoints() {
    if endpoint.topic_name() == "rt/rmw_contract_pump" {
      listener.node.handle_discovery_event(Publication(endpoint)).unwrap()
    }
  }
  for endpoint in listener.participant.local_endpoints() {
    if endpoint.topic_name() == "rt/rmw_contract_pump" {
      talker.node.handle_discovery_event(Subscription(endpoint)).unwrap()
    }
  }

  let mut received : Result[Bytes?, @errors.RosError] = Err(
    @errors.RosError::invalid_state("subscription take did not run"),
  )
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        received = @rmw.Subscription::take(subscription)
      }
      @async.sleep(10)
      @rmw.Publisher::publish(publisher, b"pump-payload").unwrap()
    }
  })
  assert_eq(received, Ok(Some(b"pump-payload")))

  @rmw.Publisher::close(publisher).unwrap()
  @rmw.Subscription::close(subscription).unwrap()
}
