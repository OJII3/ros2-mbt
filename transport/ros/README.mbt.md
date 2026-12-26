# transport/ros

The async DDS-backed implementation of the high-level ROS 2 node, executor,
service, action, and parameter wrappers.

This package exports the wrappers re-exported by the `transport` facade plus
the DDS-specific helpers that the facade does not expose:

- `create_ddsi_node` creates a node around a DDSI participant with explicit
  domain, IP, participant id, and multicast settings.
- `spawn_node_driver` starts the runtime participant driver directly without
  an executor.
- `take_node_endpoint_errors` drains buffered endpoint and participant errors
  as runtime `EndpointErrorInfo` values.

The `transport` facade is the curated backend-neutral API. It re-exports every
type that appears in its public signatures and provides `RosNode::new` with
default DDS settings; import `transport/ros` directly only when the
DDS-specific helpers or explicit DDS configuration are needed.
