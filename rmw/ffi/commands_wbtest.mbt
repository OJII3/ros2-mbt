///|
extern "C" fn test_cmd_new(op : Int32) -> Int64 = "mbt_rmw_cmd_new"

///|
extern "C" fn test_cmd_free(cmd : Int64) -> Unit = "mbt_rmw_cmd_free"

///|
extern "C" fn test_cmd_run(cmd : Int64) -> Int32 = "mbt_rmw_cmd_run"

///|
priv struct FakeCommandSource {
  opcode : Int32
  args : Array[Int64]
  in_str : Array[Bytes]
  in_bytes : Array[Bytes]
  mut wait_subs : Array[Int64]
  mut wait_guards : Array[Int64]
  mut wait_services : Array[Int64]
  mut wait_clients : Array[Int64]
  mut wait_events : Array[Int64]
  mut str_reads : Int32
  mut byte_reads : Int32
}

///|
fn fake_source(opcode : Int32) -> FakeCommandSource {
  {
    opcode,
    args: Array::make(24, 0L),
    in_str: Array::make(8, b""),
    in_bytes: Array::make(4, b""),
    wait_subs: [],
    wait_guards: [],
    wait_services: [],
    wait_clients: [],
    wait_events: [],
    str_reads: 0,
    byte_reads: 0,
  }
}

///|
impl CommandSource for FakeCommandSource with fn op(self) {
  self.opcode
}

///|
impl CommandSource for FakeCommandSource with fn arg(self, index) {
  self.args[index]
}

///|
impl CommandSource for FakeCommandSource with fn in_str(self, slot) {
  self.str_reads += 1
  self.in_str[slot]
}

///|
impl CommandSource for FakeCommandSource with fn in_bytes(self, slot) {
  self.byte_reads += 1
  self.in_bytes[slot]
}

///|
impl CommandSource for FakeCommandSource with fn wait_sub_count(self) {
  self.wait_subs.length()
}

///|
impl CommandSource for FakeCommandSource with fn wait_sub_id(self, index) {
  self.wait_subs[index]
}

///|
impl CommandSource for FakeCommandSource with fn wait_guard_count(self) {
  self.wait_guards.length()
}

///|
impl CommandSource for FakeCommandSource with fn wait_guard_id(self, index) {
  self.wait_guards[index]
}

///|
impl CommandSource for FakeCommandSource with fn wait_service_count(self) {
  self.wait_services.length()
}

///|
impl CommandSource for FakeCommandSource with fn wait_service_id(self, index) {
  self.wait_services[index]
}

///|
impl CommandSource for FakeCommandSource with fn wait_client_count(self) {
  self.wait_clients.length()
}

///|
impl CommandSource for FakeCommandSource with fn wait_client_id(self, index) {
  self.wait_clients[index]
}

///|
impl CommandSource for FakeCommandSource with fn wait_event_count(self) {
  self.wait_events.length()
}

///|
impl CommandSource for FakeCommandSource with fn wait_event_id(self, index) {
  self.wait_events[index]
}

///|
fn decode_fake(source : FakeCommandSource) -> Result[Command, @errors.RosError] {
  Command::decode(source as &CommandSource)
}

///|
fn decode_ok(source : FakeCommandSource) -> Command raise {
  match decode_fake(source) {
    Ok(command) => command
    Err(error) => fail("command decode failed: " + error.to_string())
  }
}

///|
fn decode_err(source : FakeCommandSource) -> @errors.RosError raise {
  match decode_fake(source) {
    Ok(_) => fail("expected the command to be rejected")
    Err(error) => error
  }
}

///|
fn assert_invalid_argument(source : FakeCommandSource) -> Unit raise {
  assert_eq(decode_err(source).kind(), InvalidArgument)
}

