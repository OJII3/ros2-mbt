///|
fn test_gid(byte : Byte) -> Bytes {
  Bytes::from_array([byte, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
}

///|
fn test_empty_gid() -> Bytes {
  Bytes::from_array([])
}

///|
fn test_short_gid() -> Bytes {
  Bytes::from_array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15])
}

///|
fn test_endpoint(
  node_name : String,
  node_namespace : String,
  kind : EndpointKind,
  name : String,
  type_name : String,
  gid : Byte,
) -> EndpointInfo {
  EndpointInfo::new(
    node_name,
    node_namespace,
    kind,
    name,
    type_name,
    "RIHS01_hash",
    Qos::reliable(),
    test_gid(gid),
  )
}

///|
fn test_service_endpoint(
  node_name : String,
  node_namespace : String,
  kind : EndpointKind,
  name : String,
  type_name : String,
  reader_gid : Byte,
  writer_gid : Byte,
) -> ServiceEndpointInfo {
  ServiceEndpointInfo::new(
    node_name,
    node_namespace,
    kind,
    name,
    type_name,
    "RIHS01_hash",
    [test_gid(reader_gid), test_gid(writer_gid)],
    [Qos::reliable(), Qos::reliable()],
  )
}

///|
test "Graph queries mirror rmw graph operations" {
  let mut graph = Graph::new()
  graph = graph.add_node(NodeInfo::new("talker", "/demo")).unwrap()
  graph = graph.add_node(NodeInfo::new("listener", "/demo")).unwrap()
  graph = graph.add_node(NodeInfo::new("talker", "/demo")).unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/chatter",
        "std_msgs/msg/String",
        1,
      ),
    )
    .unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "listener",
        "/demo",
        Subscription,
        "/chatter",
        "std_msgs/msg/String",
        2,
      ),
    )
    .unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/other",
        "std_msgs/msg/Int32",
        3,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        4,
        5,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "server",
        "/demo",
        Service,
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        6,
        7,
      ),
    )
    .unwrap()

  assert_eq(graph.node_names().length(), 2)
  assert_eq(graph.node_names()[0].full_name(), "/demo/listener")
  assert_eq(graph.node_names()[1].full_name(), "/demo/talker")
  assert_eq(graph.count_publishers("/chatter"), 1)
  assert_eq(graph.count_subscribers("/chatter"), 1)
  assert_eq(graph.count_publishers("/missing"), 0)
  assert_eq(graph.count_clients("/add_two_ints"), 1)
  assert_eq(graph.count_services("/add_two_ints"), 1)

  let topics = graph.topic_names_and_types()
  assert_eq(topics.length(), 2)
  assert_eq(topics[0].name(), "/chatter")
  assert_eq(topics[0].types(), ["std_msgs/msg/String"])
  assert_eq(topics[1].name(), "/other")
  assert_eq(topics[1].types(), ["std_msgs/msg/Int32"])

  let services = graph.service_names_and_types()
  assert_eq(services.length(), 1)
  assert_eq(services[0].name(), "/add_two_ints")
  assert_eq(services[0].types(), ["example_interfaces/srv/AddTwoInts"])

  let publishers = graph.publishers_info_by_topic("/chatter")
  assert_eq(publishers.length(), 1)
  assert_eq(publishers[0].node_name(), "talker")
  assert_eq(publishers[0].type_name(), "std_msgs/msg/String")
  assert_eq(publishers[0].gid(), test_gid(1))
  let subscriptions = graph.subscriptions_info_by_topic("/chatter")
  assert_eq(subscriptions.length(), 1)
  assert_eq(subscriptions[0].kind(), Subscription)
  let clients = graph.clients_info_by_service("/add_two_ints")
  assert_eq(clients.length(), 1)
  assert_eq(clients[0].kind(), Client)
  assert_eq(clients[0].node_name(), "talker")
  assert_eq(clients[0].reader_gid(), test_gid(4))
  assert_eq(clients[0].writer_gid(), test_gid(5))
  assert_eq(clients[0].endpoint_gids(), [test_gid(4), test_gid(5)])
  let servers = graph.services_info_by_service("/add_two_ints")
  assert_eq(servers.length(), 1)
  assert_eq(servers[0].kind(), Service)
  assert_eq(servers[0].node_name(), "server")
  assert_eq(servers[0].endpoint_gids(), [test_gid(6), test_gid(7)])
}

