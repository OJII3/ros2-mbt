///|
/// Return the `sensor_msgs/msg/Imu` wire identity and codecs.
pub fn Imu::type_support() -> Result[
  @message_type.RosMessageType[Imu],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "sensor_msgs",
    "msg",
    "Imu",
    Imu_TYPE_HASH,
    Imu::to_cdr_bytes,
    Imu::from_cdr_bytes,
    Imu::write_cdr,
    Imu::read_cdr,
  )
}

///|
/// Return the `sensor_msgs/msg/LaserScan` wire identity and codecs.
pub fn LaserScan::type_support() -> Result[
  @message_type.RosMessageType[LaserScan],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "sensor_msgs",
    "msg",
    "LaserScan",
    LaserScan_TYPE_HASH,
    LaserScan::to_cdr_bytes,
    LaserScan::from_cdr_bytes,
    LaserScan::write_cdr,
    LaserScan::read_cdr,
  )
}

///|
/// Return the `sensor_msgs/msg/Image` wire identity and codecs.
pub fn Image::type_support() -> Result[
  @message_type.RosMessageType[Image],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "sensor_msgs",
    "msg",
    "Image",
    Image_TYPE_HASH,
    Image::to_cdr_bytes,
    Image::from_cdr_bytes,
    Image::write_cdr,
    Image::read_cdr,
  )
}

///|
/// Return the `sensor_msgs/msg/CompressedImage` wire identity and codecs.
pub fn CompressedImage::type_support() -> Result[
  @message_type.RosMessageType[CompressedImage],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "sensor_msgs",
    "msg",
    "CompressedImage",
    CompressedImage_TYPE_HASH,
    CompressedImage::to_cdr_bytes,
    CompressedImage::from_cdr_bytes,
    CompressedImage::write_cdr,
    CompressedImage::read_cdr,
  )
}

///|
/// Return the `sensor_msgs/msg/JointState` wire identity and codecs.
pub fn JointState::type_support() -> Result[
  @message_type.RosMessageType[JointState],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "sensor_msgs",
    "msg",
    "JointState",
    JointState_TYPE_HASH,
    JointState::to_cdr_bytes,
    JointState::from_cdr_bytes,
    JointState::write_cdr,
    JointState::read_cdr,
  )
}

///|
/// Return the `sensor_msgs/msg/PointField` wire identity and codecs.
pub fn PointField::type_support() -> Result[
  @message_type.RosMessageType[PointField],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "sensor_msgs",
    "msg",
    "PointField",
    PointField_TYPE_HASH,
    PointField::to_cdr_bytes,
    PointField::from_cdr_bytes,
    PointField::write_cdr,
    PointField::read_cdr,
  )
}

///|
/// Return the `sensor_msgs/msg/NavSatStatus` wire identity and codecs.
pub fn NavSatStatus::type_support() -> Result[
  @message_type.RosMessageType[NavSatStatus],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "sensor_msgs",
    "msg",
    "NavSatStatus",
    NavSatStatus_TYPE_HASH,
    NavSatStatus::to_cdr_bytes,
    NavSatStatus::from_cdr_bytes,
    NavSatStatus::write_cdr,
    NavSatStatus::read_cdr,
  )
}

///|
/// Return the `sensor_msgs/msg/RegionOfInterest` wire identity and codecs.
pub fn RegionOfInterest::type_support() -> Result[
  @message_type.RosMessageType[RegionOfInterest],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "sensor_msgs",
    "msg",
    "RegionOfInterest",
    RegionOfInterest_TYPE_HASH,
    RegionOfInterest::to_cdr_bytes,
    RegionOfInterest::from_cdr_bytes,
    RegionOfInterest::write_cdr,
    RegionOfInterest::read_cdr,
  )
}

///|
/// Return the `sensor_msgs/msg/CameraInfo` wire identity and codecs.
pub fn CameraInfo::type_support() -> Result[
  @message_type.RosMessageType[CameraInfo],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "sensor_msgs",
    "msg",
    "CameraInfo",
    CameraInfo_TYPE_HASH,
    CameraInfo::to_cdr_bytes,
    CameraInfo::from_cdr_bytes,
    CameraInfo::write_cdr,
    CameraInfo::read_cdr,
  )
}

///|
/// Return the `sensor_msgs/msg/PointCloud2` wire identity and codecs.
pub fn PointCloud2::type_support() -> Result[
  @message_type.RosMessageType[PointCloud2],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "sensor_msgs",
    "msg",
    "PointCloud2",
    PointCloud2_TYPE_HASH,
    PointCloud2::to_cdr_bytes,
    PointCloud2::from_cdr_bytes,
    PointCloud2::write_cdr,
    PointCloud2::read_cdr,
  )
}

///|
/// Return the `sensor_msgs/msg/NavSatFix` wire identity and codecs.
pub fn NavSatFix::type_support() -> Result[
  @message_type.RosMessageType[NavSatFix],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "sensor_msgs",
    "msg",
    "NavSatFix",
    NavSatFix_TYPE_HASH,
    NavSatFix::to_cdr_bytes,
    NavSatFix::from_cdr_bytes,
    NavSatFix::write_cdr,
    NavSatFix::read_cdr,
  )
}