///|
fn set_qos_fields(
  source : FakeCommandSource,
  base : Int32,
  fields : @c_api.QosFields,
) -> Unit {
  source.args[base] = fields.reliability.to_int64()
  source.args[base + 1] = fields.durability.to_int64()
  source.args[base + 2] = fields.history.to_int64()
  source.args[base + 3] = fields.depth.to_int64()
  source.args[base + 4] = fields.deadline_sec.reinterpret_as_int64()
  source.args[base + 5] = fields.deadline_nsec.reinterpret_as_int64()
  source.args[base + 6] = fields.lifespan_sec.reinterpret_as_int64()
  source.args[base + 7] = fields.lifespan_nsec.reinterpret_as_int64()
  source.args[base + 8] = fields.liveliness.to_int64()
  source.args[base + 9] = fields.lease_sec.reinterpret_as_int64()
  source.args[base + 10] = fields.lease_nsec.reinterpret_as_int64()
  source.args[base + 11] = if fields.avoid { 1L } else { 0L }
}

///|
fn test_qos() -> @rmw.Qos {
  @rmw.Qos::new(Reliable, TransientLocal, KeepAll, 7)
  .with_deadline(@rmw.Duration::new(3UL, 4UL))
  .with_lifespan(@rmw.Duration::new(5UL, 6UL))
  .with_liveliness(ManualByTopic)
  .with_liveliness_lease_duration(@rmw.Duration::new(7UL, 8UL))
  .with_avoid_ros_namespace_conventions(true)
}

///|
test "decode create node" {
  let source = fake_source(OP_CREATE_NODE)
  source.args[0] = 7L
  source.args[1] = 42L
  source.args[4] = 1L
  source.in_str[0] = @utf8.encode("talker")
  source.in_str[1] = @utf8.encode("/ns")
  let command = match Command::decode(source as &CommandSource) {
    Ok(value) => value
    Err(error) => fail("decode failed: " + error.to_string())
  }
  match command {
    CreateNode(args) => {
      assert_eq(args.context_id, 7L)
      assert_eq(args.domain_id, 42U)
      assert_eq(args.localhost_only, true)
      assert_eq(args.name, "talker")
      assert_eq(args.node_namespace, "/ns")
    }
    _ => fail("expected CreateNode")
  }
  assert_eq(source.str_reads, 2)
  assert_eq(source.byte_reads, 0)
}

///|
test "create node rejects out-of-range domain and flags" {
  let negative_domain = fake_source(OP_CREATE_NODE)
  negative_domain.args[1] = -1L
  assert_invalid_argument(negative_domain)

  let max_domain = fake_source(OP_CREATE_NODE)
  max_domain.args[1] = MAX_DOMAIN_ID
  match decode_ok(max_domain) {
    CreateNode(args) => assert_eq(args.domain_id, 232U)
    _ => fail("expected CreateNode")
  }

  let large_domain = fake_source(OP_CREATE_NODE)
  large_domain.args[1] = MAX_DOMAIN_ID + 1L
  assert_invalid_argument(large_domain)

  let localhost = fake_source(OP_CREATE_NODE)
  localhost.args[4] = 2L
  assert_invalid_argument(localhost)

  let reserved_2 = fake_source(OP_CREATE_NODE)
  reserved_2.args[2] = 1L
  assert_invalid_argument(reserved_2)

  let reserved_3 = fake_source(OP_CREATE_NODE)
  reserved_3.args[3] = 1L
  assert_invalid_argument(reserved_3)
}

///|
test "decoders reject invalid UTF-8 strings" {
  let create_node = fake_source(OP_CREATE_NODE)
  create_node.in_str[0] = b"\xff"
  assert_invalid_argument(create_node)

  let publisher = fake_source(OP_CREATE_PUBLISHER)
  set_qos_fields(publisher, 1, @c_api.QosFields::from_qos(@rmw.Qos::default()))
  publisher.in_str[0] = b"/\xc3\x28"
  assert_invalid_argument(publisher)

  let service = fake_source(OP_CREATE_SERVICE)
  set_qos_fields(
    service,
    1,
    @c_api.QosFields::from_qos(@rmw.Qos::services_default()),
  )
  service.in_str[4] = b"\x80"
  assert_invalid_argument(service)
}

