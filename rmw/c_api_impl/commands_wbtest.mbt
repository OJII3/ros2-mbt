///|
extern "C" fn test_cmd_new(op : Int32) -> Int64 = "mbt_rmw_cmd_new"

///|
extern "C" fn test_cmd_free(cmd : Int64) -> Unit = "mbt_rmw_cmd_free"

///|
extern "C" fn test_cmd_run(cmd : Int64) -> Int32 = "mbt_rmw_cmd_run"

///|
test "unknown opcode is rejected" {
  let source = fake_source(99)
  source.args[0] = 123L
  assert_eq(decode_err(source).kind(), Unsupported)
}

///|
test "command errors map to bridge return codes" {
  assert_eq(
    ret_for_error(@errors.RosError::invalid_argument("bad argument")),
    RET_INVALID_ARGUMENT,
  )
  assert_eq(
    ret_for_error(@errors.RosError::unsupported("unsupported")),
    RET_UNSUPPORTED,
  )
  assert_eq(ret_for_error(@errors.RosError::not_found("missing")), RET_ERROR)
  assert_eq(
    ret_for_error(@errors.RosError::invalid_state("invalid state")),
    RET_ERROR,
  )
}

///|
async test "handle_command reports unknown and undecodable commands" {
  @async.with_task_group(async fn(group) {
    let state = RmwState::new()
    let unknown = test_cmd_new(99)
    handle_command(state, group, unknown)
    assert_eq(test_cmd_run(unknown), RET_UNSUPPORTED)
    assert_eq(pop_command(), unknown)
    test_cmd_free(unknown)

    let bad_event = test_cmd_new(OP_CREATE_EVENT)
    handle_command(state, group, bad_event)
    assert_eq(test_cmd_run(bad_event), RET_INVALID_ARGUMENT)
    assert_eq(pop_command(), bad_event)
    test_cmd_free(bad_event)
  })
}

///|
async test "event current count propagates entity count errors" {
  let participant = @runtime.DdsParticipant::new_ddsi(
    "/test", "event_error_node",
  ).unwrap()
  let publisher = participant
    .create_publisher(
      @rmw.PublisherOptions::new(
        "/event_error_topic",
        "std_msgs/msg/String",
        "",
        @rmw.Qos::reliable(depth=4),
      ),
    )
    .unwrap()
  let state = RmwState::new()
  state.publishers.set(7L, { node_id: 1L, handle: publisher, closed: false, })
  let event = EventState::{
    node_id: 1L,
    kind: EventPublisher,
    entity_id: 7L,
    last_count: 0,
    total_count: 0,
    closed: false,
  }
  state.events.set(8L, event)
  participant.close().unwrap()
  match event_current_count(state, event) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("event_current_count must propagate count errors")
  }
  match event_is_ready(state, 8L) {
    Err(error) => assert_eq(error.kind(), InvalidState)
    Ok(_) => fail("event_is_ready must propagate count errors")
  }
}