///|
test "Graph updates replace and remove endpoints by GID" {
  let mut graph = Graph::new()
  graph = graph.add_node(NodeInfo::new("talker", "/demo")).unwrap()
  graph = graph.add_node(NodeInfo::new("listener", "/demo")).unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/chatter",
        "std_msgs/msg/String",
        1,
      ),
    )
    .unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "listener",
        "/demo",
        Subscription,
        "/chatter",
        "std_msgs/msg/String",
        2,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/add_two_ints",
        "example_interfaces/srv/AddTwoInts",
        4,
        5,
      ),
    )
    .unwrap()
  assert_eq(graph.count_publishers("/chatter"), 1)
  // Replacing the same GID updates rather than duplicates.
  graph = graph
    .add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/chatter2",
        "std_msgs/msg/String",
        1,
      ),
    )
    .unwrap()
  assert_eq(graph.count_publishers("/chatter"), 0)
  assert_eq(graph.count_publishers("/chatter2"), 1)
  // Replacing a service endpoint by either GID updates rather than duplicates.
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/other_service",
        "example_interfaces/srv/Other",
        5,
        8,
      ),
    )
    .unwrap()
  assert_eq(graph.count_clients("/add_two_ints"), 0)
  assert_eq(graph.count_clients("/other_service"), 1)
  graph = graph.remove_endpoint(test_gid(1)).unwrap()
  assert_eq(graph.count_publishers("/chatter2"), 0)
  graph = graph.remove_endpoint(test_gid(8)).unwrap()
  assert_eq(graph.count_clients("/other_service"), 0)
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "listener",
        "/demo",
        Service,
        "/remove_by_node",
        "example_interfaces/srv/Remove",
        9,
        10,
      ),
    )
    .unwrap()
  graph = graph.remove_node("listener", "/demo").unwrap()
  assert_eq(graph.node_names().length(), 1)
  assert_eq(graph.count_subscribers("/chatter"), 0)
  assert_eq(graph.count_services("/remove_by_node"), 0)
}

///|
test "Graph service replacement matches either side and ignores empty removals" {
  let mut graph = Graph::new()
  graph = graph.add_node(NodeInfo::new("talker", "/demo")).unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/chatter",
        "std_msgs/msg/String",
        7,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/service_a",
        "example_interfaces/srv/A",
        1,
        2,
      ),
    )
    .unwrap()
  // Replacement whose reader GID equals the existing reader GID.
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/service_b",
        "example_interfaces/srv/B",
        1,
        3,
      ),
    )
    .unwrap()
  assert_eq(graph.count_clients("/service_a"), 0)
  assert_eq(graph.count_clients("/service_b"), 1)
  // Duplicate service endpoint GIDs replace rather than duplicate.
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/service_c",
        "example_interfaces/srv/C",
        1,
        3,
      ),
    )
    .unwrap()
  assert_eq(graph.service_endpoints().length(), 1)
  assert_eq(graph.count_clients("/service_b"), 0)
  assert_eq(graph.count_clients("/service_c"), 1)
  // Replacement whose writer GID equals the existing reader GID.
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/service_d",
        "example_interfaces/srv/D",
        4,
        1,
      ),
    )
    .unwrap()
  assert_eq(graph.service_endpoints().length(), 1)
  assert_eq(graph.count_clients("/service_c"), 0)
  assert_eq(graph.count_clients("/service_d"), 1)
  assert_eq(graph.service_endpoints()[0].reader_gid(), test_gid(4))
  assert_eq(graph.service_endpoints()[0].writer_gid(), test_gid(1))
  // Removing with an empty or malformed GID is rejected and leaves the graph
  // unchanged.
  let endpoints_before = graph.endpoints()
  let services_before = graph.service_endpoints()
  let nodes_before = graph.node_names()
  assert_true(graph.remove_endpoint(test_empty_gid()) is Err(_))
  assert_true(graph.remove_service_endpoint(test_empty_gid()) is Err(_))
  assert_true(graph.remove_endpoint(test_short_gid()) is Err(_))
  assert_true(graph.remove_service_endpoint(test_short_gid()) is Err(_))
  assert_eq(graph.endpoints(), endpoints_before)
  assert_eq(graph.service_endpoints(), services_before)
  assert_eq(graph.node_names(), nodes_before)
  assert_eq(graph.count_clients("/service_d"), 1)
  assert_eq(graph.count_publishers("/chatter"), 1)
}

