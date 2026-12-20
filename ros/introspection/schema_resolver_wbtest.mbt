///|
test "message schema resolver builds a namespace-aware model without I/O" {
  let root = @names.RosTypeIdentity::new("demo", "msg", "Root").unwrap()
  let nested = @names.RosTypeIdentity::new("demo", "msg", "Nested").unwrap()
  let sources = [
    @rosidl.MessageSource::new(
      "demo", "msg", "Root", "Nested[] items\nuint32 count",
    ).unwrap(),
    @rosidl.MessageSource::new("demo", "msg", "Nested", "int32 value").unwrap(),
  ]
  let schema = resolve_message_schema(root, sources).unwrap()
  assert_eq(schema.root().identity(), root)
  assert_eq(schema.root().fields()[0].name(), "items")
  assert_true(schema.find(nested) is Some(_))
  assert_true(
    schema.find(@names.RosTypeIdentity::new("demo", "srv", "Nested").unwrap())
    is None,
  )
  let duplicate = resolve_message_schema(root, [
    @rosidl.MessageSource::new("other", "msg", "Type", "int32 value").unwrap(),
  ])
  assert_true(duplicate is Err(_))
}