///|
test "decode destroy node and shutdown context" {
  let destroy = fake_source(OP_DESTROY_NODE)
  destroy.args[0] = 3L
  match decode_ok(destroy) {
    DestroyNode(args) => assert_eq(args.node_id, 3L)
    _ => fail("expected DestroyNode")
  }

  let shutdown = fake_source(OP_SHUTDOWN_CONTEXT)
  shutdown.args[0] = 8L
  match decode_ok(shutdown) {
    ShutdownContext(args) => assert_eq(args.context_id, 8L)
    _ => fail("expected ShutdownContext")
  }
}

///|
test "decode create publisher qos and strings" {
  let qos = test_qos()
  let fields = @c_api.QosFields::from_qos(qos)
  let source = fake_source(OP_CREATE_PUBLISHER)
  source.args[0] = 2L
  set_qos_fields(source, 1, fields)
  source.in_str[0] = @utf8.encode("/chatter")
  source.in_str[1] = @utf8.encode("std_msgs/msg/String")
  source.in_str[2] = @utf8.encode("RIHS01_hash")
  let command = match Command::decode(source as &CommandSource) {
    Ok(value) => value
    Err(error) => fail("decode failed: " + error.to_string())
  }
  match command {
    CreatePublisher(args) => {
      assert_eq(args.node_id, 2L)
      assert_eq(args.qos, qos)
      assert_eq(args.topic, "/chatter")
      assert_eq(args.type_name, "std_msgs/msg/String")
      assert_eq(args.type_hash, "RIHS01_hash")
    }
    _ => fail("expected CreatePublisher")
  }
  assert_eq(source.str_reads, 3)
  assert_eq(source.byte_reads, 0)
}

///|
test "create publisher rejects invalid qos fields" {
  let base = @c_api.QosFields::from_qos(@rmw.Qos::default())

  let reliability = fake_source(OP_CREATE_PUBLISHER)
  set_qos_fields(reliability, 1, { ..base, reliability: 0, })
  assert_invalid_argument(reliability)

  let durability = fake_source(OP_CREATE_PUBLISHER)
  set_qos_fields(durability, 1, { ..base, durability: 0, })
  assert_invalid_argument(durability)

  let history = fake_source(OP_CREATE_PUBLISHER)
  set_qos_fields(history, 1, { ..base, history: 0, })
  assert_invalid_argument(history)

  let liveliness = fake_source(OP_CREATE_PUBLISHER)
  set_qos_fields(liveliness, 1, { ..base, liveliness: 0, })
  assert_invalid_argument(liveliness)

  let depth = fake_source(OP_CREATE_PUBLISHER)
  set_qos_fields(depth, 1, { ..base, depth: 0, })
  assert_invalid_argument(depth)

  let negative_depth = fake_source(OP_CREATE_PUBLISHER)
  set_qos_fields(negative_depth, 1, { ..base, depth: -1, })
  assert_invalid_argument(negative_depth)

  let deadline = fake_source(OP_CREATE_PUBLISHER)
  set_qos_fields(deadline, 1, { ..base, deadline_nsec: 1_000_000_000UL, })
  assert_invalid_argument(deadline)

  let avoid = fake_source(OP_CREATE_PUBLISHER)
  set_qos_fields(avoid, 1, base)
  avoid.args[1 + 11] = 2L
  assert_invalid_argument(avoid)

  let truncated = fake_source(OP_CREATE_PUBLISHER)
  set_qos_fields(truncated, 1, base)
  truncated.args[1] = 1L << 40
  assert_invalid_argument(truncated)
}

