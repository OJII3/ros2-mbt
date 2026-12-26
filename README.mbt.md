# ros2-mbt

Native ROS 2 interoperability for MoonBit.

`ros2-mbt` lets MoonBit programs communicate with ROS 2 nodes directly over
DDS/RTPS, without linking against a ROS 2 client library. It provides the
building blocks for ROS 2 topics, services, actions, parameters, discovery,
and serialization.

> **Status:** `0.17.0` — experimental. APIs and interoperability coverage may
> change before `1.0.0`.

## Installation

```sh
moon add OJII3/ros2-mbt@0.17.0
```

The library targets MoonBit's native backend. Most applications import the
`ros` and `transport` facades:

```moonbit nocheck
///|
import {
  "OJII3/ros2-mbt/ros",
  "OJII3/ros2-mbt/transport",
}
```

### Packages

- `cdr` — CDR readers and writers
- `cdr/padding` — zero-fill padding checks for CDR buffers
- `config` — runtime settings shared by the native examples and CLI
- `duration/spec` — shared duration compatibility contract (three-state
  durations and the ambiguous remote infinite match model) proved with
  `moon prove`
- `errors` — structured errors (`ErrorKind`, `RosError`, context/cause chains)
- `mcap` — streaming MCAP record reader
- `ros` — ROS names, endpoints, message types, and built-in message structs
- `ros/messages/*` — generated built-in message structs (`std_msgs`,
  `builtin_interfaces`, `geometry_msgs`, `sensor_msgs`, `nav_msgs`,
  `action_msgs`, `rcl_interfaces`, and `rmw_dds_common`)
- `ros/introspection` — pure schema model and resolver
- `ros/schema` — native `.msg` schema loader with `AMENT_PREFIX_PATH` lookup,
  built-in fallbacks, RIHS01 type-hash validation, and caching
- `ros/dynamic` — dynamic message decoding and YAML formatting
- `rosbag` — ROS 2 MCAP catalog and playback scheduling
- `rosidl` — `.msg`, `.srv`, and `.action` parsing and codec generation
- `rmw` — backend-neutral RMW data types and synchronous, non-blocking endpoint
  contracts (`Publisher`, `Subscription`, `Client`, `Service`, `TypeSupport`)
- `rmw/spec` — validated RMW duration, QoS depth, and graph contract helpers
  checked with `moon prove`
- `rmw/dds/core` — pure, sans-I/O DDS/ROS state machine: discovery, pub/sub,
  services, ROS graph discovery, QoS/SEDP projection, and graph conversion.
  It owns no sockets, clocks, timers, locks, or async tasks.
- `rmw/dds/runtime` — async DDS runtime driver: owns UDP sockets, timers,
  effect sending, and waiters, and drives `rmw/dds/core`
- `qos/spec` — neutral offered/requested QoS compatibility predicates
  (reliability, durability, liveliness, data representation) proved with
  `moon prove`; shared by `rmw` and `rtps/discovery`
- `rtps` — facade re-exporting `rtps/core` and `rtps/discovery`
- `rtps/core` — RTPS wire types, submessages, and serialization helpers
- `rtps/discovery` — SPDP/SEDP discovery engine, endpoint metadata, and QoS
  parameters
- `rtps/spec` — validated RTPS specification helpers
- `rtps/wire` — low-level UDP socket primitives and RTPS datagram helpers used
  by the runtime driver
- `transport` — curated backend-neutral facade for high-level ROS node,
  executor, and endpoint APIs and the RMW types they use
- `transport/ros` — async DDS-backed implementation of the high-level node,
  executor, and endpoint wrappers, plus DDS-specific node setup, driver, and
  endpoint-error helpers

