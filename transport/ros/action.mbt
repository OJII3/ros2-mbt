///|
/// Return whether two ROS action descriptors describe the same action.
fn ros_action_matches(
  left : @ros_endpoints.RosAction,
  right : @ros_endpoints.RosAction,
) -> Bool {
  left.ros_name() == right.ros_name() &&
  left.package_name() == right.package_name() &&
  left.action_name() == right.action_name()
}
