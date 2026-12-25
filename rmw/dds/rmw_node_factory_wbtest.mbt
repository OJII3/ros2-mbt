///|
priv struct RmwFactoryPair {
  left_middleware : RosMiddleware
  right_middleware : RosMiddleware
  left_participant : RosParticipant
  right_participant : RosParticipant
  left_user_socket : @wire.Udp
  right_user_socket : @wire.Udp
  left_discovery_socket : @wire.Udp
  right_discovery_socket : @wire.Udp
}

///|
fn RmwFactoryPair::close(self : RmwFactoryPair) -> Unit {
  self.left_middleware.close()
  self.right_middleware.close()
  self.left_user_socket.close()
  self.right_user_socket.close()
  self.left_discovery_socket.close()
  self.right_discovery_socket.close()
}

///|
async fn rmw_factory_pair() -> RmwFactoryPair {
  let left_prefix = dispatch_test_prefix(0, 1)
  let right_prefix = dispatch_test_prefix(11, 10)
  let vendor_id = dispatch_test_vendor()
  let participant_id = @core.EntityId::new(b"prt", 0xC1).unwrap()
  let spdp_reader = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_READER,
  ).unwrap()
  let spdp_writer = @core.EntityId::new(
    b"\x00\x01\x00",
    @rtps_discovery.ENTITYID_SPDP_BUILTIN_PARTICIPANT_WRITER,
  ).unwrap()
  let left_discovery_socket = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  let right_discovery_socket = @wire.Udp::bind(
    @wire.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  let left_user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let right_user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let left_data = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(left_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    0,
  )
  left_data.add_metatraffic_unicast(
    left_discovery_socket.local_unicast_locator().unwrap(),
  )
  let right_data = @rtps_discovery.SpdpParticipantData::new(
    @core.Guid::new(right_prefix, participant_id),
    vendor_id,
    0,
    60,
    0,
    0,
  )
  right_data.add_metatraffic_unicast(
    right_discovery_socket.local_unicast_locator().unwrap(),
  )
  let left_session = @discovery.DiscoverySession::new({
    socket: left_discovery_socket,
    participant: left_data,
    reader_id: spdp_reader,
    writer_id: spdp_writer,
    destination: right_discovery_socket.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let right_session = @discovery.DiscoverySession::new({
    socket: right_discovery_socket,
    participant: right_data,
    reader_id: spdp_reader,
    writer_id: spdp_writer,
    destination: left_discovery_socket.local_addr(),
    first_sequence_number: 1L,
  }).unwrap()
  let left_participant = RosParticipant::from_discovery_session(
    left_session, left_user_socket,
  ).unwrap()
  let right_participant = RosParticipant::from_discovery_session(
    right_session, right_user_socket,
  ).unwrap()
  let left_middleware = RosMiddleware::new(
    left_participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  let right_middleware = RosMiddleware::new(
    right_participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  left_participant.announce_spdp_once().unwrap()
  right_participant.announce_spdp_once().unwrap()
  ignore(left_participant.receive_discovery_once().unwrap())
  ignore(right_participant.receive_discovery_once().unwrap())
  {
    left_middleware,
    right_middleware,
    left_participant,
    right_participant,
    left_user_socket,
    right_user_socket,
    left_discovery_socket,
    right_discovery_socket,
  }
}

///|
async fn rmw_factory_receive_until(
  participant : RosParticipant,
  predicate : (RosDiscoveryGraph) -> Bool,
  timeout_ms : Int32,
) -> Unit {
  ignore(
    @async.with_timeout_opt(timeout_ms, async fn() {
      while !predicate(participant.graph()) {
        ignore(participant.receive_discovery_once().unwrap())
      }
    }),
  )
  assert_true(predicate(participant.graph()))
}

///|
async fn[F : @rmw.NodeFactory] rmw_factory_create_publisher(
  factory : F,
  options : @rmw.PublisherOptions,
) -> Result[&@rmw.Publisher, @errors.RosError] {
  factory.create_publisher(options)
}

///|
async fn[F : @rmw.NodeFactory] rmw_factory_create_subscription(
  factory : F,
  options : @rmw.SubscriptionOptions,
) -> Result[&@rmw.Subscription, @errors.RosError] {
  factory.create_subscription(options)
}

///|
async fn[F : @rmw.NodeFactory] rmw_factory_create_client(
  factory : F,
  options : @rmw.ServiceOptions,
) -> Result[&@rmw.Client, @errors.RosError] {
  factory.create_client(options)
}

///|
async fn[F : @rmw.NodeFactory] rmw_factory_create_service(
  factory : F,
  options : @rmw.ServiceOptions,
) -> Result[&@rmw.Service, @errors.RosError] {
  factory.create_service(options)
}

///|
fn rmw_factory_topic_hash() -> String {
  "RIHS01_8888888888888888888888888888888888888888888888888888888888888888"
}

///|
fn rmw_factory_request_hash() -> String {
  "RIHS01_1111111111111111111111111111111111111111111111111111111111111111"
}

///|
fn rmw_factory_response_hash() -> String {
  "RIHS01_2222222222222222222222222222222222222222222222222222222222222222"
}

///|
fn rmw_factory_publisher_options(
  topic_name : String,
  type_name : String,
  qos : @rmw.Qos,
) -> @rmw.PublisherOptions {
  @rmw.PublisherOptions::new(
    topic_name,
    type_name,
    rmw_factory_topic_hash(),
    qos,
  )
}

///|
fn rmw_factory_subscription_options(
  topic_name : String,
  type_name : String,
  qos : @rmw.Qos,
) -> @rmw.SubscriptionOptions {
  @rmw.SubscriptionOptions::new(
    topic_name,
    type_name,
    rmw_factory_topic_hash(),
    qos,
  )
}

///|
fn rmw_factory_service_options(
  service_name : String,
  type_name : String,
  qos : @rmw.Qos,
) -> @rmw.ServiceOptions {
  @rmw.ServiceOptions::new(
    service_name,
    type_name,
    rmw_factory_request_hash(),
    rmw_factory_response_hash(),
    qos,
  )
}

///|
async test "rmw NodeFactory creates a publisher and rejects invalid options" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let initial_key = pair.left_participant.next_entity_key
  let initial_endpoints = pair.left_participant.local_endpoints().length()
  let invalid_options : Array[(@rmw.PublisherOptions, @errors.ErrorKind)] = [
    (
      rmw_factory_publisher_options(
        "/chatter",
        "std_msgs/msg/String",
        @rmw.Qos::reliable().with_data_representation([
          @rmw.DATA_REPRESENTATION_XCDR2,
        ]),
      ),
      Unsupported,
    ),
    (
      rmw_factory_publisher_options(
        "/chatter",
        "std_msgs/msg/String",
        @rmw.Qos::transient_local(),
      ),
      Unsupported,
    ),
    (
      rmw_factory_publisher_options(
        "",
        "std_msgs/msg/String",
        @rmw.Qos::reliable(),
      ),
      InvalidArgument,
    ),
    (
      rmw_factory_publisher_options(
        "/chatter",
        "std_msgs/String",
        @rmw.Qos::reliable(),
      ),
      InvalidArgument,
    ),
  ]
  for entry in invalid_options {
    let (options, expected_kind) = entry
    match rmw_factory_create_publisher(pair.left_middleware, options) {
      Err(error) => assert_eq(error.kind(), expected_kind)
      Ok(_) => fail("expected invalid publisher options to be rejected")
    }
    assert_eq(pair.left_participant.next_entity_key, initial_key)
    assert_eq(
      pair.left_participant.local_endpoints().length(),
      initial_endpoints,
    )
  }
  let publisher = rmw_factory_create_publisher(
    pair.left_middleware,
    rmw_factory_publisher_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(depth=5),
    ),
  ).unwrap()
  assert_eq(rmw_publisher_topic(publisher), "/chatter")
  assert_eq(rmw_publisher_type(publisher), "std_msgs/msg/String")
  assert_eq(rmw_publisher_hash(publisher), rmw_factory_topic_hash())
  assert_eq(rmw_publisher_qos(publisher).depth(), 5)
  assert_eq(
    pair.left_participant.local_endpoints().length(),
    initial_endpoints + 1,
  )
  let endpoint = pair.left_participant.local_endpoints()[initial_endpoints]
  assert_eq(endpoint.kind(), Publication)
  assert_eq(endpoint.type_hash(), Ok(Some(rmw_factory_topic_hash())))
  rmw_publisher_publish(publisher, b"hello").unwrap()
  rmw_publisher_close(publisher).unwrap()
  assert_eq(pair.left_participant.local_endpoints().length(), initial_endpoints)
  rmw_publisher_close(publisher).unwrap()
}

///|
async test "rmw NodeFactory publisher duplicate endpoint rolls back without a leak" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let options = rmw_factory_publisher_options(
    "/chatter",
    "std_msgs/msg/String",
    @rmw.Qos::reliable(),
  )
  let _first = rmw_factory_create_publisher(pair.left_middleware, options).unwrap()
  assert_eq(pair.left_participant.local_endpoints().length(), 1)
  pair.left_participant.next_entity_key = 1U
  match rmw_factory_create_publisher(pair.left_middleware, options) {
    Err(_) => ()
    Ok(_) => fail("expected duplicate endpoint registration to fail")
  }
  assert_eq(pair.left_participant.local_endpoints().length(), 1)
}

///|
async test "rmw NodeFactory subscription rejects invalid options before allocation" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let initial_key = pair.right_participant.next_entity_key
  let initial_endpoints = pair.right_participant.local_endpoints().length()
  let invalid_options : Array[(@rmw.SubscriptionOptions, @errors.ErrorKind)] = [
    (
      rmw_factory_subscription_options(
        "/chatter",
        "std_msgs/msg/String",
        @rmw.Qos::reliable().with_data_representation([
          @rmw.DATA_REPRESENTATION_XCDR2,
        ]),
      ),
      Unsupported,
    ),
    (
      rmw_factory_subscription_options(
        "/chatter",
        "std_msgs/msg/String",
        @rmw.Qos::transient_local(),
      ),
      Unsupported,
    ),
    (
      rmw_factory_subscription_options(
        "/chatter",
        "std_msgs/msg/String",
        @rmw.Qos::reliable().with_avoid_ros_namespace_conventions(true),
      ),
      Unsupported,
    ),
    (
      rmw_factory_subscription_options(
        "bad topic",
        "std_msgs/msg/String",
        @rmw.Qos::reliable(),
      ),
      InvalidArgument,
    ),
    (
      rmw_factory_subscription_options(
        "/chatter",
        "std_msgs/msg",
        @rmw.Qos::reliable(),
      ),
      InvalidArgument,
    ),
  ]
  for entry in invalid_options {
    let (options, expected_kind) = entry
    match rmw_factory_create_subscription(pair.right_middleware, options) {
      Err(error) => assert_eq(error.kind(), expected_kind)
      Ok(_) => fail("expected invalid subscription options to be rejected")
    }
    assert_eq(pair.right_participant.next_entity_key, initial_key)
    assert_eq(
      pair.right_participant.local_endpoints().length(),
      initial_endpoints,
    )
  }
}

