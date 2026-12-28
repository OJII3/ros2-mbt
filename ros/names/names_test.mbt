///|
test "ROS names map to DDS topic prefixes" {
  assert_eq(@names.ros_topic_to_dds("/chatter"), Ok("rt/chatter"))
  assert_eq(@names.ros_topic_to_dds("status"), Ok("rt/status"))
  assert_eq(
    @names.ros_service_request_to_dds("/add_two_ints"),
    Ok("rq/add_two_intsRequest"),
  )
  assert_eq(
    @names.ros_service_response_to_dds("/add_two_ints"),
    Ok("rr/add_two_intsReply"),
  )
}

///|
test "DDS topic names map back to validated ROS names" {
  let ros_name = @names.dds_topic_to_ros_name("rt/chatter").unwrap()
  assert_eq(ros_name.value(), "/chatter")
  assert_true(ros_name.is_absolute())
  let nested = @names.dds_topic_to_ros_name("rt/fibonacci/_action/status").unwrap()
  assert_eq(nested.value(), "/fibonacci/_action/status")
  assert_true(@names.dds_topic_to_ros_name("rq/chatterRequest") is Err(_))
  assert_true(@names.dds_topic_to_ros_name("rt/") is Err(_))
  assert_true(@names.dds_topic_to_ros_name("rt/bad//name") is Err(_))
}

///|
test "ROS interface names map to DDS type names and back" {
  let identity = @names.RosTypeIdentity::new("std_msgs", "msg", "String").unwrap()
  assert_eq(
    @names.ros_type_to_dds("std_msgs", "msg", "String"),
    Ok("std_msgs::msg::dds_::String_"),
  )
  assert_eq(
    @names.ros_type_path_to_dds("geometry_msgs/msg/Twist"),
    Ok("geometry_msgs::msg::dds_::Twist_"),
  )
  assert_eq(identity.to_type_path(), "std_msgs/msg/String")
  assert_eq(
    @names.dds_type_to_ros_type("geometry_msgs::msg::dds_::Twist_").unwrap(),
    @names.RosTypeIdentity::new("geometry_msgs", "msg", "Twist").unwrap(),
  )
  assert_true(
    @names.dds_type_to_ros_type("geometry_msgs::msg::Twist") is Err(_),
  )
  assert_true(@names.dds_type_to_ros_type("pkg::weird::dds_::T_") is Err(_))
}

///|
test "ROS names reject empty and malformed names" {
  for
    invalid in [
      "", "/", "//foo", "/foo/", "foo//bar", "foo-bar", "1foo", "/foo bar",
    ] {
    match @names.RosName::new(invalid) {
      Err(error) => assert_eq(error.kind(), InvalidArgument)
      Ok(_) => fail("expected invalid ROS name to fail: " + invalid)
    }
  }
  assert_eq(@names.RosName::new("/chatter").unwrap().value(), "/chatter")
  assert_eq(@names.RosName::new("chatter").unwrap().value(), "chatter")
  assert_eq(
    @names.RosName::new("/ns/node_1/_private").unwrap().value(),
    "/ns/node_1/_private",
  )
}

///|
test "ROS type identities reject malformed components and paths" {
  for
    (package_name, interface_namespace, type_name) in [
      ("", "msg", "String"),
      ("std-msgs", "msg", "String"),
      ("std_msgs", "field", "String"),
      ("std_msgs", "msg", "1String"),
      ("std_msgs", "msg", ""),
    ] {
    assert_true(
      @names.RosTypeIdentity::new(package_name, interface_namespace, type_name)
      is Err(_),
    )
  }
  assert_true(@names.RosTypeIdentity::parse("std_msgs/msg") is Err(_))
  assert_true(
    @names.RosTypeIdentity::parse("std_msgs/msg/String/extra") is Err(_),
  )
  assert_true(@names.RosTypeIdentity::parse("std_msgs/msg/Bad-Name") is Err(_))
}

///|
test "ROS type references resolve local and qualified forms" {
  let local_ref = @names.RosTypeReference::parse("Point").unwrap()
  assert_eq(
    local_ref.resolve("geometry_msgs", "msg").unwrap(),
    @names.RosTypeIdentity::new("geometry_msgs", "msg", "Point").unwrap(),
  )
  let package_local = @names.RosTypeReference::parse("std_msgs/Header").unwrap()
  assert_eq(
    package_local.resolve("geometry_msgs", "action").unwrap(),
    @names.RosTypeIdentity::new("std_msgs", "msg", "Header").unwrap(),
  )
  let explicit = @names.RosTypeReference::parse("pkg/srv/Request").unwrap()
  assert_eq(
    explicit.resolve("other", "msg").unwrap(),
    @names.RosTypeIdentity::new("pkg", "srv", "Request").unwrap(),
  )
  assert_true(@names.RosTypeReference::parse("pkg/bad/Type") is Err(_))
  assert_true(@names.RosTypeReference::parse("pkg/msg/Type/Extra") is Err(_))
}

