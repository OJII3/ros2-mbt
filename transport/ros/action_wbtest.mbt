///|
priv struct ActionServerTestState {
  mut goal_seen : Bool
  mut goal_id : Bytes
  mut feedback_sent : Bool
  mut status_sent : Bool
}

///|
fn ActionServerTestState::new() -> ActionServerTestState {
  { goal_seen: false, goal_id: b"", feedback_sent: false, status_sent: false, }
}

///|
async test "action send_goal, feedback, result, and terminal status" {
  @async.with_timeout(15000, async fn() {
    let server_node = test_node(30U, "/action", "server")
    let client_node = test_node(30U, "/action", "client")
    let action_type = test_action_type()
    let hashes = test_action_hashes()
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut goal_result : Result[RosActionGoalHandle, @errors.RosError] = Err(
      @errors.RosError::invalid_state("the action goal did not run"),
    )
    let mut feedback_result : Result[TestActionFeedback, @errors.RosError] = Err(
      @errors.RosError::invalid_state("the action feedback did not run"),
    )
    let mut action_result : Result[
      RosActionResult[TestActionResult],
      @errors.RosError,
    ] = Err(@errors.RosError::invalid_state("the action result did not run"))
    let mut terminal_result : Result[
      @action_msgs.RosActionGoalStatus,
      @errors.RosError,
    ] = Err(
      @errors.RosError::invalid_state("the action terminal status did not run"),
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node
        .create_action_server_for(action_type, hashes)
        .unwrap()
      let client = client_node
        .create_action_client_for(action_type, hashes, timeout_ms=5000)
        .unwrap()
      let state = ActionServerTestState::new()
      let timer = server_node
        .create_timer(5, fn() {
          match server.take_send_goal_request(action_type) {
            Ok(Some((request, token))) => {
              state.goal_id = request.goal_id()
              state.goal_seen = true
              server.respond_send_goal(token, true, 0, 0U).unwrap()
              server
              .publish_goal_status(
                state.goal_id,
                @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED,
                0,
                0U,
              )
              .unwrap()
              server
              .publish_goal_status(
                state.goal_id,
                @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING,
                0,
                0U,
              )
              .unwrap()
            }
            Ok(None) => ()
            Err(message) => return Err(message)
          }
          if state.goal_seen && !state.feedback_sent {
            server
            .publish_feedback(action_type, state.goal_id, {
              sequence: [1, 2, 3],
            })
            .unwrap()
            state.feedback_sent = true
          }
          match server.take_get_result_request(action_type) {
            Ok(Some((_goal_id, token))) =>
              server
              .respond_get_result(
                action_type,
                token,
                @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
                { total: 42L, },
              )
              .unwrap()
            Ok(None) => ()
            Err(message) => return Err(message)
          }
          if state.goal_seen && !state.status_sent {
            server
            .publish_goal_status(
              state.goal_id,
              @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
              0,
              0U,
            )
            .unwrap()
            state.status_sent = true
          }
          Ok(())
        })
        .unwrap()
      let goal_id = Bytes::from_array([
        1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
      ])
      goal_result = client.send_goal(action_type, goal_id, { order: 6, })
      match goal_result {
        Ok(goal) => {
          assert_true(goal.accepted())
          feedback_result = client.receive_goal_feedback(action_type, goal)
          action_result = client.get_result(action_type, goal)
          terminal_result = client.receive_goal_terminal_status(goal)
        }
        Err(_) => ()
      }
      ignore(timer.cancel())
      ignore(client.close())
      ignore(server.close())
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_true(goal_result.unwrap().accepted())
    assert_eq(feedback_result, Ok({ sequence: [1, 2, 3], }))
    let result = action_result.unwrap()
    assert_eq(result.status(), @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED)
    assert_eq(result.result(), { total: 42L, })
    assert_true(result.succeeded())
    assert_eq(
      terminal_result.unwrap().status(),
      @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
    )
    ignore(server_node.close())
    ignore(client_node.close())
  })
}

///|
async test "action server creation does not wait for a client" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(31U, "/action_server", "server")
    let action_type = test_action_type()
    let hashes = test_action_hashes()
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
      let server = node.create_action_server_for(action_type, hashes).unwrap()
      assert_true(server.take_send_goal_request(action_type) is Ok(None))
      assert_true(server.take_get_result_request(action_type) is Ok(None))
      assert_true(server.take_cancel_goal_request() is Ok(None))
      server.close().unwrap()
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
async test "action client operations time out without a server" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(32U, "/action_client", "client")
    let action_type = test_action_type()
    let hashes = test_action_hashes()
    let goal_id = Bytes::from_array([
      1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
    ])
    let executor = Executor::new()
    executor.add_node(node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut send_goal_result : Result[RosActionGoalHandle, @errors.RosError] = Err(
      @errors.RosError::invalid_state("the action goal did not run"),
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let client = node
        .create_action_client_for(action_type, hashes, timeout_ms=50)
        .unwrap()
      send_goal_result = client.send_goal(action_type, goal_id, { order: 6, })
      client.close().unwrap()
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    match send_goal_result {
      Ok(_) => fail("the action send_goal succeeded without a server")
      Err(error) => assert_eq(error.kind(), Timeout)
    }
    ignore(node.close())
  })
}

