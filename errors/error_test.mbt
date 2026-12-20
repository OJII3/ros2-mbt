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
    assert_eq(error.context(), None)
    assert_eq(error.cause(), None)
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

///|
test "with_context preserves kind and cause while rendering context" {
  let original = @errors.RosError::invalid_data("bad record length")
  let wrapped = original.with_context("failed to read MCAP record")
  assert_eq(wrapped.kind(), InvalidData)
  assert_eq(wrapped.message(), "bad record length")
  assert_eq(wrapped.context(), Some("failed to read MCAP record"))
  assert_eq(wrapped.cause(), Some(original))
  assert_eq(
    wrapped.to_string(),
    "failed to read MCAP record: bad record length",
  )
  let nested = wrapped.with_context("failed to stream bag")
  assert_eq(nested.kind(), InvalidData)
  assert_eq(nested.message(), "bad record length")
  assert_eq(nested.context(), Some("failed to stream bag"))
  assert_eq(nested.cause(), Some(wrapped))
  assert_eq(
    nested.to_string(),
    "failed to stream bag: failed to read MCAP record: bad record length",
  )
  assert_true(nested != wrapped)
}

///|
test "wrap replaces kind and message while preserving the cause" {
  let cause = @errors.RosError::io("permission denied")
  let wrapped = @errors.RosError::wrap(
    cause,
    Io,
    "could not open MCAP file: /tmp/bag.mcap",
  )
  assert_eq(wrapped.kind(), Io)
  assert_eq(wrapped.message(), "could not open MCAP file: /tmp/bag.mcap")
  assert_eq(wrapped.context(), None)
  assert_eq(wrapped.cause(), Some(cause))
  assert_eq(
    wrapped.to_string(),
    "could not open MCAP file: /tmp/bag.mcap: permission denied",
  )
  assert_eq(
    wrapped,
    @errors.RosError::wrap(cause, Io, "could not open MCAP file: /tmp/bag.mcap"),
  )
  assert_true(
    wrapped !=
    @errors.RosError::wrap(cause, Io, "could not open another MCAP file"),
  )
  assert_true(
    wrapped !=
    @errors.RosError::wrap(
      @errors.RosError::io("other"),
      Io,
      "could not open MCAP file: /tmp/bag.mcap",
    ),
  )
}