///|
test "decode publish reads only its payload" {
  let source = fake_source(OP_PUBLISH)
  source.args[0] = 9L
  source.in_bytes[0] = b"payload"
  source.in_str[0] = b"unused"
  let command = match Command::decode(source as &CommandSource) {
    Ok(value) => value
    Err(error) => fail("decode failed: " + error.to_string())
  }
  match command {
    Publish(args) => {
      assert_eq(args.publisher_id, 9L)
      assert_eq(args.payload, b"payload")
    }
    _ => fail("expected Publish")
  }
  assert_eq(source.str_reads, 0)
  assert_eq(source.byte_reads, 1)
}

///|
test "decode take reads no strings or bytes" {
  let source = fake_source(OP_TAKE)
  source.args[0] = 4L
  source.in_bytes[0] = b"unused"
  source.in_str[0] = b"unused"
  let command = match Command::decode(source as &CommandSource) {
    Ok(value) => value
    Err(error) => fail("decode failed: " + error.to_string())
  }
  match command {
    Take(args) => assert_eq(args.subscription_id, 4L)
    _ => fail("expected Take")
  }
  assert_eq(source.str_reads, 0)
  assert_eq(source.byte_reads, 0)
}

///|
test "decode create subscription and publisher counts" {
  let qos = @rmw.Qos::default()
  let fields = @c_api.QosFields::from_qos(qos)
  let source = fake_source(OP_CREATE_SUBSCRIPTION)
  source.args[0] = 5L
  set_qos_fields(source, 1, fields)
  source.in_str[0] = @utf8.encode("/chatter")
  source.in_str[1] = @utf8.encode("std_msgs/msg/String")
  source.in_str[2] = @utf8.encode("RIHS01_hash")
  match decode_ok(source) {
    CreateSubscription(args) => {
      assert_eq(args.node_id, 5L)
      assert_eq(args.qos, qos)
      assert_eq(args.topic, "/chatter")
      assert_eq(args.type_name, "std_msgs/msg/String")
      assert_eq(args.type_hash, "RIHS01_hash")
    }
    _ => fail("expected CreateSubscription")
  }

  let publisher_count = fake_source(OP_PUBLISHER_COUNT)
  publisher_count.args[0] = 6L
  match decode_ok(publisher_count) {
    PublisherCount(args) => assert_eq(args.publisher_id, 6L)
    _ => fail("expected PublisherCount")
  }

  let subscription_count = fake_source(OP_SUBSCRIPTION_COUNT)
  subscription_count.args[0] = 7L
  match decode_ok(subscription_count) {
    SubscriptionCount(args) => assert_eq(args.subscription_id, 7L)
    _ => fail("expected SubscriptionCount")
  }
}

///|
test "decode destroy publisher and subscription" {
  let destroy_publisher = fake_source(OP_DESTROY_PUBLISHER)
  destroy_publisher.args[0] = 10L
  match decode_ok(destroy_publisher) {
    DestroyPublisher(args) => assert_eq(args.publisher_id, 10L)
    _ => fail("expected DestroyPublisher")
  }

  let destroy_subscription = fake_source(OP_DESTROY_SUBSCRIPTION)
  destroy_subscription.args[0] = 11L
  match decode_ok(destroy_subscription) {
    DestroySubscription(args) => assert_eq(args.subscription_id, 11L)
    _ => fail("expected DestroySubscription")
  }
}

