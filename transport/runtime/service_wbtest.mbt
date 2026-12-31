///|
async test "service client/server call over runtime handles" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(20U, "/service", "server")
    let client_node = test_node(20U, "/service", "client")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut response_result : Result[TestAddTwoIntsResponse, @errors.RosError] = Err(
      @errors.RosError::invalid_state("the service call did not run"),
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node.create_service_server_for(service_type).unwrap()
      let client = client_node.create_service_client_for(service_type).unwrap()
      group.spawn_bg() <| () => {
        let (request, token) = server.receive_request_for(service_type).unwrap()
        assert_eq(request, { a: 2L, b: 3L, })
        server.respond_for(service_type, token, { sum: 5L, }).unwrap()
      }
      response_result = client.call(service_type, { a: 2L, b: 3L, })
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
      assert_eq(client.close(), Ok(()))
      assert_eq(server.close(), Ok(()))
    }
    assert_eq(spin_result, Ok(()))
    assert_eq(response_result, Ok({ sum: 5L, }))
    ignore(server_node.close())
    ignore(client_node.close())
  })
}

///|
async test "service raw request, take_request, respond, and validation" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(21U, "/service_raw", "server")
    let client_node = test_node(21U, "/service_raw", "client")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node.create_service_server_for(service_type).unwrap()
      let client = client_node.create_service_client_for(service_type).unwrap()
      assert_true(
        test_wait_until(fn() { client.matched_server_count().unwrap() > 0 }),
      )
      assert_true(
        test_wait_until(fn() { server.matched_client_count().unwrap() > 0 }),
      )
      let token = client.request(b"raw request").unwrap()
      let mut taken : (Bytes, @rmw.RequestToken)? = None
      assert_true(
        test_wait_until(fn() {
          match server.take_request() {
            Ok(Some(value)) => {
              taken = Some(value)
              true
            }
            _ => false
          }
        }),
      )
      let (payload, server_token) = taken.unwrap()
      assert_eq(payload, b"raw request")
      let bad_token = @rmw.RequestToken::new(b"bad")
      match server.respond(bad_token, b"bad") {
        Ok(_) => fail("the server accepted an unknown request token")
        Err(error) => assert_eq(error.kind(), InvalidArgument)
      }
      match server.respond_for(service_type, bad_token, { sum: 0L, }) {
        Ok(_) => fail("the typed server accepted an unknown request token")
        Err(error) => assert_eq(error.kind(), InvalidArgument)
      }
      server.respond(server_token, b"raw response").unwrap()
      assert_eq(client.receive_response(token), Ok(b"raw response"))
      client.close().unwrap()
      server.close().unwrap()
      client.close().unwrap()
      server.close().unwrap()
      match client.request(b"closed") {
        Ok(_) => fail("the closed client accepted a request")
        Err(error) => assert_eq(error.kind(), InvalidState)
      }
      match client.receive_response(token) {
        Ok(_) => fail("the closed client accepted a response wait")
        Err(error) => assert_eq(error.kind(), InvalidState)
      }
      match client.call(service_type, { a: 0L, b: 0L, }) {
        Ok(_) => fail("the closed client accepted a call")
        Err(error) => assert_eq(error.kind(), InvalidState)
      }
      match server.take_request() {
        Ok(_) => fail("the closed server accepted a request take")
        Err(error) => assert_eq(error.kind(), InvalidState)
      }
      match server.respond(server_token, b"closed") {
        Ok(_) => fail("the closed server accepted a response")
        Err(error) => assert_eq(error.kind(), InvalidState)
      }
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    ignore(server_node.close())
    ignore(client_node.close())
  })
}

///|
async test "service call times out without a matched server" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(22U, "/service_timeout", "client")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let client = node
        .create_service_client_for(service_type, timeout_ms=50)
        .unwrap()
      match client.request(b"raw request") {
        Ok(_) => fail("the raw request succeeded without a matched server")
        Err(error) => assert_eq(error.kind(), InvalidState)
      }
      match client.call(service_type, { a: 1L, b: 2L, }) {
        Ok(_) => fail("the service call succeeded without a server")
        Err(error) => assert_eq(error.kind(), Timeout)
      }
      client.close().unwrap()
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    ignore(node.close())
  })
}

///|
async test "service call times out waiting for a response" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(27U, "/service_response_timeout", "server")
    let client_node = test_node(27U, "/service_response_timeout", "client")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node.create_service_server_for(service_type).unwrap()
      let client = client_node
        .create_service_client_for(service_type, timeout_ms=100)
        .unwrap()
      assert_true(
        test_wait_until(fn() { client.matched_server_count().unwrap() > 0 }),
      )
      let started = @async.now()
      match client.call(service_type, { a: 1L, b: 2L, }) {
        Ok(_) => fail("the service call succeeded without a response")
        Err(error) => assert_eq(error.kind(), Timeout)
      }
      assert_true(@async.now() - started >= 80L)
      client.close().unwrap()
      server.close().unwrap()
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    ignore(server_node.close())
    ignore(client_node.close())
  })
}