///|
async test "rmw NodeFactory subscription takes a payload and closes its endpoint" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let subscription = rmw_factory_create_subscription(
    pair.right_middleware,
    rmw_factory_subscription_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(depth=5),
    ),
  ).unwrap()
  assert_eq(rmw_subscription_topic(subscription), "/chatter")
  assert_eq(rmw_subscription_type(subscription), "std_msgs/msg/String")
  assert_eq(pair.right_participant.local_endpoints().length(), 1)
  let endpoint = pair.right_participant.local_endpoints()[0]
  assert_eq(endpoint.kind(), Subscription)
  assert_eq(endpoint.type_hash(), Ok(Some(rmw_factory_topic_hash())))
  // Let the publisher side discover the subscription before creating its
  // publisher, so the publisher attaches the discovered subscription.
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) { graph.subscription_count() > 0 },
    2000,
  )
  let publisher = rmw_factory_create_publisher(
    pair.left_middleware,
    rmw_factory_publisher_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(depth=5),
    ),
  ).unwrap()
  rmw_publisher_publish(publisher, b"hello").unwrap()
  // The subscription was created before the publication was discovered; the
  // take path reconciles the newly discovered publication.
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) { graph.publication_count() > 0 },
    2000,
  )
  let payload = match
    @async.with_timeout(3000, async fn() { rmw_subscription_take(subscription) }) {
    Ok(Some(payload)) => payload
    Ok(None) => fail("the subscription returned no payload")
    Err(message) => fail(message.to_string())
  }
  assert_eq(payload, b"hello")
  rmw_subscription_close(subscription).unwrap()
  assert_eq(pair.right_participant.local_endpoints().length(), 0)
  match rmw_subscription_take(subscription) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a closed subscription must reject take")
  }
  rmw_subscription_close(subscription).unwrap()
  rmw_publisher_close(publisher).unwrap()
}

