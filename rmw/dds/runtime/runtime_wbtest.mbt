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
  participant_id? : UInt32,
) -> Result[DdsParticipant, @errors.RosError] {
  DdsParticipant::new_ddsi(
    node_namespace,
    node_name,
    participant_id?,
    guid_prefix=prefix,
    multicast_interface=0x7F000001U,
  )
}

///|
async fn runtime_wait_for_pubsub_match(
  publisher : PublisherHandle,
  subscription : SubscriptionHandle,
  timeout_ms : Int32,
) -> Bool {
  let deadline = @async.now() + timeout_ms.to_int64()
  while @async.now() < deadline {
    let publisher_matched = match publisher.subscriber_count() {
      Ok(count) => count > 0
      Err(_) => false
    }
    let subscriber_matched = match subscription.matched_publication_count() {
      Ok(count) => count > 0
      Err(_) => false
    }
    if publisher_matched && subscriber_matched {
      return true
    }
    @async.sleep(10)
  }
  false
}

///|
async fn runtime_wait_for_service_match(
  client : ClientHandle,
  service : ServiceHandle,
  timeout_ms : Int32,
) -> Bool {
  let deadline = @async.now() + timeout_ms.to_int64()
  while @async.now() < deadline {
    let client_matched = match client.matched_server_count() {
      Ok(count) => count > 0
      Err(_) => false
    }
    let service_matched = match service.matched_client_count() {
      Ok(count) => count > 0
      Err(_) => false
    }
    if client_matched && service_matched {
      return true
    }
    @async.sleep(10)
  }
  false
}

///|
async fn runtime_wait_for_deadline_gap(
  participant : DdsParticipant,
  min_remaining_ms : Int64,
) -> Bool {
  for _ in 0..<300 {
    let now = @async.now()
    let deadline = participant.shared.with_core_locked(fn() {
      participant.shared.core.next_deadline_ms()
    })
    match deadline {
      Some(deadline) if deadline - now >= min_remaining_ms => return true
      _ => ()
    }
    @async.sleep(10)
  }
  false
}

///|
fn runtime_test_assert_unique_local_endpoint_guids(
  participant : DdsParticipant,
) -> Unit raise {
  let endpoints = participant.shared.with_core_locked(fn() {
    participant.shared.core.local_endpoints()
  })
  for i in 0..<endpoints.length() {
    for j in (i + 1)..<endpoints.length() {
      assert_true(endpoints[i].endpoint_guid() != endpoints[j].endpoint_guid())
    }
  }
}

///|
fn runtime_test_assert_internal_entity(
  participant : DdsParticipant,
  topic_name : String,
  kind : Byte,
) -> Unit raise {
  let mut found = false
  let endpoints = participant.shared.with_core_locked(fn() {
    participant.shared.core.local_endpoints()
  })
  for endpoint in endpoints {
    if endpoint.topic_name() == topic_name {
      let entity_id = endpoint.endpoint_guid().entity_id()
      assert_eq(entity_id.kind(), kind)
      let key = entity_id.key()
      assert_eq(key[0].to_int(), 0xFF)
      found = true
    }
  }
  assert_true(found)
}

///|
fn runtime_test_local_endpoint_count(participant : DdsParticipant) -> Int32 {
  participant.shared.with_core_locked(fn() {
    participant.shared.core.local_endpoints().length()
  })
}

///|
fn runtime_test_push_event(
  participant : DdsParticipant,
  event : @dds_core.Event,
) -> Unit {
  participant.shared.with_core_locked(fn() {
    participant.shared.push_event_locked(event)
  })
}

///|
async fn runtime_test_pump_datagrams(
  source : DdsParticipant,
  target : DdsParticipant,
) -> Int32 {
  let discovery_locator = match
    source.shared.sockets.spdp.local_unicast_locator() {
    Ok(locator) => locator
    Err(_) => source.user_locator()
  }
  let user_locator = source.user_locator()
  let effects = source.shared.with_core_locked(fn() {
    let effects = source.shared.outbox
    source.shared.outbox = []
    effects
  })
  let mut delivered = 0
  for effect in effects {
    match effect.kind() {
      SendDatagram(socket, _, bytes) => {
        let source_locator = match socket {
          Discovery => discovery_locator
          User => user_locator
        }
        target.shared.with_core_gate(fn() {
          match
            target.shared.core.on_datagram(
              socket,
              source_locator,
              bytes,
              @async.now(),
            ) {
            Ok(_) => ()
            Err(error) => target.shared.record_participant_error_locked(error)
          }
          target.shared.drain_core_locked()
        })
        source.shared.with_core_locked(fn() {
          source.shared.core.on_effect_result(effect.id(), Ok(()), @async.now())
          source.shared.drain_core_locked()
        })
        delivered += 1
      }
    }
  }
  delivered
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
      publisher_participant.spawn_driver(group)
      subscriber_participant.spawn_driver(group)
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
      assert_true(runtime_wait_for_pubsub_match(publisher, subscription, 5000))
      assert_eq(publisher.topic_name(), "/runtime_chatter")
      assert_eq(publisher.type_name(), "std_msgs/msg/String")
      assert_eq(subscription.topic_name(), "/runtime_chatter")
      publisher.publish(b"hello runtime".exact_view()).unwrap()
      let sample = @async.with_timeout(5000, async fn() { subscription.take() })
        .unwrap()
        .unwrap()
      assert_eq(sample, b"hello runtime")
      let backing = b"\x00\x00hello view"
      publisher
      .publish(backing.exact_view(start=2, end=backing.length()))
      .unwrap()
      let view_sample = @async.with_timeout(5000, async fn() {
          subscription.take()
        })
        .unwrap()
        .unwrap()
      assert_eq(view_sample, b"hello view")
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
      server_participant.spawn_driver(group)
      client_participant.spawn_driver(group)
      let qos = @rmw.Qos::services_default()
      let service = server_participant
        .create_service(
          @rmw.ServiceOptions::new(
            "/runtime_add",
            "example_interfaces/srv/AddTwoInts",
            "",
            "",
            qos,
            service_type_hash="",
          ),
        )
        .unwrap()
      let client = client_participant
        .create_client(
          @rmw.ServiceOptions::new(
            "/runtime_add",
            "example_interfaces/srv/AddTwoInts",
            "",
            "",
            qos,
            service_type_hash="",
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
      assert_true(runtime_wait_for_service_match(client, service, 5000))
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
      talker_participant.spawn_driver(group)
      listener_participant.spawn_driver(group)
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
      participant.spawn_driver(group)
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
    participant.close().unwrap()
    subscription.close().unwrap()
    subscription.close().unwrap()
  })
}

