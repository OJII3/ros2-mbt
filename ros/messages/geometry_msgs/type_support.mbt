///|

///|
/// Return the `geometry_msgs/msg/Vector3` wire identity and codecs.
pub fn Vector3::type_support() -> Result[
  @message_type.RosMessageType[Vector3],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "geometry_msgs",
    "msg",
    "Vector3",
    Vector3_TYPE_HASH,
    Vector3::to_cdr_bytes,
    Vector3::from_cdr_bytes,
    Vector3::write_cdr,
    Vector3::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/Twist` wire identity and codecs.
pub fn Twist::type_support() -> Result[
  @message_type.RosMessageType[Twist],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "geometry_msgs",
    "msg",
    "Twist",
    Twist_TYPE_HASH,
    Twist::to_cdr_bytes,
    Twist::from_cdr_bytes,
    Twist::write_cdr,
    Twist::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/Point` wire identity and codecs.
pub fn Point::type_support() -> Result[
  @message_type.RosMessageType[Point],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "geometry_msgs",
    "msg",
    "Point",
    Point_TYPE_HASH,
    Point::to_cdr_bytes,
    Point::from_cdr_bytes,
    Point::write_cdr,
    Point::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/Quaternion` wire identity and codecs.
pub fn Quaternion::type_support() -> Result[
  @message_type.RosMessageType[Quaternion],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "geometry_msgs",
    "msg",
    "Quaternion",
    Quaternion_TYPE_HASH,
    Quaternion::to_cdr_bytes,
    Quaternion::from_cdr_bytes,
    Quaternion::write_cdr,
    Quaternion::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/Pose` wire identity and codecs.
pub fn Pose::type_support() -> Result[
  @message_type.RosMessageType[Pose],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "geometry_msgs",
    "msg",
    "Pose",
    Pose_TYPE_HASH,
    Pose::to_cdr_bytes,
    Pose::from_cdr_bytes,
    Pose::write_cdr,
    Pose::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/Transform` wire identity and codecs.
pub fn Transform::type_support() -> Result[
  @message_type.RosMessageType[Transform],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "geometry_msgs",
    "msg",
    "Transform",
    Transform_TYPE_HASH,
    Transform::to_cdr_bytes,
    Transform::from_cdr_bytes,
    Transform::write_cdr,
    Transform::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/TransformStamped` wire identity and codecs.
pub fn TransformStamped::type_support() -> Result[
  @message_type.RosMessageType[TransformStamped],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "geometry_msgs",
    "msg",
    "TransformStamped",
    TransformStamped_TYPE_HASH,
    TransformStamped::to_cdr_bytes,
    TransformStamped::from_cdr_bytes,
    TransformStamped::write_cdr,
    TransformStamped::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/PoseStamped` wire identity and codecs.
pub fn PoseStamped::type_support() -> Result[
  @message_type.RosMessageType[PoseStamped],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "geometry_msgs",
    "msg",
    "PoseStamped",
    PoseStamped_TYPE_HASH,
    PoseStamped::to_cdr_bytes,
    PoseStamped::from_cdr_bytes,
    PoseStamped::write_cdr,
    PoseStamped::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/PoseWithCovariance` wire identity and codecs.
pub fn PoseWithCovariance::type_support() -> Result[
  @message_type.RosMessageType[PoseWithCovariance],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "geometry_msgs",
    "msg",
    "PoseWithCovariance",
    PoseWithCovariance_TYPE_HASH,
    PoseWithCovariance::to_cdr_bytes,
    PoseWithCovariance::from_cdr_bytes,
    PoseWithCovariance::write_cdr,
    PoseWithCovariance::read_cdr,
  )
}

///|
/// Return the `geometry_msgs/msg/TwistWithCovariance` wire identity and codecs.
pub fn TwistWithCovariance::type_support() -> Result[
  @message_type.RosMessageType[TwistWithCovariance],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "geometry_msgs",
    "msg",
    "TwistWithCovariance",
    TwistWithCovariance_TYPE_HASH,
    TwistWithCovariance::to_cdr_bytes,
    TwistWithCovariance::from_cdr_bytes,
    TwistWithCovariance::write_cdr,
    TwistWithCovariance::read_cdr,
  )
}
