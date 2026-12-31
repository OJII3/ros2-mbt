///|
fn sample_error(message : String) -> Error {
  Failure(message)
}

///|
test "error constructors preserve kind and message" {
  let cases : Array[(@errors.RosError, @errors.ErrorKind, String, String)] = [
    (
      @errors.RosError::invalid_argument("bad arg"),
      InvalidArgument,
      "bad arg",
      "invalid argument: bad arg",
    ),
    (
      @errors.RosError::not_found("missing"),
      NotFound,
      "missing",
      "not found: missing",
    ),
    (
      @errors.RosError::invalid_data("corrupt"),
      InvalidData,
      "corrupt",
      "invalid data: corrupt",
    ),
    (
      @errors.RosError::unsupported("nope"),
      Unsupported,
      "nope",
      "unsupported: nope",
    ),
    (
      @errors.RosError::capacity_exceeded("full"),
      CapacityExceeded,
      "full",
      "capacity exceeded: full",
    ),
    (@errors.RosError::io("disk"), Io, "disk", "io error: disk"),
    (
      @errors.RosError::protocol("bad frame"),
      Protocol,
      "bad frame",
      "protocol error: bad frame",
    ),
    (@errors.RosError::timeout("late"), Timeout, "late", "timeout: late"),
    (
      @errors.RosError::invalid_state("closed"),
      InvalidState,
      "closed",
      "invalid state: closed",
    ),
  ]
  for (error, kind, message, rendered) in cases {
    assert_eq(error.kind(), kind)
    assert_eq(error.message(), message)
    assert_eq(error.context(), None)
    assert_eq(error.cause(), None)
    assert_true(error.source_error() is None)
    assert_eq(error.to_string(), rendered)
    assert_eq(@errors.RosError::new(kind, message), error)
  }
}

///|
test "to_string includes the kind label before the message" {
  assert_eq(
    @errors.RosError::invalid_argument("bad arg").to_string(),
    "invalid argument: bad arg",
  )
  assert_eq(@errors.RosError::io("disk").to_string(), "io error: disk")
  assert_eq(
    @errors.RosError::not_found("bag.mcap").to_string(),
    "not found: bag.mcap",
  )
  assert_eq(@errors.RosError::new(Timeout, "").to_string(), "timeout")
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
    "invalid data: failed to read MCAP record: bad record length",
  )
  let nested = wrapped.with_context("failed to stream bag")
  assert_eq(nested.kind(), InvalidData)
  assert_eq(nested.message(), "bad record length")
  assert_eq(nested.context(), Some("failed to stream bag"))
  assert_eq(nested.cause(), Some(wrapped))
  assert_eq(
    nested.to_string(),
    "invalid data: failed to stream bag: failed to read MCAP record: bad record length",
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
    "io error: could not open MCAP file: /tmp/bag.mcap: permission denied",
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

///|
test "wrap keeps the kind label of a differently-kinded cause" {
  let cause = @errors.RosError::invalid_data("bad record length")
  let wrapped = @errors.RosError::wrap(cause, Io, "could not read bag")
  assert_eq(
    wrapped.to_string(),
    "io error: could not read bag: invalid data: bad record length",
  )
}

///|
test "from_error keeps kind, message, and the original error" {
  let source = sample_error("parse failed")
  let error = @errors.RosError::from_error(InvalidArgument, source)
  assert_eq(error.kind(), InvalidArgument)
  assert_eq(error.message(), Error::to_string(source))
  assert_eq(error.context(), None)
  assert_eq(error.cause(), None)
  match error.source_error() {
    Some(kept) => assert_eq(Error::to_string(kept), Error::to_string(source))
    None => fail("expected the original MoonBit error to be preserved")
  }
  assert_eq(error.to_string(), "invalid argument: " + Error::to_string(source))
}

///|
test "io_error converts with the Io kind and keeps the original error" {
  let source = sample_error("disk full")
  let error = @errors.RosError::io_error(source)
  assert_eq(error.kind(), Io)
  assert_eq(error.message(), Error::to_string(source))
  assert_true(error.to_string().contains("io error: "))
  match error.source_error() {
    Some(kept) => assert_eq(Error::to_string(kept), Error::to_string(source))
    None => fail("expected the original MoonBit error to be preserved")
  }
}

///|
test "with_context propagates the preserved error and its kind label" {
  let source = sample_error("bad digit")
  let error = @errors.RosError::from_error(InvalidArgument, source).with_context(
    "option --rate must be a positive decimal number",
  )
  assert_eq(error.kind(), InvalidArgument)
  assert_eq(error.message(), Error::to_string(source))
  assert_eq(
    error.context(),
    Some("option --rate must be a positive decimal number"),
  )
  assert_eq(
    error.to_string(),
    "invalid argument: option --rate must be a positive decimal number: " +
    Error::to_string(source),
  )
  match error.source_error() {
    Some(kept) => assert_eq(Error::to_string(kept), Error::to_string(source))
    None => fail("expected the original MoonBit error to be preserved")
  }
}

///|
test "equality compares the preserved error text" {
  let left = @errors.RosError::from_error(Io, sample_error("disk full"))
  let same = @errors.RosError::from_error(Io, sample_error("disk full"))
  let other = @errors.RosError::from_error(
    Io,
    sample_error("permission denied"),
  )
  assert_eq(left, same)
  assert_true(left != other)
}
