///|
async test "built-in std_msgs String schema loads without AMENT_PREFIX_PATH" {
  let schema = match @schema.load_message_schema("std_msgs/msg/String") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(schema.root().type_name(), "String")
  assert_eq(schema.root().package_name(), "std_msgs")
  let identity = @names.RosTypeIdentity::new("std_msgs", "msg", "String").unwrap()
  assert_true(schema.find(identity) is Some(_))
  assert_true(
    schema.find(
      @names.RosTypeIdentity::new("std_msgs", "msg", "Missing").unwrap(),
    )
    is None,
  )
  assert_true(
    schema.find(
      @names.RosTypeIdentity::new("std_msgs", "srv", "String").unwrap(),
    )
    is None,
  )
}

///|
async test "nested built-in definitions are loaded with the root schema" {
  let schema = match @schema.load_message_schema("sensor_msgs/msg/Imu") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(schema.root().type_name(), "Imu")
  assert_true(
    schema.find(
      @names.RosTypeIdentity::new("builtin_interfaces", "msg", "Time").unwrap(),
    )
    is Some(_),
  )
  assert_true(
    schema.find(
      @names.RosTypeIdentity::new("geometry_msgs", "msg", "Quaternion").unwrap(),
    )
    is Some(_),
  )
}

///|
async test "built-in rcl_interfaces schemas are available" {
  for
    type_name in [
      "ParameterValue", "ParameterDescriptor", "FloatingPointRange", "IntegerRange",
      "ListParametersResult", "SetParametersResult",
    ] {
    let schema = match
      @schema.load_message_schema("rcl_interfaces/msg/" + type_name) {
      Ok(value) => value
      Err(message) => fail(message.to_string())
    }
    assert_eq(schema.root().type_name(), type_name)
    assert_eq(schema.root().package_name(), "rcl_interfaces")
  }
}

///|
async test "invalid and unknown type paths are rejected" {
  match @schema.load_message_schema("String") {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("expected malformed type path to fail")
  }
  match @schema.load_message_schema("no_such_pkg/msg/Nope") {
    Err(error) => assert_eq(error.kind(), NotFound)
    Ok(_) => fail("expected unknown type path to fail")
  }
  match @schema.load_message_schema("std_msgs/srv/String") {
    Err(error) => assert_eq(error.kind(), InvalidArgument)
    Ok(_) => fail("expected service schema path to be rejected")
  }
}

///|
async test "built-in schema hashes match generated message type hashes" {
  let cases : Array[(String, String)] = [
    (
      "action_msgs/msg/GoalInfo",
      @action_msgs.RosActionGoalInfo::type_support().unwrap().type_hash(),
    ),
    (
      "action_msgs/msg/GoalStatus",
      @action_msgs.RosActionGoalStatus::type_support().unwrap().type_hash(),
    ),
    (
      "action_msgs/msg/GoalStatusArray",
      @action_msgs.RosActionGoalStatusArray::type_support().unwrap().type_hash(),
    ),
    ("builtin_interfaces/msg/Duration", @builtin_interfaces.Duration_TYPE_HASH),
    ("builtin_interfaces/msg/Time", @builtin_interfaces.Time_TYPE_HASH),
    ("geometry_msgs/msg/Point", @geometry_msgs.Point_TYPE_HASH),
    ("geometry_msgs/msg/Pose", @geometry_msgs.Pose_TYPE_HASH),
    ("geometry_msgs/msg/PoseStamped", @geometry_msgs.PoseStamped_TYPE_HASH),
    (
      "geometry_msgs/msg/PoseWithCovariance",
      @geometry_msgs.PoseWithCovariance_TYPE_HASH,
    ),
    ("geometry_msgs/msg/Quaternion", @geometry_msgs.Quaternion_TYPE_HASH),
    ("geometry_msgs/msg/Transform", @geometry_msgs.Transform_TYPE_HASH),
    (
      "geometry_msgs/msg/TransformStamped",
      @geometry_msgs.TransformStamped_TYPE_HASH,
    ),
    ("geometry_msgs/msg/Twist", @geometry_msgs.Twist_TYPE_HASH),
    (
      "geometry_msgs/msg/TwistWithCovariance",
      @geometry_msgs.TwistWithCovariance_TYPE_HASH,
    ),
    ("geometry_msgs/msg/Vector3", @geometry_msgs.Vector3_TYPE_HASH),
    ("nav_msgs/msg/MapMetaData", @nav_msgs.MapMetaData_TYPE_HASH),
    ("nav_msgs/msg/OccupancyGrid", @nav_msgs.OccupancyGrid_TYPE_HASH),
    ("nav_msgs/msg/Odometry", @nav_msgs.Odometry_TYPE_HASH),
    ("nav_msgs/msg/Path", @nav_msgs.Path_TYPE_HASH),
    (
      "rcl_interfaces/msg/FloatingPointRange",
      @rcl_interfaces.RosParameterFloatingPointRange::type_support()
      .unwrap()
      .type_hash(),
    ),
    (
      "rcl_interfaces/msg/IntegerRange",
      @rcl_interfaces.RosParameterIntegerRange::type_support()
      .unwrap()
      .type_hash(),
    ),
    (
      "rcl_interfaces/msg/ListParametersResult",
      @rcl_interfaces.RosParameterListResult::type_support()
      .unwrap()
      .type_hash(),
    ),
    (
      "rcl_interfaces/msg/SetParametersResult",
      @rcl_interfaces.RosParameterSetResult::type_support().unwrap().type_hash(),
    ),
    (
      "rmw_dds_common/msg/Gid",
      @rmw_dds_common.Gid::type_support().unwrap().type_hash(),
    ),
    (
      "rmw_dds_common/msg/NodeEntitiesInfo",
      @rmw_dds_common.NodeEntitiesInfo::type_support().unwrap().type_hash(),
    ),
    (
      "rmw_dds_common/msg/ParticipantEntitiesInfo",
      @rmw_dds_common.ParticipantEntitiesInfo::type_support()
      .unwrap()
      .type_hash(),
    ),
    ("sensor_msgs/msg/CameraInfo", @sensor_msgs.CameraInfo_TYPE_HASH),
    ("sensor_msgs/msg/CompressedImage", @sensor_msgs.CompressedImage_TYPE_HASH),
    ("sensor_msgs/msg/Image", @sensor_msgs.Image_TYPE_HASH),
    ("sensor_msgs/msg/Imu", @sensor_msgs.Imu_TYPE_HASH),
    ("sensor_msgs/msg/JointState", @sensor_msgs.JointState_TYPE_HASH),
    ("sensor_msgs/msg/LaserScan", @sensor_msgs.LaserScan_TYPE_HASH),
    ("sensor_msgs/msg/NavSatFix", @sensor_msgs.NavSatFix_TYPE_HASH),
    ("sensor_msgs/msg/NavSatStatus", @sensor_msgs.NavSatStatus_TYPE_HASH),
    ("sensor_msgs/msg/PointCloud2", @sensor_msgs.PointCloud2_TYPE_HASH),
    ("sensor_msgs/msg/PointField", @sensor_msgs.PointField_TYPE_HASH),
    (
      "sensor_msgs/msg/RegionOfInterest",
      @sensor_msgs.RegionOfInterest_TYPE_HASH,
    ),
    ("std_msgs/msg/Header", @std_msgs.Header_TYPE_HASH),
    ("std_msgs/msg/String", @std_msgs.STD_MSGS_STRING_TYPE_HASH),
  ]
  let loader = @schema.SchemaLoader::new()
  for (type_path, expected_type_hash) in cases {
    let schema = match
      loader.load_message_schema(type_path, expected_type_hash~) {
      Ok(value) => value
      Err(message) => fail(message.to_string())
    }
    assert_eq(schema.root().identity().to_type_path(), type_path)
  }
}