///|
test "Graph queries sort deterministically with GID tie-breaks" {
  let mut graph = Graph::new()
  graph = graph.add_node(NodeInfo::new("talker", "/demo")).unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/chatter",
        "std_msgs/msg/String",
        3,
      ),
    )
    .unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/chatter",
        "std_msgs/msg/String",
        1,
      ),
    )
    .unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/chatter",
        "std_msgs/msg/String",
        2,
      ),
    )
    .unwrap()
  let publishers = graph.publishers_info_by_topic("/chatter")
  assert_eq(publishers[0].gid(), test_gid(1))
  assert_eq(publishers[1].gid(), test_gid(2))
  assert_eq(publishers[2].gid(), test_gid(3))
  let endpoints = graph.endpoints()
  assert_eq(endpoints[0].gid(), test_gid(1))
  assert_eq(endpoints[1].gid(), test_gid(2))
  assert_eq(endpoints[2].gid(), test_gid(3))

  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/svc",
        "example_interfaces/srv/Svc",
        6,
        7,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/svc",
        "example_interfaces/srv/Svc",
        9,
        8,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/svc",
        "example_interfaces/srv/Svc",
        4,
        5,
      ),
    )
    .unwrap()
  let clients = graph.clients_info_by_service("/svc")
  assert_eq(clients[0].endpoint_gids(), [test_gid(4), test_gid(5)])
  assert_eq(clients[1].endpoint_gids(), [test_gid(6), test_gid(7)])
  assert_eq(clients[2].endpoint_gids(), [test_gid(9), test_gid(8)])
}

///|
test "Graph snapshots are immutable and getters return independent copies" {
  let base = Graph::new()
  let with_node = base.add_node(NodeInfo::new("talker", "/demo")).unwrap()
  let with_endpoint = with_node
    .add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/chatter",
        "std_msgs/msg/String",
        1,
      ),
    )
    .unwrap()
  let with_service = with_endpoint
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/svc",
        "example_interfaces/srv/Svc",
        4,
        5,
      ),
    )
    .unwrap()

  assert_eq(base.node_names().length(), 0)
  assert_eq(base.endpoints().length(), 0)
  assert_eq(base.service_endpoints().length(), 0)
  assert_eq(with_node.node_names().length(), 1)
  assert_eq(with_node.endpoints().length(), 0)
  assert_eq(with_endpoint.endpoints().length(), 1)
  assert_eq(with_endpoint.service_endpoints().length(), 0)
  assert_eq(with_service.service_endpoints().length(), 1)

  let removed_endpoint = with_service.remove_endpoint(test_gid(1)).unwrap()
  assert_eq(with_service.endpoints().length(), 1)
  assert_eq(removed_endpoint.endpoints().length(), 0)
  assert_eq(removed_endpoint.service_endpoints().length(), 1)

  let removed_service = with_service
    .remove_service_endpoint(test_gid(4))
    .unwrap()
  assert_eq(with_service.service_endpoints().length(), 1)
  assert_eq(removed_service.service_endpoints().length(), 0)
  assert_eq(removed_service.endpoints().length(), 1)

  let removed_node = with_service.remove_node("talker", "/demo").unwrap()
  assert_eq(with_service.node_names().length(), 1)
  assert_eq(removed_node.node_names().length(), 0)
  assert_eq(removed_node.endpoints().length(), 0)
  assert_eq(removed_node.service_endpoints().length(), 0)

  let names = with_node.node_names()
  names.push(NodeInfo::new("other", "/demo"))
  assert_eq(with_node.node_names().length(), 1)
  let endpoints = with_service.endpoints()
  endpoints.push(
    test_endpoint(
      "other",
      "/demo",
      Publisher,
      "/other",
      "std_msgs/msg/Int32",
      9,
    ),
  )
  assert_eq(with_service.endpoints().length(), 1)
  let services = with_service.service_endpoints()
  services.clear()
  assert_eq(with_service.service_endpoints().length(), 1)
}