The top-level `ros` package re-exports the public data-model, endpoint,
discovery, and built-in message APIs from `ros/names`, `ros/endpoints`,
`ros/message_type`, `ros/discovery`, and `ros/messages/*`; schema loading,
dynamic decoding, and introspection are not re-exported by `ros`, so import
`ros/schema`, `ros/dynamic`, and `ros/introspection` directly. The top-level
`rtps` package re-exports `rtps/core` and `rtps/discovery` only; import
`rtps/wire` and `rtps/spec` directly.
`transport` exposes a curated backend-neutral facade: it re-exports the
high-level node, executor, service, action, and parameter wrappers from
`transport/ros`, the ROS data types used by those wrappers and their public
signatures (callback errors and policies; endpoint, name, topic-kind,
message-type, action, and parameter descriptors; action and parameter message
types and constants; and structured errors), and the RMW-neutral types and
contracts from `rmw`. CDR codec types such as `@cdr.Reader` and `@cdr.Writer`,
and other serialization internals, are intentionally not part of the facade;
import `cdr` directly when using CDR APIs. The facade provides `RosNode::new`;
the DDS-specific
`@transport_ros.create_ddsi_node`, `spawn_node_driver`, and
`take_node_endpoint_errors` helpers live in `transport/ros` and are not
re-exported by the facade. Import `transport/ros`, `rmw`, `rmw/dds/core`,
`rmw/dds/runtime`, `rtps/core`, and `rtps/discovery` directly for low-level
APIs.

The `rmw` package is the backend-neutral data model and synchronous contract
layer. The DDS backend is split into `rmw/dds/core`, which is pure and
deterministic (all time, identities, locators, and inputs are injected), and
`rmw/dds/runtime`, which owns sockets and async tasks and executes the core's
effects. Waiting and callbacks live in the runtime/transport layer, never in
the RMW contract or the pure core. These models are MoonBit-native
abstractions used by this library's DDS backend. They are not a loadable
ROS 2 `rmw` C ABI implementation.

## Quick start

The examples require Nix and a ROS 2 Jazzy environment. Start a subscriber in
one terminal:

```sh
nix develop .#ros2
ros2 topic echo /chatter std_msgs/msg/String
```

Run the MoonBit publisher in a second terminal:

```sh
nix develop .#ros2
moon run examples/talker
```

To test the opposite direction, run a ROS 2 publisher and the MoonBit listener:

```sh
# Terminal 1
nix develop .#ros2
ros2 topic pub --qos-reliability reliable /chatter std_msgs/msg/String \
  "{data: hello from ROS 2}"

# Terminal 2
nix develop .#ros2
moon run examples/listener
```

For communication across hosts, set `ROS2_MBT_IP` to the MoonBit host's
reachable IPv4 address and use the same `ROS_DOMAIN_ID` on both sides:

```sh
export ROS2_MBT_IP=192.168.1.20
export ROS_DOMAIN_ID=0
moon run examples/talker
```

Examples use the managed `RosNode` + `Executor` typed APIs:

| Example | Purpose |
| --- | --- |
| `examples/talker` / `examples/listener` | String topic publisher and subscriber |
| `examples/image_talker` / `image_listener` | 640×480 RGB8 Image stream at 20 Hz |
| `examples/wstring_talker` / `wstring_listener` | WString topic publisher and subscriber |
| `examples/service_server` / `service_client` | ROS 2 service server and client |
| `examples/action_client` | Fibonacci Action client |
| `examples/parameter_client` | ROS 2 parameter client |

## CLI

The native CLI is available from the Nix flake:

```nix
inputs = {
  ros2-mbt.url = "github:OJII3/ros2-mbt";
};

devShells.${system}.default = pkgs.mkShell {
  packages = [
    inputs.ros2-mbt.packages.${system}.ros2-mbt
  ];
};
```

Discover a topic's type and decode its messages:

```sh
ros2-mbt topic echo /chatter
```

Schema definitions under `AMENT_PREFIX_PATH` are used when available, with
bundled fallbacks for commonly used message types. The CLI validates the
publisher's advertised RIHS01 type hash against the local schema and fails on
mismatch; if no type hash is advertised, resolution falls back to the
discovered type name. The `ros2` executable is not required. The reader attaches
to one publisher per invocation.

Replay a ROS 2 MCAP bag at its recorded timing:

```sh
ros2-mbt bag play my_bag
```

A bag directory must contain `metadata.yaml`; its MCAP files are played in
metadata order. A single MCAP file path is also accepted. Options:

```sh
ros2-mbt bag play my_bag --rate 0.5 \
  --topics /camera/image --topics /tf
ros2-mbt bag play my_bag --loop
```

`--discovery-time-ms` changes the wait for topic discovery. Playback supports
the ROS 2 MCAP profile with `cdr` channels and uncompressed chunks; chunk and
message compression are unsupported, and topics with transient-local
durability cannot be replayed.

## Library usage

