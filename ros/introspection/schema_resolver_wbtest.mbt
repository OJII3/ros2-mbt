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

///|
test "message schema type hash matches rosidl workspace hashing" {
  let root = @names.RosTypeIdentity::new("demo_msgs", "msg", "Pose").unwrap()
  let sources = [
    @rosidl.MessageSource::new("demo_msgs", "msg", "Pose", "Vector3 position").unwrap(),
    @rosidl.MessageSource::new(
      "demo_msgs", "msg", "Vector3", "float64 x\nfloat64 y\nfloat64 z",
    ).unwrap(),
  ]
  assert_eq(
    message_schema_type_hash(root, sources),
    Ok(
      "RIHS01_2dfc887d6b11780ee8fe04e575a313ee259383ad7e4193a3d0bffc6db3d8f328",
    ),
  )
  assert_true(
    validate_message_schema_type_hash(
      root, sources, "RIHS01_2dfc887d6b11780ee8fe04e575a313ee259383ad7e4193a3d0bffc6db3d8f328",
    )
    is Ok(_),
  )
  match
    validate_message_schema_type_hash(
      root, sources, "RIHS01_0000000000000000000000000000000000000000000000000000000000000000",
    ) {
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("mismatch"))
    }
    Ok(_) => fail("expected type hash mismatch to fail")
  }
  match validate_message_schema_type_hash(root, sources, "not-a-hash") {
    Err(error) => assert_eq(error.kind(), InvalidData)
    Ok(_) => fail("expected malformed type hash to fail")
  }
}

///|
test "resolved schema fields keep rosidl field metadata and defaults" {
  let root = @names.RosTypeIdentity::new("demo", "msg", "Defaults").unwrap()
  let schema = resolve_message_schema(root, [
    @rosidl.MessageSource::new(
      "demo", "msg", "Defaults", "int32 count 42\nstring<=8 label hi\nfloat64[3] samples [1.0, 2.0, 3.0]",
    ).unwrap(),
  ]).unwrap()
  let fields = schema.root().fields()
  assert_eq(fields[0].default_value(), Some("42"))
  assert_eq(fields[1].default_value(), Some("\"hi\""))
  assert_eq(fields[1].string_upper_bound(), Some(8))
  assert_eq(fields[2].default_value(), Some("[1.0, 2.0, 3.0]"))
  assert_eq(fields[2].collection().fixed_array_length(), Some(3))
}

///|
test "schema resolution accepts qualified nested type references" {
  let root = @names.RosTypeIdentity::new("demo", "msg", "Pose").unwrap()
  let sources = [
    @rosidl.MessageSource::new(
      "demo", "msg", "Pose", "geometry_msgs/msg/Vector3 position",
    ).unwrap(),
    @rosidl.MessageSource::new("geometry_msgs", "msg", "Vector3", "float64 x").unwrap(),
  ]
  let schema = resolve_message_schema(root, sources).unwrap()
  assert_eq(schema.root().fields()[0].type_name(), "geometry_msgs/msg/Vector3")
  assert_true(
    schema.find(
      @names.RosTypeIdentity::new("geometry_msgs", "msg", "Vector3").unwrap(),
    )
    is Some(_),
  )
}

///|
test "message schema type hash resolves external packages without MoonBit imports" {
  let root = @names.RosTypeIdentity::new("demo_msgs", "msg", "Pose").unwrap()
  let sources = [
    @rosidl.MessageSource::new(
      "demo_msgs", "msg", "Pose", "geometry_msgs/msg/Vector3 position",
    ).unwrap(),
    @rosidl.MessageSource::new(
      "geometry_msgs", "msg", "Vector3", "float64 x\nfloat64 y\nfloat64 z",
    ).unwrap(),
  ]
  let schema = resolve_message_schema(root, sources).unwrap()
  assert_true(
    schema.find(
      @names.RosTypeIdentity::new("geometry_msgs", "msg", "Vector3").unwrap(),
    )
    is Some(_),
  )
  let hash = message_schema_type_hash(root, sources).unwrap()
  assert_true(hash.has_prefix("RIHS01_"))
}
