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

The `transport` facade re-exports the high-level wrappers but not the
DDS-specific helpers above; import `transport/ros` directly when they or
explicit DDS configuration are needed.

`Executor::add_handler` registers a poll function that `Executor::spin` runs
alongside subscription and timer callbacks, and `Executor::add_service_handler`
uses it to serve a `RosServiceServer` without a task of its own. Both the
handler type and the service-handler entry point are re-exported by the
`transport` facade.
