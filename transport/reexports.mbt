///|
/// Curated high-level facade for ROS 2 transport APIs.
///
/// The facade re-exports the high-level node, executor, service, action, and
/// parameter wrappers from `transport/ros` together with the RMW-neutral
/// data types and synchronous endpoint contracts from `rmw`: `Qos`, `Graph`,
/// endpoint options, service requests, and the `Publisher`, `Subscription`,
/// `Client`, `Service`, and `TypeSupport` traits. The high-level wrappers are
/// backed by the async `rmw/dds/runtime` participant handles; waiting belongs
/// to that runtime, while `rmw` contracts remain synchronous and
/// non-blocking.
///
/// Canonical subpackages (`transport/ros`, `rmw`, `rmw/dds/core`,
/// `rmw/dds/runtime`, `rtps/core`, `rtps/discovery`, and `rtps/wire`) remain
/// importable directly when lower-level types are needed.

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
