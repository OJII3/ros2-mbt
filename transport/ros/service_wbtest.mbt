///|
async test "service wrappers validate request tokens and closed state" {
  let fixture = managed_node_fixture()
  defer fixture.close()
  let executor = Executor::new()
  executor.add_node(fixture.client_node).unwrap()
  executor.add_node(fixture.server_node).unwrap()
  let spin = ManagedSpinState::new()
  let service_type = managed_add_service_type("/wrapper_service")
  @async.with_timeout(8000, async fn() {
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin.result = executor.spin()
        spin.done = true
      }
      wait_executor_running(executor)
      let mut client_result : Result[RosServiceClient, @errors.RosError] = Err(
        @errors.RosError::invalid_state("client creation did not run"),
      )
      let mut server_result : Result[RosServiceServer, @errors.RosError] = Err(
        @errors.RosError::invalid_state("server creation did not run"),
      )
      @async.with_task_group() <| setup => {
        setup.spawn_bg() <| () => {
          client_result = fixture.client_node.create_service_client_for(
            service_type,
            timeout_ms=3000,
          )
        }
        setup.spawn_bg() <| () => {
          server_result = fixture.server_node.create_service_server_for(
            service_type,
            timeout_ms=3000,
          )
        }
      }
      let client = client_result.unwrap()
      let server = server_result.unwrap()
      let bad_token = @rmw.RequestToken::new(b"bad")
      let response = ManagedAddResponse::{ sum: 0L, }

      // Open wrappers reject malformed tokens as invalid arguments.
      match client.receive_response(bad_token) {
        Ok(_) => fail("client accepted a malformed request token")
        Err(message) => assert_eq(message.kind(), InvalidArgument)
      }
      match server.respond(bad_token, b"response") {
        Ok(_) => fail("server accepted a malformed request token")
        Err(message) => assert_eq(message.kind(), InvalidArgument)
      }
      match server.respond_for(service_type, bad_token, response) {
        Ok(_) => fail("typed server accepted a malformed request token")
        Err(message) => assert_eq(message.kind(), InvalidArgument)
      }

      // Trait methods delegate to the wrapper methods.
      assert_eq(@rmw.Client::service_name(client), client.service_name())
      assert_eq(@rmw.Client::type_name(client), client.type_name())
      assert_true(@rmw.Client::qos(client).validate() is Ok(_))
      assert_eq(@rmw.Service::service_name(server), server.service_name())
      assert_eq(@rmw.Service::type_name(server), server.type_name())
      assert_true(@rmw.Service::qos(server).validate() is Ok(_))
      assert_true(@rmw.Service::take_request(server) is Ok(None))
      match @rmw.Client::receive_response(client, bad_token) {
        Ok(_) => fail("client trait accepted a malformed request token")
        Err(message) => assert_eq(message.kind(), InvalidArgument)
      }
      let request = @rmw.ServiceRequest::new(
        b"request",
        @rmw.RequestToken::new(b"bad"),
      )
      match @rmw.Service::respond(server, request, b"response") {
        Ok(_) => fail("server trait accepted a malformed request token")
        Err(message) => assert_eq(message.kind(), InvalidArgument)
      }

      // Closing is idempotent and the closed state takes precedence over
      // malformed token validation.
      @rmw.Client::close(client).unwrap()
      @rmw.Service::close(server).unwrap()
      client.close().unwrap()
      server.close().unwrap()
      match client.receive_response(bad_token) {
        Ok(_) => fail("closed client accepted a request token")
        Err(message) => assert_eq(message.kind(), InvalidState)
      }
      match server.respond(bad_token, b"response") {
        Ok(_) => fail("closed server accepted a request token")
        Err(message) => assert_eq(message.kind(), InvalidState)
      }
      match server.respond_for(service_type, bad_token, response) {
        Ok(_) => fail("closed typed server accepted a request token")
        Err(message) => assert_eq(message.kind(), InvalidState)
      }
      match @rmw.Client::call(client, b"request") {
        Ok(_) => fail("closed client trait accepted a request")
        Err(message) => assert_eq(message.kind(), InvalidState)
      }
      match @rmw.Client::request(client, b"request") {
        Ok(_) => fail("closed client trait accepted a request")
        Err(message) => assert_eq(message.kind(), InvalidState)
      }
      match @rmw.Service::take_request(server) {
        Ok(_) => fail("closed server trait accepted a request")
        Err(message) => assert_eq(message.kind(), InvalidState)
      }
      @rmw.Client::close(client).unwrap()
      @rmw.Service::close(server).unwrap()
      executor.shutdown()
      while !spin.done {
        @async.pause()
      }
    }
  })
  assert_eq(spin.result, Ok(()))
}
