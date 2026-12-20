///|
fn[T] assert_message_contract(
  identity_path : String,
  support : @message_type.RosMessageType[T],
  message : T,
  to_bytes : (T) -> Result[Bytes, @errors.RosError],
  from_bytes : (Bytes) -> Result[T, @errors.RosError],
  write_cdr : (T, @cdr.Writer) -> Result[Unit, @errors.RosError],
  read_cdr : (@cdr.Reader) -> Result[T, @errors.RosError],
) -> Unit raise {
  assert_eq(support.identity().to_type_path(), identity_path)
  assert_true(@names.ros_type_hash_is_valid(support.type_hash()))
  let payload = match to_bytes(message) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(support.encode(message).unwrap(), payload)
  let decoded = match support.decode(payload) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(to_bytes(decoded).unwrap(), payload)
  let decoded_bytes = match from_bytes(payload) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(to_bytes(decoded_bytes).unwrap(), payload)
  let writer = @cdr.Writer::new()
  match write_cdr(message, writer) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_eq(writer.to_bytes(), payload)
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return fail(message.to_string())
  }
  let body_value = match read_cdr(reader) {
    Ok(value) => value
    Err(message) => return fail(message.to_string())
  }
  assert_true(reader.remaining_is_zero_filled())
  assert_eq(to_bytes(body_value).unwrap(), payload)
  let support_writer = @cdr.Writer::new()
  match support.write_body(support_writer, message) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_eq(support_writer.to_bytes(), payload)
  let support_reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return fail(message.to_string())
  }
  let support_value = match support.read_body(support_reader) {
    Ok(value) => value
    Err(message) => return fail(message.to_string())
  }
  assert_true(support_reader.remaining_is_zero_filled())
  assert_eq(to_bytes(support_value).unwrap(), payload)
}