///|
test "Graph rejects invalid endpoint insertions" {
  let base = Graph::new()
  let empty_topic_gid = EndpointInfo::new(
    "talker",
    "/demo",
    Publisher,
    "/chatter",
    "std_msgs/msg/String",
    "",
    Qos::reliable(),
    test_empty_gid(),
  )
  assert_true(base.add_endpoint(empty_topic_gid) is Err(_))
  let short_topic_gid = EndpointInfo::new(
    "talker",
    "/demo",
    Publisher,
    "/chatter",
    "std_msgs/msg/String",
    "",
    Qos::reliable(),
    test_short_gid(),
  )
  assert_true(base.add_endpoint(short_topic_gid) is Err(_))
  assert_true(
    base.add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Client,
        "/chatter",
        "std_msgs/msg/String",
        1,
      ),
    )
    is Err(_),
  )
  assert_true(
    base.add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Service,
        "/chatter",
        "std_msgs/msg/String",
        1,
      ),
    )
    is Err(_),
  )
  assert_true(
    base.add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/svc",
        "example_interfaces/srv/Svc",
        4,
        5,
      ),
    )
    is Err(_),
  )
  assert_true(
    base.add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Subscription,
        "/svc",
        "example_interfaces/srv/Svc",
        4,
        5,
      ),
    )
    is Err(_),
  )
  let no_gids = ServiceEndpointInfo::new(
    "talker",
    "/demo",
    Client,
    "/svc",
    "example_interfaces/srv/Svc",
    "",
    [],
    [],
  )
  assert_true(base.add_service_endpoint(no_gids) is Err(_))
  let too_many_gids = ServiceEndpointInfo::new(
    "talker",
    "/demo",
    Client,
    "/svc",
    "example_interfaces/srv/Svc",
    "",
    [test_gid(4), test_gid(5), test_gid(6)],
    [Qos::reliable(), Qos::reliable(), Qos::reliable()],
  )
  assert_true(base.add_service_endpoint(too_many_gids) is Err(_))
  let empty_gid = ServiceEndpointInfo::new(
    "talker",
    "/demo",
    Client,
    "/svc",
    "example_interfaces/srv/Svc",
    "",
    [test_empty_gid()],
    [Qos::reliable()],
  )
  assert_true(base.add_service_endpoint(empty_gid) is Err(_))
  let short_gid = ServiceEndpointInfo::new(
    "talker",
    "/demo",
    Client,
    "/svc",
    "example_interfaces/srv/Svc",
    "",
    [test_gid(4), test_short_gid()],
    [Qos::reliable(), Qos::reliable()],
  )
  assert_true(base.add_service_endpoint(short_gid) is Err(_))
  let missing_qos = ServiceEndpointInfo::new(
    "talker",
    "/demo",
    Client,
    "/svc",
    "example_interfaces/srv/Svc",
    "",
    [test_gid(4), test_gid(5)],
    [Qos::reliable()],
  )
  assert_true(base.add_service_endpoint(missing_qos) is Err(_))
  let extra_qos = ServiceEndpointInfo::new(
    "talker",
    "/demo",
    Client,
    "/svc",
    "example_interfaces/srv/Svc",
    "",
    [test_gid(4)],
    [Qos::reliable(), Qos::reliable()],
  )
  assert_true(base.add_service_endpoint(extra_qos) is Err(_))
  assert_eq(base.endpoints().length(), 0)
  assert_eq(base.service_endpoints().length(), 0)
}

///|
test "Graph service replacement removes every matching entry" {
  let mut graph = Graph::new()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/svc",
        "example_interfaces/srv/Svc",
        1,
        2,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/svc",
        "example_interfaces/srv/Svc",
        3,
        4,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/svc",
        "example_interfaces/srv/Svc",
        5,
        6,
      ),
    )
    .unwrap()
  // The new pair shares its reader with the first entry and its writer with
  // the second entry, so both stale pairs must be removed.
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/svc",
        "example_interfaces/srv/Svc",
        2,
        4,
      ),
    )
    .unwrap()
  let endpoints = graph.service_endpoints()
  assert_eq(endpoints.length(), 2)
  assert_eq(endpoints[0].endpoint_gids(), [test_gid(2), test_gid(4)])
  assert_eq(endpoints[1].endpoint_gids(), [test_gid(5), test_gid(6)])
}

