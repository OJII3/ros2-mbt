///|
/// Return whether two ROS action descriptors describe the same action.
fn ros_action_matches(
  left : @ros_types.RosAction,
  right : @ros_types.RosAction,
) -> Bool {
  left.ros_name() == right.ros_name() &&
  left.package_name() == right.package_name() &&
  left.action_name() == right.action_name()
}