`transport.RosNode` groups publishers, subscriptions, and timers.
`RosNode::new` creates a node with the default backend settings (domain 0,
loopback IP 127.0.0.1, and an automatically selected participant id). For
explicit DDS settings, import `transport/ros` and call
`@transport_ros.create_ddsi_node`; when `participant_id` is omitted, an
available ID is selected automatically. Explicit participant IDs must be
unique for each participant on the same host and domain. Endpoints default to
reliable, volatile QoS and can be configured with `@rmw.Qos`.

```moonbit nocheck
import {
  "OJII3/ros2-mbt/ros/messages/std_msgs" @std_msgs,
  "OJII3/ros2-mbt/transport" @transport,
}

async main {
  let node = @transport.RosNode::new("/demo", "talker").unwrap()
  let topic_type = @transport.RosTopicType::from_name(
    "/chatter",
    @std_msgs.StringMessage::type_support().unwrap(),
  ).unwrap()
  let publisher = node.create_publisher_for(topic_type).unwrap()
  let timer = node.create_timer(1000, async fn() {
    match publisher.publish(@std_msgs.StringMessage::new("hello")) {
      Ok(_) => ()
      Err(message) => println(message)
    }
    Ok(())
  }).unwrap()
  let executor = @transport.Executor::new()
  executor.add_node(node).unwrap()
  ignore(executor.spin())
}
```

To configure the DDS domain, IP address, participant id, or multicast
interface, import `transport/ros` and call
`@transport_ros.create_ddsi_node("/demo", "talker", domain_id=..., ip=...)`
instead of `RosNode::new`. Give `transport/ros` an explicit `@transport_ros`
alias when the `ros` facade is also imported, because its default alias is
`@ros`:

```moonbit nocheck
///|
import {
  "OJII3/ros2-mbt/ros",
  "OJII3/ros2-mbt/transport",
  "OJII3/ros2-mbt/transport/ros" @transport_ros,
}
```

`Executor::spin` starts the async `rmw/dds/runtime` driver for each node and
then runs subscription and timer callbacks sequentially. The driver owns
discovery, datagram I/O, protocol deadlines, heartbeats, and effect sending;
there is no on-demand socket pump or polling loop in `transport`. Driver
readiness is event-driven: the runtime publishes `DriverState` transitions
(`NotSpawned`, `Spawned`, `Running`, `Stopped`) and notifies its change signal,
so the executor and runtime waiters wake on state changes instead of polling.
A node can belong to only one executor at a time. Applications that do not use
an executor can start the runtime driver directly with
`@transport_ros.spawn_node_driver(node, group)`. Publishers, subscriptions,
and timers expose `is_active()` and idempotent `cancel()`, and closing a node
deactivates its endpoints and wakes blocked waits.

Each executor pass runs due user timers first and then delivers at most
`EXECUTOR_SAMPLES_PER_SUBSCRIPTION` (8) samples to each subscription. When
queued samples remain after a pass, the executor yields with `@async.pause()`
before the next pass so one busy subscription cannot starve timers or other
subscriptions. Timer deadlines are anchored to the previous deadline instead
of the current time, so drift does not accumulate. If a timer falls behind,
missed ticks are skipped by advancing to the next future deadline; a timer
callback runs at most once per pass.

Subscription and timer callbacks still run one at a time. Shutdown is checked
at the start of every pass and between callbacks, and each callback races the
executor shutdown signal: if shutdown wins, the slow async callback is
cancelled so it cannot block shutdown. A callback that must finish cleanup can
opt out of cancellation with `@async.protect_from_cancel`.

Subscription and timer callback errors are recorded in a bounded queue instead
of terminating the loop by default. `Executor::take_callback_errors()` returns
the recorded failures with their node and callback source, and
`Executor::set_callback_error_policy(Stop)` restores stop-on-error behavior.

