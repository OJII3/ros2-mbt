///|
/// Curated high-level facade for ROS 2 transport APIs.
///
/// The facade re-exports the high-level node, executor, service, action, and
/// parameter wrappers from `transport/ros` together with the RMW-neutral
/// data types and synchronous endpoint contracts from `rmw`: `Qos`, `Graph`,
/// endpoint options, service requests, and the `Publisher`, `Subscription`,
/// `Client`, `Service`, and `TypeSupport` traits. It also re-exports the ROS
/// data types used by those wrappers and their public signatures: callback
/// errors and policies, endpoint, name, message-type, action, and parameter
/// descriptors, action and parameter message types and constants, and the
/// structured error types. Low-level CDR codec types (`@cdr.Reader` and
/// `@cdr.Writer`) and other serialization internals are intentionally not
/// part of the facade; import `cdr` directly when serializing messages.
///
/// The high-level wrappers are backed by the async `rmw/dds/runtime`
/// participant handles; waiting belongs to that runtime, while `rmw`
/// contracts remain synchronous and non-blocking. `RosNode::new` is the
/// backend-neutral node constructor. DDS-specific helpers
/// (`@transport_ros.create_ddsi_node`, `@transport_ros.spawn_node_driver`,
/// and `@transport_ros.take_node_endpoint_errors`) are intentionally not
/// re-exported and require importing `transport/ros` directly.
///
/// Canonical subpackages (`transport/ros`, `rmw`, `rmw/dds/core`,
/// `rmw/dds/runtime`, `rtps/core`, `rtps/discovery`, and `rtps/wire`) remain
/// importable directly when lower-level types are needed.

///|
pub using @ros_transport {
  type CallbackError,
  type CallbackErrorPolicy,
  type CallbackErrorSource,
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

///|
/// ROS endpoint descriptors appearing in `transport/ros` signatures.
pub using @ros_endpoints {
  type RosAction,
  type RosActionType,
  type RosActionTypeHashes,
  type RosService,
  type RosServiceType,
  type RosTopic,
  type RosTopicType,
}

///|
/// ROS name, topic-kind, and type-identity descriptors appearing in endpoint
/// signatures.
pub using @ros_names {
  type DdsTopicKind,
  type RosName,
  type RosTypeHash,
  type RosTypeIdentity,
}

///|
/// Message-type descriptors appearing in typed endpoint signatures.
pub using @ros_message_type {type RosMessageType}

///|
/// Action message types and status constants appearing in action signatures.
pub using @action_msgs {
  ROS_ACTION_GOAL_STATUS_ABORTED,
  ROS_ACTION_GOAL_STATUS_ACCEPTED,
  ROS_ACTION_GOAL_STATUS_CANCELED,
  ROS_ACTION_GOAL_STATUS_CANCELING,
  ROS_ACTION_GOAL_STATUS_EXECUTING,
  ROS_ACTION_GOAL_STATUS_SUCCEEDED,
  ROS_ACTION_GOAL_STATUS_UNKNOWN,
  type RosActionGoalInfo,
  type RosActionGoalStatus,
  type RosCancelGoalRequest,
  type RosCancelGoalResponse,
}

///|
/// Parameter message types and type constants appearing in parameter
/// signatures.
pub using @rcl_interfaces {
  ROS_PARAMETER_TYPE_BOOL,
  ROS_PARAMETER_TYPE_BOOL_ARRAY,
  ROS_PARAMETER_TYPE_BYTE_ARRAY,
  ROS_PARAMETER_TYPE_DOUBLE,
  ROS_PARAMETER_TYPE_DOUBLE_ARRAY,
  ROS_PARAMETER_TYPE_INTEGER,
  ROS_PARAMETER_TYPE_INTEGER_ARRAY,
  ROS_PARAMETER_TYPE_NOT_SET,
  ROS_PARAMETER_TYPE_STRING,
  ROS_PARAMETER_TYPE_STRING_ARRAY,
  type RosParameterDescriptor,
  type RosParameterFloatingPointRange,
  type RosParameterIntegerRange,
  type RosParameterListResult,
  type RosParameterSetResult,
  type RosParameterValue,
}

///|
/// Structured error types returned and consumed by the facade API.
pub using @errors {type ErrorKind, type RosError}

///|
/// RMW-neutral contracts and data types re-exported by the transport facade.
pub using @rmw {
  DATA_REPRESENTATION_XCDR1,
  DATA_REPRESENTATION_XCDR2,
  DURATION_INFINITE_NANOSECONDS,
  DURATION_INFINITE_SECONDS,
  DURATION_UNSPECIFIED_NANOSECONDS,
  DURATION_UNSPECIFIED_SECONDS,
  trait Client,
  type Duration,
  type Durability,
  type EndpointInfo,
  type EndpointKind,
  type Graph,
  type GraphBuilder,
  type History,
  type Liveliness,
  type NodeInfo,
  trait Publisher,
  type PublisherOptions,
  type Qos,
  type Reliability,
  type RequestToken,
  trait Service,
  type ServiceEndpointInfo,
  type ServiceInfo,
  type ServiceOptions,
  type ServiceRequest,
  trait Subscription,
  type SubscriptionOptions,
  type TopicInfo,
  trait TypeSupport,
}