///|
test "Graph remove_service_endpoint removes by reader or writer GID" {
  let mut graph = Graph::new()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/svc",
        "example_interfaces/srv/Svc",
        1,
        2,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "server",
        "/demo",
        Service,
        "/svc",
        "example_interfaces/srv/Svc",
        3,
        4,
      ),
    )
    .unwrap()
  let removed_writer = graph.remove_service_endpoint(test_gid(2)).unwrap()
  assert_eq(graph.service_endpoints().length(), 2)
  assert_eq(removed_writer.service_endpoints().length(), 1)
  assert_eq(removed_writer.service_endpoints()[0].endpoint_gids(), [
    test_gid(3),
    test_gid(4),
  ])
  let removed_reader = graph.remove_service_endpoint(test_gid(3)).unwrap()
  assert_eq(removed_reader.service_endpoints().length(), 1)
  assert_eq(removed_reader.service_endpoints()[0].endpoint_gids(), [
    test_gid(1),
    test_gid(2),
  ])
  assert_true(graph.remove_service_endpoint(test_empty_gid()) is Err(_))
  assert_eq(graph.service_endpoints().length(), 2)
}

///|
test "NodeInfo full_name handles root and trailing-slash namespaces" {
  assert_eq(NodeInfo::new("talker", "/").full_name(), "/talker")
  assert_eq(NodeInfo::new("talker", "/demo/").full_name(), "/demo/talker")
  assert_eq(NodeInfo::new("talker", "/demo").full_name(), "/demo/talker")
  assert_eq(NodeInfo::new("talker", "").full_name(), "/talker")
}

///|
test "ServiceEndpointInfo supports one-endpoint services and defensive copies" {
  let gids = [test_gid(1)]
  let profiles = [Qos::reliable()]
  let info = ServiceEndpointInfo::new(
    "talker",
    "/demo",
    Service,
    "/one_endpoint",
    "example_interfaces/srv/One",
    "RIHS01_hash",
    gids,
    profiles,
  )
  gids.push(test_gid(2))
  profiles[0] = Qos::best_effort()
  assert_eq(info.endpoint_gids(), [test_gid(1)])
  assert_eq(info.endpoint_gids().length(), 1)
  assert_eq(info.qos_profiles().length(), 1)
  assert_eq(info.qos_profiles()[0], Qos::reliable())
  assert_eq(info.reader_gid(), test_gid(1))
  assert_eq(info.writer_gid(), test_empty_gid())
  assert_eq(info.qos(), Qos::reliable())

  let returned_gids = info.endpoint_gids()
  returned_gids.clear()
  let returned_profiles = info.qos_profiles()
  returned_profiles.clear()
  assert_eq(info.endpoint_gids().length(), 1)
  assert_eq(info.qos_profiles().length(), 1)
  assert_eq(info.reader_gid(), test_gid(1))

  let graph = Graph::new().add_service_endpoint(info).unwrap()
  assert_eq(graph.count_services("/one_endpoint"), 1)
  assert_eq(graph.count_clients("/one_endpoint"), 0)
  let stored = graph.services_info_by_service("/one_endpoint")
  assert_eq(stored.length(), 1)
  assert_eq(stored[0].endpoint_gids(), [test_gid(1)])
  assert_eq(stored[0].qos_profiles().length(), 1)
}

///|
test "ServiceEndpointInfo default accessors when metadata is empty" {
  let info = ServiceEndpointInfo::new(
    "talker",
    "/demo",
    Client,
    "/svc",
    "example_interfaces/srv/Svc",
    "",
    [],
    [],
  )
  assert_eq(info.reader_gid(), test_empty_gid())
  assert_eq(info.writer_gid(), test_empty_gid())
  assert_eq(info.endpoint_gids().length(), 0)
  assert_eq(info.qos_profiles().length(), 0)
  assert_eq(info.qos(), Qos::default())
}

///|
test "Graph mutators return Result and validate GIDs" {
  let base = Graph::new()
  let with_node = base.add_node(NodeInfo::new("talker", "/demo")).unwrap()
  assert_eq(with_node.node_names().length(), 1)
  let without_node = with_node.remove_node("talker", "/demo").unwrap()
  assert_eq(without_node.node_names().length(), 0)
  // Removing an absent node is still Ok.
  assert_eq(
    with_node.remove_node("missing", "/demo").unwrap().node_names().length(),
    1,
  )
  assert_true(base.remove_endpoint(test_empty_gid()) is Err(_))
  assert_true(base.remove_endpoint(test_short_gid()) is Err(_))
  assert_true(base.remove_service_endpoint(test_empty_gid()) is Err(_))
  assert_true(base.remove_service_endpoint(test_short_gid()) is Err(_))
  match base.remove_endpoint(test_empty_gid()) {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("an empty removal GID must be invalid")
  }
}