///|
async test "rmw NodeFactory service client and server round trip" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let client_options = rmw_factory_service_options(
    "/add_two_ints",
    "example_interfaces/srv/AddTwoInts",
    @rmw.Qos::services_default(),
  )
  let server_options = rmw_factory_service_options(
    "/add_two_ints",
    "example_interfaces/srv/AddTwoInts",
    @rmw.Qos::services_default(),
  )
  let mut client_result : Result[&@rmw.Client, @errors.RosError] = Err(
    @errors.RosError::invalid_state("client creation did not run"),
  )
  let mut server_result : Result[&@rmw.Service, @errors.RosError] = Err(
    @errors.RosError::invalid_state("server creation did not run"),
  )
  @async.with_timeout(5000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        client_result = rmw_factory_create_client(
          pair.left_middleware,
          client_options,
        )
      }
      group.spawn_bg() <| () => {
        server_result = rmw_factory_create_service(
          pair.right_middleware,
          server_options,
        )
      }
    }
  })
  let client = client_result.unwrap()
  let server = server_result.unwrap()
  let service = rmw_service_from_options(
    "/add_two_ints", "example_interfaces/srv/AddTwoInts",
  ).unwrap()
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) {
      find_service_request_endpoint(graph, service, Subscription) is Some(_) &&
      find_service_response_endpoint(graph, service, Publication) is Some(_)
    },
    2000,
  )
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) {
      find_service_request_endpoint(graph, service, Publication) is Some(_) &&
      find_service_response_endpoint(graph, service, Subscription) is Some(_)
    },
    2000,
  )
  assert_eq(rmw_client_service(client), "/add_two_ints")
  assert_eq(rmw_client_type(client), "example_interfaces/srv/AddTwoInts")
  assert_eq(rmw_service_name(server), "/add_two_ints")
  assert_eq(rmw_service_type(server), "example_interfaces/srv/AddTwoInts")
  let client_endpoints = pair.left_participant.local_endpoints()
  assert_eq(client_endpoints.length(), 2)
  assert_eq(client_endpoints[0].kind(), Publication)
  assert_eq(
    client_endpoints[0].type_hash(),
    Ok(Some(rmw_factory_request_hash())),
  )
  assert_eq(client_endpoints[1].kind(), Subscription)
  assert_eq(
    client_endpoints[1].type_hash(),
    Ok(Some(rmw_factory_response_hash())),
  )
  let server_endpoints = pair.right_participant.local_endpoints()
  assert_eq(server_endpoints.length(), 2)
  assert_eq(server_endpoints[0].kind(), Subscription)
  assert_eq(
    server_endpoints[0].type_hash(),
    Ok(Some(rmw_factory_request_hash())),
  )
  assert_eq(server_endpoints[1].kind(), Publication)
  assert_eq(
    server_endpoints[1].type_hash(),
    Ok(Some(rmw_factory_response_hash())),
  )
  let mut call_result : Result[Bytes, @errors.RosError] = Err(
    @errors.RosError::invalid_state("service call did not run"),
  )
  @async.with_timeout(5000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        while true {
          match pair.right_middleware.wait_datagram() {
            Ok(incoming) =>
              match pair.right_middleware.dispatch_incoming(incoming) {
                Ok(_) => ()
                Err(_) => break
              }
            Err(_) => break
          }
        }
      }
      group.spawn_bg(no_wait=true) <| () => {
        while true {
          match rmw_service_take(server) {
            Ok(Some(request)) =>
              match rmw_service_respond(server, request, b"response") {
                Ok(_) => ()
                Err(_) => break
              }
            Ok(None) => @async.pause()
            Err(_) => break
          }
        }
      }
      call_result = client.call(b"request")
    }
  })
  assert_eq(call_result.unwrap(), b"response")
  rmw_client_close(client).unwrap()
  rmw_service_close(server).unwrap()
  assert_eq(pair.left_participant.local_endpoints().length(), 0)
  assert_eq(pair.right_participant.local_endpoints().length(), 0)
}

///|
async test "rmw NodeFactory client and service reject invalid options" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let initial_key = pair.left_participant.next_entity_key
  let initial_endpoints = pair.left_participant.local_endpoints().length()
  let invalid_options : Array[(@rmw.ServiceOptions, @errors.ErrorKind)] = [
    (
      rmw_factory_service_options(
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        @rmw.Qos::services_default().with_data_representation([
          @rmw.DATA_REPRESENTATION_XCDR2,
        ]),
      ),
      Unsupported,
    ),
    (
      rmw_factory_service_options(
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        @rmw.Qos::transient_local(),
      ),
      Unsupported,
    ),
    (
      rmw_factory_service_options(
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        @rmw.Qos::best_effort(),
      ),
      Unsupported,
    ),
    (
      rmw_factory_service_options(
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        @rmw.Qos::new(Reliable, Volatile, KeepAll, 10),
      ),
      Unsupported,
    ),
    (
      rmw_factory_service_options(
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        @rmw.Qos::reliable(depth=5),
      ),
      Unsupported,
    ),
    (
      rmw_factory_service_options(
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        @rmw.Qos::services_default().with_deadline(
          @rmw.Duration::from_seconds(1),
        ),
      ),
      Unsupported,
    ),
    (
      rmw_factory_service_options(
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        @rmw.Qos::services_default().with_liveliness(ManualByNode),
      ),
      Unsupported,
    ),
    (
      rmw_factory_service_options(
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        @rmw.Qos::services_default().with_liveliness_lease_duration(
          @rmw.Duration::from_seconds(1),
        ),
      ),
      Unsupported,
    ),
    (
      rmw_factory_service_options(
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        @rmw.Qos::services_default().with_lifespan(
          @rmw.Duration::from_seconds(1),
        ),
      ),
      Unsupported,
    ),
    (
      rmw_factory_service_options(
        "",
        "example_interfaces/srv/AddTwoInts",
        @rmw.Qos::services_default(),
      ),
      InvalidArgument,
    ),
    (
      rmw_factory_service_options(
        "/add_two_ints",
        "example_interfaces/AddTwoInts",
        @rmw.Qos::services_default(),
      ),
      InvalidArgument,
    ),
    (
      rmw_factory_service_options(
        "/add_two_ints",
        "example_interfaces/msg/AddTwoInts",
        @rmw.Qos::services_default(),
      ),
      InvalidArgument,
    ),
  ]
  for entry in invalid_options {
    let (options, expected_kind) = entry
    match rmw_factory_create_client(pair.left_middleware, options) {
      Err(error) => assert_eq(error.kind(), expected_kind)
      Ok(_) => fail("expected invalid client options to be rejected")
    }
    match rmw_factory_create_service(pair.left_middleware, options) {
      Err(error) => assert_eq(error.kind(), expected_kind)
      Ok(_) => fail("expected invalid service options to be rejected")
    }
    assert_eq(pair.left_participant.next_entity_key, initial_key)
    assert_eq(
      pair.left_participant.local_endpoints().length(),
      initial_endpoints,
    )
  }
}