///|
async test "service call wakes when the client closes" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(23U, "/service_close", "client")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut call_result : Result[TestAddTwoIntsResponse, @errors.RosError] = Ok({
        sum: 0L,
      },
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let client = node
        .create_service_client_for(service_type, timeout_ms=5000)
        .unwrap()
      group.spawn_bg() <| () => {
        call_result = client.call(service_type, { a: 1L, b: 2L, })
      }
      @async.sleep(20)
      client.close().unwrap()
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    match call_result {
      Err(error) => assert_eq(error.kind(), InvalidState)
      Ok(_) => fail("the closed service client call must fail")
    }
    ignore(node.close())
  })
}

///|
test "pending service requests are bounded to 64 entries" {
  let pending = RosPendingServiceRequests::new()
  for index in 0..<64 {
    let token = @rmw.RequestToken::new(Bytes::from_array([index.to_byte()]))
    assert_true(
      pending.record(@rmw.ServiceRequest::new(b"payload", token)) is Ok(_),
    )
  }
  assert_true(pending.is_full())
  let extra = @rmw.ServiceRequest::new(
    b"payload",
    @rmw.RequestToken::new(b"extra"),
  )
  match pending.record(extra) {
    Ok(_) => fail("the pending service request queue exceeded its capacity")
    Err(error) => assert_eq(error.kind(), CapacityExceeded)
  }
}

///|
async test "service client waits when only the request side matches" {
  @async.with_timeout(15000, async fn() {
    let client_node = test_node(24U, "/service_request_only", "client")
    let probe_node = test_node(24U, "/service_request_only", "probe")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let service = service_type.service()
    let executor = Executor::new()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut raw_request_result : Result[@rmw.RequestToken, @errors.RosError] = Ok(
      @rmw.RequestToken::new(b"x"),
    )
    let mut call_result : Result[TestAddTwoIntsResponse, @errors.RosError] = Ok({
        sum: 0L,
      },
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      spawn_node_driver(probe_node, group)
      let probe_subscription = probe_node.participant
        .create_internal_subscription(
          service.dds_request_name(),
          service.dds_request_type_name(),
          @rmw.Qos::services_default(),
          service_type.request_type().type_hash(),
        )
        .unwrap()
      let client = client_node
        .create_service_client_for(service_type, timeout_ms=100)
        .unwrap()
      assert_true(
        test_wait_until(fn() {
          match probe_subscription.matched_publication_count() {
            Ok(count) => count > 0
            Err(_) => false
          }
        }),
      )
      assert_eq(client.matched_server_count(), Ok(0))
      raw_request_result = client.request(b"raw request")
      call_result = client.call(service_type, { a: 1L, b: 2L, })
      ignore(client.close())
      ignore(probe_subscription.close())
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    match raw_request_result {
      Ok(_) =>
        fail(
          "the service client accepted a request without a bidirectional match",
        )
      Err(error) => assert_eq(error.kind(), InvalidState)
    }
    match call_result {
      Ok(_) => fail("the service call succeeded without a response-side match")
      Err(error) => assert_eq(error.kind(), Timeout)
    }
    ignore(client_node.close())
    ignore(probe_node.close())
  })
}

///|
async test "service server ignores requests until the response side matches" {
  @async.with_timeout(15000, async fn() {
    let server_node = test_node(25U, "/service_response_only", "server")
    let client_node = test_node(25U, "/service_response_only", "client")
    let probe_node = test_node(25U, "/service_response_only", "probe")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let service = service_type.service()
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut unmatched_take : Result[
      (Bytes, @rmw.RequestToken)?,
      @errors.RosError,
    ] = Ok(None)
    let mut matched_take : Result[(Bytes, @rmw.RequestToken)?, @errors.RosError] = Ok(
      None,
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node.create_service_server_for(service_type).unwrap()
      spawn_node_driver(probe_node, group)
      let probe_publisher = probe_node.participant
        .create_internal_publisher(
          service.dds_request_name(),
          service.dds_request_type_name(),
          @rmw.Qos::services_default(),
          service_type.request_type().type_hash(),
        )
        .unwrap()
      assert_true(
        test_wait_until(fn() {
          match probe_publisher.subscriber_count() {
            Ok(count) => count > 0
            Err(_) => false
          }
        }),
      )
      assert_eq(server.matched_client_count(), Ok(0))
      probe_publisher.publish(b"raw request").unwrap()
      @async.sleep(100)
      unmatched_take = server.take_request()
      let client = client_node.create_service_client_for(service_type).unwrap()
      assert_true(
        test_wait_until(fn() { server.matched_client_count().unwrap() > 0 }),
      )
      matched_take = server.take_request()
      ignore(client.close())
      ignore(server.close())
      ignore(probe_publisher.close())
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_true(unmatched_take is Ok(None))
    match matched_take {
      Ok(Some((payload, _token))) => assert_eq(payload, b"raw request")
      Ok(None) =>
        fail("the server did not take the queued request after matching")
      Err(error) => fail(error.to_string())
    }
    ignore(server_node.close())
    ignore(client_node.close())
    ignore(probe_node.close())
  })
}

///|
async test "service call timeout cancels the token and a late response does not succeed" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(28U, "/service_late_response", "server")
    let client_node = test_node(28U, "/service_late_response", "client")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut first_result : Result[TestAddTwoIntsResponse, @errors.RosError] = Ok({
        sum: 0L,
      },
    )
    let mut second_result : Result[TestAddTwoIntsResponse, @errors.RosError] = Ok({
        sum: 0L,
      },
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node.create_service_server_for(service_type).unwrap()
      let client = client_node
        .create_service_client_for(service_type, timeout_ms=200)
        .unwrap()
      assert_true(
        test_wait_until(fn() { client.matched_server_count().unwrap() > 0 }),
      )
      assert_true(
        test_wait_until(fn() { server.matched_client_count().unwrap() > 0 }),
      )
      group.spawn_bg() <| () => {
        let (_, first_token) = server.receive_request_for(service_type).unwrap()
        @async.sleep(400)
        server.respond_for(service_type, first_token, { sum: 5L, }).unwrap()
        let (_, second_token) = server
          .receive_request_for(service_type)
          .unwrap()
        server.respond_for(service_type, second_token, { sum: 7L, }).unwrap()
      }
      first_result = client.call(service_type, { a: 1L, b: 2L, })
      @async.sleep(300)
      second_result = client.call(service_type, { a: 3L, b: 4L, })
      client.close().unwrap()
      server.close().unwrap()
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    match first_result {
      Err(error) => assert_eq(error.kind(), Timeout)
      Ok(_) => fail("the first service call must time out")
    }
    assert_eq(second_result, Ok({ sum: 7L, }))
    ignore(server_node.close())
    ignore(client_node.close())
  })
}