///|
test "ROS type references resolve unqualified names by owner namespace" {
  let reference = @names.RosTypeReference::parse("Nested").unwrap()
  assert_eq(
    reference.resolve("demo_msgs", "msg").unwrap(),
    @names.RosTypeIdentity::new("demo_msgs", "msg", "Nested").unwrap(),
  )
  assert_eq(
    reference.resolve("demo_msgs", "srv").unwrap(),
    @names.RosTypeIdentity::new("demo_msgs", "msg", "Nested").unwrap(),
  )
  assert_eq(
    reference.resolve("demo_msgs", "action").unwrap(),
    @names.RosTypeIdentity::new("demo_msgs", "msg", "Nested").unwrap(),
  )
  assert_eq(
    reference
    .resolve_in_scope("demo_msgs", "action", fn(name) { name == "Nested" })
    .unwrap(),
    @names.RosTypeIdentity::new("demo_msgs", "action", "Nested").unwrap(),
  )
  assert_eq(
    reference.resolve_in_scope("demo_msgs", "action", fn(_) { false }).unwrap(),
    @names.RosTypeIdentity::new("demo_msgs", "msg", "Nested").unwrap(),
  )
  assert_eq(
    reference.resolve_in_scope("demo_msgs", "msg", fn(_) { true }).unwrap(),
    @names.RosTypeIdentity::new("demo_msgs", "msg", "Nested").unwrap(),
  )
  assert_eq(
    reference.resolve_in_scope("demo_msgs", "srv", fn(_) { true }).unwrap(),
    @names.RosTypeIdentity::new("demo_msgs", "msg", "Nested").unwrap(),
  )
  assert_eq(
    @names.RosTypeIdentity::resolve_reference("demo_msgs", "srv", "Nested").unwrap(),
    @names.RosTypeIdentity::new("demo_msgs", "msg", "Nested").unwrap(),
  )
  let package_reference = @names.RosTypeReference::parse("other_msgs/Header").unwrap()
  for owner_namespace in ["msg", "srv", "action"] {
    assert_eq(
      package_reference
      .resolve_in_scope("demo_msgs", owner_namespace, fn(_) { true })
      .unwrap(),
      @names.RosTypeIdentity::new("other_msgs", "msg", "Header").unwrap(),
    )
  }
  let explicit = @names.RosTypeReference::parse("other_msgs/action/Goal").unwrap()
  assert_eq(
    explicit.resolve_in_scope("demo_msgs", "msg", fn(_) { true }).unwrap(),
    @names.RosTypeIdentity::new("other_msgs", "action", "Goal").unwrap(),
  )
}

///|
test "relative ROS names normalize to absolute names" {
  assert_eq(
    @names.RosName::new("chatter").unwrap().normalize().value(),
    "/chatter",
  )
  assert_eq(
    @names.RosName::new("/chatter").unwrap().normalize().value(),
    "/chatter",
  )
  assert_eq(
    @names.RosName::new("ns/chatter").unwrap().normalize().value(),
    "/ns/chatter",
  )
  assert_true(@names.RosName::new("chatter").unwrap().normalize().is_absolute())
  let once = @names.RosName::new("ns/chatter").unwrap().normalize()
  assert_eq(once.normalize(), once)
}

///|
test "DDS topic names round-trip through normalized ROS names" {
  for name in ["/chatter", "chatter", "/ns/topic", "ns/topic", "/_hidden/topic"] {
    let ros_name = @names.RosName::new(name).unwrap()
    let dds_name = ros_name.to_dds_topic_name(Topic)
    assert_eq(
      @names.dds_topic_to_ros_name(dds_name).unwrap(),
      ros_name.normalize(),
    )
    assert_eq(@names.ros_topic_to_dds(name), Ok(dds_name))
  }
  assert_eq(
    @names.RosName::new("chatter").unwrap().to_dds_topic_name(Topic),
    @names.RosName::new("/chatter").unwrap().to_dds_topic_name(Topic),
  )
  let service = @names.RosName::new("add_two_ints").unwrap()
  assert_eq(service.to_dds_service_request_name(), "rq/add_two_intsRequest")
  assert_eq(service.to_dds_service_response_name(), "rr/add_two_intsReply")
}

///|
test "ROS type hashes require RIHS01 and 64 lowercase hex digits" {
  let valid = "RIHS01_df668c740482bbd48fb39d76a70dfd4bd59db1288021743503259e948f6b1a18"
  assert_eq(@names.RosTypeHash::new(valid).unwrap().value(), valid)
  for
    invalid in [
      "",
      "RIHS01_",
      "RIHS01_goal",
      "RIHS01_" + String::repeat("A", 64),
      "RIHS01_" + String::repeat("g", 64),
      "RIXX01_" + String::repeat("a", 64),
      valid + "0",
    ] {
    match @names.RosTypeHash::new(invalid) {
      Err(error) => assert_eq(error.kind(), InvalidArgument)
      Ok(_) => fail("expected invalid type hash to fail: " + invalid)
    }
  }
}
