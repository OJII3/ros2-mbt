///|
test "successful cli results exit with status zero" {
  assert_eq(exit_code_for_result(Ok(())), 0)
}

///|
test "failed cli results exit with status one" {
  assert_eq(
    exit_code_for_result(Err(@errors.RosError::invalid_argument("bad option"))),
    1,
  )
}
