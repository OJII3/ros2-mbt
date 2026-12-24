///|
fn test_gid(byte : Byte) -> Bytes {
  Bytes::from_array([byte])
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
    test_gid(reader_gid),
    test_gid(writer_gid),
    Qos::reliable(),
  )
}

///|
test "Graph queries mirror rmw graph operations" {
  let graph = Graph::new()
  graph.add_node(NodeInfo::new("talker", "/demo"))
  graph.add_node(NodeInfo::new("listener", "/demo"))
  graph.add_node(NodeInfo::new("talker", "/demo"))
  graph.add_endpoint(
    test_endpoint(
      "talker",
      "/demo",
      Publisher,
      "/chatter",
      "std_msgs/msg/String",
      1,
    ),
  )
  graph.add_endpoint(
    test_endpoint(
      "listener",
      "/demo",
      Subscription,
      "/chatter",
      "std_msgs/msg/String",
      2,
    ),
  )
  graph.add_endpoint(
    test_endpoint(
      "talker",
      "/demo",
      Publisher,
      "/other",
      "std_msgs/msg/Int32",
      3,
    ),
  )
  graph.add_service_endpoint(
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
  graph.add_service_endpoint(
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
  let graph = Graph::new()
  graph.add_node(NodeInfo::new("talker", "/demo"))
  graph.add_node(NodeInfo::new("listener", "/demo"))
  graph.add_endpoint(
    test_endpoint(
      "talker",
      "/demo",
      Publisher,
      "/chatter",
      "std_msgs/msg/String",
      1,
    ),
  )
  graph.add_endpoint(
    test_endpoint(
      "listener",
      "/demo",
      Subscription,
      "/chatter",
      "std_msgs/msg/String",
      2,
    ),
  )
  graph.add_service_endpoint(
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
  assert_eq(graph.count_publishers("/chatter"), 1)
  // Replacing the same GID updates rather than duplicates.
  graph.add_endpoint(
    test_endpoint(
      "talker",
      "/demo",
      Publisher,
      "/chatter2",
      "std_msgs/msg/String",
      1,
    ),
  )
  assert_eq(graph.count_publishers("/chatter"), 0)
  assert_eq(graph.count_publishers("/chatter2"), 1)
  // Replacing a service endpoint by either GID updates rather than duplicates.
  graph.add_service_endpoint(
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
  assert_eq(graph.count_clients("/add_two_ints"), 0)
  assert_eq(graph.count_clients("/other_service"), 1)
  graph.remove_endpoint(test_gid(1))
  assert_eq(graph.count_publishers("/chatter2"), 0)
  graph.remove_endpoint(test_gid(8))
  assert_eq(graph.count_clients("/other_service"), 0)
  graph.add_service_endpoint(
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
  graph.remove_node("listener", "/demo")
  assert_eq(graph.node_names().length(), 1)
  assert_eq(graph.count_subscribers("/chatter"), 0)
  assert_eq(graph.count_services("/remove_by_node"), 0)
}

///|
test "Graph queries sort deterministically with GID tie-breaks" {
  let graph = Graph::new()
  graph.add_node(NodeInfo::new("talker", "/demo"))
  graph.add_endpoint(
    test_endpoint(
      "talker",
      "/demo",
      Publisher,
      "/chatter",
      "std_msgs/msg/String",
      3,
    ),
  )
  graph.add_endpoint(
    test_endpoint(
      "talker",
      "/demo",
      Publisher,
      "/chatter",
      "std_msgs/msg/String",
      1,
    ),
  )
  graph.add_endpoint(
    test_endpoint(
      "talker",
      "/demo",
      Publisher,
      "/chatter",
      "std_msgs/msg/String",
      2,
    ),
  )
  let publishers = graph.publishers_info_by_topic("/chatter")
  assert_eq(publishers[0].gid(), test_gid(1))
  assert_eq(publishers[1].gid(), test_gid(2))
  assert_eq(publishers[2].gid(), test_gid(3))
  let endpoints = graph.endpoints()
  assert_eq(endpoints[0].gid(), test_gid(1))
  assert_eq(endpoints[1].gid(), test_gid(2))
  assert_eq(endpoints[2].gid(), test_gid(3))

  graph.add_service_endpoint(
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
  graph.add_service_endpoint(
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
  graph.add_service_endpoint(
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
  let clients = graph.clients_info_by_service("/svc")
  assert_eq(clients[0].endpoint_gids(), [test_gid(4), test_gid(5)])
  assert_eq(clients[1].endpoint_gids(), [test_gid(6), test_gid(7)])
  assert_eq(clients[2].endpoint_gids(), [test_gid(9), test_gid(8)])
}