///|
async test "action send_goal times out waiting for a response" {
  @async.with_timeout(10000, async fn() {
    let server_node = test_node(35U, "/action_response_timeout", "server")
    let client_node = test_node(35U, "/action_response_timeout", "client")
    let action_type = test_action_type()
    let hashes = test_action_hashes()
    let goal_id = Bytes::from_array([
      1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
    ])
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut send_goal_result : Result[RosActionGoalHandle, @errors.RosError] = Err(
      @errors.RosError::invalid_state("the action goal did not run"),
    )
    let mut send_goal_done = false
    let mut request_taken = false
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node
        .create_action_server_for(action_type, hashes)
        .unwrap()
      let client = client_node
        .create_action_client_for(action_type, hashes, timeout_ms=500)
        .unwrap()
      let timer = server_node
        .create_timer(5, fn() {
          match server.take_send_goal_request(action_type) {
            Ok(Some(_)) => request_taken = true
            Ok(None) => ()
            Err(message) => return Err(message)
          }
          Ok(())
        })
        .unwrap()
      group.spawn_bg() <| () => {
        send_goal_result = client.send_goal(action_type, goal_id, { order: 6, })
        send_goal_done = true
      }
      assert_true(test_wait_until(fn() { request_taken }))
      while !send_goal_done {
        @async.sleep(5)
      }
      match send_goal_result {
        Ok(_) => fail("the action send_goal succeeded without a response")
        Err(error) => assert_eq(error.kind(), Timeout)
      }
      timer.cancel().unwrap()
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
async test "action client creation does not require a running driver" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(33U, "/action_client_no_driver", "client")
    let action_type = test_action_type()
    let hashes = test_action_hashes()
    let client = node
      .create_action_client_for(action_type, hashes, timeout_ms=50)
      .unwrap()
    assert_eq(
      client.action().feedback_topic().ros_name(),
      action_type.action().feedback_topic().ros_name(),
    )
    client.close().unwrap()
    ignore(node.close())
  })
}

///|
async test "action status transient-local replays to a late action client" {
  @async.with_timeout(15000, async fn() {
    let server_node = test_node(34U, "/action_status_late", "server")
    let client_node = test_node(34U, "/action_status_late", "client")
    let action_type = test_action_type()
    let hashes = test_action_hashes()
    let goal_id = Bytes::from_array([
      1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
    ])
    let executor = Executor::new()
    executor.add_node(server_node).unwrap()
    executor.add_node(client_node).unwrap()
    let mut spin_done = false
    let mut spin_result : Result[Unit, @errors.RosError] = Ok(())
    let mut status_result : Result[
      @action_msgs.RosActionGoalStatus,
      @errors.RosError,
    ] = Err(
      @errors.RosError::invalid_state("the late action status did not arrive"),
    )
    @async.with_task_group() <| group => {
      group.spawn_bg(no_wait=true) <| () => {
        spin_result = executor.spin()
        spin_done = true
      }
      test_wait_executor_running(executor)
      let server = server_node
        .create_action_server_for(action_type, hashes)
        .unwrap()
      server
      .publish_goal_status(
        goal_id,
        @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED,
        0,
        0U,
      )
      .unwrap()
      server
      .publish_goal_status(
        goal_id,
        @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING,
        0,
        0U,
      )
      .unwrap()
      let client = client_node
        .create_action_client_for(action_type, hashes, timeout_ms=5000)
        .unwrap()
      status_result = client.receive_next_goal_status(goal_id)
      ignore(client.close())
      ignore(server.close())
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    assert_eq(
      status_result.unwrap().status(),
      @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING,
    )
    ignore(server_node.close())
    ignore(client_node.close())
  })
}

///|
async test "action server rejects goal status transitions out of order" {
  @async.with_timeout(10000, async fn() {
    let node = test_node(36U, "/action_goal_table", "server")
    let action_type = test_action_type()
    let hashes = test_action_hashes()
    let goal_id = Bytes::from_array([
      1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
    ])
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
      let server = node.create_action_server_for(action_type, hashes).unwrap()
      assert_eq(server.goal_status(goal_id), None)
      match
        server.publish_goal_status(
          goal_id,
          @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING,
          0,
          0U,
        ) {
        Ok(_) => fail("an unknown goal must not jump to executing")
        Err(error) => assert_eq(error.kind(), InvalidState)
      }
      assert_eq(server.goal_status(goal_id), None)
      server
      .publish_goal_status(
        goal_id,
        @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED,
        0,
        0U,
      )
      .unwrap()
      assert_eq(
        server.goal_status(goal_id),
        Some(@action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED),
      )
      server
      .publish_goal_status(
        goal_id,
        @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING,
        0,
        0U,
      )
      .unwrap()
      server
      .publish_goal_status(
        goal_id,
        @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELING,
        0,
        0U,
      )
      .unwrap()
      server
      .publish_goal_status(
        goal_id,
        @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED,
        0,
        0U,
      )
      .unwrap()
      assert_eq(
        server.goal_status(goal_id),
        Some(@action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED),
      )
      match
        server.publish_goal_status(
          goal_id,
          @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING,
          0,
          0U,
        ) {
        Ok(_) => fail("a canceled goal must not execute again")
        Err(error) => assert_eq(error.kind(), InvalidState)
      }
      match server.publish_goal_status(goal_id, 99, 0, 0U) {
        Ok(_) => fail("an unknown status code must be rejected")
        Err(error) => assert_eq(error.kind(), InvalidArgument)
      }
      match
        server.publish_goal_status(
          Bytes::from_array([1, 2, 3]),
          @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED,
          0,
          0U,
        ) {
        Ok(_) => fail("a short goal ID must be rejected")
        Err(error) => assert_eq(error.kind(), InvalidArgument)
      }
      ignore(server.close())
      executor.shutdown()
      while !spin_done {
        @async.sleep(1)
      }
    }
    assert_eq(spin_result, Ok(()))
    ignore(node.close())
  })
}