///|
async test "built-in schema hashes match canonical ROS hashes where generated hashes differ" {
  // `rcl_interfaces/msg/ParameterDescriptor` and `ParameterValue` have stale
  // generated `type_support` hashes that differ from the ROS Jazzy schemas.
  // `unique_identifier_msgs/msg/UUID` has no generated message package; it is
  // also exercised as a nested dependency of `action_msgs/msg/GoalInfo`.
  let cases : Array[(String, String)] = [
    (
      "rcl_interfaces/msg/ParameterDescriptor", "RIHS01_52175dbfda6c51153101d33d2a9da05743f66f02d5ab2ca9ec4709b46b73d704",
    ),
    (
      "rcl_interfaces/msg/ParameterValue", "RIHS01_115fc089a387e23c7ecd3525c9189c379109119d6ab82e8dfbde0fdf6a7f9b68",
    ),
    (
      "unique_identifier_msgs/msg/UUID", "RIHS01_1b8e8aca958cbea28fe6ef60bf6c19b683c97a9ef60bb34752067d0f2f7ab437",
    ),
  ]
  let loader = @schema.SchemaLoader::new()
  for (type_path, expected_type_hash) in cases {
    let schema = match
      loader.load_message_schema(type_path, expected_type_hash~) {
      Ok(value) => value
      Err(message) => fail(message.to_string())
    }
    assert_eq(schema.root().identity().to_type_path(), type_path)
  }
}

///|
async test "loader rejects a mismatched or malformed advertised type hash" {
  let loader = @schema.SchemaLoader::new()
  let identity = @names.RosTypeIdentity::parse("std_msgs/msg/String").unwrap()
  let schema = match
    loader.load_message_schema_for(
      identity,
      expected_type_hash=@std_msgs.STD_MSGS_STRING_TYPE_HASH,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(schema.root().type_name(), "String")
  let wrong_hash = "RIHS01_0000000000000000000000000000000000000000000000000000000000000000"
  match
    loader.load_message_schema_for(identity, expected_type_hash=wrong_hash) {
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("type hash mismatch"))
      assert_true(error.message().contains(wrong_hash))
      assert_true(error.message().contains(@std_msgs.STD_MSGS_STRING_TYPE_HASH))
    }
    Ok(_) => fail("expected mismatched type hash to fail")
  }
  match
    loader.load_message_schema_for(
      identity,
      expected_type_hash="not-a-rihs01-hash",
    ) {
    Err(error) => {
      assert_eq(error.kind(), InvalidData)
      assert_true(error.message().contains("not a valid RIHS01 hash"))
    }
    Ok(_) => fail("expected malformed type hash to fail")
  }
  // Endpoints that advertise no hash fall back to type-name resolution.
  let resolved = match loader.load_message_schema_for(identity) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(resolved.root().identity(), identity)
}