///|
async test "rmw NodeFactory publisher attaches subscriptions discovered after creation" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let publisher = rmw_factory_create_publisher(
    pair.left_middleware,
    rmw_factory_publisher_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(depth=5),
    ),
  ).unwrap()
  assert_eq(pair.left_participant.local_endpoints().length(), 1)
  let subscription = rmw_factory_create_subscription(
    pair.right_middleware,
    rmw_factory_subscription_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(depth=5),
    ),
  ).unwrap()
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) { graph.subscription_count() > 0 },
    2000,
  )
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) { graph.publication_count() > 0 },
    2000,
  )
  rmw_publisher_publish(publisher, b"late").unwrap()
  let payload = match
    @async.with_timeout(3000, async fn() { rmw_subscription_take(subscription) }) {
    Ok(Some(payload)) => payload
    Ok(None) => fail("the subscription returned no payload")
    Err(message) => fail(message.to_string())
  }
  assert_eq(payload, b"late")
  rmw_publisher_close(publisher).unwrap()
  rmw_subscription_close(subscription).unwrap()
  assert_eq(pair.left_participant.local_endpoints().length(), 0)
  assert_eq(pair.right_participant.local_endpoints().length(), 0)
}

///|
async test "rmw NodeFactory publisher close retries failed endpoint release" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let publisher = rmw_factory_create_publisher(
    pair.left_middleware,
    rmw_factory_publisher_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(),
    ),
  ).unwrap()
  assert_eq(pair.left_participant.local_endpoints().length(), 1)
  pair.left_participant.fail_endpoint_unregisters = 1
  match rmw_publisher_close(publisher) {
    Ok(_) => fail("publisher close succeeded despite injected failure")
    Err(error) => assert_eq(error.kind(), Io)
  }
  assert_eq(pair.left_participant.local_endpoints().length(), 1)
  rmw_publisher_close(publisher).unwrap()
  assert_eq(pair.left_participant.local_endpoints().length(), 0)
  rmw_publisher_close(publisher).unwrap()
}

///|
async test "rmw NodeFactory subscription close retries failed endpoint release" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let subscription = rmw_factory_create_subscription(
    pair.right_middleware,
    rmw_factory_subscription_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(),
    ),
  ).unwrap()
  assert_eq(pair.right_participant.local_endpoints().length(), 1)
  pair.right_participant.fail_endpoint_unregisters = 1
  match rmw_subscription_close(subscription) {
    Ok(_) => fail("subscription close succeeded despite injected failure")
    Err(error) => assert_eq(error.kind(), Io)
  }
  assert_eq(pair.right_participant.local_endpoints().length(), 1)
  match rmw_subscription_take(subscription) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a closed subscription must reject take")
  }
  rmw_subscription_close(subscription).unwrap()
  assert_eq(pair.right_participant.local_endpoints().length(), 0)
  rmw_subscription_close(subscription).unwrap()
}

///|
async test "rmw NodeFactory subscription wakes on delayed discovery during take" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let subscription = rmw_factory_create_subscription(
    pair.right_middleware,
    rmw_factory_subscription_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(depth=5),
    ),
  ).unwrap()
  let mut take_result : Result[Bytes?, @errors.RosError] = Err(
    @errors.RosError::invalid_state("subscription take did not run"),
  )
  let mut publisher_result : Result[&@rmw.Publisher, @errors.RosError] = Err(
    @errors.RosError::invalid_state("publisher creation did not run"),
  )
  @async.with_timeout(5000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        take_result = rmw_subscription_take(subscription)
      }
      @async.pause()
      let publisher = rmw_factory_create_publisher(
        pair.left_middleware,
        rmw_factory_publisher_options(
          "/chatter",
          "std_msgs/msg/String",
          @rmw.Qos::reliable(depth=5),
        ),
      ).unwrap()
      publisher_result = Ok(publisher)
      rmw_factory_receive_until(
        pair.left_participant,
        fn(graph) { graph.subscription_count() > 0 },
        2000,
      )
      rmw_factory_receive_until(
        pair.right_participant,
        fn(graph) { graph.publication_count() > 0 },
        2000,
      )
      rmw_publisher_publish(publisher, b"delayed").unwrap()
    }
  })
  let payload = match take_result {
    Ok(Some(payload)) => payload
    Ok(None) => fail("the subscription returned no payload")
    Err(message) => fail(message.to_string())
  }
  assert_eq(payload, b"delayed")
  rmw_publisher_close(publisher_result.unwrap()).unwrap()
  rmw_subscription_close(subscription).unwrap()
}

///|
async test "rmw NodeFactory subscription close wakes a blocked take" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let subscription = rmw_factory_create_subscription(
    pair.right_middleware,
    rmw_factory_subscription_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(),
    ),
  ).unwrap()
  let mut take_result : Result[Bytes?, @errors.RosError] = Err(
    @errors.RosError::invalid_state("subscription take did not run"),
  )
  let mut started = false
  let mut done = false
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        started = true
        take_result = rmw_subscription_take(subscription)
        done = true
      }
      while !started {
        @async.pause()
      }
      @async.sleep(20)
      assert_false(done)
      rmw_subscription_close(subscription).unwrap()
    }
  })
  match take_result {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a closed subscription must reject take")
  }
  assert_true(done)
  assert_eq(pair.right_participant.local_endpoints().length(), 0)
  rmw_subscription_close(subscription).unwrap()
}

///|
async test "rmw NodeFactory subscription close wakes a take waiting on an external pump" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let subscription = rmw_factory_create_subscription(
    pair.right_middleware,
    rmw_factory_subscription_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(),
    ),
  ).unwrap()
  pair.right_middleware.begin_external_user_pump()
  defer pair.right_middleware.end_external_user_pump()
  let mut take_result : Result[Bytes?, @errors.RosError] = Err(
    @errors.RosError::invalid_state("subscription take did not run"),
  )
  let mut started = false
  let mut done = false
  @async.with_timeout(3000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        started = true
        take_result = rmw_subscription_take(subscription)
        done = true
      }
      while !started {
        @async.pause()
      }
      @async.sleep(20)
      assert_false(done)
      rmw_subscription_close(subscription).unwrap()
    }
  })
  match take_result {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("a closed subscription must reject take")
  }
  assert_true(done)
  rmw_subscription_close(subscription).unwrap()
}

///|
async test "rmw NodeFactory subscription reconcile removes disappeared publications" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let options = rmw_factory_subscription_options(
    "/chatter",
    "std_msgs/msg/String",
    @rmw.Qos::reliable(depth=5),
  )
  let middleware_qos = MiddlewareQos::from_rmw(options.qos()).unwrap()
  let topic = rmw_topic_from_options(options.topic_name(), options.type_name()).unwrap()
  let reader_id = pair.right_middleware.allocate_endpoint_id(0x04).unwrap()
  pair.right_middleware
  .register_subscription(topic, options.type_hash(), middleware_qos, reader_id)
  .unwrap()
  let subscription = RmwSubscription::new(
    pair.right_middleware,
    topic,
    reader_id,
    options.type_hash(),
    middleware_qos,
  ).unwrap()
  subscription.reconcile().unwrap()
  assert_eq(subscription.readers.length(), 0)
  let publisher = rmw_factory_create_publisher(
    pair.left_middleware,
    rmw_factory_publisher_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(depth=5),
    ),
  ).unwrap()
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) { graph.publication_count() > 0 },
    2000,
  )
  subscription.reconcile().unwrap()
  assert_eq(subscription.readers.length(), 1)
  assert_eq(pair.right_middleware.dispatcher.route_count(), 1)
  rmw_publisher_close(publisher).unwrap()
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) { graph.publication_count() == 0 },
    2000,
  )
  subscription.reconcile().unwrap()
  assert_eq(subscription.readers.length(), 0)
  assert_eq(pair.right_middleware.dispatcher.route_count(), 0)
  subscription.close().unwrap()
  assert_eq(pair.right_participant.local_endpoints().length(), 0)
}