///|
async test "runtime close is idempotent and flushes dispose effects" {
  @async.with_timeout(15000, async fn() {
    let closing = runtime_test_participant(
      runtime_test_prefix(151),
      "/runtime_close_effects",
      "closing",
    ).unwrap()
    let observer = runtime_test_participant(
      runtime_test_prefix(171),
      "/runtime_close_effects",
      "observer",
    ).unwrap()
    let qos = @rmw.Qos::reliable(depth=4)
    @async.with_task_group() <| group => {
      closing.spawn_driver(group)
      observer.spawn_driver(group)
      let publisher = closing
        .create_publisher(
          @rmw.PublisherOptions::new(
            "/runtime_close_effects_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      let subscription = observer
        .create_subscription(
          @rmw.SubscriptionOptions::new(
            "/runtime_close_effects_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      assert_true(runtime_wait_for_pubsub_match(publisher, subscription, 5000))
      ignore(
        observer
        .wait_for_graph(
          fn(graph) {
            runtime_graph_has_node(graph, "/runtime_close_effects", "closing")
          },
          timeout_ms=5000,
        )
        .unwrap(),
      )
      closing.close().unwrap()
      closing.close().unwrap()
      closing.close().unwrap()
      ignore(
        observer
        .wait_for_graph(
          fn(graph) {
            !runtime_graph_has_node(graph, "/runtime_close_effects", "closing") &&
            graph.count_publishers("/runtime_close_effects_topic") == 0
          },
          timeout_ms=5000,
        )
        .unwrap(),
      )
      assert_true(closing.is_closed())
      observer.close().unwrap()
    }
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
      @async.pause()
      assert_true(participant.is_driver_running())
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
      participant.close().unwrap()
    }
  })
}

///|
async test "runtime direct run followed by take succeeds when the task starts promptly" {
  @async.with_timeout(15000, async fn() {
    let publisher_participant = runtime_test_participant(
      runtime_test_prefix(254),
      "/runtime_direct_run_pub",
      "publisher",
    ).unwrap()
    let subscriber_participant = runtime_test_participant(
      runtime_test_prefix(255),
      "/runtime_direct_run_sub",
      "subscriber",
    ).unwrap()
    let qos = @rmw.Qos::reliable(depth=4)
    let publisher = publisher_participant
      .create_publisher(
        @rmw.PublisherOptions::new(
          "/runtime_direct_run_topic", "std_msgs/msg/String", "", qos,
        ),
      )
      .unwrap()
    let subscription = subscriber_participant
      .create_subscription(
        @rmw.SubscriptionOptions::new(
          "/runtime_direct_run_topic", "std_msgs/msg/String", "", qos,
        ),
      )
      .unwrap()
    let mut taken : Result[Bytes?, @errors.RosError] = Ok(None)
    let mut take_done = false
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        taken = subscription.take()
        take_done = true
      }
      group.spawn_bg(no_wait=true) <| () => { publisher_participant.run() }
      group.spawn_bg(no_wait=true) <| () => { subscriber_participant.run() }
      group.spawn_bg(no_wait=true) <| () => {
        if runtime_wait_for_pubsub_match(publisher, subscription, 5000) {
          publisher.publish(b"direct".exact_view()).unwrap()
        } else {
          fail("the direct-run participants did not match")
        }
      }
      let deadline = @async.now() + 8000L
      while !take_done && @async.now() < deadline {
        @async.sleep(1)
      }
      assert_true(take_done)
    }
    assert_eq(taken, Ok(Some(b"direct")))
    publisher_participant.close().unwrap()
    subscriber_participant.close().unwrap()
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

///|
async test "runtime driver wakes on publish effects before the next deadline" {
  @async.with_timeout(15000, async fn() {
    let publisher_participant = runtime_test_participant(
      runtime_test_prefix(211),
      "/runtime_wake",
      "talker",
      participant_id=110U,
    ).unwrap()
    let subscriber_participant = runtime_test_participant(
      runtime_test_prefix(213),
      "/runtime_wake",
      "listener",
      participant_id=111U,
    ).unwrap()
    @async.with_task_group() <| group => {
      publisher_participant.spawn_driver(group)
      subscriber_participant.spawn_driver(group)
      let qos = @rmw.Qos::reliable(depth=4)
      let publisher = publisher_participant
        .create_publisher(
          @rmw.PublisherOptions::new(
            "/runtime_wake_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      let subscription = subscriber_participant
        .create_subscription(
          @rmw.SubscriptionOptions::new(
            "/runtime_wake_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      assert_true(runtime_wait_for_pubsub_match(publisher, subscription, 5000))
      assert_true(runtime_wait_for_deadline_gap(publisher_participant, 800L))
      let started = @async.now()
      publisher.publish(b"wake".exact_view()).unwrap()
      let sample = @async.with_timeout(500, async fn() { subscription.take() })
        .unwrap()
        .unwrap()
      assert_eq(sample, b"wake")
      assert_true(@async.now() - started < 500L)
      subscription.close().unwrap()
      publisher.close().unwrap()
      subscriber_participant.close().unwrap()
      publisher_participant.close().unwrap()
    }
  })
}

///|
async test "runtime internal transient-local endpoints publish and subscribe" {
  @async.with_timeout(15000, async fn() {
    let publisher_participant = runtime_test_participant(
      runtime_test_prefix(215),
      "/runtime_internal",
      "talker",
      participant_id=112U,
    ).unwrap()
    let subscriber_participant = runtime_test_participant(
      runtime_test_prefix(217),
      "/runtime_internal",
      "listener",
      participant_id=113U,
    ).unwrap()
    @async.with_task_group() <| group => {
      publisher_participant.spawn_driver(group)
      subscriber_participant.spawn_driver(group)
      let qos = @rmw.Qos::transient_local(depth=1)
      let topic = "rt/runtime_internal_status"
      let type_name = "action_msgs/msg/GoalStatusArray"
      let publisher = publisher_participant
        .create_internal_publisher(topic, type_name, qos, "")
        .unwrap()
      let subscription = subscriber_participant
        .create_internal_subscription(topic, type_name, qos, "")
        .unwrap()
      assert_eq(publisher.topic_name(), topic)
      assert_eq(publisher.type_name(), type_name)
      assert_eq(publisher.type_hash(), "")
      assert_eq(publisher.qos(), qos)
      assert_eq(subscription.topic_name(), topic)
      assert_eq(subscription.type_name(), type_name)
      assert_eq(subscription.qos(), qos)
      runtime_test_assert_internal_entity(publisher_participant, topic, 0x03)
      runtime_test_assert_internal_entity(subscriber_participant, topic, 0x04)
      let user_publisher = publisher_participant
        .create_publisher(
          @rmw.PublisherOptions::new(
            "/runtime_internal_user",
            "std_msgs/msg/String",
            "",
            @rmw.Qos::reliable(depth=4),
          ),
        )
        .unwrap()
      let user_subscription = subscriber_participant
        .create_subscription(
          @rmw.SubscriptionOptions::new(
            "/runtime_internal_user",
            "std_msgs/msg/String",
            "",
            @rmw.Qos::reliable(depth=4),
          ),
        )
        .unwrap()
      runtime_test_assert_unique_local_endpoint_guids(publisher_participant)
      runtime_test_assert_unique_local_endpoint_guids(subscriber_participant)
      assert_true(runtime_wait_for_pubsub_match(publisher, subscription, 5000))
      publisher.publish(b"internal status".exact_view()).unwrap()
      let sample = @async.with_timeout(5000, async fn() { subscription.take() })
        .unwrap()
        .unwrap()
      assert_eq(sample, b"internal status")
      user_subscription.close().unwrap()
      user_publisher.close().unwrap()
      subscription.close().unwrap()
      publisher.close().unwrap()
      subscriber_participant.close().unwrap()
      publisher_participant.close().unwrap()
    }
  })
}

///|
async test "runtime close completes cleanup after cancellation and can rebind ports" {
  @async.with_timeout(15000, async fn() {
    let participant = runtime_test_participant(
      runtime_test_prefix(219),
      "/runtime_cancel_close",
      "node",
      participant_id=119U,
    ).unwrap()
    participant.shared.send_lock.acquire()
    let mut close_result : Result[Unit, @errors.RosError]? = None
    @async.with_task_group() <| group => {
      participant.spawn_driver(group)
      @async.pause()
      group.spawn_bg(no_wait=true) <| () => {
        @async.sleep(20)
        participant.shared.send_lock.release()
      }
      close_result = @async.with_timeout_opt(1, async fn() {
        participant.close()
      })
    }
    match close_result {
      Some(Err(error)) => fail("close failed: " + error.to_string())
      Some(Ok(_)) | None => ()
    }
    participant.close().unwrap()
    assert_true(participant.is_closed())
    assert_true(!participant.is_driver_running())
    assert_eq(participant.driver_state(), Stopped)
    let rebound = runtime_test_participant(
      runtime_test_prefix(221),
      "/runtime_cancel_close",
      "rebound",
      participant_id=119U,
    ).unwrap()
    rebound.close().unwrap()
  })
}

///|
async test "runtime handle close stays closed and idempotent after a core close error" {
  @async.with_timeout(10000, async fn() {
    let participant = runtime_test_participant(
      runtime_test_prefix(223),
      "/runtime_handle_error",
      "node",
      participant_id=118U,
    ).unwrap()
    let qos = @rmw.Qos::reliable(depth=4)
    let endpoint_count_before = runtime_test_local_endpoint_count(participant)
    let publisher = PublisherHandle::{
      participant,
      id: 0xFFFFUL,
      gid: participant.participant_guid(),
      topic_name: "/runtime_handle_error_topic",
      type_name: "std_msgs/msg/String",
      type_hash: "",
      qos,
      closed: false,
    }
    match publisher.close() {
      Err(error) => assert_eq(error.kind(), NotFound)
      Ok(_) => fail("closing an unknown publisher must report the core error")
    }
    assert_true(!publisher.is_active())
    publisher.close().unwrap()
    let subscription = SubscriptionHandle::{
      participant,
      id: 0xFFFFUL,
      gid: participant.participant_guid(),
      topic_name: "/runtime_handle_error_topic",
      type_name: "std_msgs/msg/String",
      type_hash: "",
      qos,
      closed: false,
    }
    match subscription.close() {
      Err(error) => assert_eq(error.kind(), NotFound)
      Ok(_) =>
        fail("closing an unknown subscription must report the core error")
    }
    assert_true(!subscription.is_active())
    subscription.close().unwrap()
    assert_eq(
      runtime_test_local_endpoint_count(participant),
      endpoint_count_before,
    )
    let real = participant
      .create_publisher(
        @rmw.PublisherOptions::new(
          "/runtime_handle_error_real", "std_msgs/msg/String", "", qos,
        ),
      )
      .unwrap()
    assert_eq(
      runtime_test_local_endpoint_count(participant),
      endpoint_count_before + 1,
    )
    real.close().unwrap()
    assert_eq(
      runtime_test_local_endpoint_count(participant),
      endpoint_count_before,
    )
    real.close().unwrap()
    participant.close().unwrap()
  })
}

///|
async test "runtime generated guid prefix starts with the vendor id" {
  @async.with_timeout(10000, async fn() {
    let participant = DdsParticipant::new_ddsi(
      "/runtime_vendor",
      "node",
      multicast_interface=0x7F000001U,
    ).unwrap()
    let prefix = participant.participant_guid().prefix().as_bytes()
    assert_eq(prefix[0], b'\x01')
    assert_eq(prefix[1], b'\x0F')
    assert_eq(participant.vendor_id(), @rtps_core.VendorId::new(1, 15))
    participant.close().unwrap()
  })
}

///|
async fn runtime_test_cancel_driver_flushes(
  publisher_prefix : Byte,
  subscriber_prefix : Byte,
  publisher_participant_id : UInt32,
  subscriber_participant_id : UInt32,
  sample_count : Int32,
  pause_before_cancel : Bool,
) -> Unit {
  @async.with_timeout(15000, async fn() {
    let publisher_participant = match
      runtime_test_participant(
        runtime_test_prefix(publisher_prefix),
        "/runtime_cancel_flush",
        "talker",
        participant_id=publisher_participant_id,
      ) {
      Ok(value) => value
      Err(error) =>
        fail("could not create the publisher participant: " + error.to_string())
    }
    let subscriber_participant = match
      runtime_test_participant(
        runtime_test_prefix(subscriber_prefix),
        "/runtime_cancel_flush",
        "listener",
        participant_id=subscriber_participant_id,
      ) {
      Ok(value) => value
      Err(error) =>
        fail(
          "could not create the subscriber participant: " + error.to_string(),
        )
    }
    let qos = @rmw.Qos::best_effort(depth=256)
    let publisher = publisher_participant
      .create_publisher(
        @rmw.PublisherOptions::new(
          "/runtime_cancel_flush_topic", "std_msgs/msg/String", "", qos,
        ),
      )
      .unwrap()
    let subscription = subscriber_participant
      .create_subscription(
        @rmw.SubscriptionOptions::new(
          "/runtime_cancel_flush_topic", "std_msgs/msg/String", "", qos,
        ),
      )
      .unwrap()
    @async.with_task_group() <| group => {
      subscriber_participant.spawn_driver(group)
      @async.with_task_group() <| sender_group => {
        publisher_participant.spawn_driver(sender_group)
        assert_true(
          runtime_wait_for_pubsub_match(publisher, subscription, 5000),
        )
        for _ in 0..<sample_count {
          publisher
          .publish(b"runtime cancellation sample".exact_view())
          .unwrap()
        }
        if pause_before_cancel {
          @async.pause()
        }
        sender_group.return_immediately()
      }
      for _ in 0..<sample_count {
        let sample = @async.with_timeout(5000, async fn() {
            subscription.take()
          })
          .unwrap()
          .unwrap()
        assert_eq(sample, b"runtime cancellation sample")
      }
      subscription.close().unwrap()
      publisher.close().unwrap()
      subscriber_participant.close().unwrap()
      publisher_participant.close().unwrap()
    }
  })
}

///|
async test "runtime driver cancellation flushes queued outbox effects" {
  runtime_test_cancel_driver_flushes(231, 233, 114U, 115U, 64, false)
}

///|
async test "runtime driver cancellation during a send batch keeps effects" {
  runtime_test_cancel_driver_flushes(235, 237, 116U, 117U, 64, true)
}

///|
async test "runtime preserves endpoint error ids and semantic events" {
  let participant = runtime_test_participant(
    runtime_test_prefix(241),
    "/runtime",
    "errors",
  ).unwrap()
  let first = @errors.RosError::capacity_exceeded("first endpoint error")
  let second = @errors.RosError::io("second endpoint error")
  ignore(participant.take_events())
  ignore(participant.take_endpoint_errors())
  runtime_test_push_event(participant, EndpointError(7UL, first))
  runtime_test_push_event(participant, EndpointError(9UL, second))
  let errors = participant.take_endpoint_errors()
  assert_eq(errors.length(), 2)
  assert_eq(errors[0].entity_id(), 7UL)
  assert_eq(errors[0].error(), first)
  assert_eq(errors[1].entity_id(), 9UL)
  assert_eq(errors[1].error(), second)
  assert_eq(participant.last_endpoint_error(), Some(second))
  assert_eq(participant.take_endpoint_errors().length(), 0)
  let events = participant.take_events()
  assert_eq(events.length(), 2)
  let mut matched = 0
  for event in events {
    match event {
      EndpointError(id, _) if id == 7UL || id == 9UL => matched += 1
      _ => ()
    }
  }
  assert_eq(matched, 2)
  assert_eq(participant.take_events().length(), 0)
  participant.close().unwrap()
}

///|
async test "runtime surfaces sample events and subscription overflow endpoint errors" {
  @async.with_timeout(15000, async fn() {
    let publisher_participant = runtime_test_participant(
      runtime_test_prefix(243),
      "/runtime",
      "talker",
    ).unwrap()
    let subscriber_participant = runtime_test_participant(
      runtime_test_prefix(245),
      "/runtime",
      "listener",
    ).unwrap()
    @async.with_task_group() <| group => {
      publisher_participant.spawn_driver(group)
      subscriber_participant.spawn_driver(group)
      let keep_all = @rmw.Qos::new(Reliable, Volatile, KeepAll, 0)
      let publisher = publisher_participant
        .create_publisher(
          @rmw.PublisherOptions::new(
            "/runtime_overflow", "std_msgs/msg/String", "", keep_all,
          ),
        )
        .unwrap()
      let subscription = subscriber_participant
        .create_subscription(
          @rmw.SubscriptionOptions::new(
            "/runtime_overflow", "std_msgs/msg/String", "", keep_all,
          ),
        )
        .unwrap()
      assert_true(runtime_wait_for_pubsub_match(publisher, subscription, 5000))
      ignore(publisher_participant.take_events())
      ignore(subscriber_participant.take_events())
      for _ in 0..<70 {
        publisher.publish(b"overflow".exact_view()).unwrap()
      }
      let deadline = @async.now() + 5000L
      let mut overflow_error = false
      while @async.now() < deadline && !overflow_error {
        for error in subscriber_participant.take_endpoint_errors() {
          if error.entity_id() == subscription.id &&
            error.error().kind() == CapacityExceeded {
            overflow_error = true
          }
        }
        if !overflow_error {
          @async.sleep(10)
        }
      }
      assert_true(overflow_error)
      let mut sample_event = false
      for event in subscriber_participant.take_events() {
        match event {
          SampleAvailable(id) =>
            if id == subscription.id {
              sample_event = true
            }
          _ => ()
        }
      }
      assert_true(sample_event)
      subscription.close().unwrap()
      publisher.close().unwrap()
      subscriber_participant.close().unwrap()
      publisher_participant.close().unwrap()
    }
  })
}

///|
async test "runtime service request requires a match and raw wait timeout does not cancel" {
  @async.with_timeout(15000, async fn() {
    let server_participant = runtime_test_participant(
      runtime_test_prefix(249),
      "/runtime",
      "service_wait_server",
    ).unwrap()
    let client_participant = runtime_test_participant(
      runtime_test_prefix(251),
      "/runtime",
      "service_wait_client",
    ).unwrap()
    @async.with_task_group() <| group => {
      server_participant.spawn_driver(group)
      client_participant.spawn_driver(group)
      let options = @rmw.ServiceOptions::new(
        "/runtime_service_wait",
        "std_srvs/srv/Empty",
        "",
        "",
        @rmw.Qos::services_default(),
        service_type_hash="",
      )
      let client = client_participant.create_client(options).unwrap()
      match client.request(b"unmatched") {
        Err(error) => assert_eq(error.kind(), InvalidState)
        Ok(_) => fail("an unmatched runtime request must fail immediately")
      }
      let service = server_participant.create_service(options).unwrap()
      assert_true(runtime_wait_for_service_match(client, service, 5000))
      ignore(client_participant.take_events())
      match client.request_until(b"past deadline", @async.now() - 1L) {
        Err(error) => assert_eq(error.kind(), InvalidArgument)
        Ok(_) => fail("a past request deadline must be rejected")
      }
      let now = @async.now()
      match client.request_until(b"current deadline", now) {
        Err(error) => assert_eq(error.kind(), InvalidArgument)
        Ok(_) => fail("a current request deadline must be rejected")
      }
      match client.call(b"call", timeout_ms=50) {
        Err(error) => assert_eq(error.kind(), Timeout)
        Ok(_) => fail("the service call must time out without a response")
      }
      let call_request = @async.with_timeout(5000, async fn() {
          service.take_request()
        })
        .unwrap()
        .unwrap()
      service.respond(call_request, b"late call response").unwrap()
      @async.sleep(50)
      assert_eq(client.pending_response_count().unwrap(), 0)
      let token = client.request(b"request").unwrap()
      let started = @async.now()
      match client.receive_response(token, timeout_ms=50) {
        Err(error) => {
          assert_eq(error.kind(), Timeout)
          assert_true(error.message().contains("50 ms"))
        }
        Ok(_) => fail("the response wait must time out")
      }
      assert_true(@async.now() - started >= 40L)
      assert_true(client.try_receive_response(token).unwrap() is None)
      client.cancel_request(token).unwrap()
      match client.try_receive_response(token) {
        Err(error) => assert_eq(error.kind(), InvalidArgument)
        Ok(_) => fail("a cancelled token must not stay valid")
      }
      match client.receive_response(token, timeout_ms=0) {
        Err(error) => assert_eq(error.kind(), InvalidArgument)
        Ok(_) => fail("a non-positive response timeout must be rejected")
      }
      client.close().unwrap()
      service.close().unwrap()
      client_participant.close().unwrap()
      server_participant.close().unwrap()
    }
  })
}

///|
async test "runtime handle GIDs and subscription sample metadata match graph and wire identity" {
  @async.with_timeout(15000, async fn() {
    let publisher_participant = runtime_test_participant(
      runtime_test_prefix(225),
      "/runtime_meta",
      "talker",
      participant_id=100U,
    ).unwrap()
    let subscriber_participant = runtime_test_participant(
      runtime_test_prefix(227),
      "/runtime_meta",
      "listener",
      participant_id=101U,
    ).unwrap()
    @async.with_task_group() <| group => {
      publisher_participant.spawn_driver(group)
      subscriber_participant.spawn_driver(group)
      let qos = @rmw.Qos::reliable(depth=4)
      let publisher = publisher_participant
        .create_publisher(
          @rmw.PublisherOptions::new(
            "/runtime_meta_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      let subscription = subscriber_participant
        .create_subscription(
          @rmw.SubscriptionOptions::new(
            "/runtime_meta_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      assert_true(runtime_wait_for_pubsub_match(publisher, subscription, 5000))
      assert_eq(publisher.gid().to_bytes().length(), 16)
      assert_eq(subscription.gid().to_bytes().length(), 16)
      assert_true(publisher.gid() != subscription.gid())
      let mut found_publisher = false
      let mut found_subscription = false
      for endpoint in publisher_participant.graph().endpoints() {
        if endpoint.name() == "/runtime_meta_topic" {
          match endpoint.kind() {
            Publisher =>
              if endpoint.gid() == publisher.gid().to_bytes() {
                found_publisher = true
              }
            Subscription =>
              if endpoint.gid() == subscription.gid().to_bytes() {
                found_subscription = true
              }
            _ => ()
          }
        }
      }
      assert_true(found_publisher)
      assert_true(found_subscription)
      publisher.publish(b"meta".exact_view()).unwrap()
      let taken = match
        @async.with_timeout(5000, async fn() { subscription.take_with_info() }) {
        Ok(Some(value)) => value
        Ok(None) => fail("expected a buffered runtime sample")
        Err(error) =>
          fail("subscription take with info failed: " + error.to_string())
      }
      assert_eq(taken.payload(), b"meta")
      let info = taken.info()
      assert_eq(info.writer_gid(), publisher.gid())
      assert_eq(info.sequence_number(), 1L)
      assert_true(info.source_timestamp_ns() > 0L)
      assert_true(info.source_timestamp_ns() <= info.reception_timestamp_ns())
      assert_true(info.reception_timestamp_ns() > 0L)
      assert_true(subscription.try_take_with_info().unwrap() is None)
      subscription.close().unwrap()
      publisher.close().unwrap()
      subscriber_participant.close().unwrap()
      publisher_participant.close().unwrap()
    }
  })
}

///|
async test "runtime service GIDs and request and response metadata" {
  @async.with_timeout(15000, async fn() {
    let server_participant = runtime_test_participant(
      runtime_test_prefix(229),
      "/runtime_meta",
      "server",
      participant_id=102U,
    ).unwrap()
    let client_participant = runtime_test_participant(
      runtime_test_prefix(231),
      "/runtime_meta",
      "client",
      participant_id=103U,
    ).unwrap()
    @async.with_task_group() <| group => {
      server_participant.spawn_driver(group)
      client_participant.spawn_driver(group)
      let options = @rmw.ServiceOptions::new(
        "/runtime_meta_service",
        "std_srvs/srv/Empty",
        "",
        "",
        @rmw.Qos::services_default(),
        service_type_hash="",
      )
      let service = server_participant.create_service(options).unwrap()
      let client = client_participant.create_client(options).unwrap()
      assert_true(runtime_wait_for_service_match(client, service, 5000))
      assert_eq(client.gid().to_bytes().length(), 16)
      assert_eq(service.gid().to_bytes().length(), 16)
      assert_true(client.gid() != service.gid())
      let clients = client_participant
        .graph()
        .clients_info_by_service("/runtime_meta_service")
      assert_eq(clients.length(), 1)
      assert_eq(clients[0].writer_gid(), Some(client.gid().to_bytes()))
      let services = server_participant
        .graph()
        .services_info_by_service("/runtime_meta_service")
      assert_eq(services.length(), 1)
      assert_eq(services[0].writer_gid(), Some(service.gid().to_bytes()))
      let waitset = WaitSet::new()
      assert_eq(waitset.add_service(service), 0)
      assert_eq(waitset.add_client(client), 0)
      let idle = waitset.wait(timeout_ms=20).unwrap()
      assert_true(idle.timed_out())
      assert_false(idle.service_ready(0))
      assert_false(idle.client_ready(0))
      let token = client.request(b"request").unwrap()
      let request_ready = waitset.wait(timeout_ms=5000).unwrap()
      assert_true(request_ready.service_ready(0))
      assert_false(request_ready.client_ready(0))
      let request_sample = match service.try_take_request_with_info().unwrap() {
        Some(value) => value
        None => fail("expected a buffered runtime service request")
      }
      assert_eq(request_sample.request().payload(), b"request")
      assert_eq(request_sample.request_id().writer_gid(), client.gid())
      assert_eq(request_sample.request_id().sequence_number(), 1L)
      let request_info = request_sample.info()
      assert_eq(request_info.writer_gid(), client.gid())
      assert_true(request_info.source_timestamp_ns() > 0L)
      assert_true(
        request_info.source_timestamp_ns() <=
        request_info.reception_timestamp_ns(),
      )
      service.respond(request_sample.request(), b"response").unwrap()
      let response_ready = waitset.wait(timeout_ms=5000).unwrap()
      assert_true(response_ready.client_ready(0))
      assert_false(response_ready.service_ready(0))
      let response = match
        client.try_receive_response_with_info(token).unwrap() {
        Some(value) => value
        None => fail("expected a buffered runtime service response")
      }
      assert_eq(response.payload(), b"response")
      assert_eq(response.request_id().writer_gid(), client.gid())
      assert_eq(response.request_id().sequence_number(), 1L)
      let response_info = response.sample_info()
      assert_eq(response_info.writer_gid(), service.gid())
      assert_eq(response_info.sequence_number(), 1L)
      assert_true(response_info.source_timestamp_ns() > 0L)
      assert_true(
        response_info.source_timestamp_ns() <=
        response_info.reception_timestamp_ns(),
      )
      service.close().unwrap()
      client.close().unwrap()
      server_participant.close().unwrap()
      client_participant.close().unwrap()
    }
  })
}

///|
async test "runtime relaxed request succeeds without a matched server" {
  @async.with_timeout(15000, async fn() {
    let client_participant = runtime_test_participant(
      runtime_test_prefix(233),
      "/runtime_relaxed",
      "client",
      participant_id=104U,
    ).unwrap()
    let server_participant = runtime_test_participant(
      runtime_test_prefix(235),
      "/runtime_relaxed",
      "server",
      participant_id=105U,
    ).unwrap()
    @async.with_task_group() <| group => {
      client_participant.spawn_driver(group)
      server_participant.spawn_driver(group)
      let options = @rmw.ServiceOptions::new(
        "/runtime_relaxed_service",
        "std_srvs/srv/Empty",
        "",
        "",
        @rmw.Qos::services_default(),
        service_type_hash="",
      )
      let client = client_participant.create_client(options).unwrap()
      assert_eq(client.matched_server_count().unwrap(), 0)
      match client.request(b"strict") {
        Err(error) => assert_eq(error.kind(), InvalidState)
        Ok(_) =>
          fail("the strict runtime request must require a matched server")
      }
      let token = client.request_relaxed(b"relaxed").unwrap()
      assert_true(client.try_receive_response(token).unwrap() is None)
      let now = @async.now()
      match client.request_relaxed_until(b"past", now - 1L) {
        Err(error) => assert_eq(error.kind(), InvalidArgument)
        Ok(_) => fail("a relaxed request must still reject a past deadline")
      }
      let token_until = client
        .request_relaxed_until(b"relaxed until", now + 5000L)
        .unwrap()
      assert_true(client.try_receive_response(token_until).unwrap() is None)
      let service = server_participant.create_service(options).unwrap()
      assert_true(runtime_wait_for_service_match(client, service, 5000))
      let matched_token = client.request(b"matched").unwrap()
      let request = match
        @async.with_timeout(5000, async fn() { service.take_request() }) {
        Ok(Some(value)) => value
        Ok(None) =>
          fail("expected the matched request to reach the service server")
        Err(error) => fail("service take request failed: " + error.to_string())
      }
      assert_eq(request.payload(), b"matched")
      service.respond(request, b"matched response").unwrap()
      let response = @async.with_timeout(5000, async fn() {
        client.receive_response(matched_token)
      }).unwrap()
      assert_eq(response, b"matched response")
      service.close().unwrap()
      client.close().unwrap()
      server_participant.close().unwrap()
      client_participant.close().unwrap()
    }
  })
}

///|
async test "runtime wait set waits on guard conditions and subscriptions" {
  @async.with_timeout(15000, async fn() {
    let guard_condition = GuardCondition::new()
    let waitset = WaitSet::new()
    assert_eq(waitset.add_guard_condition(guard_condition), 0)
    let immediate = waitset.wait(timeout_ms=0).unwrap()
    assert_true(immediate.timed_out())
    assert_false(immediate.any_ready())
    assert_false(immediate.guard_condition_ready(0))
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        @async.sleep(50)
        guard_condition.trigger()
      }
      let woken = waitset.wait(timeout_ms=5000).unwrap()
      assert_true(woken.guard_condition_ready(0))
      assert_true(woken.any_ready())
      assert_false(woken.timed_out())
    }
    let after = waitset.wait(timeout_ms=0).unwrap()
    assert_true(after.timed_out())
    assert_false(after.guard_condition_ready(0))
    let started = @async.now()
    let timed = waitset.wait(timeout_ms=30).unwrap()
    assert_true(timed.timed_out())
    assert_true(@async.now() - started >= 20L)
    match waitset.wait(timeout_ms=-1) {
      Err(error) => assert_eq(error.kind(), InvalidArgument)
      Ok(_) => fail("a negative wait set timeout must be rejected")
    }
    guard_condition.close()
    assert_true(guard_condition.is_closed())
    guard_condition.trigger()
    assert_false(guard_condition.is_triggered())
    match waitset.wait(timeout_ms=0) {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("a wait set with only closed entries must fail")
    }
    let publisher_participant = runtime_test_participant(
      runtime_test_prefix(237),
      "/runtime_waitset",
      "talker",
      participant_id=106U,
    ).unwrap()
    let subscriber_participant = runtime_test_participant(
      runtime_test_prefix(239),
      "/runtime_waitset",
      "listener",
      participant_id=107U,
    ).unwrap()
    @async.with_task_group() <| group => {
      publisher_participant.spawn_driver(group)
      subscriber_participant.spawn_driver(group)
      let qos = @rmw.Qos::reliable(depth=4)
      let publisher = publisher_participant
        .create_publisher(
          @rmw.PublisherOptions::new(
            "/runtime_waitset_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      let subscription = subscriber_participant
        .create_subscription(
          @rmw.SubscriptionOptions::new(
            "/runtime_waitset_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      assert_true(runtime_wait_for_pubsub_match(publisher, subscription, 5000))
      let set = WaitSet::new()
      assert_eq(set.add_subscription(subscription), 0)
      let condition = GuardCondition::new()
      assert_eq(set.add_guard_condition(condition), 0)
      let empty = set.wait(timeout_ms=20).unwrap()
      assert_true(empty.timed_out())
      assert_false(empty.subscription_ready(0))
      group.spawn_bg(no_wait=true) <| () => {
        @async.sleep(50)
        publisher.publish(b"ready".exact_view()).unwrap()
      }
      let ready = set.wait(timeout_ms=5000).unwrap()
      assert_true(ready.subscription_ready(0))
      assert_false(ready.timed_out())
      assert_eq(subscription.try_take().unwrap(), Some(b"ready"))
      let drained = set.wait(timeout_ms=20).unwrap()
      assert_true(drained.timed_out())
      group.spawn_bg(no_wait=true) <| () => {
        @async.sleep(20)
        condition.trigger()
      }
      let triggered = set.wait(timeout_ms=5000).unwrap()
      assert_true(triggered.guard_condition_ready(0))
      assert_false(triggered.subscription_ready(0))
      set.clear()
      assert_eq(set.subscription_count(), 0)
      assert_eq(set.guard_condition_count(), 0)
      condition.close()
      subscription.close().unwrap()
      publisher.close().unwrap()
      subscriber_participant.close().unwrap()
      publisher_participant.close().unwrap()
    }
  })
}

///|
async test "runtime transient-local user topics replay the last payload" {
  @async.with_timeout(15000, async fn() {
    let publisher_participant = runtime_test_participant(
      runtime_test_prefix(241),
      "/runtime_transient_local",
      "talker",
      participant_id=108U,
    ).unwrap()
    let subscriber_participant = runtime_test_participant(
      runtime_test_prefix(243),
      "/runtime_transient_local",
      "listener",
      participant_id=109U,
    ).unwrap()
    @async.with_task_group() <| group => {
      publisher_participant.spawn_driver(group)
      subscriber_participant.spawn_driver(group)
      let qos = @rmw.Qos::transient_local(depth=1)
      let publisher = publisher_participant
        .create_publisher(
          @rmw.PublisherOptions::new(
            "/runtime_transient_local_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      publisher.publish(b"retained".exact_view()).unwrap()
      let subscription = subscriber_participant
        .create_subscription(
          @rmw.SubscriptionOptions::new(
            "/runtime_transient_local_topic", "std_msgs/msg/String", "", qos,
          ),
        )
        .unwrap()
      let sample = @async.with_timeout(5000, async fn() { subscription.take() })
        .unwrap()
        .unwrap()
      assert_eq(sample, b"retained")
      subscription.close().unwrap()
      publisher.close().unwrap()
      subscriber_participant.close().unwrap()
      publisher_participant.close().unwrap()
    }
  })
}

///|
async test "runtime service request expiry reports timeout and drops a late response" {
  @async.with_timeout(15000, async fn() {
    let server_participant = runtime_test_participant(
      runtime_test_prefix(253),
      "/runtime",
      "service_expiry_server",
    ).unwrap()
    let client_participant = runtime_test_participant(
      runtime_test_prefix(255),
      "/runtime",
      "service_expiry_client",
    ).unwrap()
    @async.with_task_group() <| group => {
      server_participant.spawn_driver(group)
      client_participant.spawn_driver(group)
      let options = @rmw.ServiceOptions::new(
        "/runtime_service_expiry",
        "std_srvs/srv/Empty",
        "",
        "",
        @rmw.Qos::services_default(),
        service_type_hash="",
      )
      let service = server_participant.create_service(options).unwrap()
      let client = client_participant.create_client(options).unwrap()
      assert_true(runtime_wait_for_service_match(client, service, 5000))
      ignore(client_participant.take_events())
      let token = client.request_until(b"request", @async.now() + 50L).unwrap()
      let request = @async.with_timeout(5000, async fn() {
          service.take_request()
        })
        .unwrap()
        .unwrap()
      @async.sleep(150)
      service.respond(request, b"late response").unwrap()
      @async.sleep(50)
      let mut saw_expired = false
      let mut saw_late_dropped = false
      for event in client_participant.take_events() {
        match event {
          RequestExpired(_, event_token) if event_token == token =>
            saw_expired = true
          LateResponseDropped(_, event_token) if event_token == token =>
            saw_late_dropped = true
          _ => ()
        }
      }
      assert_true(saw_expired)
      assert_true(saw_late_dropped)
      assert_eq(client.pending_response_count().unwrap(), 0)
      match client.try_receive_response(token) {
        Err(error) => assert_eq(error.kind(), Timeout)
        Ok(_) => fail("an expired request must report a timeout")
      }
      client.close().unwrap()
      service.close().unwrap()
      client_participant.close().unwrap()
      server_participant.close().unwrap()
    }
  })
}

///|
async test "runtime driver stop wakes blocked waiters with InvalidState" {
  @async.with_timeout(10000, async fn() {
    let participant = runtime_test_participant(
      runtime_test_prefix(249),
      "/runtime_stop_waiters",
      "node",
    ).unwrap()
    let service_participant = runtime_test_participant(
      runtime_test_prefix(251),
      "/runtime_stop_waiters",
      "service_node",
    ).unwrap()
    let qos = @rmw.Qos::reliable(depth=4)
    let subscription = participant
      .create_subscription(
        @rmw.SubscriptionOptions::new(
          "/runtime_stop_waiters_topic", "std_msgs/msg/String", "", qos,
        ),
      )
      .unwrap()
    let client = participant
      .create_client(
        @rmw.ServiceOptions::new(
          "/runtime_stop_waiters_service",
          "std_srvs/srv/Empty",
          "",
          "",
          @rmw.Qos::services_default(),
          service_type_hash="",
        ),
      )
      .unwrap()
    let service = service_participant
      .create_service(
        @rmw.ServiceOptions::new(
          "/runtime_stop_waiters_service",
          "std_srvs/srv/Empty",
          "",
          "",
          @rmw.Qos::services_default(),
          service_type_hash="",
        ),
      )
      .unwrap()
    let idle_service = service_participant
      .create_service(
        @rmw.ServiceOptions::new(
          "/runtime_stop_waiters_idle_service",
          "std_srvs/srv/Empty",
          "",
          "",
          @rmw.Qos::services_default(),
          service_type_hash="",
        ),
      )
      .unwrap()
    let mut take_result : Result[Bytes?, @errors.RosError] = Ok(None)
    let mut response_result : Result[Bytes, @errors.RosError] = Ok(b"")
    let mut request_result : Result[@rmw.ServiceRequest?, @errors.RosError] = Ok(
      None,
    )
    let mut graph_result : Result[@rmw.Graph, @errors.RosError] = Ok(
      participant.graph(),
    )
    let mut completed = 0
    @async.with_task_group() <| group => {
      @async.with_task_group() <| driver_group => {
        participant.spawn_driver(driver_group)
        service_participant.spawn_driver(driver_group)
        participant.ensure_driver_ready().unwrap()
        service_participant.ensure_driver_ready().unwrap()
        assert_true(runtime_wait_for_service_match(client, service, 5000))
        let token = client.request(b"request").unwrap()
        group.spawn_bg() <| () => {
          take_result = subscription.take()
          completed += 1
        }
        group.spawn_bg() <| () => {
          response_result = client.receive_response(token)
          completed += 1
        }
        group.spawn_bg() <| () => {
          request_result = idle_service.take_request()
          completed += 1
        }
        group.spawn_bg() <| () => {
          graph_result = participant.wait_for_graph(
            fn(_graph) { false },
            timeout_ms=5000,
          )
          completed += 1
        }
        @async.sleep(10)
      }
      assert_eq(participant.driver_state(), Stopped)
      assert_eq(service_participant.driver_state(), Stopped)
      let deadline = @async.now() + 3000L
      while completed < 4 && @async.now() < deadline {
        @async.sleep(1)
      }
      assert_eq(completed, 4)
    }
    match take_result {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("take must fail after the driver stops")
    }
    match response_result {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("receive_response must fail after the driver stops")
    }
    match request_result {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("take_request must fail after the driver stops")
    }
    match graph_result {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("wait_for_graph must fail after the driver stops")
    }
    subscription.close().unwrap()
    service.close().unwrap()
    idle_service.close().unwrap()
    client.close().unwrap()
    participant.close().unwrap()
    service_participant.close().unwrap()
  })
}

///|
async test "runtime ensure_driver_ready waits for a spawned driver" {
  @async.with_timeout(10000, async fn() {
    let participant = runtime_test_participant(
      runtime_test_prefix(251),
      "/runtime_spawned_wait",
      "node",
    ).unwrap()
    match participant.ensure_driver_ready() {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("a participant without a driver must not be ready")
    }
    let mut ready : Result[Unit, @errors.RosError] = Err(
      @errors.RosError::invalid_state("not ready yet"),
    )
    @async.with_task_group() <| group => {
      participant.spawn_driver(group)
      assert_eq(participant.driver_state(), Spawned)
      ready = @async.with_timeout(2000, async fn() {
        participant.ensure_driver_ready()
      })
      assert_true(participant.is_driver_running())
    }
    assert_eq(ready, Ok(()))
    assert_eq(participant.driver_state(), Stopped)
    match participant.ensure_driver_ready() {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("a stopped driver must not be ready")
    }
    participant.close().unwrap()
  })
}

///|
async test "runtime ensure_driver_ready times out for a spawned driver that never starts" {
  @async.with_timeout(5000, async fn() {
    let participant = runtime_test_participant(
      runtime_test_prefix(239),
      "/runtime_spawned_timeout",
      "node",
    ).unwrap()
    participant.shared.set_driver_state(Spawned)
    let started = @async.now()
    match participant.ensure_driver_ready() {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("a spawned driver that never starts must not be ready")
    }
    assert_true(@async.now() - started >= 900L)
    participant.close().unwrap()
  })
}

///|
async test "runtime ensure_driver_ready re-checks state when the wait times out" {
  @async.with_timeout(5000, async fn() {
    let participant = runtime_test_participant(
      runtime_test_prefix(237),
      "/runtime_timeout_recheck",
      "node",
    ).unwrap()
    participant.shared.set_driver_state(Spawned)
    let mut ready : Result[Unit, @errors.RosError] = Err(
      @errors.RosError::invalid_state("not ready yet"),
    )
    let mut wait_done = false
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        ready = participant.ensure_driver_ready()
        wait_done = true
      }
      @async.sleep(500)
      participant.shared.driver_state = Running
      let deadline = @async.now() + 3000L
      while !wait_done && @async.now() < deadline {
        @async.sleep(1)
      }
    }
    assert_true(wait_done)
    assert_eq(ready, Ok(()))
    participant.shared.set_driver_state(Stopped)
    participant.close().unwrap()
  })
}

///|
async test "runtime closed participant rejects waits without polling" {
  @async.with_timeout(5000, async fn() {
    let participant = runtime_test_participant(
      runtime_test_prefix(253),
      "/runtime_closed_wait",
      "node",
    ).unwrap()
    let qos = @rmw.Qos::reliable(depth=4)
    let subscription = participant
      .create_subscription(
        @rmw.SubscriptionOptions::new(
          "/runtime_closed_wait_topic", "std_msgs/msg/String", "", qos,
        ),
      )
      .unwrap()
    participant.close().unwrap()
    match subscription.take() {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("take on a closed participant must fail")
    }
    let ready = @async.with_timeout_opt(300, async fn() {
      participant.ensure_driver_ready()
    })
    match ready {
      Some(Err(error)) => assert_eq(error.kind(), InvalidState)
      Some(Ok(_)) => fail("a closed participant must not be ready")
      None => fail("ensure_driver_ready must not wait on a closed participant")
    }
  })
}

///|
async test "runtime reference queries reject closed handles with InvalidState" {
  let participant = runtime_test_participant(
    runtime_test_prefix(71),
    "/runtime_reference",
    "node",
  ).unwrap()
  let qos = @rmw.Qos::reliable(depth=4)
  let publisher = participant
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/runtime_reference_topic", "std_msgs/msg/String", "", qos,
      ),
    )
    .unwrap()
  let subscription = participant
    .create_subscription(
      @rmw.SubscriptionOptions::new(
        "/runtime_reference_topic", "std_msgs/msg/String", "", qos,
      ),
    )
    .unwrap()
  let service_options = @rmw.ServiceOptions::new(
    "/runtime_reference_service",
    "example_interfaces/srv/AddTwoInts",
    "",
    "",
    @rmw.Qos::services_default(),
    service_type_hash="",
  )
  let client = participant.create_client(service_options).unwrap()
  let service = participant.create_service(service_options).unwrap()
  assert_eq(publisher.subscriber_count().unwrap(), 0)
  assert_eq(publisher.history_length().unwrap(), 0)
  assert_eq(subscription.matched_publication_count().unwrap(), 0)
  assert_eq(subscription.queue_length().unwrap(), 0)
  assert_eq(client.matched_server_count().unwrap(), 0)
  assert_eq(client.pending_response_count().unwrap(), 0)
  assert_eq(service.matched_client_count().unwrap(), 0)
  assert_eq(service.pending_request_count().unwrap(), 0)
  publisher.close().unwrap()
  subscription.close().unwrap()
  client.close().unwrap()
  service.close().unwrap()
  match publisher.subscriber_count() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("subscriber_count on a closed publisher must fail")
  }
  match publisher.history_length() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("history_length on a closed publisher must fail")
  }
  match subscription.matched_publication_count() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) =>
      fail("matched_publication_count on a closed subscription must fail")
  }
  match subscription.queue_length() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("queue_length on a closed subscription must fail")
  }
  match client.matched_server_count() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("matched_server_count on a closed client must fail")
  }
  match client.pending_response_count() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("pending_response_count on a closed client must fail")
  }
  match service.matched_client_count() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("matched_client_count on a closed service must fail")
  }
  match service.pending_request_count() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("pending_request_count on a closed service must fail")
  }
  let unknown = PublisherHandle::{
    participant,
    id: 0xFFFFUL,
    gid: participant.participant_guid(),
    topic_name: "/runtime_reference_unknown",
    type_name: "std_msgs/msg/String",
    type_hash: "",
    qos,
    closed: false,
  }
  match unknown.subscriber_count() {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("subscriber_count on an unknown publisher must fail")
  }
  let late = participant
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/runtime_reference_late", "std_msgs/msg/String", "", qos,
      ),
    )
    .unwrap()
  participant.close().unwrap()
  match late.subscriber_count() {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("subscriber_count after participant close must fail")
  }
}

///|
async test "runtime counts dropped events by kind" {
  let participant = runtime_test_participant(
    runtime_test_prefix(63),
    "/runtime_dropped",
    "events",
  ).unwrap()
  ignore(participant.take_events())
  let capacity = RUNTIME_EVENT_CAPACITY.to_int()
  for _ in 0..<capacity {
    runtime_test_push_event(participant, SampleAvailable(1UL))
  }
  assert_eq(participant.dropped_event_count(), 0UL)
  runtime_test_push_event(participant, GraphChanged)
  runtime_test_push_event(participant, Matched(2UL, 1))
  runtime_test_push_event(participant, Closed)
  assert_eq(participant.dropped_event_count(), 3UL)
  assert_eq(participant.dropped_event_count_by_kind(SampleAvailable), 3UL)
  assert_eq(participant.dropped_event_count_by_kind(GraphChanged), 0UL)
  assert_eq(participant.dropped_event_count_by_kind(Matched), 0UL)
  assert_eq(participant.dropped_event_count_by_kind(Closed), 0UL)
  assert_eq(participant.dropped_event_count_by_kind(EndpointError), 0UL)
  ignore(participant.take_events())
  for _ in 0..<capacity {
    runtime_test_push_event(participant, GraphChanged)
  }
  runtime_test_push_event(participant, Closed)
  runtime_test_push_event(participant, GraphChanged)
  assert_eq(participant.dropped_event_count(), 5UL)
  assert_eq(participant.dropped_event_count_by_kind(GraphChanged), 2UL)
  assert_eq(participant.dropped_event_count_by_kind(SampleAvailable), 3UL)
  assert_eq(participant.dropped_event_count_by_kind(Closed), 0UL)
  participant.close().unwrap()
}

///|
test "runtime classifies every core event kind for graph and drop diagnostics" {
  let token = @rmw.RequestToken::new(b"token")
  let error = @errors.RosError::invalid_state("event classification")
  let cases : Array[(@dds_core.Event, EventKind, Bool)] = [
    (SampleAvailable(1UL), SampleAvailable, false),
    (RequestAvailable(2UL), RequestAvailable, false),
    (ResponseAvailable(3UL, token), ResponseAvailable, false),
    (RequestExpired(4UL, token), RequestExpired, false),
    (LateResponseDropped(5UL, token), LateResponseDropped, false),
    (Matched(6UL, 2), Matched, true),
    (GraphChanged, GraphChanged, true),
    (Closed, Closed, false),
    (EndpointError(7UL, error), EndpointError, false),
  ]
  for (event, kind, affects_graph) in cases {
    assert_eq(event_kind(event), kind)
    assert_eq(event_affects_graph(event), affects_graph)
  }
}

///|
async test "runtime attributes dropped events to every core event kind" {
  let participant = runtime_test_participant(
    runtime_test_prefix(64),
    "/runtime_dropped",
    "every_kind",
  ).unwrap()
  ignore(participant.take_events())
  let token = @rmw.RequestToken::new(b"token")
  let error = @errors.RosError::invalid_state("dropped event kind")
  let capacity = RUNTIME_EVENT_CAPACITY.to_int()
  let cases : Array[(@dds_core.Event, EventKind)] = [
    (SampleAvailable(1UL), SampleAvailable),
    (RequestAvailable(2UL), RequestAvailable),
    (ResponseAvailable(3UL, token), ResponseAvailable),
    (RequestExpired(4UL, token), RequestExpired),
    (LateResponseDropped(5UL, token), LateResponseDropped),
    (Matched(6UL, 2), Matched),
    (GraphChanged, GraphChanged),
    (Closed, Closed),
    (EndpointError(7UL, error), EndpointError),
  ]
  let mut expected_total = 0UL
  for (event, kind) in cases {
    ignore(participant.take_events())
    let before = participant.dropped_event_count_by_kind(kind)
    for _ in 0..<capacity {
      runtime_test_push_event(participant, event)
    }
    runtime_test_push_event(participant, event)
    assert_eq(participant.dropped_event_count_by_kind(kind), before + 1UL)
    expected_total += 1UL
  }
  assert_eq(participant.dropped_event_count(), expected_total)
  participant.close().unwrap()
}

///|
async test "change signal wakes waiters on notify and stays closed" {
  @async.with_timeout(5000, async fn() {
    let signal = ChangeSignal::new()
    assert_eq(signal.version(), 0UL)
    signal.notify()
    assert_eq(signal.version(), 1UL)
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        @async.sleep(10)
        signal.notify()
      }
      signal.wait_after(1UL)
    }
    assert_eq(signal.version(), 2UL)
    signal.close()
    assert_eq(signal.version(), 3UL)
    signal.close()
    assert_eq(signal.version(), 3UL)
    signal.wait_after(signal.version())
  })
}