`RosNode::close` is async and idempotent, and delegates to the runtime
participant; closing sends SEDP endpoint and SPDP participant dispose samples
and reports failures. A `take` on a node subscription waits on the runtime
signal and requires a ready driver (normally `Executor::spin`).
`DdsParticipant::ensure_driver_ready()` is the public readiness check used by
transport helpers: it returns `Ok` for a `Running` driver, gives a
`NotSpawned` driver one scheduling opportunity (`@async.pause()`) so a
directly spawned `run()` can start before returning `InvalidState`, returns
`InvalidState` for `Stopped` or a closed participant, and waits on the change
signal for up to one second while a spawned driver starts, re-checking the
state at the timeout boundary. `DdsParticipant::spawn_driver` (or
`@transport_ros.spawn_node_driver(node, group)`, or `new_ddsi(group~)`) is the
preferred way to start
the `rmw/dds/runtime` driver; calling `run()` directly is supported when its
task starts promptly. Driver transitions notify `change`, so waiters blocked
in `take`, `receive_response`, `take_request`, and graph waits wake and report
`InvalidState` when the driver stops instead of hanging. The synchronous `rmw`
contracts never wait: they expose `take_now` and `try_receive_response` and
leave waiting to the runtime.

The runtime records semantic core events through `DdsParticipant::take_events`
and endpoint/participant errors with their entity ids through
`DdsParticipant::take_endpoint_errors`; an id of 0 denotes a participant-level
failure. `@transport_ros.take_node_endpoint_errors(node)` exposes the same
error queue for the high-level node API; it is a DDS-specific helper whose
runtime `EndpointErrorInfo` result type is not re-exported by the `transport`
facade. `last_endpoint_error` and `last_send_error` remain as most-recent
debug views, and `dropped_event_count` / `dropped_endpoint_error_count`
report queue overflow.

### QoS

`@rmw.Qos` profiles are validated when an endpoint is created. The DDS backend
supports only the XCDR1 data representation: local profiles that include XCDR2
or an unknown representation are rejected. When a discovered endpoint's offered
data-representation set includes XCDR1 (for example `[XCDR1, XCDR2]`), it is
accepted and normalized to XCDR1; a set without XCDR1 is unsupported. Only
volatile and transient-local durability are modeled. A remote endpoint
advertising `TRANSIENT` or `PERSISTENT` durability is rejected by QoS
conversion and excluded from QoS matching, and `@rmw` graph conversion omits
such endpoints. User topics support only volatile durability, so
transient-local publisher and subscription profiles are rejected. Service
endpoints accept only an exact
`@rmw.Qos::services_default()` profile: reliable reliability, volatile
durability, KEEP_LAST history with depth 10, unspecified deadline, lifespan,
and liveliness lease duration, automatic liveliness, XCDR1 data
representation, and `avoid_ros_namespace_conventions = false`. Any other
service QoS profile is rejected as unsupported, including a different depth
or history, explicit duration values, manual liveliness, XCDR2, or
`avoid_ros_namespace_conventions = true`. Lifespan is projected into and parsed
from SEDP QoS, but a finite local lifespan remains rejected for topics and
services because the DDS backend does not enforce it; a remote finite lifespan
is parsed and reported in the graph QoS. Publisher KEEP_LAST history depth is
applied to each reliable writer's history (oldest samples are evicted on
overflow); KEEP_ALL uses the bounded writer history limits and `publish` returns
`CapacityExceeded` on overflow instead of silently dropping a sample.
Subscriptions configured with KEEP_ALL use a bounded queue of 64 pending
samples; overflow reports `CapacityExceeded` through an endpoint error event
and the newer sample is not queued. Internal `ros_discovery_info` endpoints
are the only endpoints that use transient-local durability.

QoS compatibility follows the ROS 2 offered/requested rules. Reliability,
durability, and liveliness use the DDS total order (offered must be at least
as strong as requested), and the data representation sets must intersect. These
predicates are defined once in `qos/spec` and proved with `moon prove` (the
proof model enumerates the allowed rank pairs), and both
`rmw::Qos::compatible_with` and the SEDP endpoint matcher use them. Deadline
and liveliness lease durations use the shared duration match model in
`duration/spec`, proved with `moon prove`. The model defines compatibility as
the existence of a compatible resolution of the exact duration states; for
exact local states, an offered unspecified duration only satisfies an
unspecified request, a requested unspecified duration accepts any valid offered
duration, and an explicit infinite duration is ordered after every finite
duration.

The SEDP QoS projection preserves a local ROS unspecified deadline or
liveliness lease in the projected `SedpQos` value while keeping the DDS
infinite sentinel on the wire for interoperability. A remote infinite wire
value is ambiguous because ROS 2 also encodes an unspecified duration as that
sentinel. `SedpQos::compatible_with_peer` therefore takes explicit
`SedpQosOrigin::{Local, Remote}` origins and treats the pair as compatible when
some resolution of the ambiguous states is compatible: a local unspecified
offered duration satisfies a remote infinite requested duration, a remote
infinite offered duration satisfies a local infinite requested duration, and a
remote infinite offered duration does not satisfy a local finite requested
duration. `SedpQos::compatible_with` is the local/local wrapper. Unknown QoS
kinds or data representations are rejected fail-closed by the SEDP matcher.