///|
async test "RmwSubscription flush re-buffers on close and aggregates dispatch errors" {
  let context = dispatch_test_participant()
  defer context.close()
  let middleware = RosMiddleware::new(
    context.participant,
    RosEndpointDispatcher::new_buffering_unmatched(),
    Mutex(),
  )
  let topic = @ros_types.RosTopic::from_name(
    "/flush", "std_msgs", "msg", "String",
  ).unwrap()
  let qos = MiddlewareQos::from_backend(@rtps_discovery.SedpQos::reliable())
  let reader_id = middleware.allocate_endpoint_id(0x04).unwrap()
  let subscription = RmwSubscription::new(middleware, topic, reader_id, "", qos).unwrap()
  let remote_prefix = dispatch_test_prefix(11, 10)
  let remote_writer_id = @core.EntityId::new(b"wrw", 0xC2).unwrap()
  let source_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer source_socket.close()
  let source = source_socket.local_addr()
  let messages : Array[@core.Message] = [
    @core.DataSubmessage::new(reader_id, remote_writer_id, 1L, b"one").to_message(
      remote_prefix,
      dispatch_test_vendor(),
    ),
    @core.DataSubmessage::new(reader_id, remote_writer_id, 2L, b"two").to_message(
      remote_prefix,
      dispatch_test_vendor(),
    ),
  ]
  let mut attempts = 0
  let _route = middleware.register_route(
    Reader,
    reader_id,
    @core.Guid::new(remote_prefix, remote_writer_id),
    async fn(_message, _source) {
      @async.pause()
      attempts += 1
      Err(@errors.RosError::io("injected dispatch failure"))
    },
    fn() {  },
  )
  for message in messages {
    middleware.buffer_pending_incoming({ message, source, })
  }
  subscription.flush_pending = true
  match subscription.flush_pending_incoming() {
    Ok(_) => fail("flush succeeded despite dispatch failures")
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_true(error.message().contains("injected dispatch failure"))
    }
  }
  assert_eq(attempts, 2)
  assert_eq(middleware.take_pending_incoming().length(), 0)
  for message in messages {
    middleware.buffer_pending_incoming({ message, source, })
  }
  subscription.flush_pending = true
  subscription.closed = true
  subscription.flush_pending_incoming().unwrap()
  assert_eq(middleware.take_pending_incoming().length(), 2)
  subscription.closed = false
  subscription.queued.push(b"stale")
  subscription.close().unwrap()
  assert_eq(subscription.queued.length(), 0)
  assert_true(subscription.closed)
}

///|
async test "factory service client and server round trip without an external pump" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  assert_true(
    pair.left_middleware.dispatch_ownership() is Dispatched(_, Some(_)),
  )
  assert_true(
    pair.right_middleware.dispatch_ownership() is Dispatched(_, Some(_)),
  )
  let mut client_result : Result[DdsServiceClient, @errors.RosError] = Err(
    @errors.RosError::invalid_state("client creation did not run"),
  )
  let mut server_result : Result[DdsServiceServer, @errors.RosError] = Err(
    @errors.RosError::invalid_state("server creation did not run"),
  )
  match
    @async.with_timeout_opt(5000, async fn() {
      @async.with_task_group() <| group => {
        group.spawn_bg() <| () => {
          client_result = pair.left_middleware.create_service_client(
            service,
            Some(rmw_factory_request_hash()),
            Some(rmw_factory_response_hash()),
            None,
            5000,
          )
        }
        group.spawn_bg() <| () => {
          server_result = pair.right_middleware.create_service_server(
            service,
            Some(rmw_factory_request_hash()),
            Some(rmw_factory_response_hash()),
            None,
            5000,
          )
        }
      }
    }) {
    Some(_) => ()
    None => fail("service endpoint creation timed out")
  }
  let client = client_result.unwrap()
  let server = server_result.unwrap()
  let mut call_result : Result[Bytes, @errors.RosError] = Err(
    @errors.RosError::invalid_state("service call did not run"),
  )
  let mut respond_result : Result[Unit, @errors.RosError] = Err(
    @errors.RosError::invalid_state("service response did not run"),
  )
  match
    @async.with_timeout_opt(5000, async fn() {
      @async.with_task_group() <| group => {
        group.spawn_bg() <| () => {
          call_result = match client.request(b"request") {
            Ok(identity) =>
              match client.receive_response(identity) {
                Ok((response, _)) => Ok(response)
                Err(message) => Err(message)
              }
            Err(message) => Err(message)
          }
        }
        group.spawn_bg() <| () => {
          respond_result = match server.receive_request() {
            Ok((request, identity, _)) =>
              if request == b"request" {
                server.respond(identity, b"response")
              } else {
                Err(
                  @errors.RosError::invalid_argument(
                    "unexpected service request payload",
                  ),
                )
              }
            Err(message) => Err(message)
          }
        }
      }
    }) {
    Some(_) => ()
    None => fail("service call timed out")
  }
  assert_eq(call_result.unwrap(), b"response")
  respond_result.unwrap()
  client.close().unwrap()
  server.close().unwrap()
  assert_eq(pair.left_participant.local_endpoints().length(), 0)
  assert_eq(pair.right_participant.local_endpoints().length(), 0)
}

///|
async test "rmw NodeFactory publisher reconcile removes disappeared subscriptions" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let options = rmw_factory_publisher_options(
    "/chatter",
    "std_msgs/msg/String",
    @rmw.Qos::reliable(depth=5),
  )
  let middleware_qos = MiddlewareQos::from_rmw(options.qos()).unwrap()
  let topic = rmw_topic_from_options(options.topic_name(), options.type_name()).unwrap()
  let writer_id = pair.left_middleware.allocate_endpoint_id(0x03).unwrap()
  let registration = pair.left_middleware
    .begin_publisher_registration(
      topic,
      options.type_hash(),
      middleware_qos,
      writer_id,
    )
    .unwrap()
  let publisher = registration.publisher
  let subscription = rmw_factory_create_subscription(
    pair.right_middleware,
    rmw_factory_subscription_options(
      "/chatter",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(depth=5),
    ),
  ).unwrap()
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) { graph.subscription_count() > 0 },
    2000,
  )
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) { graph.publication_count() > 0 },
    2000,
  )
  rmw_publisher_publish(publisher, b"first").unwrap()
  assert_eq(publisher.subscriber_count(), 1)
  assert_eq(pair.left_middleware.dispatcher.route_count(), 1)
  rmw_subscription_close(subscription).unwrap()
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) { graph.subscription_count() == 0 },
    2000,
  )
  rmw_publisher_publish(publisher, b"second").unwrap()
  assert_eq(publisher.subscriber_count(), 0)
  assert_eq(pair.left_middleware.dispatcher.route_count(), 0)
  registration.commit()
  rmw_publisher_close(publisher).unwrap()
  assert_eq(pair.left_participant.local_endpoints().length(), 0)
  assert_eq(pair.right_participant.local_endpoints().length(), 0)
}

