# ros2-mbt

Native ROS 2 interoperability for MoonBit.

`ros2-mbt` lets MoonBit programs communicate with ROS 2 nodes directly over
DDS/RTPS, without linking against a ROS 2 client library. It provides the
building blocks for ROS 2 topics, services, actions, parameters, discovery,
and serialization.

> **Status:** `0.18.0` — experimental. APIs and interoperability coverage may
> change before `1.0.0`.

## Installation

```sh
moon add OJII3/ros2-mbt@0.18.0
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

`transport` is the curated backend-neutral facade for the high-level node,
executor, and endpoint APIs and the ROS and RMW types used by their public
signatures. The DDS-specific `create_ddsi_node`, `spawn_node_driver`, and
`take_node_endpoint_errors` helpers are not re-exported; import `transport/ros`
directly for them or explicit DDS settings. CDR codec types and serialization
internals are not re-exported either; import `cdr` directly. The `ros` facade
re-exports the data-model, endpoint, discovery, and built-in message APIs, but
schema loading, dynamic decoding, and introspection are imported from
`ros/schema`, `ros/dynamic`, and `ros/introspection`. `rtps` re-exports
`rtps/core` and `rtps/discovery`; import `rtps/wire` and `rtps/spec` directly.

All three facades re-export the error types (`RosError` and `ErrorKind`) next
to the functions that return them, so a failure can be inspected without also
importing `errors`. A facade also re-exports a type together with the
operations that produce or convert it: `transport` exposes the ROS name and
type-name conversions (`ros_name_to_dds`, `ros_topic_to_dds`,
`dds_topic_to_ros_name`, `ros_type_to_dds`, and their companions) alongside
`RosName` and the type-identity types.

The DDS backend is split into `rmw/dds/core`, a pure deterministic state machine
with injected time, identities, locators, and effect outputs, and
`rmw/dds/runtime`, the async driver that owns sockets, timers, waiters, and
effect execution. Waiting and callbacks live in the runtime and transport
layers, never in the `rmw` contract or the pure core. These are MoonBit-native
abstractions used by this library's DDS backend and by the loadable ROS 2 `rmw`
C ABI implementation described next.

An experimental loadable ROS 2 `rmw` C ABI implementation lives in `rmw/ffi`;
see [RMW C ABI scope](#rmw-c-abi-scope) for the supported subset.

The ament package in `ros2/rmw_fastrtps_standalone_mbt` wraps the same C ABI
shim as a ROS 2 middleware package. In a ROS 2 Jazzy environment with the
MoonBit toolchain on `PATH`, build and install it with
`cmake -S ros2/rmw_fastrtps_standalone_mbt -B build/rmw -DCMAKE_INSTALL_PREFIX=<prefix>`
followed by `cmake --build build/rmw --parallel` and
`cmake --install build/rmw`, or with `colcon build --base-paths ros2`; the
CMake project runs `moon build --release --target native rmw/ffi` itself unless
a prebuilt archive is passed with
`-DMOONBIT_RMW_ARCHIVE=/path/to/libmoonbit_rmw.a`. Then load it
with `source <prefix>/share/rmw_fastrtps_standalone_mbt/local_setup.bash` and
`export RMW_IMPLEMENTATION=rmw_fastrtps_standalone_mbt`, after which `ros2`
tools report the middleware name as `rmw_fastrtps_standalone_mbt`.

Under Nix, `nix build .#ros2-rmw` builds the MoonBit archive with moon2nix and
installs the ament package; source the resulting
`share/rmw_fastrtps_standalone_mbt/local_setup.bash` to use it.

### RMW C ABI scope

`rmw_fastrtps_standalone_mbt` implements:

- node, publisher, subscription, service, client, guard condition, wait set,
  event, and context lifecycle;
- topic publish/take, service request/response, matched events, and graph
  queries;
- volatile and transient-local durability, reliable and best-effort
  reliability, keep-last and keep-all history, deadline, liveliness, and
  lifespan QoS conversion.

Known limits of the RMW C ABI implementation:

- `avoid_ros_namespace_conventions` is not supported by the DDS backend;
  endpoints that request it fail to create.
- Node enclaves are always reported as `/`.
- Discovery announcements and reliable heartbeats use 200 ms and 100 ms
  intervals instead of the 1 s DDS defaults to shorten discovery and
  retransmission latency, at the cost of more metatraffic.
- Only `PUBLICATION_MATCHED` and `SUBSCRIPTION_MATCHED` events are supported
  (`rmw_event_type_is_supported`).
- `rmw_set_log_severity` returns `RMW_RET_UNSUPPORTED`; the backend does not
  expose log severity control.
- `rmw_publisher_assert_liveliness` succeeds for automatic liveliness, which the
  middleware asserts itself, and returns `RMW_RET_UNSUPPORTED` for manual
  liveliness.
- Loaned messages, dynamic message types, content-filtered topics, event
  callbacks, network flow endpoints, and the remaining unimplemented `rmw`
  entry points return `RMW_RET_UNSUPPORTED`.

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
discovered type name. The `ros2` executable is not required. The reader
resolves the topic type from a discovered publisher and rejects publishers with
conflicting message types on the same topic.

Replay a ROS 2 MCAP bag at its recorded timing:

```sh
ros2-mbt bag play my_bag
```