Endpoints are also matched by RIHS01 type hash in both directions. A remote
endpoint without a type hash matches any local hash, a local endpoint without a
type hash matches any remote hash, and when both hashes are known they must be
equal. A malformed remote type hash is rejected when the local hash is known
and ignored when the local hash is unknown.

### Service requests

A service request requires a bidirectionally matched server: both the request
publisher and the response subscription must have a matched remote endpoint.
When either side is unmatched, the core rejects the request immediately with
`InvalidState`, does not advance the request publisher sequence number, and
does not issue a token. Waiting for a match belongs to the caller; the
high-level `RosServiceClient::call` and the action/parameter request helpers
perform that wait before issuing a request.

Each issued request returns an opaque `RequestToken`. On the client side the
token remains valid until its response is consumed, the request is cancelled or
expires, or the client closes; on the server side it remains valid until the
request is answered, discarded with `Service::discard_request`, or the server
closes. `Client::request` issues a request without a deadline;
`Client::request_until` takes an absolute deadline on the caller's clock and
requires it to be strictly after the current time (a past or current deadline
fails with `InvalidArgument` without sending, advancing the sequence number, or
issuing a token). A request that reaches its deadline is marked expired during
`on_deadline` and reported with a `RequestExpired` event. A response that
arrived before the deadline remains retrievable; a response that arrives after
the deadline while the expired token is still tracked is dropped with a
`LateResponseDropped` event. Checking the expired token with `take_response_now`
returns `Timeout` once and releases it; after that, or after
`Client::cancel_request` or client close releases the token, any later response
for it is silently discarded without a `LateResponseDropped` event. Expired
records stay in the issued table and continue to occupy its capacity until
`Timeout`, cancellation, or client close releases them. `Client::cancel_request`
removes an issued token and any buffered response and is idempotent; it is the
caller's responsibility to cancel a token that will no longer be waited on. A
raw `receive_response` timeout only bounds waiting and does not cancel the
request. `ClientHandle::call` uses its timeout as an overall deadline, issues
the request with `request_until`, and cancels the token on timeout or failure;
the transport `RosServiceClient::call`, action client request helpers, and
parameter operations propagate their deadline and cancel on failure. The
runtime exposes `RequestExpired` and `LateResponseDropped` through
`DdsParticipant::take_events`; the high-level transport API has no event API.

Outstanding client and server request tokens are bounded to 256 entries per
endpoint and are never silently evicted: a client request fails with
`CapacityExceeded` when its table is full, and a server emits an endpoint error
with `CapacityExceeded` and drops the incoming request. Consumed and responded
token tombstones are kept in a separate bounded table for duplicate detection;
when a tombstone table is full, its oldest entry is discarded, so duplicate
detection for tokens older than the retained window degrades to treating them
as unknown tokens.
A server that takes a request without answering it can release the token with
`Service::discard_request` (`RosServiceServer::discard_request` at the transport
layer). A failed `respond` does not lose the pending request, so the server can
retry it or discard it.

### Typed APIs

- `RosTopicType[T]` pairs a topic name with a `RosMessageType[T]`. Use it with
  `create_publisher_for` and `create_subscription_for`.
- `RosServiceType[Req, Res]` combines a service descriptor with request and
  response message types. `RosServiceClient::call(service_type, request)` and
  the typed `RosServiceServer` methods encode and decode payloads; raw `Bytes`
  methods remain available.
- `RosActionType[Goal, Result, Feedback]` provides typed goal, result, and
  feedback flows on `RosActionClient` and `RosActionServer`.
- `RosParameterClient` exchanges typed `RosParameterValue` values and covers
  `get_parameter(s)`, `set_parameter(s)`, `set_parameters_atomically`,
  `get_parameter_type(s)`, `list_parameters`, and `describe_parameter(s)`.