///|
async test "rmw NodeFactory omits empty type hashes and rejects malformed hashes" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let publisher = rmw_factory_create_publisher(
    pair.left_middleware,
    @rmw.PublisherOptions::new(
      "/empty_hash_topic",
      "std_msgs/msg/String",
      "",
      @rmw.Qos::reliable(),
    ),
  ).unwrap()
  assert_eq(pair.left_participant.local_endpoints().length(), 1)
  assert_eq(pair.left_participant.local_endpoints()[0].type_hash(), Ok(None))
  let subscription = rmw_factory_create_subscription(
    pair.right_middleware,
    @rmw.SubscriptionOptions::new(
      "/empty_hash_topic",
      "std_msgs/msg/String",
      "",
      @rmw.Qos::reliable(),
    ),
  ).unwrap()
  assert_eq(pair.right_participant.local_endpoints().length(), 1)
  assert_eq(pair.right_participant.local_endpoints()[0].type_hash(), Ok(None))
  let initial_key = pair.left_participant.next_entity_key()
  let initial_endpoints = pair.left_participant.local_endpoints().length()
  match
    rmw_factory_create_publisher(
      pair.left_middleware,
      @rmw.PublisherOptions::new(
        "/malformed_hash_topic",
        "std_msgs/msg/String",
        "not-a-rihs01-hash",
        @rmw.Qos::reliable(),
      ),
    ) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("a malformed type hash must be rejected")
  }
  assert_eq(pair.left_participant.next_entity_key(), initial_key)
  assert_eq(pair.left_participant.local_endpoints().length(), initial_endpoints)
  rmw_publisher_close(publisher).unwrap()
  rmw_subscription_close(subscription).unwrap()
}

///|
async test "rmw NodeFactory rejects finite lifespan for topics and services" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let finite = @rmw.Duration::from_seconds(1)
  let initial_key = pair.left_participant.next_entity_key()
  let initial_endpoints = pair.left_participant.local_endpoints().length()
  let checks : Array[(@rmw.Qos, @rmw.PublisherOptions)] = [
    (
      @rmw.Qos::reliable().with_lifespan(finite),
      @rmw.PublisherOptions::new(
        "/lifespan_topic",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable().with_lifespan(finite),
      ),
    ),
  ]
  for entry in checks {
    let (qos, options) = entry
    match rmw_factory_create_publisher(pair.left_middleware, options) {
      Err(error) => {
        assert_eq(error.kind(), Unsupported)
        assert_true(error.message().contains("does not enforce lifespan"))
      }
      Ok(_) => fail("finite lifespan must be rejected for user topics")
    }
    match
      rmw_factory_create_subscription(
        pair.left_middleware,
        @rmw.SubscriptionOptions::new(
          "/lifespan_topic", "std_msgs/msg/String", "", qos,
        ),
      ) {
      Err(error) => {
        assert_eq(error.kind(), Unsupported)
        assert_true(error.message().contains("does not enforce lifespan"))
      }
      Ok(_) => fail("finite lifespan must be rejected for user subscriptions")
    }
    match
      rmw_factory_create_client(
        pair.left_middleware,
        @rmw.ServiceOptions::new(
          "/lifespan_service", "example_interfaces/srv/AddTwoInts", "", "", qos,
        ),
      ) {
      Err(error) => {
        assert_eq(error.kind(), Unsupported)
        assert_true(error.message().contains("does not enforce lifespan"))
      }
      Ok(_) => fail("finite lifespan must be rejected for service clients")
    }
    match
      rmw_factory_create_service(
        pair.left_middleware,
        @rmw.ServiceOptions::new(
          "/lifespan_service", "example_interfaces/srv/AddTwoInts", "", "", qos,
        ),
      ) {
      Err(error) => {
        assert_eq(error.kind(), Unsupported)
        assert_true(error.message().contains("does not enforce lifespan"))
      }
      Ok(_) => fail("finite lifespan must be rejected for service servers")
    }
  }
  assert_eq(pair.left_participant.next_entity_key(), initial_key)
  assert_eq(pair.left_participant.local_endpoints().length(), initial_endpoints)
}

///|
async test "rmw NodeFactory publisher applies QoS history limits to writers" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let history_topic = rmw_topic_from_options(
    "/history_topic", "std_msgs/msg/String",
  ).unwrap()
  let history_qos = MiddlewareQos::from_rmw(@rmw.Qos::reliable(depth=2)).unwrap()
  let history_writer_id = pair.left_middleware
    .allocate_endpoint_id(0x03)
    .unwrap()
  let history_registration = pair.left_middleware
    .begin_publisher_registration(
      history_topic,
      rmw_factory_topic_hash(),
      history_qos,
      history_writer_id,
    )
    .unwrap()
  let publisher = history_registration.publisher
  assert_true(publisher.writer.history_policy is KeepLast)
  assert_eq(publisher.writer.history_max_samples, 2)
  let keep_all_topic = rmw_topic_from_options(
    "/keep_all_topic", "std_msgs/msg/String",
  ).unwrap()
  let keep_all_qos = MiddlewareQos::from_rmw(
    @rmw.Qos::new(Reliable, Volatile, KeepAll, 10),
  ).unwrap()
  let keep_all_writer_id = pair.left_middleware
    .allocate_endpoint_id(0x03)
    .unwrap()
  let keep_all_registration = pair.left_middleware
    .begin_publisher_registration(
      keep_all_topic,
      rmw_factory_topic_hash(),
      keep_all_qos,
      keep_all_writer_id,
    )
    .unwrap()
  let keep_all_publisher = keep_all_registration.publisher
  assert_true(keep_all_publisher.writer.history_policy is KeepAll)
  assert_eq(
    keep_all_publisher.writer.history_max_samples,
    @core.RELIABLE_WRITER_DEFAULT_MAX_HISTORY_SAMPLES,
  )
  let subscription = rmw_factory_create_subscription(
    pair.right_middleware,
    rmw_factory_subscription_options(
      "/history_topic",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(depth=2),
    ),
  ).unwrap()
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) { graph.subscription_count() > 0 },
    2000,
  )
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) { graph.publication_count() > 0 },
    2000,
  )
  publisher.publish(b"one").unwrap()
  publisher.publish(b"two").unwrap()
  publisher.publish(b"three").unwrap()
  assert_eq(publisher.history_length(), 2)
  history_registration.commit()
  keep_all_registration.commit()
  publisher.close().unwrap()
  keep_all_publisher.close().unwrap()
  rmw_subscription_close(subscription).unwrap()
}

