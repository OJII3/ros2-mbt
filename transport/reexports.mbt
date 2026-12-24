///|
/// Curated high-level facade for ROS 2 transport APIs.
///
/// Canonical subpackages (`transport/ros`, `transport/discovery`,
/// `transport/wire`, `rmw/dds`, and `rtps`) remain importable directly when
/// lower-level transport types are needed.

///|
pub using @dds {
  type RosDiscoveryGraph,
  type RosParticipant,
  type RosParticipantDdsiConfig,
  type RosServiceClient,
  type RosServiceServer,
  type RosServiceWireFormat,
}

///|
pub using @ros_transport {
  ros_participant_create_action_client,
  ros_participant_create_action_client_for,
  ros_participant_create_action_server,
  ros_participant_create_action_server_for,
  ros_participant_create_parameter_client,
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
  type RosSubscriptionHandle,
  type RosTimerHandle,
}
