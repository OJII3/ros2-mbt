///|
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
/// Build a topic descriptor from a validated ROS name and type identity.
///
/// The ROS name is normalized to its absolute form, so a relative name and its
/// absolute equivalent produce the same descriptor and DDS topic name.
pub fn RosTopic::new(
  ros_name : @names.RosName,
  type_identity : @names.RosTypeIdentity,
) -> RosTopic {
  let ros_name = ros_name.normalize()
  {
    ros_name,
    type_identity,
    dds_name: ros_name.to_dds_topic_name(Topic),
    dds_type_name: type_identity.to_dds_type_name(),
  }
}

///|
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
/// Build a topic descriptor from a discovered DDS identity.
///
/// The ROS name is normalized before it is compared with the name recovered from
/// `dds_name`, so a relative ROS name matches the absolute name that the DDS
/// topic encodes. Returns `InvalidArgument` when the DDS topic name carries a
/// different name or `dds_type_name` is not in `package::namespace::dds_::Type_`
/// form.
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
  if dds_ros_name != name.normalize() {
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
pub fn RosTopic::ros_name(self : RosTopic) -> String {
  self.ros_name.value()
}

///|
pub fn RosTopic::name(self : RosTopic) -> @names.RosName {
  self.ros_name
}

///|
pub fn RosTopic::type_identity(self : RosTopic) -> @names.RosTypeIdentity {
  self.type_identity
}

///|
pub fn RosTopic::package_name(self : RosTopic) -> String {
  self.type_identity.package_name()
}

///|
pub fn RosTopic::interface_namespace(self : RosTopic) -> String {
  self.type_identity.interface_namespace()
}

///|
pub fn RosTopic::type_name(self : RosTopic) -> String {
  self.type_identity.type_name()
}

///|
pub fn RosTopic::dds_name(self : RosTopic) -> String {
  self.dds_name
}

///|
pub fn RosTopic::dds_type_name(self : RosTopic) -> String {
  self.dds_type_name
}
