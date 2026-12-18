///|
/// Return the `nav_msgs/msg/Odometry` wire identity and codecs.
pub fn Odometry::type_support() -> @message_type.RosMessageType[Odometry] {
  @message_type.RosMessageType::new(
    "nav_msgs",
    "msg",
    "Odometry",
    Odometry_TYPE_HASH,
    fn(message) { Odometry::to_cdr_bytes(message) },
    Odometry::from_cdr_bytes,
    write_cdr=Odometry::write_cdr,
    read_cdr=Odometry::read_cdr,
  )
}

///|
/// Return the `nav_msgs/msg/Path` wire identity and codecs.
pub fn Path::type_support() -> @message_type.RosMessageType[Path] {
  @message_type.RosMessageType::new(
    "nav_msgs",
    "msg",
    "Path",
    Path_TYPE_HASH,
    fn(message) { Path::to_cdr_bytes(message) },
    Path::from_cdr_bytes,
    write_cdr=Path::write_cdr,
    read_cdr=Path::read_cdr,
  )
}

///|
/// Return the `nav_msgs/msg/MapMetaData` wire identity and codecs.
pub fn MapMetaData::type_support() -> @message_type.RosMessageType[MapMetaData] {
  @message_type.RosMessageType::new(
    "nav_msgs",
    "msg",
    "MapMetaData",
    MapMetaData_TYPE_HASH,
    fn(message) { MapMetaData::to_cdr_bytes(message) },
    MapMetaData::from_cdr_bytes,
    write_cdr=MapMetaData::write_cdr,
    read_cdr=MapMetaData::read_cdr,
  )
}

///|
/// Return the `nav_msgs/msg/OccupancyGrid` wire identity and codecs.
pub fn OccupancyGrid::type_support() -> @message_type.RosMessageType[
  OccupancyGrid,
] {
  @message_type.RosMessageType::new(
    "nav_msgs",
    "msg",
    "OccupancyGrid",
    OccupancyGrid_TYPE_HASH,
    fn(message) { OccupancyGrid::to_cdr_bytes(message) },
    OccupancyGrid::from_cdr_bytes,
    write_cdr=OccupancyGrid::write_cdr,
    read_cdr=OccupancyGrid::read_cdr,
  )
}