///|
async test "endpoint operations reject use after participant close" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let publisher = rmw_factory_create_publisher(
    pair.left_middleware,
    rmw_factory_publisher_options(
      "/closed_topic",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(),
    ),
  ).unwrap()
  let subscription = rmw_factory_create_subscription(
    pair.right_middleware,
    rmw_factory_subscription_options(
      "/closed_topic",
      "std_msgs/msg/String",
      @rmw.Qos::reliable(),
    ),
  ).unwrap()
  let client = rmw_factory_create_client(
    pair.left_middleware,
    rmw_factory_service_options(
      "/closed_service",
      "example_interfaces/srv/AddTwoInts",
      @rmw.Qos::services_default(),
    ),
  ).unwrap()
  let server = rmw_factory_create_service(
    pair.right_middleware,
    rmw_factory_service_options(
      "/closed_service",
      "example_interfaces/srv/AddTwoInts",
      @rmw.Qos::services_default(),
    ),
  ).unwrap()
  pair.right_participant.close()
  match rmw_subscription_take(subscription) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("subscription take succeeded after participant close")
  }
  match rmw_service_take(server) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("service take_request succeeded after participant close")
  }
  let identity = @core.SampleIdentity::new(
    @core.Guid::new(
      dispatch_test_prefix(2, 3),
      @core.EntityId::new(b"srq", 0xC7).unwrap(),
    ),
    1L,
  ).unwrap()
  match
    rmw_service_respond(
      server,
      @rmw.ServiceRequest::new(
        b"request",
        @rmw.RequestToken::new(identity.to_bytes()),
      ),
      b"response",
    ) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("service respond succeeded after participant close")
  }
  pair.left_participant.close()
  match rmw_publisher_publish(publisher, b"payload") {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("publisher publish succeeded after participant close")
  }
  match rmw_client_request(client, b"request") {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("client request succeeded after participant close")
  }
  match
    rmw_client_receive_response(
      client,
      @rmw.RequestToken::new(identity.to_bytes()),
    ) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("client receive_response succeeded after participant close")
  }
  rmw_publisher_close(publisher).unwrap()
  rmw_subscription_close(subscription).unwrap()
  rmw_client_close(client).unwrap()
  rmw_service_close(server).unwrap()
}

