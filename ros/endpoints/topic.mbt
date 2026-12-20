///|
/// A ROS topic name and its DDS-mangled type identity.
#derive(Eq, Debug)
pub struct RosTopic {
  priv ros_name : @names.RosName
  priv type_identity : @names.RosTypeIdentity
  priv dds_name : String
  priv dds_type_name : String
}

///|
pub extend RosTopic with Eq::{not_equal, equal}

///|
pub extend RosTopic with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a topic descriptor from validated name and type identities.
pub fn RosTopic::new(
  ros_name : @names.RosName,
  type_identity : @names.RosTypeIdentity,
) -> RosTopic {
  {
    ros_name,
    type_identity,
    dds_name: ros_name.to_dds_topic_name(Topic),
    dds_type_name: type_identity.to_dds_type_name(),
  }
}

///|
/// Validate string components and create a topic descriptor.
pub fn RosTopic::from_name(
  ros_name : String,
  package_name : String,
  interface_namespace : String,
  type_name : String,
) -> Result[RosTopic, @errors.RosError] {
  let ros_name = match @names.RosName::new(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let type_identity = match
    @names.RosTypeIdentity::new(package_name, interface_namespace, type_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(RosTopic::new(ros_name, type_identity))
}

///|
/// Create a topic descriptor from a ROS topic name and type path.
pub fn RosTopic::from_type_path(
  ros_name : String,
  type_path : String,
) -> Result[RosTopic, @errors.RosError] {
  let ros_name = match @names.RosName::new(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let type_identity = match @names.RosTypeIdentity::parse(type_path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(RosTopic::new(ros_name, type_identity))
}

///|
/// Create a topic descriptor from an already discovered DDS identity.
pub fn RosTopic::from_dds(
  ros_name : String,
  dds_name : String,
  dds_type_name : String,
) -> Result[RosTopic, @errors.RosError] {
  let name = match @names.RosName::new(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let dds_ros_name = match @names.dds_topic_to_ros_name(dds_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if dds_ros_name != name {
    return Err(
      @errors.RosError::invalid_argument(
        "the DDS topic name does not match the ROS topic name",
      ),
    )
  }
  let type_identity = match @names.dds_type_to_ros_type(dds_type_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(RosTopic::new(name, type_identity))
}

///|
/// Return the original ROS topic name.
pub fn RosTopic::ros_name(self : RosTopic) -> String {
  self.ros_name.value()
}

///|
/// Return the validated ROS topic name.
pub fn RosTopic::name(self : RosTopic) -> @names.RosName {
  self.ros_name
}

///|
/// Return the validated ROS message type identity.
pub fn RosTopic::type_identity(self : RosTopic) -> @names.RosTypeIdentity {
  self.type_identity
}

///|
/// Return the ROS package name of the topic's message type.
pub fn RosTopic::package_name(self : RosTopic) -> String {
  self.type_identity.package_name()
}

///|
/// Return the interface namespace of the topic's message type.
pub fn RosTopic::interface_namespace(self : RosTopic) -> String {
  self.type_identity.interface_namespace()
}

///|
/// Return the message type name of the topic's message type.
pub fn RosTopic::type_name(self : RosTopic) -> String {
  self.type_identity.type_name()
}

///|
/// Return the DDS topic name used on the wire.
pub fn RosTopic::dds_name(self : RosTopic) -> String {
  self.dds_name
}

///|
/// Return the DDS type name used in SEDP.
pub fn RosTopic::dds_type_name(self : RosTopic) -> String {
  self.dds_type_name
}