///|
test "decode service and client commands" {
  let qos = test_qos()
  let fields = @c_api.QosFields::from_qos(qos)
  let service = fake_source(OP_CREATE_SERVICE)
  service.args[0] = 12L
  set_qos_fields(service, 1, fields)
  service.in_str[0] = @utf8.encode("/add")
  service.in_str[1] = @utf8.encode("example_interfaces/srv/AddTwoInts")
  service.in_str[2] = @utf8.encode("request_hash")
  service.in_str[3] = @utf8.encode("response_hash")
  service.in_str[4] = @utf8.encode("service_hash")
  match decode_ok(service) {
    CreateService(args) => {
      assert_eq(args.node_id, 12L)
      assert_eq(args.qos, qos)
      assert_eq(args.service_name, "/add")
      assert_eq(args.type_name, "example_interfaces/srv/AddTwoInts")
      assert_eq(args.request_hash, "request_hash")
      assert_eq(args.response_hash, "response_hash")
      assert_eq(args.service_hash, "service_hash")
    }
    _ => fail("expected CreateService")
  }

  let client = fake_source(OP_CREATE_CLIENT)
  client.args[0] = 13L
  set_qos_fields(client, 1, fields)
  client.in_str[0] = @utf8.encode("/add")
  client.in_str[1] = @utf8.encode("example_interfaces/srv/AddTwoInts")
  client.in_str[2] = @utf8.encode("request_hash")
  client.in_str[3] = @utf8.encode("response_hash")
  client.in_str[4] = @utf8.encode("service_hash")
  match decode_ok(client) {
    CreateClient(args) => {
      assert_eq(args.node_id, 13L)
      assert_eq(args.qos, qos)
      assert_eq(args.service_name, "/add")
      assert_eq(args.type_name, "example_interfaces/srv/AddTwoInts")
      assert_eq(args.request_hash, "request_hash")
      assert_eq(args.response_hash, "response_hash")
      assert_eq(args.service_hash, "service_hash")
    }
    _ => fail("expected CreateClient")
  }

  let destroy_service = fake_source(OP_DESTROY_SERVICE)
  destroy_service.args[0] = 14L
  match decode_ok(destroy_service) {
    DestroyService(args) => assert_eq(args.service_id, 14L)
    _ => fail("expected DestroyService")
  }

  let destroy_client = fake_source(OP_DESTROY_CLIENT)
  destroy_client.args[0] = 15L
  match decode_ok(destroy_client) {
    DestroyClient(args) => assert_eq(args.client_id, 15L)
    _ => fail("expected DestroyClient")
  }

  let matched = fake_source(OP_CLIENT_MATCHED_COUNT)
  matched.args[0] = 16L
  match decode_ok(matched) {
    ClientMatchedCount(args) => assert_eq(args.client_id, 16L)
    _ => fail("expected ClientMatchedCount")
  }
}

///|
test "decode request and response commands" {
  let send_request = fake_source(OP_SEND_REQUEST)
  send_request.args[0] = 20L
  send_request.in_bytes[0] = b"request body"
  match decode_ok(send_request) {
    SendRequest(args) => {
      assert_eq(args.client_id, 20L)
      assert_eq(args.payload, b"request body")
    }
    _ => fail("expected SendRequest")
  }

  let take_request = fake_source(OP_TAKE_REQUEST)
  take_request.args[0] = 21L
  match decode_ok(take_request) {
    TakeRequest(args) => assert_eq(args.service_id, 21L)
    _ => fail("expected TakeRequest")
  }

  let send_response = fake_source(OP_SEND_RESPONSE)
  send_response.args[0] = 22L
  send_response.in_bytes[0] = b"token"
  send_response.in_bytes[1] = b"response body"
  match decode_ok(send_response) {
    SendResponse(args) => {
      assert_eq(args.service_id, 22L)
      assert_eq(args.token, b"token")
      assert_eq(args.payload, b"response body")
    }
    _ => fail("expected SendResponse")
  }

  let take_response = fake_source(OP_TAKE_RESPONSE)
  take_response.args[0] = 23L
  take_response.in_bytes[0] = b"token"
  match decode_ok(take_response) {
    TakeResponse(args) => {
      assert_eq(args.client_id, 23L)
      assert_eq(args.token, b"token")
    }
    _ => fail("expected TakeResponse")
  }
}

///|
test "decode guard commands and ignored context id" {
  let create = fake_source(OP_CREATE_GUARD)
  create.args[0] = 24L
  match decode_ok(create) {
    CreateGuard(args) => assert_eq(args.context_id, 24L)
    _ => fail("expected CreateGuard")
  }

  let destroy = fake_source(OP_DESTROY_GUARD)
  destroy.args[0] = 25L
  match decode_ok(destroy) {
    DestroyGuard(args) => assert_eq(args.guard_id, 25L)
    _ => fail("expected DestroyGuard")
  }

  let trigger = fake_source(OP_TRIGGER_GUARD)
  trigger.args[0] = 26L
  match decode_ok(trigger) {
    TriggerGuard(args) => assert_eq(args.guard_id, 26L)
    _ => fail("expected TriggerGuard")
  }
}

