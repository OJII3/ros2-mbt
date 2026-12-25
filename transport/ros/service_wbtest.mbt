///|
async test "service client/server call over runtime handles" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(20U, "/service", "server")
    let client_node = test_node(20U, "/service", "client")
    let service_type = test_add_two_ints_service_type()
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
    ignore(server_node.dispose_and_close())
    ignore(client_node.dispose_and_close())
  })
}

///|
async test "service raw request, take_request, respond, and validation" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(21U, "/service_raw", "server")
    let client_node = test_node(21U, "/service_raw", "client")
    let service_type = test_add_two_ints_service_type()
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
      assert_true(test_wait_until(fn() { client.matched_server_count() > 0 }))
      assert_true(test_wait_until(fn() { server.matched_client_count() > 0 }))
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
    ignore(server_node.dispose_and_close())
    ignore(client_node.dispose_and_close())
  })
}

///|
async test "service call times out without a matched server" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(22U, "/service_timeout", "client")
    let service_type = test_add_two_ints_service_type()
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
    ignore(node.dispose_and_close())
  })
}

///|
async test "service call wakes when the client closes" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(23U, "/service_close", "client")
    let service_type = test_add_two_ints_service_type()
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
    ignore(node.dispose_and_close())
  })
}