`RosServiceClient::call`, action request/response operations, and parameter
client operations use their `timeout_ms` as a deadline for both the endpoint
match wait and the response wait. The raw `receive_response` methods accept an
optional `timeout_ms`; omitting it waits until a response arrives or the
client closes. A raw `receive_response` timeout only bounds that wait and does
not cancel the request token; call `RosServiceClient::cancel_request` (or the
runtime `ClientHandle::cancel_request`) explicitly when a token will no longer
be waited on.

The `transport` facade re-exports the high-level `RosNode` typed methods and
the ROS data types used by those methods and their public signatures: callback
errors and policies; endpoint, name, topic-kind, message-type, action, and
parameter descriptors; action and parameter message types and constants; and
structured errors. It also re-exports the RMW-neutral types and synchronous
contracts from `rmw` (`Qos`, `Graph`, `PublisherOptions`,
`SubscriptionOptions`, `ServiceOptions`, `RequestToken`, `ServiceRequest`,
graph metadata and builders, QoS enums, duration constants, and the
`Publisher`, `Subscription`, `Client`, `Service`, and `TypeSupport` traits).
CDR codec types such as `@cdr.Reader` and `@cdr.Writer` are intentionally not
re-exported by the facade; import `cdr` directly for serialization APIs. The
async runtime handles in `rmw/dds/runtime` implement those sync contracts;
`RosNode` itself is the high-level async convenience layer and does not
implement the RMW traits. Use the facade for normal applications; the
DDS-specific `create_ddsi_node`, `spawn_node_driver`, and
`take_node_endpoint_errors` helpers remain in `transport/ros`.

The DDS backend is split into `rmw/dds/core` (pure, deterministic state
machine with injected clock/identities/locators and effect outputs) and
`rmw/dds/runtime` (async driver owning sockets, timers, waiters, and effect
execution). Action and parameter clients are created through `RosNode`; they
are built on the runtime's service and pub/sub handles. Service wire formats
are detected automatically from discovered peers. `RosNode::graph()` and
`DdsParticipant::graph()` return a snapshot that includes local endpoints.

Generated and hand-written messages provide `type_support()` returning
`Result[RosMessageType[T], RosError]` and CDR methods (`write_cdr`, `read_cdr`,
`to_cdr_bytes`, `from_cdr_bytes`) that return `Result` and enforce bounds.

## Supported scope

| Area | Scope |
| --- | --- |
| MoonBit backend | Native |
| Operating systems | Linux and macOS |
| ROS 2 distribution | Jazzy |
| DDS implementations | Cyclone DDS 11.0.1 and Fast DDS 3.6.2 |
| ROS 2 interfaces | Selected codecs from `std_msgs`, `builtin_interfaces`, `geometry_msgs`, `sensor_msgs`, `nav_msgs`, `action_msgs`, `rcl_interfaces`, and `rmw_dds_common` |

This is a DDS/RTPS compatibility layer, not a complete ROS 2 implementation.

## Known limitations

- The API is experimental and may change between minor releases before 1.0.
- Only the native backend is supported by the transport layer.
- ROS graph interoperability is partial; full graph parity is not implemented.
  Service graph entries are paired from discovered request/response endpoints
  and currently carry an empty type hash.
- TRANSIENT and PERSISTENT durability are unsupported; only volatile and
  transient-local durability are modeled, remote endpoints advertising them are
  rejected in QoS conversion/matching and omitted from the graph, and user
  topics support only volatile durability.
- A finite local lifespan is unsupported because the DDS backend does not
  enforce lifespan; local topic and service profiles with a finite lifespan are
  rejected, while remote finite lifespan is parsed and reported in SEDP QoS.
- DDS discovery requires UDP multicast/unicast on the network. The CLI uses
  `ROS2_MBT_IP` as its multicast interface by default (loopback for local use).
  Set `ROS2_MBT_MULTICAST_IP` to an interface's IPv4 address when needed.
- Running multiple participants on the same host can be unreliable on macOS
  because of UDP multicast port sharing.
- Not every ROS 2 message type or QoS combination has been tested.
- `ros/schema` and `ros/dynamic` decode messages and format YAML; dynamic
  message encoding is not implemented.

## Development

```sh
nix develop
moon update
```

Run formatting, type checking, and native tests:

```sh
just verify
```

Run native release benchmarks:

```sh
just bench
```

Run the full ROS 2 interoperability suite in Podman:

```sh
just interop-podman
```

## License

MIT. See [LICENSE](LICENSE).
