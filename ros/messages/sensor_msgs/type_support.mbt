///|
/// Return the `sensor_msgs/msg/Imu` wire identity and codecs.
pub fn Imu::type_support() -> @message_type.RosMessageType[Imu] {
  @message_type.RosMessageType::new(
    "sensor_msgs",
    "msg",
    "Imu",
    Imu_TYPE_HASH,
    fn(message) { Imu::to_cdr_bytes(message) },
    Imu::from_cdr_bytes,
  )
}

///|
/// Return the `sensor_msgs/msg/LaserScan` wire identity and codecs.
pub fn LaserScan::type_support() -> @message_type.RosMessageType[LaserScan] {
  @message_type.RosMessageType::new(
    "sensor_msgs",
    "msg",
    "LaserScan",
    LaserScan_TYPE_HASH,
    fn(message) { LaserScan::to_cdr_bytes(message) },
    LaserScan::from_cdr_bytes,
  )
}

///|
/// Return the `sensor_msgs/msg/Image` wire identity and codecs.
pub fn Image::type_support() -> @message_type.RosMessageType[Image] {
  @message_type.RosMessageType::new(
    "sensor_msgs",
    "msg",
    "Image",
    Image_TYPE_HASH,
    fn(message) { Image::to_cdr_bytes(message) },
    Image::from_cdr_bytes,
  )
}

///|
/// Return the `sensor_msgs/msg/CompressedImage` wire identity and codecs.
pub fn CompressedImage::type_support() -> @message_type.RosMessageType[
  CompressedImage,
] {
  @message_type.RosMessageType::new(
    "sensor_msgs",
    "msg",
    "CompressedImage",
    CompressedImage_TYPE_HASH,
    fn(message) { CompressedImage::to_cdr_bytes(message) },
    CompressedImage::from_cdr_bytes,
  )
}

///|
/// Return the `sensor_msgs/msg/JointState` wire identity and codecs.
pub fn JointState::type_support() -> @message_type.RosMessageType[JointState] {
  @message_type.RosMessageType::new(
    "sensor_msgs",
    "msg",
    "JointState",
    JointState_TYPE_HASH,
    fn(message) { JointState::to_cdr_bytes(message) },
    JointState::from_cdr_bytes,
  )
}

///|
/// Return the `sensor_msgs/msg/PointField` wire identity and codecs.
pub fn PointField::type_support() -> @message_type.RosMessageType[PointField] {
  @message_type.RosMessageType::new(
    "sensor_msgs",
    "msg",
    "PointField",
    PointField_TYPE_HASH,
    fn(message) { PointField::to_cdr_bytes(message) },
    PointField::from_cdr_bytes,
  )
}

///|
/// Return the `sensor_msgs/msg/NavSatStatus` wire identity and codecs.
pub fn NavSatStatus::type_support() -> @message_type.RosMessageType[
  NavSatStatus,
] {
  @message_type.RosMessageType::new(
    "sensor_msgs",
    "msg",
    "NavSatStatus",
    NavSatStatus_TYPE_HASH,
    fn(message) { NavSatStatus::to_cdr_bytes(message) },
    NavSatStatus::from_cdr_bytes,
  )
}

///|
/// Return the `sensor_msgs/msg/RegionOfInterest` wire identity and codecs.
pub fn RegionOfInterest::type_support() -> @message_type.RosMessageType[
  RegionOfInterest,
] {
  @message_type.RosMessageType::new(
    "sensor_msgs",
    "msg",
    "RegionOfInterest",
    RegionOfInterest_TYPE_HASH,
    fn(message) { RegionOfInterest::to_cdr_bytes(message) },
    RegionOfInterest::from_cdr_bytes,
  )
}

///|
/// Return the `sensor_msgs/msg/CameraInfo` wire identity and codecs.
pub fn CameraInfo::type_support() -> @message_type.RosMessageType[CameraInfo] {
  @message_type.RosMessageType::new(
    "sensor_msgs",
    "msg",
    "CameraInfo",
    CameraInfo_TYPE_HASH,
    fn(message) { CameraInfo::to_cdr_bytes(message) },
    CameraInfo::from_cdr_bytes,
  )
}

///|
/// Return the `sensor_msgs/msg/PointCloud2` wire identity and codecs.
pub fn PointCloud2::type_support() -> @message_type.RosMessageType[PointCloud2] {
  @message_type.RosMessageType::new(
    "sensor_msgs",
    "msg",
    "PointCloud2",
    PointCloud2_TYPE_HASH,
    fn(message) { PointCloud2::to_cdr_bytes(message) },
    PointCloud2::from_cdr_bytes,
  )
}

///|
/// Return the `sensor_msgs/msg/NavSatFix` wire identity and codecs.
pub fn NavSatFix::type_support() -> @message_type.RosMessageType[NavSatFix] {
  @message_type.RosMessageType::new(
    "sensor_msgs",
    "msg",
    "NavSatFix",
    NavSatFix_TYPE_HASH,
    fn(message) { NavSatFix::to_cdr_bytes(message) },
    NavSatFix::from_cdr_bytes,
  )
}
