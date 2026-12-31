///|
fn test_action_goal_id(tag : Byte) -> Bytes {
  Bytes::from_array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, tag])
}

///|
test "action goal table follows the goal lifecycle" {
  let table = RosActionGoalTable::new()
  let goal_id = test_action_goal_id(16)
  assert_eq(table.length(), 0)
  assert_eq(table.status(goal_id), None)
  assert_eq(
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED),
    Ok(()),
  )
  assert_eq(
    table.status(goal_id),
    Some(@action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED),
  )
  assert_eq(table.length(), 1)
  assert_eq(
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING),
    Ok(()),
  )
  assert_eq(
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELING),
    Ok(()),
  )
  assert_eq(
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED),
    Ok(()),
  )
  assert_eq(
    table.status(goal_id),
    Some(@action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED),
  )
  assert_eq(table.length(), 1)
  table.remove(goal_id)
  assert_eq(table.status(goal_id), None)
  assert_eq(table.length(), 0)
  table.remove(goal_id)
}

///|
test "action goal table allows republishing and rejects invalid transitions" {
  let table = RosActionGoalTable::new()
  let goal_id = test_action_goal_id(17)
  assert_eq(
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED),
    Ok(()),
  )
  assert_eq(
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED),
    Ok(()),
  )
  match
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING) {
    Err(error) =>
      fail("the accepted goal could not execute: " + error.to_string())
    Ok(_) => ()
  }
  match
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED) {
    Ok(_) => fail("an executing goal must not return to accepted")
    Err(error) => assert_eq(error.kind(), InvalidState)
  }
  assert_eq(
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED),
    Ok(()),
  )
  assert_eq(
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED),
    Ok(()),
  )
  match
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED) {
    Ok(_) => fail("a succeeded goal must not be canceled")
    Err(error) => assert_eq(error.kind(), InvalidState)
  }
}

///|
test "action goal table rejects unknown goals' invalid statuses" {
  let table = RosActionGoalTable::new()
  let goal_id = test_action_goal_id(18)
  match
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING) {
    Ok(_) => fail("an unknown goal must not jump to executing")
    Err(error) => assert_eq(error.kind(), InvalidState)
  }
  match
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED) {
    Ok(_) => fail("an unknown goal must not jump to succeeded")
    Err(error) => assert_eq(error.kind(), InvalidState)
  }
  match table.validate(goal_id, 99) {
    Ok(_) => fail("an unknown status code must be rejected")
    Err(error) => assert_eq(error.kind(), InvalidArgument)
  }
  match
    table.validate(
      Bytes::from_array([1, 2, 3]),
      @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED,
    ) {
    Ok(_) => fail("a short goal ID must be rejected")
    Err(error) => assert_eq(error.kind(), InvalidArgument)
  }
  assert_eq(table.status(goal_id), None)
  assert_eq(table.length(), 0)
}

///|
test "action goal table validation does not record the transition" {
  let table = RosActionGoalTable::new()
  let goal_id = test_action_goal_id(19)
  assert_eq(
    table.validate(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED),
    Ok(()),
  )
  assert_eq(table.status(goal_id), None)
  assert_eq(
    table.transition(goal_id, @action_msgs.ROS_ACTION_GOAL_STATUS_ABORTED),
    Ok(()),
  )
  assert_eq(
    table.status(goal_id),
    Some(@action_msgs.ROS_ACTION_GOAL_STATUS_ABORTED),
  )
  table.clear()
  assert_eq(table.length(), 0)
  assert_eq(table.status(goal_id), None)
}

///|
test "generate_action_goal_id returns distinct 16-byte IDs" {
  let first = match generate_action_goal_id() {
    Ok(value) => value
    Err(error) => fail("goal ID generation failed: " + error.to_string())
  }
  let second = match generate_action_goal_id() {
    Ok(value) => value
    Err(error) => fail("goal ID generation failed: " + error.to_string())
  }
  assert_eq(first.length(), 16)
  assert_eq(second.length(), 16)
  assert_true(first != second)
}
