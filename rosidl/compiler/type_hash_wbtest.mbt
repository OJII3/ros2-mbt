///|
test "hash JSON quotes preserve non-ASCII characters" {
  assert_eq(rosidl_hash_json_quote("a\"b\\c猫"), "\"a\\\"b\\\\c猫\"")
}
