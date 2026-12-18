///|

///|
/// Return the `geometry_msgs/msg/Vector3` wire identity and codecs.
pub fn Vector3::type_support() -> @message_type.RosMessageType[Vector3] {
  @message_type.RosMessageType::new(
    "geometry_msgs",
    "msg",
    "Vector3",
    Vector3_TYPE_HASH,
    fn(message) { Ok(Vector3::to_cdr_bytes(message)) },
    Vector3::from_cdr_bytes,
    write_cdr=Vector3::write_cdr,
    read_cdr=Vector3::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/Twist` wire identity and codecs.
pub fn Twist::type_support() -> @message_type.RosMessageType[Twist] {
  @message_type.RosMessageType::new(
    "geometry_msgs",
    "msg",
    "Twist",
    Twist_TYPE_HASH,
    fn(message) { Ok(Twist::to_cdr_bytes(message)) },
    Twist::from_cdr_bytes,
    write_cdr=Twist::write_cdr,
    read_cdr=Twist::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/Point` wire identity and codecs.
pub fn Point::type_support() -> @message_type.RosMessageType[Point] {
  @message_type.RosMessageType::new(
    "geometry_msgs",
    "msg",
    "Point",
    Point_TYPE_HASH,
    fn(message) { Point::to_cdr_bytes(message) },
    Point::from_cdr_bytes,
    write_cdr=Point::write_cdr,
    read_cdr=Point::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/Quaternion` wire identity and codecs.
pub fn Quaternion::type_support() -> @message_type.RosMessageType[Quaternion] {
  @message_type.RosMessageType::new(
    "geometry_msgs",
    "msg",
    "Quaternion",
    Quaternion_TYPE_HASH,
    fn(message) { Quaternion::to_cdr_bytes(message) },
    Quaternion::from_cdr_bytes,
    write_cdr=Quaternion::write_cdr,
    read_cdr=Quaternion::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/Pose` wire identity and codecs.
pub fn Pose::type_support() -> @message_type.RosMessageType[Pose] {
  @message_type.RosMessageType::new(
    "geometry_msgs",
    "msg",
    "Pose",
    Pose_TYPE_HASH,
    fn(message) { Pose::to_cdr_bytes(message) },
    Pose::from_cdr_bytes,
    write_cdr=Pose::write_cdr,
    read_cdr=Pose::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/Transform` wire identity and codecs.
pub fn Transform::type_support() -> @message_type.RosMessageType[Transform] {
  @message_type.RosMessageType::new(
    "geometry_msgs",
    "msg",
    "Transform",
    Transform_TYPE_HASH,
    fn(message) { Transform::to_cdr_bytes(message) },
    Transform::from_cdr_bytes,
    write_cdr=Transform::write_cdr,
    read_cdr=Transform::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/TransformStamped` wire identity and codecs.
pub fn TransformStamped::type_support() -> @message_type.RosMessageType[
  TransformStamped,
] {
  @message_type.RosMessageType::new(
    "geometry_msgs",
    "msg",
    "TransformStamped",
    TransformStamped_TYPE_HASH,
    fn(message) { TransformStamped::to_cdr_bytes(message) },
    TransformStamped::from_cdr_bytes,
    write_cdr=TransformStamped::write_cdr,
    read_cdr=TransformStamped::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/PoseStamped` wire identity and codecs.
pub fn PoseStamped::type_support() -> @message_type.RosMessageType[PoseStamped] {
  @message_type.RosMessageType::new(
    "geometry_msgs",
    "msg",
    "PoseStamped",
    PoseStamped_TYPE_HASH,
    fn(message) { PoseStamped::to_cdr_bytes(message) },
    PoseStamped::from_cdr_bytes,
    write_cdr=PoseStamped::write_cdr,
    read_cdr=PoseStamped::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/PoseWithCovariance` wire identity and codecs.
pub fn PoseWithCovariance::type_support() -> @message_type.RosMessageType[
  PoseWithCovariance,
] {
  @message_type.RosMessageType::new(
    "geometry_msgs",
    "msg",
    "PoseWithCovariance",
    PoseWithCovariance_TYPE_HASH,
    fn(message) { PoseWithCovariance::to_cdr_bytes(message) },
    PoseWithCovariance::from_cdr_bytes,
    write_cdr=PoseWithCovariance::write_cdr,
    read_cdr=PoseWithCovariance::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/TwistWithCovariance` wire identity and codecs.
pub fn TwistWithCovariance::type_support() -> @message_type.RosMessageType[
  TwistWithCovariance,
] {
  @message_type.RosMessageType::new(
    "geometry_msgs",
    "msg",
    "TwistWithCovariance",
    TwistWithCovariance_TYPE_HASH,
    fn(message) { TwistWithCovariance::to_cdr_bytes(message) },
    TwistWithCovariance::from_cdr_bytes,
    write_cdr=TwistWithCovariance::write_cdr,
    read_cdr=TwistWithCovariance::read_cdr,
  )
}