///|
async test "runtime interleaves handle operations with driver datagram processing" {
  @async.with_timeout(15000, async fn() {
    let talker = runtime_test_participant(
      runtime_test_prefix(251),
      "/runtime_interleave",
      "talker",
    ).unwrap()
    let listener = runtime_test_participant(
      runtime_test_prefix(253),
      "/runtime_interleave",
      "listener",
    ).unwrap()
    let qos = @rmw.Qos::reliable(depth=8)
    let publisher = talker
      .create_publisher(
        @rmw.PublisherOptions::new(
          "/runtime_interleave_topic", "std_msgs/msg/String", "", qos,
        ),
      )
      .unwrap()
    let subscription = listener
      .create_subscription(
        @rmw.SubscriptionOptions::new(
          "/runtime_interleave_topic", "std_msgs/msg/String", "", qos,
        ),
      )
      .unwrap()
    let mut matched = false
    for _ in 0..<8 {
      ignore(runtime_test_pump_datagrams(talker, listener))
      let publisher_count = publisher.subscriber_count().unwrap()
      ignore(runtime_test_pump_datagrams(listener, talker))
      let subscription_count = subscription.matched_publication_count().unwrap()
      if publisher_count > 0 && subscription_count > 0 {
        matched = true
        break
      }
    }
    assert_true(matched)
    let payloads : Array[Bytes] = [b"one", b"two", b"three", b"four", b"five"]
    for payload in payloads {
      publisher.publish(payload.exact_view()).unwrap()
      ignore(runtime_test_pump_datagrams(talker, listener))
      match subscription.try_take() {
        Ok(Some(sample)) => assert_eq(sample, payload)
        Ok(None) => fail("the published sample was not delivered")
        Err(error) => fail("try_take failed: " + error.to_string())
      }
      ignore(runtime_test_pump_datagrams(listener, talker))
    }
    subscription.close().unwrap()
    publisher.close().unwrap()
    listener.close().unwrap()
    talker.close().unwrap()
  })
}

///|
async test "runtime driver reports send failures to the core" {
  @async.with_timeout(15000, async fn() {
    let participant = runtime_test_participant(
      runtime_test_prefix(41),
      "/runtime_effect_result",
      "sender",
    ).unwrap()
    let before = participant.shared.with_core_locked(fn() {
      participant.shared.core.failed_effect_count()
    })
    participant.shared.close_sockets()
    let flushed = participant.shared.flush_outbox()
    assert_true(flushed is Err(_))
    let after = participant.shared.with_core_locked(fn() {
      participant.shared.core.failed_effect_count()
    })
    assert_true(after > before)
    assert_true(participant.last_send_error() is Some(_))
    let now = @async.now()
    let deadline = participant.shared.with_core_locked(fn() {
      participant.shared.core.next_deadline_ms()
    })
    match deadline {
      Some(value) => assert_true(value <= now + 100L)
      None => fail("the failed discovery send scheduled no retry")
    }
    ignore(participant.close())
  })
}
