///|
test "generated field default constructor applies scalar and array defaults" {
  assert_eq(
    @codegen_fixture.Defaulted::default(),
    @codegen_fixture.Defaulted::new(true, 42, "hello world", [1, 2, 3], [], [
      0, 0,
    ]),
  )
}

///|
test "generated defaulted message constructor isolates all array inputs" {
  let samples = [1, 2, 3]
  let history = [4, 5]
  let zeros = [0, 0]
  let message = @codegen_fixture.Defaulted::new(
    true, 42, "hello", samples, history, zeros,
  )
  samples.clear()
  history.push(6)
  zeros.clear()
  assert_eq(message.samples(), [1, 2, 3])
  assert_eq(message.history(), [4, 5])
  assert_eq(message.zeros(), [0, 0])
}