///|
async test "service respond failure keeps the pending request for a retry" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(29U, "/service_respond_retry", "server")
    let client_node = test_node(29U, "/service_respond_retry", "client")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node.create_service_server_for(service_type).unwrap()
      let client = client_node.create_service_client_for(service_type).unwrap()
      assert_true(
        test_wait_until(fn() { client.matched_server_count().unwrap() > 0 }),
      )
      assert_true(
        test_wait_until(fn() { server.matched_client_count().unwrap() > 0 }),
      )
      let _token = client.request(b"raw request").unwrap()
      let mut taken : (Bytes, @rmw.RequestToken)? = None
      assert_true(
        test_wait_until(fn() {
          match server.take_request() {
            Ok(Some(value)) => {
              taken = Some(value)
              true
            }
            _ => false
          }
        }),
      )
      let (_, server_token) = taken.unwrap()
      client.close().unwrap()
      assert_true(
        test_wait_until(fn() { server.matched_client_count().unwrap() == 0 }),
      )
      match server.respond(server_token, b"response") {
        Err(error) => assert_eq(error.kind(), InvalidState)
        Ok(_) => fail("responding without a matched client must fail")
      }
      let retry_client = client_node
        .create_service_client_for(service_type)
        .unwrap()
      assert_true(
        test_wait_until(fn() { server.matched_client_count().unwrap() > 0 }),
      )
      server.respond(server_token, b"response").unwrap()
      match server.respond(server_token, b"response again") {
        Err(error) => assert_eq(error.kind(), InvalidArgument)
        Ok(_) => fail("a responded token must not stay pending")
      }
      retry_client.close().unwrap()
      server.close().unwrap()
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    ignore(server_node.close())
    ignore(client_node.close())
  })
}