A bag directory must contain `metadata.yaml`; its MCAP files are played in
metadata order. A single MCAP file path is also accepted. Playback supports the
ROS 2 MCAP profile with `cdr` channels and uncompressed chunks; chunk and
message compression are unsupported, and topics with transient-local durability
cannot be replayed.

The CLI reports failures on standard error as `error: <kind>: <message>`, where
`<kind>` is the lowercase error kind label (for example
`error: invalid argument: ...`), and exits with `0` on success, `2` for invalid
arguments, `3` for a missing resource, and `1` for every other failure.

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

`Executor::spin` starts each node's runtime driver and then runs subscription
and timer callbacks sequentially, along with the handlers registered through
`Executor::add_handler` and `Executor::add_service_handler`. A service server
can therefore be served by the executor, but service clients and action
clients and servers are not driven by it and must be awaited from a task of
their own. A node can belong to only one executor at a time. Applications that
do not use an executor can start the driver directly with
`@transport_ros.spawn_node_driver(node, group)`. Callback errors are recorded
by default and can be retrieved with `Executor::take_callback_errors()`;
`Executor::set_callback_error_policy(Stop)` restores stop-on-error behavior.
Shutdown cancels a running callback unless it opts out with
`@async.protect_from_cancel`.

`Executor::shutdown` is idempotent and its request stays set, so `add_node` and
`add_handler` are rejected until `Executor::reset` clears it; after `reset` the
executor can be spun again (reset fails while a spin is in progress, and
attached nodes must be re-added). Publishers, subscriptions, and timers expose
`is_active()` and idempotent `cancel()`; cancelling a subscription or timer
also removes it from the node's executor-driven set, so a cancelled handle no
longer costs the executor a scan. `RosNode::close` closes the node's
publishers, subscriptions, service clients and servers, action clients and
servers, and parameter clients, cancels its timers, and wakes blocked waits.
Timer deadlines are anchored to the previous deadline and missed ticks are
skipped, so drift does not accumulate.

### Names

`RosName::new` validates a name as `/`-separated identifiers and accepts
relative names; `RosName::normalize` returns the absolute form by adding the
leading `/` and is idempotent. Topic descriptors normalize the name, so
`RosTopic::new` and `RosTopicType::from_name` treat `chatter` and `/chatter` as
the same topic. Every DDS name is built from the normalized absolute name: the
ROS topic `/chatter` is the DDS topic `rt/chatter`, service requests and
responses use the `rq/` and `rr/` prefixes, and `dds_topic_to_ros_name`
recovers the normalized absolute ROS name, so the conversion round-trips.

### QoS and matching

The DDS backend supports only XCDR1 data representation, and service and
client endpoints accept only `@rmw.Qos::services_default()` or the parameters
profile (reliable, volatile, keep-last depth 1000), with any lifespan; other
service QoS profiles fail to create. KEEP_ALL publisher
histories and subscriptions are bounded and report `CapacityExceeded` on
overflow. QoS compatibility follows the ROS 2 offered/requested rules defined
once in `qos/spec` and proved with `moon prove`; deadline and liveliness lease
durations use the three-state match model in `duration/spec`. Endpoints also
match by RIHS01 type hash: when both sides have a hash they must be equal, and
a missing hash matches any.

Finite lifespan QoS is supported for topic endpoints and accepted for service
endpoints. Expiration is measured from each sample's source timestamp against
the receiving or sending endpoint's own lifespan; remote endpoints' advertised
lifespan is not applied to received samples. Expired samples are removed from
publisher history and from subscription and service request/response queues;
the driver enforces expiration at its millisecond-resolution deadline.
Lifespan does not participate in QoS compatibility matching.

### Service requests

A request requires a bidirectionally matched server and otherwise fails
immediately with `InvalidState` without sending or issuing a token. Client
tokens stay valid until their response is consumed, the request is cancelled or
expires, or the client closes; server tokens stay valid until the request is
answered or discarded, or the server closes. `Client::request` has no deadline;
`Client::request_until` takes an absolute deadline that must be strictly in the
future. A raw `receive_response` timeout bounds waiting but does not cancel the
request; cancel with `cancel_request` when a token is no longer waited on.
High-level `call` operations use their timeout as an overall deadline and
cancel on failure. Outstanding tokens are bounded to 256 per endpoint, and
`Service::discard_request` releases an unanswered server token.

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
- ROS graph interoperability is partial. Service graph entries are paired from
  discovered request/response endpoints and carry the service-level type hash
  advertised in `sertypehash=` USER_DATA. Local entries are populated when the
  service endpoint is created with a service-level hash through
  `RosServiceType` or `ServiceOptions`; the internal services created by action
  clients, action servers, and the parameter client do not propagate one, so
  those local entries are empty. Peers that advertise `sertypehash=` populate
  remote entries; Jazzy peers advertise only the per-endpoint `typehash=`
  entry, leaving remote Jazzy-originated service graph entries empty. Node
  enclaves are reported as `/`, endpoints with unsupported QoS are omitted from
  the graph, and the graph queries ignore `no_demangle`.
- TRANSIENT and PERSISTENT durability are unsupported; only volatile and
  transient-local durability are modeled, remote endpoints advertising them are
  rejected in QoS conversion/matching and omitted from the graph, and user
  topics support volatile and transient-local durability. Transient-local
  publishers replay retained history to late-joining subscribers according to
  their history QoS: the most recent `depth` samples for KEEP_LAST and all
  retained samples within the history limits for KEEP_ALL.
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