///|
test "all built-in message packages satisfy the message codec contract" {
  assert_message_contract(
    "std_msgs/msg/Header",
    @std_msgs.Header::type_support().unwrap(),
    @std_msgs.Header::default(),
    @std_msgs.Header::to_cdr_bytes,
    @std_msgs.Header::from_cdr_bytes,
    @std_msgs.Header::write_cdr,
    @std_msgs.Header::read_cdr,
  )
  assert_message_contract(
    "std_msgs/msg/String",
    @std_msgs.StringMessage::type_support().unwrap(),
    @std_msgs.StringMessage::new(""),
    @std_msgs.StringMessage::to_cdr_bytes,
    @std_msgs.StringMessage::from_cdr_bytes,
    @std_msgs.StringMessage::write_cdr,
    @std_msgs.StringMessage::read_cdr,
  )
  assert_message_contract(
    "builtin_interfaces/msg/Time",
    @builtin_interfaces.Time::type_support().unwrap(),
    @builtin_interfaces.Time::default(),
    @builtin_interfaces.Time::to_cdr_bytes,
    @builtin_interfaces.Time::from_cdr_bytes,
    @builtin_interfaces.Time::write_cdr,
    @builtin_interfaces.Time::read_cdr,
  )
  assert_message_contract(
    "builtin_interfaces/msg/Duration",
    @builtin_interfaces.Duration::type_support().unwrap(),
    @builtin_interfaces.Duration::default(),
    @builtin_interfaces.Duration::to_cdr_bytes,
    @builtin_interfaces.Duration::from_cdr_bytes,
    @builtin_interfaces.Duration::write_cdr,
    @builtin_interfaces.Duration::read_cdr,
  )
  assert_message_contract(
    "geometry_msgs/msg/Vector3",
    @geometry_msgs.Vector3::type_support().unwrap(),
    @geometry_msgs.Vector3::default(),
    @geometry_msgs.Vector3::to_cdr_bytes,
    @geometry_msgs.Vector3::from_cdr_bytes,
    @geometry_msgs.Vector3::write_cdr,
    @geometry_msgs.Vector3::read_cdr,
  )
  assert_message_contract(
    "geometry_msgs/msg/Twist",
    @geometry_msgs.Twist::type_support().unwrap(),
    @geometry_msgs.Twist::default(),
    @geometry_msgs.Twist::to_cdr_bytes,
    @geometry_msgs.Twist::from_cdr_bytes,
    @geometry_msgs.Twist::write_cdr,
    @geometry_msgs.Twist::read_cdr,
  )
  assert_message_contract(
    "geometry_msgs/msg/Point",
    @geometry_msgs.Point::type_support().unwrap(),
    @geometry_msgs.Point::default(),
    @geometry_msgs.Point::to_cdr_bytes,
    @geometry_msgs.Point::from_cdr_bytes,
    @geometry_msgs.Point::write_cdr,
    @geometry_msgs.Point::read_cdr,
  )
  assert_message_contract(
    "geometry_msgs/msg/Quaternion",
    @geometry_msgs.Quaternion::type_support().unwrap(),
    @geometry_msgs.Quaternion::default(),
    @geometry_msgs.Quaternion::to_cdr_bytes,
    @geometry_msgs.Quaternion::from_cdr_bytes,
    @geometry_msgs.Quaternion::write_cdr,
    @geometry_msgs.Quaternion::read_cdr,
  )
  assert_message_contract(
    "geometry_msgs/msg/Pose",
    @geometry_msgs.Pose::type_support().unwrap(),
    @geometry_msgs.Pose::default(),
    @geometry_msgs.Pose::to_cdr_bytes,
    @geometry_msgs.Pose::from_cdr_bytes,
    @geometry_msgs.Pose::write_cdr,
    @geometry_msgs.Pose::read_cdr,
  )
  assert_message_contract(
    "geometry_msgs/msg/Transform",
    @geometry_msgs.Transform::type_support().unwrap(),
    @geometry_msgs.Transform::default(),
    @geometry_msgs.Transform::to_cdr_bytes,
    @geometry_msgs.Transform::from_cdr_bytes,
    @geometry_msgs.Transform::write_cdr,
    @geometry_msgs.Transform::read_cdr,
  )
  assert_message_contract(
    "geometry_msgs/msg/TransformStamped",
    @geometry_msgs.TransformStamped::type_support().unwrap(),
    @geometry_msgs.TransformStamped::default(),
    @geometry_msgs.TransformStamped::to_cdr_bytes,
    @geometry_msgs.TransformStamped::from_cdr_bytes,
    @geometry_msgs.TransformStamped::write_cdr,
    @geometry_msgs.TransformStamped::read_cdr,
  )
  assert_message_contract(
    "geometry_msgs/msg/PoseStamped",
    @geometry_msgs.PoseStamped::type_support().unwrap(),
    @geometry_msgs.PoseStamped::default(),
    @geometry_msgs.PoseStamped::to_cdr_bytes,
    @geometry_msgs.PoseStamped::from_cdr_bytes,
    @geometry_msgs.PoseStamped::write_cdr,
    @geometry_msgs.PoseStamped::read_cdr,
  )
  assert_message_contract(
    "geometry_msgs/msg/PoseWithCovariance",
    @geometry_msgs.PoseWithCovariance::type_support().unwrap(),
    @geometry_msgs.PoseWithCovariance::default(),
    @geometry_msgs.PoseWithCovariance::to_cdr_bytes,
    @geometry_msgs.PoseWithCovariance::from_cdr_bytes,
    @geometry_msgs.PoseWithCovariance::write_cdr,
    @geometry_msgs.PoseWithCovariance::read_cdr,
  )
  assert_message_contract(
    "geometry_msgs/msg/TwistWithCovariance",
    @geometry_msgs.TwistWithCovariance::type_support().unwrap(),
    @geometry_msgs.TwistWithCovariance::default(),
    @geometry_msgs.TwistWithCovariance::to_cdr_bytes,
    @geometry_msgs.TwistWithCovariance::from_cdr_bytes,
    @geometry_msgs.TwistWithCovariance::write_cdr,
    @geometry_msgs.TwistWithCovariance::read_cdr,
  )
  assert_message_contract(
    "nav_msgs/msg/Odometry",
    @nav_msgs.Odometry::type_support().unwrap(),
    @nav_msgs.Odometry::default(),
    @nav_msgs.Odometry::to_cdr_bytes,
    @nav_msgs.Odometry::from_cdr_bytes,
    @nav_msgs.Odometry::write_cdr,
    @nav_msgs.Odometry::read_cdr,
  )
  assert_message_contract(
    "nav_msgs/msg/Path",
    @nav_msgs.Path::type_support().unwrap(),
    @nav_msgs.Path::default(),
    @nav_msgs.Path::to_cdr_bytes,
    @nav_msgs.Path::from_cdr_bytes,
    @nav_msgs.Path::write_cdr,
    @nav_msgs.Path::read_cdr,
  )
  assert_message_contract(
    "nav_msgs/msg/MapMetaData",
    @nav_msgs.MapMetaData::type_support().unwrap(),
    @nav_msgs.MapMetaData::default(),
    @nav_msgs.MapMetaData::to_cdr_bytes,
    @nav_msgs.MapMetaData::from_cdr_bytes,
    @nav_msgs.MapMetaData::write_cdr,
    @nav_msgs.MapMetaData::read_cdr,
  )
  assert_message_contract(
    "nav_msgs/msg/OccupancyGrid",
    @nav_msgs.OccupancyGrid::type_support().unwrap(),
    @nav_msgs.OccupancyGrid::default(),
    @nav_msgs.OccupancyGrid::to_cdr_bytes,
    @nav_msgs.OccupancyGrid::from_cdr_bytes,
    @nav_msgs.OccupancyGrid::write_cdr,
    @nav_msgs.OccupancyGrid::read_cdr,
  )
  assert_message_contract(
    "sensor_msgs/msg/Imu",
    @sensor_msgs.Imu::type_support().unwrap(),
    @sensor_msgs.Imu::default(),
    @sensor_msgs.Imu::to_cdr_bytes,
    @sensor_msgs.Imu::from_cdr_bytes,
    @sensor_msgs.Imu::write_cdr,
    @sensor_msgs.Imu::read_cdr,
  )
  assert_message_contract(
    "sensor_msgs/msg/LaserScan",
    @sensor_msgs.LaserScan::type_support().unwrap(),
    @sensor_msgs.LaserScan::default(),
    @sensor_msgs.LaserScan::to_cdr_bytes,
    @sensor_msgs.LaserScan::from_cdr_bytes,
    @sensor_msgs.LaserScan::write_cdr,
    @sensor_msgs.LaserScan::read_cdr,
  )
  assert_message_contract(
    "sensor_msgs/msg/Image",
    @sensor_msgs.Image::type_support().unwrap(),
    @sensor_msgs.Image::default(),
    @sensor_msgs.Image::to_cdr_bytes,
    @sensor_msgs.Image::from_cdr_bytes,
    @sensor_msgs.Image::write_cdr,
    @sensor_msgs.Image::read_cdr,
  )
  assert_message_contract(
    "sensor_msgs/msg/CompressedImage",
    @sensor_msgs.CompressedImage::type_support().unwrap(),
    @sensor_msgs.CompressedImage::default(),
    @sensor_msgs.CompressedImage::to_cdr_bytes,
    @sensor_msgs.CompressedImage::from_cdr_bytes,
    @sensor_msgs.CompressedImage::write_cdr,
    @sensor_msgs.CompressedImage::read_cdr,
  )
  assert_message_contract(
    "sensor_msgs/msg/JointState",
    @sensor_msgs.JointState::type_support().unwrap(),
    @sensor_msgs.JointState::default(),
    @sensor_msgs.JointState::to_cdr_bytes,
    @sensor_msgs.JointState::from_cdr_bytes,
    @sensor_msgs.JointState::write_cdr,
    @sensor_msgs.JointState::read_cdr,
  )
  assert_message_contract(
    "sensor_msgs/msg/PointField",
    @sensor_msgs.PointField::type_support().unwrap(),
    @sensor_msgs.PointField::default(),
    @sensor_msgs.PointField::to_cdr_bytes,
    @sensor_msgs.PointField::from_cdr_bytes,
    @sensor_msgs.PointField::write_cdr,
    @sensor_msgs.PointField::read_cdr,
  )
  assert_message_contract(
    "sensor_msgs/msg/NavSatStatus",
    @sensor_msgs.NavSatStatus::type_support().unwrap(),
    @sensor_msgs.NavSatStatus::default(),
    @sensor_msgs.NavSatStatus::to_cdr_bytes,
    @sensor_msgs.NavSatStatus::from_cdr_bytes,
    @sensor_msgs.NavSatStatus::write_cdr,
    @sensor_msgs.NavSatStatus::read_cdr,
  )
  assert_message_contract(
    "sensor_msgs/msg/RegionOfInterest",
    @sensor_msgs.RegionOfInterest::type_support().unwrap(),
    @sensor_msgs.RegionOfInterest::default(),
    @sensor_msgs.RegionOfInterest::to_cdr_bytes,
    @sensor_msgs.RegionOfInterest::from_cdr_bytes,
    @sensor_msgs.RegionOfInterest::write_cdr,
    @sensor_msgs.RegionOfInterest::read_cdr,
  )
  assert_message_contract(
    "sensor_msgs/msg/CameraInfo",
    @sensor_msgs.CameraInfo::type_support().unwrap(),
    @sensor_msgs.CameraInfo::default(),
    @sensor_msgs.CameraInfo::to_cdr_bytes,
    @sensor_msgs.CameraInfo::from_cdr_bytes,
    @sensor_msgs.CameraInfo::write_cdr,
    @sensor_msgs.CameraInfo::read_cdr,
  )
  assert_message_contract(
    "sensor_msgs/msg/PointCloud2",
    @sensor_msgs.PointCloud2::type_support().unwrap(),
    @sensor_msgs.PointCloud2::default(),
    @sensor_msgs.PointCloud2::to_cdr_bytes,
    @sensor_msgs.PointCloud2::from_cdr_bytes,
    @sensor_msgs.PointCloud2::write_cdr,
    @sensor_msgs.PointCloud2::read_cdr,
  )
  assert_message_contract(
    "sensor_msgs/msg/NavSatFix",
    @sensor_msgs.NavSatFix::type_support().unwrap(),
    @sensor_msgs.NavSatFix::default(),
    @sensor_msgs.NavSatFix::to_cdr_bytes,
    @sensor_msgs.NavSatFix::from_cdr_bytes,
    @sensor_msgs.NavSatFix::write_cdr,
    @sensor_msgs.NavSatFix::read_cdr,
  )
  assert_message_contract(
    "action_msgs/msg/GoalInfo",
    @action_msgs.RosActionGoalInfo::type_support().unwrap(),
    @action_msgs.RosActionGoalInfo::new(Bytes::make(16, 0), 0, 0U),
    @action_msgs.RosActionGoalInfo::to_cdr_bytes,
    @action_msgs.RosActionGoalInfo::from_cdr_bytes,
    @action_msgs.RosActionGoalInfo::write_cdr,
    @action_msgs.RosActionGoalInfo::read_cdr,
  )
  assert_message_contract(
    "action_msgs/msg/GoalStatus",
    @action_msgs.RosActionGoalStatus::type_support().unwrap(),
    @action_msgs.RosActionGoalStatus::new(
      @action_msgs.RosActionGoalInfo::new(Bytes::make(16, 0), 0, 0U),
      0,
    ),
    @action_msgs.RosActionGoalStatus::to_cdr_bytes,
    @action_msgs.RosActionGoalStatus::from_cdr_bytes,
    @action_msgs.RosActionGoalStatus::write_cdr,
    @action_msgs.RosActionGoalStatus::read_cdr,
  )
  assert_message_contract(
    "action_msgs/msg/GoalStatusArray",
    @action_msgs.RosActionGoalStatusArray::type_support().unwrap(),
    @action_msgs.RosActionGoalStatusArray::new([]),
    @action_msgs.RosActionGoalStatusArray::to_cdr_bytes,
    @action_msgs.RosActionGoalStatusArray::from_cdr_bytes,
    @action_msgs.RosActionGoalStatusArray::write_cdr,
    @action_msgs.RosActionGoalStatusArray::read_cdr,
  )
  assert_message_contract(
    "action_msgs/srv/CancelGoal_Request",
    @action_msgs.RosCancelGoalRequest::type_support().unwrap(),
    @action_msgs.RosCancelGoalRequest::new(
      @action_msgs.RosActionGoalInfo::new(Bytes::make(16, 0), 0, 0U),
    ),
    @action_msgs.RosCancelGoalRequest::to_cdr_bytes,
    @action_msgs.RosCancelGoalRequest::from_cdr_bytes,
    @action_msgs.RosCancelGoalRequest::write_cdr,
    @action_msgs.RosCancelGoalRequest::read_cdr,
  )
  assert_message_contract(
    "action_msgs/srv/CancelGoal_Response",
    @action_msgs.RosCancelGoalResponse::type_support().unwrap(),
    @action_msgs.RosCancelGoalResponse::new(0, []),
    @action_msgs.RosCancelGoalResponse::to_cdr_bytes,
    @action_msgs.RosCancelGoalResponse::from_cdr_bytes,
    @action_msgs.RosCancelGoalResponse::write_cdr,
    @action_msgs.RosCancelGoalResponse::read_cdr,
  )
  assert_message_contract(
    "rcl_interfaces/msg/ParameterValue",
    @rcl_interfaces.RosParameterValue::type_support().unwrap(),
    NotSet,
    @rcl_interfaces.RosParameterValue::to_cdr_bytes,
    @rcl_interfaces.RosParameterValue::from_cdr_bytes,
    @rcl_interfaces.RosParameterValue::write_cdr,
    @rcl_interfaces.RosParameterValue::read_cdr,
  )
  assert_message_contract(
    "rcl_interfaces/msg/ParameterDescriptor",
    @rcl_interfaces.RosParameterDescriptor::type_support().unwrap(),
    @rcl_interfaces.RosParameterDescriptor::new(
      "name",
      @rcl_interfaces.ROS_PARAMETER_TYPE_INTEGER,
      "",
      "",
      false,
      false,
    ),
    @rcl_interfaces.RosParameterDescriptor::to_cdr_bytes,
    @rcl_interfaces.RosParameterDescriptor::from_cdr_bytes,
    @rcl_interfaces.RosParameterDescriptor::write_cdr,
    @rcl_interfaces.RosParameterDescriptor::read_cdr,
  )
  assert_message_contract(
    "rcl_interfaces/msg/FloatingPointRange",
    @rcl_interfaces.RosParameterFloatingPointRange::type_support().unwrap(),
    @rcl_interfaces.RosParameterFloatingPointRange::new(0.0, 0.0, 0.0),
    @rcl_interfaces.RosParameterFloatingPointRange::to_cdr_bytes,
    @rcl_interfaces.RosParameterFloatingPointRange::from_cdr_bytes,
    @rcl_interfaces.RosParameterFloatingPointRange::write_cdr,
    @rcl_interfaces.RosParameterFloatingPointRange::read_cdr,
  )
  assert_message_contract(
    "rcl_interfaces/msg/IntegerRange",
    @rcl_interfaces.RosParameterIntegerRange::type_support().unwrap(),
    @rcl_interfaces.RosParameterIntegerRange::new(0L, 0L, 0UL),
    @rcl_interfaces.RosParameterIntegerRange::to_cdr_bytes,
    @rcl_interfaces.RosParameterIntegerRange::from_cdr_bytes,
    @rcl_interfaces.RosParameterIntegerRange::write_cdr,
    @rcl_interfaces.RosParameterIntegerRange::read_cdr,
  )
  assert_message_contract(
    "rcl_interfaces/msg/ListParametersResult",
    @rcl_interfaces.RosParameterListResult::type_support().unwrap(),
    @rcl_interfaces.RosParameterListResult::new([], []),
    @rcl_interfaces.RosParameterListResult::to_cdr_bytes,
    @rcl_interfaces.RosParameterListResult::from_cdr_bytes,
    @rcl_interfaces.RosParameterListResult::write_cdr,
    @rcl_interfaces.RosParameterListResult::read_cdr,
  )
  assert_message_contract(
    "rcl_interfaces/msg/SetParametersResult",
    @rcl_interfaces.RosParameterSetResult::type_support().unwrap(),
    @rcl_interfaces.RosParameterSetResult::new(true, ""),
    @rcl_interfaces.RosParameterSetResult::to_cdr_bytes,
    @rcl_interfaces.RosParameterSetResult::from_cdr_bytes,
    @rcl_interfaces.RosParameterSetResult::write_cdr,
    @rcl_interfaces.RosParameterSetResult::read_cdr,
  )
  assert_message_contract(
    "rmw_dds_common/msg/Gid",
    @rmw_dds_common.Gid::type_support().unwrap(),
    @rmw_dds_common.Gid::new(b"0123456789abcdef"),
    @rmw_dds_common.Gid::to_cdr_bytes,
    @rmw_dds_common.Gid::from_cdr_bytes,
    @rmw_dds_common.Gid::write_cdr,
    @rmw_dds_common.Gid::read_cdr,
  )
  assert_message_contract(
    "rmw_dds_common/msg/NodeEntitiesInfo",
    @rmw_dds_common.NodeEntitiesInfo::type_support().unwrap(),
    @rmw_dds_common.NodeEntitiesInfo::new("/demo", "node"),
    @rmw_dds_common.NodeEntitiesInfo::to_cdr_bytes,
    @rmw_dds_common.NodeEntitiesInfo::from_cdr_bytes,
    @rmw_dds_common.NodeEntitiesInfo::write_cdr,
    @rmw_dds_common.NodeEntitiesInfo::read_cdr,
  )
  assert_message_contract(
    "rmw_dds_common/msg/ParticipantEntitiesInfo",
    @rmw_dds_common.ParticipantEntitiesInfo::type_support().unwrap(),
    @rmw_dds_common.ParticipantEntitiesInfo::new(
      @rmw_dds_common.Gid::new(b"0123456789abcdef"),
    ),
    @rmw_dds_common.ParticipantEntitiesInfo::to_cdr_bytes,
    @rmw_dds_common.ParticipantEntitiesInfo::from_cdr_bytes,
    @rmw_dds_common.ParticipantEntitiesInfo::write_cdr,
    @rmw_dds_common.ParticipantEntitiesInfo::read_cdr,
  )
}