///|
test "decode create event and reject invalid enums" {
  let publisher = fake_source(OP_CREATE_EVENT)
  publisher.args[0] = 30L
  publisher.args[1] = 0L
  publisher.args[2] = 31L
  publisher.args[3] = 10L
  match decode_ok(publisher) {
    CreateEvent(args) => {
      assert_eq(args.node_id, 30L)
      assert_eq(args.entity_id, 31L)
      assert_true(args.kind is EventPublisher)
    }
    _ => fail("expected CreateEvent")
  }

  let subscription = fake_source(OP_CREATE_EVENT)
  subscription.args[0] = 30L
  subscription.args[1] = 1L
  subscription.args[2] = 32L
  subscription.args[3] = 5L
  match decode_ok(subscription) {
    CreateEvent(args) => assert_true(args.kind is EventSubscription)
    _ => fail("expected CreateEvent")
  }

  let unknown_kind = fake_source(OP_CREATE_EVENT)
  unknown_kind.args[1] = 2L
  unknown_kind.args[3] = 10L
  assert_invalid_argument(unknown_kind)

  let unknown_type = fake_source(OP_CREATE_EVENT)
  unknown_type.args[1] = 0L
  unknown_type.args[3] = 6L
  assert_invalid_argument(unknown_type)

  let mismatched = fake_source(OP_CREATE_EVENT)
  mismatched.args[1] = 0L
  mismatched.args[3] = 5L
  assert_eq(decode_err(mismatched).kind(), Unsupported)

  let mismatched_reverse = fake_source(OP_CREATE_EVENT)
  mismatched_reverse.args[1] = 1L
  mismatched_reverse.args[3] = 10L
  assert_eq(decode_err(mismatched_reverse).kind(), Unsupported)

  let destroy = fake_source(OP_DESTROY_EVENT)
  destroy.args[0] = 33L
  match decode_ok(destroy) {
    DestroyEvent(args) => assert_eq(args.event_id, 33L)
    _ => fail("expected DestroyEvent")
  }

  let take = fake_source(OP_TAKE_EVENT)
  take.args[0] = 34L
  match decode_ok(take) {
    TakeEvent(args) => assert_eq(args.event_id, 34L)
    _ => fail("expected TakeEvent")
  }
}

