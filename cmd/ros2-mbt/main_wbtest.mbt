///|
test "successful cli results exit with status zero" {
  assert_eq(exit_code_for_result(Ok(())), 0)
}

///|
test "cli exit codes distinguish usage, missing resources, and runtime failures" {
  let cases : Array[(@errors.ErrorKind, Int32)] = [
    (InvalidArgument, 2),
    (NotFound, 3),
    (InvalidData, 1),
    (Unsupported, 1),
    (CapacityExceeded, 1),
    (Io, 1),
    (Protocol, 1),
    (Timeout, 1),
    (InvalidState, 1),
  ]
  for (kind, expected) in cases {
    assert_eq(
      exit_code_for_result(Err(@errors.RosError::new(kind, "failed"))),
      expected,
    )
  }
}

///|
test "cli error reports include the error kind for standard error" {
  assert_eq(
    error_report(@errors.RosError::invalid_argument("bad option")),
    "error: invalid argument: bad option",
  )
  assert_eq(
    error_report(@errors.RosError::io("permission denied")),
    "error: io error: permission denied",
  )
}

///|
test "cli option parse failures keep the original error and usage kind" {
  let err = match parse_rate_milli("abc") {
    Ok(_) => fail("expected the invalid rate to be rejected")
    Err(err) => err
  }
  assert_eq(err.kind(), InvalidArgument)
  assert_eq(
    err.context(),
    Some("option --rate must be a positive decimal number"),
  )
  assert_true(err.source_error() is Some(_))
  assert_true(err.to_string().contains("invalid argument: "))
}