///|
async test "all built-in message schemas load and decode matching messages" {
  let schema = @introspection.load_message_schema("std_msgs/msg/Header").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("std_msgs/msg/Header").unwrap(),
  )
  let message = @std_msgs.Header::default()
  let payload = @std_msgs.Header::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("std_msgs/msg/String").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("std_msgs/msg/String").unwrap(),
  )
  let message = @std_msgs.StringMessage::new("")
  let payload = @std_msgs.StringMessage::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("builtin_interfaces/msg/Time").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("builtin_interfaces/msg/Time").unwrap(),
  )
  let message = @builtin_interfaces.Time::default()
  let payload = @builtin_interfaces.Time::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "builtin_interfaces/msg/Duration",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("builtin_interfaces/msg/Duration").unwrap(),
  )
  let message = @builtin_interfaces.Duration::default()
  let payload = @builtin_interfaces.Duration::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("geometry_msgs/msg/Vector3").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("geometry_msgs/msg/Vector3").unwrap(),
  )
  let message = @geometry_msgs.Vector3::default()
  let payload = @geometry_msgs.Vector3::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("geometry_msgs/msg/Twist").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("geometry_msgs/msg/Twist").unwrap(),
  )
  let message = @geometry_msgs.Twist::default()
  let payload = @geometry_msgs.Twist::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("geometry_msgs/msg/Point").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("geometry_msgs/msg/Point").unwrap(),
  )
  let message = @geometry_msgs.Point::default()
  let payload = @geometry_msgs.Point::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "geometry_msgs/msg/Quaternion",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("geometry_msgs/msg/Quaternion").unwrap(),
  )
  let message = @geometry_msgs.Quaternion::default()
  let payload = @geometry_msgs.Quaternion::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("geometry_msgs/msg/Pose").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("geometry_msgs/msg/Pose").unwrap(),
  )
  let message = @geometry_msgs.Pose::default()
  let payload = @geometry_msgs.Pose::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("geometry_msgs/msg/Transform").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("geometry_msgs/msg/Transform").unwrap(),
  )
  let message = @geometry_msgs.Transform::default()
  let payload = @geometry_msgs.Transform::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "geometry_msgs/msg/TransformStamped",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("geometry_msgs/msg/TransformStamped").unwrap(),
  )
  let message = @geometry_msgs.TransformStamped::default()
  let payload = @geometry_msgs.TransformStamped::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "geometry_msgs/msg/PoseStamped",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("geometry_msgs/msg/PoseStamped").unwrap(),
  )
  let message = @geometry_msgs.PoseStamped::default()
  let payload = @geometry_msgs.PoseStamped::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "geometry_msgs/msg/PoseWithCovariance",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("geometry_msgs/msg/PoseWithCovariance").unwrap(),
  )
  let message = @geometry_msgs.PoseWithCovariance::default()
  let payload = @geometry_msgs.PoseWithCovariance::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "geometry_msgs/msg/TwistWithCovariance",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("geometry_msgs/msg/TwistWithCovariance").unwrap(),
  )
  let message = @geometry_msgs.TwistWithCovariance::default()
  let payload = @geometry_msgs.TwistWithCovariance::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("nav_msgs/msg/Odometry").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("nav_msgs/msg/Odometry").unwrap(),
  )
  let message = @nav_msgs.Odometry::default()
  let payload = @nav_msgs.Odometry::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("nav_msgs/msg/Path").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("nav_msgs/msg/Path").unwrap(),
  )
  let message = @nav_msgs.Path::default()
  let payload = @nav_msgs.Path::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("nav_msgs/msg/MapMetaData").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("nav_msgs/msg/MapMetaData").unwrap(),
  )
  let message = @nav_msgs.MapMetaData::default()
  let payload = @nav_msgs.MapMetaData::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("nav_msgs/msg/OccupancyGrid").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("nav_msgs/msg/OccupancyGrid").unwrap(),
  )
  let message = @nav_msgs.OccupancyGrid::default()
  let payload = @nav_msgs.OccupancyGrid::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("sensor_msgs/msg/Imu").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("sensor_msgs/msg/Imu").unwrap(),
  )
  let message = @sensor_msgs.Imu::default()
  let payload = @sensor_msgs.Imu::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("sensor_msgs/msg/LaserScan").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("sensor_msgs/msg/LaserScan").unwrap(),
  )
  let message = @sensor_msgs.LaserScan::default()
  let payload = @sensor_msgs.LaserScan::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("sensor_msgs/msg/Image").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("sensor_msgs/msg/Image").unwrap(),
  )
  let message = @sensor_msgs.Image::default()
  let payload = @sensor_msgs.Image::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "sensor_msgs/msg/CompressedImage",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("sensor_msgs/msg/CompressedImage").unwrap(),
  )
  let message = @sensor_msgs.CompressedImage::default()
  let payload = @sensor_msgs.CompressedImage::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("sensor_msgs/msg/JointState").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("sensor_msgs/msg/JointState").unwrap(),
  )
  let message = @sensor_msgs.JointState::default()
  let payload = @sensor_msgs.JointState::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("sensor_msgs/msg/PointField").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("sensor_msgs/msg/PointField").unwrap(),
  )
  let message = @sensor_msgs.PointField::default()
  let payload = @sensor_msgs.PointField::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "sensor_msgs/msg/NavSatStatus",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("sensor_msgs/msg/NavSatStatus").unwrap(),
  )
  let message = @sensor_msgs.NavSatStatus::default()
  let payload = @sensor_msgs.NavSatStatus::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "sensor_msgs/msg/RegionOfInterest",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("sensor_msgs/msg/RegionOfInterest").unwrap(),
  )
  let message = @sensor_msgs.RegionOfInterest::default()
  let payload = @sensor_msgs.RegionOfInterest::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("sensor_msgs/msg/CameraInfo").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("sensor_msgs/msg/CameraInfo").unwrap(),
  )
  let message = @sensor_msgs.CameraInfo::default()
  let payload = @sensor_msgs.CameraInfo::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("sensor_msgs/msg/PointCloud2").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("sensor_msgs/msg/PointCloud2").unwrap(),
  )
  let message = @sensor_msgs.PointCloud2::default()
  let payload = @sensor_msgs.PointCloud2::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("sensor_msgs/msg/NavSatFix").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("sensor_msgs/msg/NavSatFix").unwrap(),
  )
  let message = @sensor_msgs.NavSatFix::default()
  let payload = @sensor_msgs.NavSatFix::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("action_msgs/msg/GoalInfo").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("action_msgs/msg/GoalInfo").unwrap(),
  )
  let message = @action_msgs.RosActionGoalInfo::new(Bytes::make(16, 0), 0, 0U)
  let payload = @action_msgs.RosActionGoalInfo::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("action_msgs/msg/GoalStatus").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("action_msgs/msg/GoalStatus").unwrap(),
  )
  let message = @action_msgs.RosActionGoalStatus::new(
    @action_msgs.RosActionGoalInfo::new(Bytes::make(16, 0), 0, 0U),
    0,
  )
  let payload = @action_msgs.RosActionGoalStatus::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "action_msgs/msg/GoalStatusArray",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("action_msgs/msg/GoalStatusArray").unwrap(),
  )
  let message = @action_msgs.RosActionGoalStatusArray::new([])
  let payload = @action_msgs.RosActionGoalStatusArray::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "rcl_interfaces/msg/ParameterValue",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("rcl_interfaces/msg/ParameterValue").unwrap(),
  )
  let message : @rcl_interfaces.RosParameterValue = NotSet
  let payload = @rcl_interfaces.RosParameterValue::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "rcl_interfaces/msg/ParameterDescriptor",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("rcl_interfaces/msg/ParameterDescriptor").unwrap(),
  )
  let message = @rcl_interfaces.RosParameterDescriptor::new(
    "name",
    @rcl_interfaces.ROS_PARAMETER_TYPE_INTEGER,
    "",
    "",
    false,
    false,
  )
  let payload = @rcl_interfaces.RosParameterDescriptor::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "rcl_interfaces/msg/FloatingPointRange",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("rcl_interfaces/msg/FloatingPointRange").unwrap(),
  )
  let message = @rcl_interfaces.RosParameterFloatingPointRange::new(
    0.0, 0.0, 0.0,
  )
  let payload = @rcl_interfaces.RosParameterFloatingPointRange::to_cdr_bytes(
    message,
  ).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "rcl_interfaces/msg/IntegerRange",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("rcl_interfaces/msg/IntegerRange").unwrap(),
  )
  let message = @rcl_interfaces.RosParameterIntegerRange::new(0L, 0L, 0UL)
  let payload = @rcl_interfaces.RosParameterIntegerRange::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "rcl_interfaces/msg/ListParametersResult",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("rcl_interfaces/msg/ListParametersResult").unwrap(),
  )
  let message = @rcl_interfaces.RosParameterListResult::new([], [])
  let payload = @rcl_interfaces.RosParameterListResult::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "rcl_interfaces/msg/SetParametersResult",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("rcl_interfaces/msg/SetParametersResult").unwrap(),
  )
  let message = @rcl_interfaces.RosParameterSetResult::new(true, "")
  let payload = @rcl_interfaces.RosParameterSetResult::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema("rmw_dds_common/msg/Gid").unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("rmw_dds_common/msg/Gid").unwrap(),
  )
  let message = @rmw_dds_common.Gid::new(b"0123456789abcdef")
  let payload = @rmw_dds_common.Gid::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "rmw_dds_common/msg/NodeEntitiesInfo",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("rmw_dds_common/msg/NodeEntitiesInfo").unwrap(),
  )
  let message = @rmw_dds_common.NodeEntitiesInfo::new("/demo", "node")
  let payload = @rmw_dds_common.NodeEntitiesInfo::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let schema = @introspection.load_message_schema(
    "rmw_dds_common/msg/ParticipantEntitiesInfo",
  ).unwrap()
  assert_eq(
    schema.root().identity(),
    @names.RosTypeIdentity::parse("rmw_dds_common/msg/ParticipantEntitiesInfo").unwrap(),
  )
  let message = @rmw_dds_common.ParticipantEntitiesInfo::new(
    @rmw_dds_common.Gid::new(b"0123456789abcdef"),
  )
  let payload = @rmw_dds_common.ParticipantEntitiesInfo::to_cdr_bytes(message).unwrap()
  let decoded = @dynamic.decode(schema, payload).unwrap()
  assert_true(@dynamic.to_yaml(decoded).unwrap().length() > 0)
  let uuid_schema = @introspection.load_message_schema(
    "unique_identifier_msgs/msg/UUID",
  ).unwrap()
  assert_eq(uuid_schema.root().type_name(), "UUID")
  let uuid_writer = @cdr.Writer::new()
  uuid_writer.write_byte_array(Bytes::make(16, 0))
  assert_true(@dynamic.decode(uuid_schema, uuid_writer.to_bytes()) is Ok(_))
}