///|
test "decode graph commands" {
  let node_names = fake_source(OP_GRAPH_NODE_NAMES)
  node_names.args[0] = 40L
  match decode_ok(node_names) {
    GraphNodeNames(args) => assert_eq(args.node_id, 40L)
    _ => fail("expected GraphNodeNames")
  }

  let topics = fake_source(OP_GRAPH_TOPICS)
  topics.args[0] = 41L
  match decode_ok(topics) {
    GraphTopics(args) => assert_eq(args.node_id, 41L)
    _ => fail("expected GraphTopics")
  }

  let services = fake_source(OP_GRAPH_SERVICES)
  services.args[0] = 42L
  match decode_ok(services) {
    GraphServices(args) => assert_eq(args.node_id, 42L)
    _ => fail("expected GraphServices")
  }

  let bad_graph_kind = fake_source(OP_GRAPH_TOPICS)
  bad_graph_kind.args[1] = 1L
  assert_invalid_argument(bad_graph_kind)

  let publishers = fake_source(OP_TOPIC_ENDPOINTS)
  publishers.args[0] = 43L
  publishers.args[1] = 0L
  publishers.in_str[0] = @utf8.encode("/chatter")
  match decode_ok(publishers) {
    TopicEndpoints(args) => {
      assert_eq(args.node_id, 43L)
      assert_eq(args.topic, "/chatter")
      assert_true(args.kind is TopicEndpointPublisher)
    }
    _ => fail("expected TopicEndpoints")
  }

  let subscriptions = fake_source(OP_TOPIC_ENDPOINTS)
  subscriptions.args[0] = 43L
  subscriptions.args[1] = 1L
  subscriptions.in_str[0] = @utf8.encode("/chatter")
  match decode_ok(subscriptions) {
    TopicEndpoints(args) => assert_true(args.kind is TopicEndpointSubscription)
    _ => fail("expected TopicEndpoints")
  }

  let bad_topic_kind = fake_source(OP_TOPIC_ENDPOINTS)
  bad_topic_kind.args[1] = 2L
  bad_topic_kind.in_str[0] = @utf8.encode("/chatter")
  assert_invalid_argument(bad_topic_kind)

  let counts : Array[(Int64, String)] = [
    (0L, "CountPublisher"),
    (1L, "CountSubscriber"),
    (2L, "CountService"),
    (3L, "CountClient"),
  ]
  for entry in counts {
    let source = fake_source(OP_COUNT_ENDPOINTS)
    source.args[0] = 44L
    source.args[1] = entry.0
    source.in_str[0] = @utf8.encode("/chatter")
    match decode_ok(source) {
      CountEndpoints(args) => {
        assert_eq(args.node_id, 44L)
        assert_eq(args.name, "/chatter")
        let label = match args.kind {
          CountPublisher => "CountPublisher"
          CountSubscriber => "CountSubscriber"
          CountService => "CountService"
          CountClient => "CountClient"
        }
        assert_eq(label, entry.1)
      }
      _ => fail("expected CountEndpoints")
    }
  }

  let bad_count_kind = fake_source(OP_COUNT_ENDPOINTS)
  bad_count_kind.args[1] = 4L
  assert_invalid_argument(bad_count_kind)

  let topic_by_node = fake_source(OP_TOPICS_BY_NODE)
  topic_by_node.args[0] = 45L
  topic_by_node.args[1] = 1L
  topic_by_node.in_str[0] = @utf8.encode("talker")
  topic_by_node.in_str[1] = @utf8.encode("/ns")
  match decode_ok(topic_by_node) {
    TopicsByNode(args) => {
      assert_eq(args.node_id, 45L)
      assert_eq(args.node_name, "talker")
      assert_eq(args.node_namespace, "/ns")
      assert_true(args.kind is NodeSubscription)
    }
    _ => fail("expected TopicsByNode")
  }

  let bad_node_topic_kind = fake_source(OP_TOPICS_BY_NODE)
  bad_node_topic_kind.args[1] = 2L
  assert_invalid_argument(bad_node_topic_kind)

  let service_by_node = fake_source(OP_SERVICES_BY_NODE)
  service_by_node.args[0] = 46L
  service_by_node.args[1] = 0L
  service_by_node.in_str[0] = @utf8.encode("server")
  service_by_node.in_str[1] = @utf8.encode("/ns")
  match decode_ok(service_by_node) {
    ServicesByNode(args) => {
      assert_eq(args.node_id, 46L)
      assert_eq(args.node_name, "server")
      assert_eq(args.node_namespace, "/ns")
      assert_true(args.kind is NodeService)
    }
    _ => fail("expected ServicesByNode")
  }

  let bad_node_service_kind = fake_source(OP_SERVICES_BY_NODE)
  bad_node_service_kind.args[1] = 2L
  assert_invalid_argument(bad_node_service_kind)
}

