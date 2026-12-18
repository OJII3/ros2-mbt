///|
test "error constructors preserve kind and message" {
  let cases : Array[(@errors.RosError, @errors.ErrorKind, String)] = [
    (@errors.RosError::invalid_argument("bad arg"), InvalidArgument, "bad arg"),
    (@errors.RosError::not_found("missing"), NotFound, "missing"),
    (@errors.RosError::invalid_data("corrupt"), InvalidData, "corrupt"),
    (@errors.RosError::unsupported("nope"), Unsupported, "nope"),
    (@errors.RosError::capacity_exceeded("full"), CapacityExceeded, "full"),
    (@errors.RosError::io("disk"), Io, "disk"),
    (@errors.RosError::protocol("bad frame"), Protocol, "bad frame"),
    (@errors.RosError::timeout("late"), Timeout, "late"),
    (@errors.RosError::invalid_state("closed"), InvalidState, "closed"),
  ]
  for (error, kind, message) in cases {
    assert_eq(error.kind(), kind)
    assert_eq(error.message(), message)
    assert_eq(error.to_string(), message)
    assert_eq(@errors.RosError::new(kind, message), error)
  }
}

///|
test "error equality distinguishes kind and message" {
  assert_true(
    @errors.RosError::not_found("x") != @errors.RosError::invalid_state("x"),
  )
  assert_true(
    @errors.RosError::not_found("x") != @errors.RosError::not_found("y"),
  )
  assert_eq(@errors.RosError::not_found("x"), @errors.RosError::not_found("x"))
}
