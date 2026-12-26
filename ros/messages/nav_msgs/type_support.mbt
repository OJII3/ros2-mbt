///|
/// Return the `nav_msgs/msg/Odometry` wire identity and codecs.
pub fn Odometry::type_support() -> Result[
  @message_type.RosMessageType[Odometry],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "nav_msgs",
    "msg",
    "Odometry",
    Odometry_TYPE_HASH,
    Odometry::to_cdr_bytes,
    Odometry::from_cdr_bytes,
    Odometry::write_cdr,
    Odometry::read_cdr,
  )
}

///|
/// Return the `nav_msgs/msg/Path` wire identity and codecs.
pub fn Path::type_support() -> Result[
  @message_type.RosMessageType[Path],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "nav_msgs",
    "msg",
    "Path",
    Path_TYPE_HASH,
    Path::to_cdr_bytes,
    Path::from_cdr_bytes,
    Path::write_cdr,
    Path::read_cdr,
  )
}

///|
/// Return the `nav_msgs/msg/MapMetaData` wire identity and codecs.
pub fn MapMetaData::type_support() -> Result[
  @message_type.RosMessageType[MapMetaData],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "nav_msgs",
    "msg",
    "MapMetaData",
    MapMetaData_TYPE_HASH,
    MapMetaData::to_cdr_bytes,
    MapMetaData::from_cdr_bytes,
    MapMetaData::write_cdr,
    MapMetaData::read_cdr,
  )
}

///|
/// Return the `nav_msgs/msg/OccupancyGrid` wire identity and codecs.
pub fn OccupancyGrid::type_support() -> Result[
  @message_type.RosMessageType[OccupancyGrid],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "nav_msgs",
    "msg",
    "OccupancyGrid",
    OccupancyGrid_TYPE_HASH,
    OccupancyGrid::to_cdr_bytes,
    OccupancyGrid::from_cdr_bytes,
    OccupancyGrid::write_cdr,
    OccupancyGrid::read_cdr,
  )
}
