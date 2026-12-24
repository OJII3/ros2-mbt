///|
/// Curated high-level facade for ROS 2 transport APIs.
///
/// Canonical subpackages (`transport/ros`, `transport/discovery`,
/// `transport/wire`, `rmw/dds`, and `rtps`) remain importable directly when
/// lower-level transport types are needed.

///|
pub using @ros_transport {
  type Executor,
  type RosActionClient,
  type RosActionGoalHandle,
  type RosActionResult,
  type RosActionSendGoalPayload,
  type RosActionSendGoalRequest,
  type RosActionServer,
  type RosNode,
  type RosNodePublisher,
  type RosParameterClient,
  type RosServiceClient,
  type RosServiceServer,
  type RosSubscriptionHandle,
  type RosTimerHandle,
}
