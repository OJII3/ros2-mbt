# transport/ros

The async DDS-backed implementation of the high-level ROS 2 node, executor,
service, action, and parameter wrappers.

This package exports the wrappers re-exported by the `transport` facade plus
the DDS-specific helpers that the facade does not expose:

- `create_ddsi_node` creates a node around a DDSI participant with explicit
  domain, IP, participant id, and multicast settings.
- `spawn_node_driver` starts the runtime participant driver directly without
  an executor; it takes an `@async.TaskGroup`.
- `take_node_endpoint_errors` drains buffered endpoint and participant errors
  as runtime `EndpointErrorInfo` values; that runtime type is not re-exported
  by the facade.

The `transport` facade is the curated backend-neutral API. It re-exports the
wrappers and the ROS data types used by their public signatures (callback
errors and policies; endpoint, name, topic-kind, message-type, action, and
parameter descriptors; action and parameter message types and constants; and
structured errors), and provides `RosNode::new` with default DDS settings. CDR
codec types such as `@cdr.Reader` and `@cdr.Writer` are intentionally not
re-exported by the facade; import `cdr` directly for serialization APIs. The
DDS-specific helpers above are not re-exported by the facade either; import
`transport/ros` directly when they or explicit DDS configuration are needed.