///|
async test "service server discard_request releases a taken request token" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(30U, "/service_discard", "server")
    let client_node = test_node(30U, "/service_discard", "client")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node.create_service_server_for(service_type).unwrap()
      let client = client_node.create_service_client_for(service_type).unwrap()
      assert_true(
        test_wait_until(fn() { client.matched_server_count().unwrap() > 0 }),
      )
      assert_true(
        test_wait_until(fn() { server.matched_client_count().unwrap() > 0 }),
      )
      let _token = client.request(b"discard request").unwrap()
      let mut taken : (Bytes, @rmw.RequestToken)? = None
      assert_true(
        test_wait_until(fn() {
          match server.take_request() {
            Ok(Some(value)) => {
              taken = Some(value)
              true
            }
            _ => false
          }
        }),
      )
      let (_, server_token) = taken.unwrap()
      server.discard_request(server_token).unwrap()
      assert_eq(server.discard_request(server_token), Ok(()))
      assert_eq(
        server.discard_request(@rmw.RequestToken::new(b"unknown token")),
        Ok(()),
      )
      match server.respond(server_token, b"response") {
        Err(error) => assert_eq(error.kind(), InvalidArgument)
        Ok(_) => fail("a discarded request must not be answered")
      }
      client.close().unwrap()
      server.close().unwrap()
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    ignore(server_node.close())
    ignore(client_node.close())
  })
}

///|
async test "service graph entries expose the service type hash" {
  let node = test_node(36U, "/service_hash", "node")
  let service_hash = "RIHS01_e118de6bf5eeb66a2491b5bda11202e7b68f198d6f67922cf30364858239c81a"
  let service_type = test_add_two_ints_service_type(
    service_type_hash=service_hash,
  )
  let client = node.create_service_client_for(service_type).unwrap()
  let server = node.create_service_server_for(service_type).unwrap()
  let graph = node.graph()
  let clients = graph.clients_info_by_service("/add_two_ints")
  assert_eq(clients.length(), 1)
  assert_eq(clients[0].type_hash(), service_hash)
  let services = graph.services_info_by_service("/add_two_ints")
  assert_eq(services.length(), 1)
  assert_eq(services[0].type_hash(), service_hash)
  client.close().unwrap()
  server.close().unwrap()
  ignore(node.close())
}

///|
async test "service server rejects a take while the pending queue is full without consuming the request" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(37U, "/service_pending_full", "server")
    let client_node = test_node(37U, "/service_pending_full", "client")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node.create_service_server_for(service_type).unwrap()
      let client = client_node.create_service_client_for(service_type).unwrap()
      assert_true(
        test_wait_until(fn() { client.matched_server_count().unwrap() > 0 }),
      )
      assert_true(
        test_wait_until(fn() { server.matched_client_count().unwrap() > 0 }),
      )
      let _capacity_token = client.request(b"capacity request").unwrap()
      for index in 0..<64 {
        let token = @rmw.RequestToken::new(
          Bytes::from_array([index.to_byte(), 0xFF]),
        )
        assert_true(
          server.pending.record(@rmw.ServiceRequest::new(b"dummy", token))
          is Ok(_),
        )
      }
      assert_true(server.pending.is_full())
      match server.take_request() {
        Err(error) => assert_eq(error.kind(), CapacityExceeded)
        Ok(_) => fail("a full pending queue must reject a take")
      }
      server.pending.clear()
      let mut taken : (Bytes, @rmw.RequestToken)? = None
      assert_true(
        test_wait_until(fn() {
          match server.take_request() {
            Ok(Some(value)) => {
              taken = Some(value)
              true
            }
            _ => false
          }
        }),
      )
      assert_eq(taken.unwrap().0, b"capacity request")
      client.close().unwrap()
      server.close().unwrap()
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    ignore(server_node.close())
    ignore(client_node.close())
  })
}

///|
async test "service receive_request_for discards an undecodable request" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(38U, "/service_decode_discard", "server")
    let client_node = test_node(38U, "/service_decode_discard", "client")
    let service_type = test_add_two_ints_service_type(service_type_hash="")
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node.create_service_server_for(service_type).unwrap()
      let client = client_node.create_service_client_for(service_type).unwrap()
      assert_true(
        test_wait_until(fn() { client.matched_server_count().unwrap() > 0 }),
      )
      assert_true(
        test_wait_until(fn() { server.matched_client_count().unwrap() > 0 }),
      )
      let _bad_token = client.request(b"\xff\xff\xff").unwrap()
      match server.receive_request_for(service_type) {
        Err(error) => assert_eq(error.kind(), InvalidData)
        Ok(_) => fail("an undecodable request must fail")
      }
      assert_eq(server.pending.requests.length(), 0)
      let _raw_token = client.request(b"raw request").unwrap()
      let mut taken : (Bytes, @rmw.RequestToken)? = None
      assert_true(
        test_wait_until(fn() {
          match server.take_request() {
            Ok(Some(value)) => {
              taken = Some(value)
              true
            }
            _ => false
          }
        }),
      )
      assert_eq(taken.unwrap().0, b"raw request")
      client.close().unwrap()
      server.close().unwrap()
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    ignore(server_node.close())
    ignore(client_node.close())
  })
}