///|
test "decode wait arrays and timeout" {
  let source = fake_source(OP_WAIT)
  source.args[0] = 1L
  source.args[1] = 500_000_000L
  source.wait_subs = [11L, 12L]
  source.wait_guards = [21L]
  source.wait_services = [31L, 32L, 33L]
  source.wait_clients = [41L]
  source.wait_events = [51L, 52L]
  match decode_ok(source) {
    Wait(args) => {
      assert_eq(args.timeout_ms, 1500)
      assert_eq(args.subscriptions, [11L, 12L])
      assert_eq(args.guards, [21L])
      assert_eq(args.services, [31L, 32L, 33L])
      assert_eq(args.clients, [41L])
      assert_eq(args.events, [51L, 52L])
    }
    _ => fail("expected Wait")
  }

  let infinite = fake_source(OP_WAIT)
  infinite.args[0] = @rmw.DURATION_INFINITE_SECONDS.reinterpret_as_int64()
  infinite.args[1] = @rmw.DURATION_INFINITE_NANOSECONDS.reinterpret_as_int64()
  match decode_ok(infinite) {
    Wait(args) => assert_eq(args.timeout_ms, -1)
    _ => fail("expected Wait")
  }

  let zero = fake_source(OP_WAIT)
  match decode_ok(zero) {
    Wait(args) => {
      assert_eq(args.timeout_ms, 0)
      assert_true(args.subscriptions.is_empty())
      assert_true(args.guards.is_empty())
      assert_true(args.services.is_empty())
      assert_true(args.clients.is_empty())
      assert_true(args.events.is_empty())
    }
    _ => fail("expected Wait")
  }

  let invalid_nsec = fake_source(OP_WAIT)
  invalid_nsec.args[1] = 1_000_000_000L
  assert_invalid_argument(invalid_nsec)

  let oversized_nsec = fake_source(OP_WAIT)
  oversized_nsec.args[1] = 2_000_000_000L
  assert_invalid_argument(oversized_nsec)

  let invalid_sec = fake_source(OP_WAIT)
  invalid_sec.args[0] = 9_223_372_037L
  assert_invalid_argument(invalid_sec)
}

///|
test "unknown opcode is rejected" {
  let source = fake_source(99)
  source.args[0] = 123L
  assert_eq(decode_err(source).kind(), Unsupported)
}

///|
test "command errors map to bridge return codes" {
  assert_eq(
    ret_for_error(@errors.RosError::invalid_argument("bad argument")),
    RET_INVALID_ARGUMENT,
  )
  assert_eq(
    ret_for_error(@errors.RosError::unsupported("unsupported")),
    RET_UNSUPPORTED,
  )
  assert_eq(ret_for_error(@errors.RosError::not_found("missing")), RET_ERROR)
  assert_eq(
    ret_for_error(@errors.RosError::invalid_state("invalid state")),
    RET_ERROR,
  )
}

///|
async test "handle_command reports unknown and undecodable commands" {
  @async.with_task_group(async fn(group) {
    let state = RmwState::new()
    let unknown = test_cmd_new(99)
    handle_command(state, group, unknown)
    assert_eq(test_cmd_run(unknown), RET_UNSUPPORTED)
    assert_eq(pop_command(), unknown)
    test_cmd_free(unknown)

    let bad_event = test_cmd_new(OP_CREATE_EVENT)
    handle_command(state, group, bad_event)
    assert_eq(test_cmd_run(bad_event), RET_INVALID_ARGUMENT)
    assert_eq(pop_command(), bad_event)
    test_cmd_free(bad_event)
  })
}

///|
async test "event current count propagates entity count errors" {
  let participant = @runtime.DdsParticipant::new_ddsi(
    "/test", "event_error_node",
  ).unwrap()
  let publisher = participant
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/event_error_topic",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
    )
    .unwrap()
  let state = RmwState::new()
  state.publishers.set(7L, { node_id: 1L, handle: publisher, closed: false, })
  let event = EventState::{
    node_id: 1L,
    kind: EventPublisher,
    entity_id: 7L,
    last_count: 0,
    total_count: 0,
    closed: false,
  }
  state.events.set(8L, event)
  // Closing the participant leaves the state entry open while the handle's
  // count query fails; the event APIs must surface that error.
  participant.close().unwrap()
  match event_current_count(state, event) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("event_current_count must propagate count errors")
  }
  match event_is_ready(state, 8L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("event_is_ready must propagate count errors")
  }
}
