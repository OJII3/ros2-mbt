///|
test "action GoalStatusArray CDR round trip preserves aligned entries" {
  let first_goal = @action_msgs.RosActionGoalInfo::new(
    Bytes::from_array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]),
    12,
    345U,
  )
  let second_goal = @action_msgs.RosActionGoalInfo::new(
    Bytes::from_array([16, 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1]),
    -2,
    999U,
  )
  let status_list = @action_msgs.RosActionGoalStatusArray::new([
    @action_msgs.RosActionGoalStatus::new(
      first_goal,
      @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED,
    ),
    @action_msgs.RosActionGoalStatus::new(
      second_goal,
      @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED,
    ),
  ])

  let parsed = @action_msgs.RosActionGoalStatusArray::from_cdr_bytes(
    status_list.to_cdr_bytes().unwrap(),
  ).unwrap()
  assert_eq(parsed, status_list)
  assert_eq(
    @action_msgs.RosActionGoalStatus::from_cdr_bytes(
      status_list.status_list()[0].to_cdr_bytes().unwrap(),
    ).unwrap(),
    status_list.status_list()[0],
  )
  assert_eq(
    @action_msgs.RosActionGoalInfo::from_cdr_bytes(
      first_goal.to_cdr_bytes().unwrap(),
    ).unwrap(),
    first_goal,
  )
}

///|
test "CancelGoal request and response CDR round trip" {
  let goal_info = @action_msgs.RosActionGoalInfo::new(
    Bytes::from_array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]),
    7,
    8U,
  )
  let request = @action_msgs.RosCancelGoalRequest::new(goal_info)
  assert_eq(
    @action_msgs.RosCancelGoalRequest::from_cdr_bytes(
      request.to_cdr_bytes().unwrap(),
    ).unwrap(),
    request,
  )

  let response = @action_msgs.RosCancelGoalResponse::new(0, [goal_info])
  assert_eq(
    @action_msgs.RosCancelGoalResponse::from_cdr_bytes(
      response.to_cdr_bytes().unwrap(),
    ).unwrap(),
    response,
  )
}

///|
test "action control CDR codecs reject malformed payloads" {
  let invalid_goal = @action_msgs.RosActionGoalInfo::new(
    Bytes::from_array([1, 2]),
    0,
    0U,
  )
  assert_true(invalid_goal.to_cdr_bytes() is Err(_))
  let goal_info = @action_msgs.RosActionGoalInfo::new(
    Bytes::from_array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]),
    0,
    0U,
  )
  let invalid_status = @action_msgs.RosActionGoalStatus::new(goal_info, 128)
  assert_true(invalid_status.to_cdr_bytes() is Err(_))
  assert_false(
    @action_msgs.RosActionGoalStatus::new(
      goal_info,
      @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED,
    ).is_terminal(),
  )
  assert_false(
    @action_msgs.RosActionGoalStatus::new(
      goal_info,
      @action_msgs.ROS_ACTION_GOAL_STATUS_EXECUTING,
    ).is_terminal(),
  )
  assert_false(
    @action_msgs.RosActionGoalStatus::new(
      goal_info,
      @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELING,
    ).is_terminal(),
  )
  for
    status in [
      @action_msgs.ROS_ACTION_GOAL_STATUS_SUCCEEDED,
      @action_msgs.ROS_ACTION_GOAL_STATUS_CANCELED,
      @action_msgs.ROS_ACTION_GOAL_STATUS_ABORTED,
    ] {
    assert_true(
      @action_msgs.RosActionGoalStatus::new(goal_info, status).is_terminal(),
    )
  }
  assert_true(
    @action_msgs.RosActionGoalStatusArray::from_cdr_bytes(
      Bytes::from_array([0, 1, 0, 0, 255, 255, 255, 255]),
    )
    is Err(_),
  )
  assert_true(
    @action_msgs.RosCancelGoalResponse::from_cdr_bytes(
      Bytes::from_array([0, 1, 0, 0, 0, 1, 0, 0, 0]),
    )
    is Err(_),
  )
}

///|
test "action message constructors isolate sequence inputs" {
  let goal_info = @action_msgs.RosActionGoalInfo::new(
    Bytes::from_array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]),
    1,
    2U,
  )
  let status = @action_msgs.RosActionGoalStatus::new(
    goal_info,
    @action_msgs.ROS_ACTION_GOAL_STATUS_ACCEPTED,
  )
  let status_list = [status]
  let array = @action_msgs.RosActionGoalStatusArray::new(status_list)
  status_list.clear()
  assert_eq(array.status_list(), [status])

  let goals = [goal_info]
  let response = @action_msgs.RosCancelGoalResponse::new(0, goals)
  goals.clear()
  assert_eq(response.goals_canceling(), [goal_info])
}

///|
test "action message type supports carry validated identities" {
  let support = @action_msgs.RosActionGoalStatusArray::type_support().unwrap()
  assert_eq(support.package_name(), "action_msgs")
  assert_eq(support.interface_namespace(), "msg")
  assert_eq(support.type_name(), "GoalStatusArray")
  assert_eq(
    support.type_hash(),
    "RIHS01_6c1684b00f177d37438febe6e709fc4e2b0d4248dca4854946f9ed8b30cda83e",
  )
  assert_eq(
    @action_msgs.RosCancelGoalRequest::type_support()
    .unwrap()
    .identity()
    .type_name(),
    "CancelGoal_Request",
  )
  assert_true(
    @action_msgs.RosActionGoalStatusArray::from_cdr_bytes(
      @action_msgs.RosActionGoalStatusArray::to_cdr_bytes(
        @action_msgs.RosActionGoalStatusArray::new([]),
      ).unwrap() +
      Bytes::from_array([1]),
    )
    is Err(_),
  )
}
