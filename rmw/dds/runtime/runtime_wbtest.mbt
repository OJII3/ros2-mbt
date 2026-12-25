///|
fn runtime_test_prefix(first : Byte) -> @rtps_core.GuidPrefix {
  @rtps_core.GuidPrefix::from_array([first, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]).unwrap()
}

///|
fn runtime_graph_has_node(
  graph : @rmw.Graph,
  node_namespace : String,
  name : String,
) -> Bool {
  for node in graph.node_names() {
    if node.node_namespace() == node_namespace && node.name() == name {
      return true
    }
  }
  false
}

///|
async fn runtime_test_participant(
  prefix : @rtps_core.GuidPrefix,
  node_namespace : String,
  node_name : String,
) -> Result[DdsParticipant, @errors.RosError] {
  DdsParticipant::new_ddsi(
    node_namespace,
    node_name,
    guid_prefix=prefix,
    multicast_interface=0x7F000001U,
  )
}

///|
async test "runtime discovers peers and delivers pub/sub samples" {
  @async.with_timeout(15000, async fn() {
    let publisher_participant = runtime_test_participant(
      runtime_test_prefix(1),
      "/runtime",
      "talker",
    ).unwrap()
    let subscriber_participant = runtime_test_participant(
      runtime_test_prefix(21),
      "/runtime",
      "listener",
    ).unwrap()
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => { publisher_participant.run() }
      group.spawn_bg(no_wait=true) <| () => { subscriber_participant.run() }
      let qos = @rmw.Qos::reliable(depth=4)
      let publisher = publisher_participant
        .create_publisher(
          @rmw.PublisherOptions::new(
            "/runtime_chatter", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      let subscription = subscriber_participant
        .create_subscription(
          @rmw.SubscriptionOptions::new(
            "/runtime_chatter", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      ignore(
        publisher_participant
        .wait_for_graph(
          fn(graph) { graph.count_subscribers("/runtime_chatter") > 0 },
          timeout_ms=5000,
        )
        .unwrap(),
      )
      let mut matched = false
      for _ in 0..<100 {
        if publisher.subscriber_count().unwrap() > 0 {
          matched = true
          break
        }
        @async.sleep(10)
      }
      assert_true(matched)
      assert_eq(publisher.topic_name(), "/runtime_chatter")
      assert_eq(publisher.type_name(), "std_msgs/msg/String")
      assert_eq(subscription.topic_name(), "/runtime_chatter")
      publisher.publish(b"hello runtime").unwrap()
      let sample = @async.with_timeout(5000, async fn() { subscription.take() })
        .unwrap()
        .unwrap()
      assert_eq(sample, b"hello runtime")
      assert_eq(subscription.matched_publication_count().unwrap(), 1)
      subscription.close().unwrap()
      subscription.close().unwrap()
      assert_true(!subscription.is_active())
      publisher.close().unwrap()
      assert_true(!publisher.is_active())
      subscriber_participant.close().unwrap()
      publisher_participant.close().unwrap()
    }
  })
}

///|
async test "runtime service request, response, and call" {
  @async.with_timeout(15000, async fn() {
    let server_participant = runtime_test_participant(
      runtime_test_prefix(41),
      "/runtime",
      "server",
    ).unwrap()
    let client_participant = runtime_test_participant(
      runtime_test_prefix(61),
      "/runtime",
      "client",
    ).unwrap()
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => { server_participant.run() }
      group.spawn_bg(no_wait=true) <| () => { client_participant.run() }
      let qos = @rmw.Qos::services_default()
      let service = server_participant
        .create_service(
          @rmw.ServiceOptions::new(
            "/runtime_add", "example_interfaces/srv/AddTwoInts", "", "", qos,
          ),
        )
        .unwrap()
      let client = client_participant
        .create_client(
          @rmw.ServiceOptions::new(
            "/runtime_add", "example_interfaces/srv/AddTwoInts", "", "", qos,
          ),
        )
        .unwrap()
      ignore(
        client_participant
        .wait_for_graph(
          fn(graph) { graph.count_services("/runtime_add") > 0 },
          timeout_ms=5000,
        )
        .unwrap(),
      )
      let mut call_result : Result[Bytes, @errors.RosError] = Err(
        @errors.RosError::invalid_state("the service call did not run"),
      )
      @async.with_task_group() <| calls => {
        calls.spawn_bg() <| () => { call_result = client.call(b"request") }
        let request = @async.with_timeout(5000, async fn() {
            service.take_request()
          })
          .unwrap()
          .unwrap()
        assert_eq(request.payload(), b"request")
        service.respond(request, b"response").unwrap()
      }
      assert_eq(call_result.unwrap(), b"response")
      let token = client.request(b"request2").unwrap()
      assert_true(client.try_receive_response(token).unwrap() is None)
      let mut second_response : Result[Bytes, @errors.RosError] = Err(
        @errors.RosError::invalid_state("the second service call did not run"),
      )
      @async.with_task_group() <| calls => {
        calls.spawn_bg() <| () => {
          let request = @async.with_timeout(5000, async fn() {
              service.take_request()
            })
            .unwrap()
            .unwrap()
          assert_eq(request.payload(), b"request2")
          service.respond(request, b"response2").unwrap()
        }
        second_response = @async.with_timeout(5000, async fn() {
          client.receive_response(token)
        })
      }
      assert_eq(second_response.unwrap(), b"response2")
      assert_eq(client.service_name(), "/runtime_add")
      assert_eq(service.service_name(), "/runtime_add")
      client.close().unwrap()
      service.close().unwrap()
      client_participant.close().unwrap()
      server_participant.close().unwrap()
    }
  })
}

///|
async test "runtime exchanges node identity and graph snapshots" {
  @async.with_timeout(15000, async fn() {
    let talker_participant = runtime_test_participant(
      runtime_test_prefix(81),
      "/runtime_graph",
      "talker",
    ).unwrap()
    let listener_participant = runtime_test_participant(
      runtime_test_prefix(101),
      "/runtime_graph",
      "listener",
    ).unwrap()
    assert_eq(talker_participant.node_namespace(), "/runtime_graph")
    assert_eq(talker_participant.node_name(), "talker")
    assert_eq(
      talker_participant.participant_guid().prefix(),
      runtime_test_prefix(81),
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => { talker_participant.run() }
      group.spawn_bg(no_wait=true) <| () => { listener_participant.run() }
      ignore(
        talker_participant
        .wait_for_graph(
          fn(graph) {
            runtime_graph_has_node(graph, "/runtime_graph", "talker") &&
            runtime_graph_has_node(graph, "/runtime_graph", "listener")
          },
          timeout_ms=5000,
        )
        .unwrap(),
      )
      ignore(
        listener_participant
        .wait_for_ros_graph(
          fn(graph) { graph.ros_participant_count() > 0 },
          timeout_ms=5000,
        )
        .unwrap(),
      )
      assert_true(
        runtime_graph_has_node(
          listener_participant.graph(),
          "/runtime_graph",
          "talker",
        ),
      )
      assert_true(listener_participant.local_user_locator() is Some(_))
      listener_participant.close().unwrap()
      talker_participant.close().unwrap()
    }
  })
}

///|
async test "runtime close wakes blocked take and is idempotent" {
  @async.with_timeout(15000, async fn() {
    let participant = runtime_test_participant(
      runtime_test_prefix(121),
      "/runtime_close",
      "node",
    ).unwrap()
    let qos = @rmw.Qos::reliable(depth=4)
    let subscription = participant
      .create_subscription(
        @rmw.SubscriptionOptions::new(
          "/runtime_close_topic", "std_msgs/msg/String", "", qos,
        ),
      )
      .unwrap()
    let mut take_result : Result[Bytes?, @errors.RosError] = Ok(
      Some(b"unexpected"),
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => { participant.run() }
      group.spawn_bg() <| () => { take_result = subscription.take() }
      @async.sleep(30)
      participant.close().unwrap()
    }
    match take_result {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("the blocked take must fail after close")
    }
    assert_true(participant.is_closed())
    assert_true(!subscription.is_active())
    participant.close().unwrap()
    participant.dispose_and_close().unwrap()
    subscription.close().unwrap()
    subscription.close().unwrap()
  })
}

///|
async test "runtime dispose_and_close is idempotent and close flushes effects" {
  @async.with_timeout(15000, async fn() {
    let participant = runtime_test_participant(
      runtime_test_prefix(141),
      "/runtime_dispose",
      "node",
    ).unwrap()
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => { participant.run() }
      participant.dispose_and_close().unwrap()
      participant.dispose_and_close().unwrap()
      participant.close().unwrap()
    }
    assert_true(participant.is_closed())
  })
}

///|
async test "runtime wait reports a missing driver instead of blocking forever" {
  @async.with_timeout(5000, async fn() {
    let participant = runtime_test_participant(
      runtime_test_prefix(161),
      "/runtime_driver",
      "node",
    ).unwrap()
    let qos = @rmw.Qos::reliable(depth=4)
    let subscription = participant
      .create_subscription(
        @rmw.SubscriptionOptions::new(
          "/runtime_driver_topic", "std_msgs/msg/String", "", qos,
        ),
      )
      .unwrap()
    match subscription.take() {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("take without a driver must fail instead of blocking")
    }
    participant.close().unwrap()
  })
}

///|
async test "runtime new_ddsi spawns the driver into a supplied task group" {
  @async.with_timeout(10000, async fn() {
    @async.with_task_group() <| group => {
      let participant = DdsParticipant::new_ddsi(
        "/runtime_group",
        "node",
        guid_prefix=runtime_test_prefix(181),
        multicast_interface=0x7F000001U,
        group~,
      ).unwrap()
      assert_true(participant.is_driver_started())
      let qos = @rmw.Qos::reliable(depth=4)
      let subscription = participant
        .create_subscription(
          @rmw.SubscriptionOptions::new(
            "/runtime_group_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      assert_eq(subscription.try_take().unwrap(), None)
      participant.close().unwrap()
      participant.dispose_and_close().unwrap()
    }
  })
}

///|
async test "runtime handles implement the synchronous RMW contracts" {
  @async.with_timeout(10000, async fn() {
    @async.with_task_group() <| group => {
      let participant = DdsParticipant::new_ddsi(
        "/runtime_contract",
        "node",
        guid_prefix=runtime_test_prefix(201),
        multicast_interface=0x7F000001U,
        group~,
      ).unwrap()
      let qos = @rmw.Qos::reliable(depth=4)
      let publisher = participant
        .create_publisher(
          @rmw.PublisherOptions::new(
            "/runtime_contract_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      let subscription = participant
        .create_subscription(
          @rmw.SubscriptionOptions::new(
            "/runtime_contract_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      let publisher_contract : &@rmw.Publisher = publisher
      let subscription_contract : &@rmw.Subscription = subscription
      assert_eq(publisher_contract.topic_name(), "/runtime_contract_topic")
      assert_eq(publisher_contract.type_name(), "std_msgs/msg/String")
      assert_eq(subscription_contract.qos().depth(), 4)
      publisher_contract.publish(b"contract").unwrap()
      assert_eq(subscription_contract.take_now().unwrap(), None)
      publisher_contract.close().unwrap()
      subscription_contract.close().unwrap()
      participant.close().unwrap()
    }
  })
}
