///|
test "parameter service prefix extracts the node prefix" {
  assert_eq(
    parameter_service_prefix(
      "/demo/moon_parameter_server/get_parameters", "get_parameters",
    ),
    Ok("/demo/moon_parameter_server"),
  )
  assert_true(
    parameter_service_prefix("/demo/node/set_parameters", "get_parameters")
    is Err(_),
  )
  assert_true(
    parameter_service_prefix("get_parameters", "get_parameters") is Err(_),
  )
}
