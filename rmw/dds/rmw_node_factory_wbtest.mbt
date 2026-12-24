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
        "/chatter",
        "std_msgs/msg/String",
        @rmw.Qos::reliable().with_lifespan(@rmw.Duration::from_seconds(1)),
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
  let subscription = RmwSubscription::new(middleware, topic, reader_id, qos).unwrap()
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
  let mut client_result : Result[RosServiceClient, @errors.RosError] = Err(
    @errors.RosError::invalid_state("client creation did not run"),
  )
  let mut server_result : Result[RosServiceServer, @errors.RosError] = Err(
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