///|
test "GraphBuilder matches Graph insertion, replacement, and removal" {
  let builder = GraphBuilder::new()
  builder.add_node(NodeInfo::new("talker", "/demo"))
  builder.add_node(NodeInfo::new("listener", "/demo"))
  builder.add_node(NodeInfo::new("talker", "/demo"))
  builder
  .add_endpoint(
    test_endpoint(
      "talker",
      "/demo",
      Publisher,
      "/chatter",
      "std_msgs/msg/String",
      1,
    ),
  )
  .unwrap()
  builder
  .add_endpoint(
    test_endpoint(
      "listener",
      "/demo",
      Subscription,
      "/chatter",
      "std_msgs/msg/String",
      2,
    ),
  )
  .unwrap()
  builder
  .add_endpoint(
    test_endpoint(
      "talker",
      "/demo",
      Publisher,
      "/chatter2",
      "std_msgs/msg/String",
      1,
    ),
  )
  .unwrap()
  builder
  .add_service_endpoint(
    test_service_endpoint(
      "talker",
      "/demo",
      Client,
      "/svc",
      "example_interfaces/srv/Svc",
      4,
      5,
    ),
  )
  .unwrap()
  builder
  .add_service_endpoint(
    test_service_endpoint(
      "talker",
      "/demo",
      Client,
      "/svc",
      "example_interfaces/srv/Svc",
      5,
      8,
    ),
  )
  .unwrap()
  builder
  .add_service_endpoint(
    test_service_endpoint(
      "listener",
      "/demo",
      Service,
      "/svc",
      "example_interfaces/srv/Svc",
      6,
      7,
    ),
  )
  .unwrap()
  let built = builder.build()

  let mut graph = Graph::new()
  graph = graph.add_node(NodeInfo::new("talker", "/demo")).unwrap()
  graph = graph.add_node(NodeInfo::new("listener", "/demo")).unwrap()
  graph = graph.add_node(NodeInfo::new("talker", "/demo")).unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/chatter",
        "std_msgs/msg/String",
        1,
      ),
    )
    .unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "listener",
        "/demo",
        Subscription,
        "/chatter",
        "std_msgs/msg/String",
        2,
      ),
    )
    .unwrap()
  graph = graph
    .add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/chatter2",
        "std_msgs/msg/String",
        1,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/svc",
        "example_interfaces/srv/Svc",
        4,
        5,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Client,
        "/svc",
        "example_interfaces/srv/Svc",
        5,
        8,
      ),
    )
    .unwrap()
  graph = graph
    .add_service_endpoint(
      test_service_endpoint(
        "listener",
        "/demo",
        Service,
        "/svc",
        "example_interfaces/srv/Svc",
        6,
        7,
      ),
    )
    .unwrap()

  assert_eq(built.node_names(), graph.node_names())
  assert_eq(built.endpoints(), graph.endpoints())
  assert_eq(built.service_endpoints(), graph.service_endpoints())
  assert_eq(built.count_publishers("/chatter"), 0)
  assert_eq(built.count_publishers("/chatter2"), 1)
  assert_eq(built.count_clients("/svc"), 1)
  assert_eq(built.count_services("/svc"), 1)
  assert_eq(built.clients_info_by_service("/svc")[0].endpoint_gids(), [
    test_gid(5),
    test_gid(8),
  ])

  // The builder rejects the same invalid insertions as Graph and stays usable.
  assert_true(
    builder.add_endpoint(
      test_endpoint(
        "talker",
        "/demo",
        Client,
        "/invalid",
        "std_msgs/msg/String",
        9,
      ),
    )
    is Err(_),
  )
  assert_true(
    builder.add_service_endpoint(
      test_service_endpoint(
        "talker",
        "/demo",
        Publisher,
        "/invalid",
        "example_interfaces/srv/Invalid",
        9,
        10,
      ),
    )
    is Err(_),
  )
  assert_eq(builder.build().endpoints().length(), 2)
  assert_eq(builder.build().service_endpoints().length(), 2)

  // build() returns an independent snapshot.
  let snapshot = builder.build()
  builder.add_node(NodeInfo::new("later", "/demo"))
  assert_eq(snapshot.node_names().length(), 2)
  assert_eq(builder.build().node_names().length(), 3)
}