///|
async test "lazy service resolution is single-flight under concurrent first use" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let client = pair.left_middleware
    .create_service_client(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  let server = pair.right_middleware
    .create_service_server(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  let client_results : Array[Result[Bytes, @errors.RosError]] = []
  let server_results : Array[Result[Unit, @errors.RosError]] = []
  @async.with_timeout(5000, async fn() {
    @async.with_task_group() <| group => {
      for index in 0..<2 {
        let payload = if index == 0 { b"one" } else { b"two" }
        group.spawn_bg() <| () => {
          let result = match client.request(payload) {
            Ok(identity) =>
              match client.receive_response(identity) {
                Ok((response, _)) => Ok(response)
                Err(message) => Err(message)
              }
            Err(message) => Err(message)
          }
          client_results.push(result)
        }
      }
      for _ in 0..<2 {
        group.spawn_bg() <| () => {
          let result = match server.receive_request() {
            Ok((request, identity, _)) =>
              match server.respond(identity, b"response:" + request) {
                Ok(_) => Ok(())
                Err(message) => Err(message)
              }
            Err(message) => Err(message)
          }
          server_results.push(result)
        }
      }
    }
  })
  assert_eq(client_results.length(), 2)
  let mut saw_one = false
  let mut saw_two = false
  for result in client_results {
    let response = result.unwrap()
    if response == b"response:one" {
      saw_one = true
    } else if response == b"response:two" {
      saw_two = true
    } else {
      fail("service response was not correlated with its request")
    }
  }
  assert_true(saw_one && saw_two)
  assert_eq(server_results.length(), 2)
  for result in server_results {
    result.unwrap()
  }
  assert_eq(pair.left_middleware.dispatcher.route_count(), 2)
  assert_eq(pair.right_middleware.dispatcher.route_count(), 2)
  client.close().unwrap()
  server.close().unwrap()
}

///|
async test "lazy service server delivers a request arriving before the first receive or take" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let client = pair.left_middleware
    .create_service_client(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  let server = pair.right_middleware
    .create_service_server(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  let identity = client.request(b"request").unwrap()
  let (message, source) = @async.with_timeout(2000, async fn() {
    pair.right_participant.receive_user_message()
  }).unwrap()
  pair.right_middleware
  .dispatch_incoming(MiddlewareIncoming::new(message, source))
  .unwrap()
  let (payload, received_identity, _) = server.take_request().unwrap().unwrap()
  assert_eq(payload, b"request")
  assert_eq(received_identity, identity)
  assert_eq(pair.right_middleware.dispatcher.route_count(), 2)
  client.close().unwrap()
  server.close().unwrap()
}

///|
async test "lazy service server flushes buffered unmatched requests on resolution" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let client = pair.left_middleware
    .create_service_client(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  let server = pair.right_middleware
    .create_service_server(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  let server_reader_id = server.pending.unwrap().request_reader_id
  let client_writer_id = client.pending.unwrap().request_writer_id
  let message = @core.DataSubmessage::new(
    server_reader_id, client_writer_id, 1L, b"buffered",
  ).to_message(dispatch_test_prefix(0, 1), dispatch_test_vendor())
  pair.right_middleware.buffer_pending_incoming({
    message,
    source: pair.left_user_socket.local_addr(),
  })
  let (payload, _, _) = @async.with_timeout(2000, async fn() {
    server.receive_request()
  }).unwrap()
  assert_eq(payload, b"buffered")
  assert_eq(pair.right_middleware.dispatcher.route_count(), 2)
  client.close().unwrap()
  server.close().unwrap()
}

///|
async test "lazy service server flushes buffered unmatched requests on synchronous resolution" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let client = pair.left_middleware
    .create_service_client(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  let server = pair.right_middleware
    .create_service_server(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  let server_reader_id = server.pending.unwrap().request_reader_id
  let client_writer_id = client.pending.unwrap().request_writer_id
  let message = @core.DataSubmessage::new(
    server_reader_id, client_writer_id, 1L, b"buffered-sync",
  ).to_message(dispatch_test_prefix(0, 1), dispatch_test_vendor())
  pair.right_middleware.buffer_pending_incoming({
    message,
    source: pair.left_user_socket.local_addr(),
  })
  let (payload, _, _) = server.take_request().unwrap().unwrap()
  assert_eq(payload, b"buffered-sync")
  assert_eq(pair.right_middleware.dispatcher.route_count(), 2)
  client.close().unwrap()
  server.close().unwrap()
}

///|
fn rmw_factory_bundled_request_acknack(
  server_reader_id : @core.EntityId,
  client_writer_id : @core.EntityId,
  client_response_reader_id : @core.EntityId,
  server_response_writer_id : @core.EntityId,
  sequence : Int64,
  payload : Bytes,
) -> @core.Message {
  let message = @core.Message::new(
    @core.Header::new(dispatch_test_prefix(0, 1), dispatch_test_vendor()),
  )
  message.add(
    @core.DataSubmessage::new(
      server_reader_id, client_writer_id, sequence, payload,
    ).to_submessage(),
  )
  message.add(
    @core.AckNackSubmessage::new(
      client_response_reader_id,
      server_response_writer_id,
      1L,
      1U,
      [0x80000000U],
      1U,
    )
    .unwrap()
    .to_submessage(),
  )
  message
}

///|
async test "lazy service resolver runs once for bundled DATA and ACKNACK datagram" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let client = pair.left_middleware
    .create_service_client(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  let server = pair.right_middleware
    .create_service_server(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  let server_reader_id = server.pending.unwrap().request_reader_id
  let server_response_writer_id = server.pending.unwrap().response_writer_id
  let client_writer_id = client.pending.unwrap().request_writer_id
  let client_response_reader_id = client.pending.unwrap().response_reader_id
  let message = rmw_factory_bundled_request_acknack(
    server_reader_id, client_writer_id, client_response_reader_id, server_response_writer_id,
    1L, b"bundled",
  )
  let source = pair.left_user_socket.local_addr()
  // Dispatch before the server graph discovers the client endpoints so the
  // resolver cannot resolve yet and buffers the datagram for a later replay.
  pair.right_middleware
  .dispatch_incoming(MiddlewareIncoming::new(message, source))
  .unwrap()
  assert_eq(pair.right_middleware.dispatcher.pending_unmatched.length(), 1)
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  let (payload, _, _) = @async.with_timeout(2000, async fn() {
    server.receive_request()
  }).unwrap()
  assert_eq(payload, b"bundled")
  assert_eq(server.take_request().unwrap(), None)
  assert_eq(pair.right_middleware.dispatcher.pending_unmatched.length(), 0)
  client.close().unwrap()
  server.close().unwrap()
}

///|
async test "lazy service resolver avoids duplicate capacity failure for bundled DATA and ACKNACK datagram" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let client = pair.left_middleware
    .create_service_client(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  let server = pair.right_middleware
    .create_service_server(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  let server_reader_id = server.pending.unwrap().request_reader_id
  let server_response_writer_id = server.pending.unwrap().response_writer_id
  let client_writer_id = client.pending.unwrap().request_writer_id
  let client_response_reader_id = client.pending.unwrap().response_reader_id
  let source = pair.left_user_socket.local_addr()
  let queued = ROS_SERVICE_REQUEST_QUEUE_CAPACITY - 1
  for index in 0..<queued {
    let message = @core.DataSubmessage::new(
      server_reader_id,
      client_writer_id,
      (index + 1).to_int64(),
      b"queued",
    ).to_message(dispatch_test_prefix(0, 1), dispatch_test_vendor())
    pair.right_middleware
    .dispatch_incoming(MiddlewareIncoming::new(message, source))
    .unwrap()
  }
  assert_eq(pair.right_middleware.dispatcher.pending_unmatched.length(), queued)
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  let bundled = rmw_factory_bundled_request_acknack(
    server_reader_id,
    client_writer_id,
    client_response_reader_id,
    server_response_writer_id,
    ROS_SERVICE_REQUEST_QUEUE_CAPACITY.to_int64(),
    b"bundled",
  )
  // The resolver resolves synchronously on the first matching submessage. A
  // second invocation for the same datagram would re-check capacity against the
  // already queued sample and fail with a false CapacityExceeded.
  pair.right_middleware
  .dispatch_incoming(MiddlewareIncoming::new(bundled, source))
  .unwrap()
  assert_eq(pair.right_middleware.dispatcher.pending_unmatched.length(), 0)
  let middleware = server.middleware.unwrap()
  assert_eq(
    middleware.pending_requests.length(),
    ROS_SERVICE_REQUEST_QUEUE_CAPACITY,
  )
  assert_eq(middleware.control_pending, 1)
  let mut last = b""
  for _ in 0..<ROS_SERVICE_REQUEST_QUEUE_CAPACITY {
    let (payload, _, _) = server.take_request().unwrap().unwrap()
    last = payload
  }
  assert_eq(last, b"bundled")
  client.close().unwrap()
  server.close().unwrap()
}

///|
async test "lazy service sync resolution replays re-buffered mixed datagram asynchronously" {
  let pair = rmw_factory_pair()
  defer pair.close()
  let service = @ros_types.RosService::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts",
  ).unwrap()
  let client = pair.left_middleware
    .create_service_client(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  let server = pair.right_middleware
    .create_service_server(
      service,
      Some(rmw_factory_request_hash()),
      Some(rmw_factory_response_hash()),
      None,
      5000,
    )
    .unwrap()
  let server_reader_id = server.pending.unwrap().request_reader_id
  let client_writer_id = client.pending.unwrap().request_writer_id
  let source = pair.left_user_socket.local_addr()
  let mixed = @core.Message::new(
    @core.Header::new(dispatch_test_prefix(0, 1), dispatch_test_vendor()),
  )
  mixed.add(
    @core.DataSubmessage::new(server_reader_id, client_writer_id, 1L, b"first").to_submessage(),
  )
  mixed.add(
    @core.HeartbeatSubmessage::new(
      server_reader_id, client_writer_id, 1L, 1L, 1U,
    )
    .unwrap()
    .to_submessage(),
  )
  pair.right_middleware
  .dispatch_incoming(MiddlewareIncoming::new(mixed, source))
  .unwrap()
  assert_eq(pair.right_middleware.dispatcher.pending_unmatched.length(), 1)
  rmw_factory_receive_until(
    pair.left_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  rmw_factory_receive_until(
    pair.right_participant,
    fn(graph) {
      graph.publication_count() > 0 && graph.subscription_count() > 0
    },
    2000,
  )
  let trigger = @core.DataSubmessage::new(
    server_reader_id, client_writer_id, 2L, b"second",
  ).to_message(dispatch_test_prefix(0, 1), dispatch_test_vendor())
  pair.right_middleware
  .dispatch_incoming(MiddlewareIncoming::new(trigger, source))
  .unwrap()
  assert_eq(pair.right_middleware.dispatcher.pending_unmatched.length(), 0)
  assert_eq(server.middleware.unwrap().pending_requests.length(), 2)
  let (first, _, _) = server.take_request().unwrap().unwrap()
  let (second, _, _) = server.take_request().unwrap().unwrap()
  assert_eq(first, b"first")
  assert_eq(second, b"second")
  client.close().unwrap()
  server.close().unwrap()
}
