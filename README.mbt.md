# ros2-mbt

Native ROS 2 interoperability for MoonBit.

`ros2-mbt` lets MoonBit programs communicate with ROS 2 nodes directly over
DDS/RTPS, without linking against a ROS 2 client library. It provides the
building blocks for ROS 2 topics, services, actions, parameters, discovery,
and serialization.

> **Status:** `0.16.0` — experimental. APIs and interoperability coverage may
> change before `1.0.0`.

## Installation

Add the module to a MoonBit project:

```sh
moon add OJII3/ros2-mbt@0.16.0
```

The library currently targets MoonBit's native backend. Packages that depend
on async sockets, filesystem, environment, CLI, or dynamic schema loading
(`mcap`, `rosbag`, `ros/introspection`, `ros/dynamic`, the `ros` facade,
`transport`, `transport/wire`, `transport/discovery`, `transport/ros`, the
CLI, and examples) declare `supported_targets = "native"`. Pure protocol,
message, and data-model packages remain target-agnostic where possible. Most
applications use the `ros` and `transport` packages:

```moonbit nocheck
///|
import {
  "OJII3/ros2-mbt/ros",
  "OJII3/ros2-mbt/transport",
}
```

The module is organized into focused packages:

- `cdr` — CDR readers and writers
- `errors` — structured error categories (`ErrorKind`), `RosError`, and
  optional context/cause chains
- `mcap` — streaming MCAP record reader
- `ros` — ROS names, endpoints, discovery data, message types, schema
  introspection, and dynamic YAML decoding
- `rosbag` — ROS 2 MCAP catalog and playback scheduling
- `rosidl` — `.msg`, `.srv`, and `.action` parsing and codec generation
- `rtps` — RTPS wire and discovery types
- `transport` — raw UDP/RTPS wire transport, RTPS discovery, and ROS topics,
  services, and actions

Canonical implementation packages and facades:

- `ros/names` holds validated name, interface-identity, type-reference, and
  RIHS01 hash/value types plus centralized ROS/DDS name conversions.
- `ros/message_type` defines `RosMessageType[T]` with validated metadata and
  mandatory nested CDR body codecs; generated message packages depend on it
  directly rather than on endpoints or transport packages.
- `ros/endpoints` holds pure ROS topic, service, and action descriptors with
  no RTPS dependency. SEDP projection helpers live in `transport/ros` and are
  re-exported by `transport`.
- `ros/introspection` separates the message schema model and resolver from
  the async `AMENT_PREFIX_PATH`/built-in source loader; `ros/dynamic` decodes
  payloads and formats YAML over that model.
- `rosidl/compiler` uses the shared type-reference parser from `ros/names`
  for workspace resolution, hashing, and code generation.
- `rtps/core` owns sans-I/O RTPS messages, locators, GUIDs, and shared
  reliable reader/writer state machines; `rtps/discovery` owns the sans-I/O
  SPDP/SEDP engine, endpoint/QoS metadata, and sender/receiver primitives.
- `transport/wire` is a raw transport boundary: it depends only on
  `rtps/core` and `errors` and exposes UDP sockets, RTPS framing, and wire
  configs with explicit entity IDs, prefixes, vendor IDs, and destinations.
  It contains no SEDP discovery or QoS policy.
- `transport/discovery` owns SPDP/SEDP runtime discovery and converts
  discovered SEDP endpoints into raw wire configs
  (`wire_reader_config_for_publication`,
  `wire_reader_session_config_for_publication`, and
  `wire_writer_config_for_subscription`, with kind validation, unicast/
  multicast locator selection, and address conversion) and participant
  construction (`new_ddsi_participant`). `transport/ros` depends only on
  `rtps/core`, `rtps/discovery`, `transport/wire`, and `transport/discovery`,
  not on the `rtps` umbrella; `ros/*` still never depends on `transport/*`.

The top-level `ros`, `rtps`, `rosidl`, and `transport` packages are
convenience facades that re-export all public APIs of their canonical
subpackages so ordinary users do not need to import subpackages:

- `ros` re-exports `ros/names`, `ros/message_type`, `ros/endpoints`,
  `ros/discovery`, `ros/introspection`, `ros/dynamic`, and every built-in
  message package including message constants and helper functions.
- `rtps` re-exports all public core and discovery types, constants, functions,
  and state-machine/engine types (`ReliableDataReader`,
  `DiscoveryEngine`, discovery effects/output/config/sender, participant
  events, and endpoint/QoS helpers).
- `transport` re-exports `transport/wire`, `transport/discovery`,
  `transport/ros`, and the RTPS core/discovery types exposed by their public
  APIs (including raw wire configs, endpoint adapters, discovery helpers, and
  reliable core types).
- `errors` is intentionally a separate package shared across layers; it is not
  re-exported by the facades.

Canonical subpackages remain directly importable when a narrower dependency
or API surface is preferred, for example generated message packages depend on
`ros/message_type` and `ros/names` rather than `ros`, while generated message
packages are also re-exported by the `ros` facade.

`Udp` sockets have explicit owners: the code that binds or creates a socket
closes it, while protocol endpoints and sessions that receive a socket borrow
it and never close it. `RosParticipant::new_ddsi` and `RosNode` own their
participant sockets and `close` is idempotent, while participants built from
caller-provided sockets borrow the user-data socket. Discovery sessions own and
close their discovery sockets. `RosParticipant` has explicit `Open`, `Closed`,
and transferred lifecycle states: operations after `close` return
`InvalidState` instead of touching closed sockets, and `into_parts` returns
`Result` and transfers ownership of the discovery service and user socket once
(further calls fail with `InvalidState`, and `close` on the stale handle is a
no-op).

Endpoint execution ownership is chosen at construction and never changes.
Raw `*Config` constructors create direct-socket endpoints whose blocking
receive reads the borrowed socket directly; each such socket must have one
direct reader, and multiple direct readers must not share a socket. Their
public `handle_message` only injects a datagram into direct mode and rejects
dispatcher-owned endpoints instead of silently switching modes. Managed
factories on `RosParticipant` and `RosNode` create dispatcher-owned endpoints
that never read the socket directly. Each node and participant owns a single
route registry keyed by local entity ID, direction (reader/writer), and remote
endpoint GUID, so a datagram is delivered only to matching consumers; composite
action and parameter endpoints register their constituent routes once rather
than broadcasting through every component. Managed action clients preserve
per-goal feedback and every entry of each `GoalStatusArray`, so concurrent goals
do not consume or discard each other's samples.

High-level managed factories on `RosParticipant` own endpoint allocation,
SEDP registration, discovery, construction, and cleanup:
`create_service_client`/`create_service_client_for`,
`create_service_server`/`create_service_server_for`,
`create_action_client`/`create_action_client_for`,
`create_action_server`/`create_action_server_for`, and
`create_parameter_client`. `RosNode` exposes the same managed factories bound
to the node route registry so one active `Executor` pumps discovery,
heartbeats, and user-socket datagrams for topics, services, actions, and
parameters together. Participant-managed endpoints use the participant route
registry and drive the user socket on demand when no executor pump is active.
Blocking client calls, action feedback/status subscriptions, and service/action
server request taking are woken from bounded queued dispatch rather than
reading the socket directly. Callers drive service and action servers from
timer callbacks or the non-blocking `take_*` / `respond*` APIs while the
executor owns transport. Service response/request and reliable subscription
queues hold at most 64 samples, and action client feedback/status demux stores
hold at most 256 feedback samples or 512 status entries; overflow returns
`CapacityExceeded` instead of growing unbounded. The factories allocate entity
IDs from the same participant allocator used by `RosNode`
(`RosParticipant::allocate_endpoint_id`), roll back all local, registry, and
graph state on registration or discovery failure, and infer the remote service
wire format when `wire_format` is omitted
(`RosParticipant::service_wire_format_for` and
`RosServiceWireFormat::from_vendor_id`). Managed service clients/servers,
action clients/servers, and parameter clients own their local endpoints. Closing
them immediately rejects new operations, unregisters owned endpoints, retains
only failed releases for retry, and returns aggregated structured errors;
repeated `close` retries the remaining cleanup. Closing a `RosNode` marks its
managed handles closed, stops dispatch, and then closes the participant; caller-
held handles remain safe to close idempotently. All managed endpoints share the
participant user socket safely through routing. Raw
`RosServiceClientConfig`, `RosServiceServerConfig`, `RosActionClientConfig`,
`RosActionServerConfig`, and `RosParameterClientConfig` constructors remain
unmanaged escape hatches whose `close` only stops use. Action wire type hashes
that cannot be derived from `RosActionType` are grouped in
`RosActionTypeHashes`. The service client/server constructors accept a
`wire_format` label that defaults to `DdsRpcInline`.
Transport endpoint, participant, action, parameter, and discovery constructors
take descriptive `*Config` records instead of long positional argument lists;
`DiscoverySession::new` and `new_default` also accept an optional
`receive_sockets` label. `RosParameterEndpoints::discover` takes the target node
or parameter service prefix and derives the six standard `rcl_interfaces`
parameter services. Endpoint metadata helpers use labelled optional arguments
with standard defaults: the `transport` SEDP projection helpers
`ros_topic_to_sedp`, `ros_service_request_to_sedp`, and
`ros_service_response_to_sedp` accept `qos`, `type_hash`, and
`related_endpoint` options; `RosParticipant::register_*` methods accept
optional type hashes; and `ReliableDataWriter::write` returns the written
`SampleIdentity` while accepting an optional `related_sample_identity`.

Best-effort and reliable writers attempt every destination and fragment even
when an earlier send fails, returning the first error while partial delivery
may already have happened. A best-effort write consumes its sequence number
after preparation succeeds; a reliable writer retains failed samples in history
for retransmission until they are acknowledged. Reliable writer preparation is
atomic: a preparation failure (such as a history limit) returns an error without
advancing the sequence number or mutating history. `ReliableRosPublisher` feeds
its shared sequence number to every target's prepare/commit step, so preparation
failure leaves the publisher and all targets coherent and send failure advances
the shared sequence once while retaining reliable history.

Reliable writer state lives in the sans-I/O `rtps/core` state machine shared by
the wire session and discovery sender. It stores each retained sample once as
its authoritative DATA submessage and derives DATA_FRAG messages and fragment
metadata on demand. History defaults to `KEEP_ALL` with 1024 samples and 16 MiB
of serialized DATA per writer and rejects overflow with `CapacityExceeded`;
`KEEP_LAST` and custom sample/byte limits are available through
`ReliableDataWriter` and the ROS publisher setters, evicting oldest samples for
which missing retransmission requests produce GAPs.

`rtps/discovery.DiscoveryEngine` owns SPDP participant state and the SEDP
builtin writers, retained history, fragment assembly, and reliability control.
Feed decoded messages to `receive` and nondecreasing milliseconds to `advance`;
`next_deadline` tells the caller when to advance during idle periods. Explicit
`announce_spdp` and `announce_sedp` calls produce outgoing messages without I/O.
The caller schedules repeated SPDP announcements.

Effects contain locator-addressed RTPS messages and discovery events. Producing
effects consumes protocol sequence/count values, so failed sends must retry the
same effects. `transport/discovery.DiscoverySession` supplies the monotonic clock,
UDP receive/timer scheduling, and a serialized send queue. Socket failures retain
the original effects for `flush_outgoing` to retry while other peers can still
receive their queued datagrams. Unsupported transports and invalid destination
ports move to `take_rejected_outgoing` for caller inspection or rerouting, so
permanent failures cannot block the active queue. Concurrent SEDP announcements
wake an idle receive to recalculate its heartbeat deadline.

All local SEDP endpoints of a kind share the engine's builtin writer and sequence
space. Every SPDP refresh is written as a new sample so peers can refresh the
participant lease and observe metadata changes. Participant discovery replays
registered SEDP samples; a retransmitted SPDP announcement (which peers send
when they rediscover or restart the participant) also replays them and resets
the peer's reliability control counts. SEDP writers use the same core reliable
writer state machine as user endpoints: history retains each endpoint's latest
announcement or dispose tombstone once, answers compacted sequences with GAP,
and remains available independently of acknowledgements from other peers.
ACKNACK/NACK_FRAG counts are tracked per reader prefix and entity with a
wrap-aware monotonic check; stale, reordered, or spoofed-prefix controls are
ignored. Peers without a supported metatraffic locator are skipped when
announcing endpoints; local registration and retained history remain available
for supported peers.

`transport/discovery` is a ROS-agnostic RTPS discovery runtime:
`DiscoveryService` owns the decoded `DiscoveryGraph` of SPDP participants and
SEDP endpoints. ROS-specific graph discovery (`ros_discovery_info` samples,
codec, and receive paths) lives in `transport/ros`; `RosParticipant` maintains
the ROS participant graph and combines it with the generic graph in its
`RosDiscoveryGraph` snapshots. Endpoint and participant removals update both
layers. `DiscoveryService::wait_for_graph` and
`RosParticipant::wait_for_discovery` check the current snapshot before waiting,
serialize event receives, and always ingest each event into the shared graph
before releasing the receive lock, so concurrent waiters cannot steal events
from one another. When an executor discovery pump is active, waits observe the
shared graph-change notification and recheck their predicate instead of
contending for the discovery socket, so managed node factories work while the
executor is spinning. Both waits require a bounded timeout. Endpoint discovery
helpers (`RosActionEndpoints::discover`, `RosParameterEndpoints::discover`,
`RosParticipant::wait_for_service_endpoints`, and
`RosParticipant::wait_for_topic_endpoint`) use these bounded waits and accept a
`timeout_ms` label with a finite default.

Discovery fragment admission is bounded before allocation: 128 receive writers
across SPDP/SEDP (including undiscovered GUIDs), 16 incomplete samples, 1 MiB and
4096 fragments per sample, and 4 MiB aggregate payload plus fragment-presence
storage. SPDP uses best-effort fragment tracking with at most four incomplete
samples and a 256-sequence duplicate window per writer. SPDP fragment readers
and SEDP receive writers for prefixes not yet announced by SPDP expire five
seconds after creation, without extending the deadline on traffic;
`next_deadline` exposes this cleanup even for undiscovered writers. SEDP receive
state for a known participant is tied to the SPDP participant lease and removed
on lease expiry or dispose, and a participant announcing SPDP promotes existing
matching SEDP state to lease-bound lifetime. Receive-writer capacity exhaustion
(for example, a new valid writer at the 128-writer cap) propagates
`CapacityExceeded` from `DiscoveryEngine::receive` instead of silently dropping
state, while a known participant may evict one unauthenticated SEDP receive slot.
Rejected reliable samples remain retryable after capacity frees. Rejected
oversized or aggregate-budget fragment admission remains nonfatal and retryable.

SEDP history admits at most 1024 endpoint GUIDs and 16 MiB of serialized DATA
per builtin writer; dispose tombstones count toward these limits and each
retained payload is stored once as authoritative DATA. Discovery ACKNACK and
NACK_FRAG control state is created only for participants known through SPDP
(authenticated by header prefix); requests from unknown prefixes still produce
data or GAP effects where possible without allocating persistent control state,
and counts are ignored when stale, reordered, or wrapped incorrectly. Control
state capacity is 256 reader/kind pairs and exhaustion returns
`CapacityExceeded`. Reader received-sequence bookkeeping is a fixed 256-sequence
window and GAP ranges are capped at 256 entries; sequences falling below the
window are treated as old and are not re-delivered. Endpoint sequence
high-water tables are capped at 4096 entries per receive writer and SPDP writer
sequence tracking is capped at 1024 prefixes. These bounds do not cap all
memory: discovered participants, pending/rejected effects, and application-owned
state still need lifetime management. The supplied UDP adapter is IPv4-only;
outgoing locator selection matches the engine's configured destination transport
kind. Discovery writer slots and known-participant receive state are released
by participant removal or engine recreation; completion or GAP releases
incomplete sample storage. This is not full RTPS context support: INFO_SRC and
INFO_REPLY are not interpreted by discovery.

Add the native diagnostic CLI to a Nix flake:

In the flake inputs:

```nix
inputs = {
  ros2-mbt.url = "github:OJII3/ros2-mbt";
};
```

Then add the package to a devShell:

```nix
devShells.${system}.default = pkgs.mkShell {
  packages = [
    inputs.ros2-mbt.packages.${system}.ros2-mbt
  ];
};
```

## Try the examples

The examples require Nix and a ROS 2 Jazzy environment. Start a ROS 2 CLI
subscriber in one terminal:

```sh
nix develop .#ros2
ros2 topic echo /chatter std_msgs/msg/String
```

In a second terminal, run the MoonBit publisher from the repository root:

```sh
nix develop .#ros2
moon run examples/talker
```

The `ros2-mbt` CLI can discover a topic's message type and decode its messages
from the installed ROS `.msg` definitions or its built-in schemas for common
message types:

```sh
ros2-mbt topic echo /chatter
```

`topic echo` uses definitions under `AMENT_PREFIX_PATH` when available and
falls back to bundled schemas for message types supported by this project,
including `rcl_interfaces` and `rmw_dds_common`. Schema loading and source
discovery are separate from the introspection model and resolver; both use the
validated ROS name and type-reference parser from `ros/names`. It decodes
nested messages, primitive fields, arrays, and strings in MoonBit, and does
not invoke the `ros2` executable. Reliable and best-effort publishers are
received using subscriptions with compatible reliability and durability. The
current reader transport attaches to one publisher per invocation. The talker
examples send to every discovered matching subscription and continue
processing discovery while publishing, so subscriptions that join later
receive subsequent samples.

The publisher publishes five samples without waiting for a ROS 2 subscriber
and exits after those five publishes. To test the opposite direction,
run a ROS 2 publisher and the MoonBit listener:

```sh
# Terminal 1
nix develop .#ros2
ros2 topic pub --qos-reliability reliable /chatter std_msgs/msg/String \
  "{data: hello from ROS 2}"

# Terminal 2
nix develop .#ros2
moon run examples/listener
```

## Play an MCAP recording

Replay a ROS 2 MCAP bag at its recorded timing:

```sh
ros2-mbt bag play my_bag
```

The bag directory must contain `metadata.yaml`. Its MCAP files are played in
the order that the metadata lists them, so split recordings continue on one
playback timeline. A path to a single MCAP file is also accepted.

Change the playback rate or select one or more topics with repeated
`--topics` options:

```sh
ros2-mbt bag play my_bag --rate 0.5 \
  --topics /camera/image --topics /tf
```

Use `--loop` to restart playback from the beginning after each pass. Stop it
with Ctrl-C. Looping stops with an error if no selected messages are published,
so an empty pass cannot spin continuously:

```sh
ros2-mbt bag play my_bag --loop
```

Playback sends the recorded CDR payloads through native ROS publishers and
waits one second for topic discovery by default. Use `--discovery-time-ms` to
change that wait. The reader streams records and message payloads rather than
loading the entire recording into memory. This first version accepts the ROS 2
MCAP profile with `cdr` channels and uncompressed chunks; MCAP chunk compression
and rosbag2 message compression are not supported. It publishes with reliable,
volatile QoS and cannot replay topics recorded with transient-local durability.
`bag play` validates selected topics before opening the recording, closes
resources on every path, and exits with a non-zero status when an error occurs.

The library exposes the same streaming flow directly. `BagRecording::select_topics`
validates requested names once into a `BagTopicSelection` (an empty list selects
all topics, and unknown names return `NotFound`). `BagRecording::open_source`
or `open_source_for` returns a `BagMessageSource` that streams selected messages
across split files in metadata order, while `open_file_source` returns a
per-file `McapMessageSource` bound to that file's scanned catalog. Reopened
files are checked against the size and modification time recorded during the
catalog scan, and sources own and close their file handles. `play` and
`play_with_selection` schedule an opened source through injected `now_ms`,
fallible `sleep_ms`, and `publish` callbacks; sleep failures propagate
unchanged, and publish failures keep their original `ErrorKind` and structured
cause while adding topic context. Message iteration and topic filtering belong
to the source, not to the playback scheduler.

For communication across hosts, set `ROS2_MBT_IP` to the MoonBit host's
reachable IPv4 address and use the same `ROS_DOMAIN_ID` on both sides:

```sh
export ROS2_MBT_IP=192.168.1.20
export ROS_DOMAIN_ID=0
moon run examples/talker
```

The repository includes additional examples for WString topics, services,
actions, and parameters:

| Example | Purpose |
| --- | --- |
| `examples/talker` / `examples/listener` | String topic publisher and subscriber |
| `examples/image_talker` / `image_listener` | 640×480 RGB8 Image stream at 20 Hz |
| `examples/wstring_talker` / `wstring_listener` | WString topic publisher and subscriber |
| `examples/service_server` / `service_client` | ROS 2 service server and client |
| `examples/action_client` | Fibonacci Action client |
| `examples/parameter_client` | ROS 2 parameter client |

All examples use the managed `RosNode` + `Executor` typed APIs (including
`RosTopicType`, `RosServiceType`, `RosActionType`, and the managed service,
action, and parameter clients). Shared example message/service/action type
support lives in `examples/example_interfaces`.

## Supported scope

The current release has been tested with:

| Area | Scope |
| --- | --- |
| MoonBit backend | Native |
| Operating systems | Linux and macOS |
| ROS 2 distribution | Jazzy |
| DDS implementations | Cyclone DDS 11.0.1 and Fast DDS 3.6.2 |
| ROS 2 interfaces | Selected codecs from `std_msgs`, `builtin_interfaces`, `geometry_msgs`, `sensor_msgs`, `nav_msgs`, `action_msgs`, `rcl_interfaces`, and `rmw_dds_common` |

This is a DDS/RTPS compatibility layer, not a complete ROS 2 implementation.
The supported message, QoS, and graph-interoperability surface will grow over
time.

## Known limitations

- The API is experimental and may change between minor releases before 1.0.
- Only the native backend is currently supported by the transport layer.
- ROS graph interoperability is partial; common topic and service discovery
  paths are covered, but full graph parity is not.
- DDS discovery requires a network that permits the required UDP
  multicast/unicast traffic. The `ros2-mbt` CLI uses `ROS2_MBT_IP` as its
  multicast interface by default. This defaults to loopback for local use.
  Set `ROS2_MBT_MULTICAST_IP` to an interface's local IPv4 address when ROS 2
  traffic uses a different network interface.
- On macOS, running multiple participants on the same host can be unreliable
  because of UDP multicast port sharing.
- Not every ROS 2 message type or QoS combination has been tested.
- Introspection and `ros/dynamic` currently decode messages and format YAML;
  dynamic message encoding is not implemented.

## Typed service, action, and parameter APIs

ROS names, interface identities, and RIHS01 type hashes are represented by
validated value types in `ros/names` (`RosName`, `RosTypeIdentity`,
`RosTypeReference`, and `RosTypeHash`) with centralized ROS/DDS conversions.
Generated and hand-written message packages expose one coherent CDR contract:
`new` returns the message value, while `write_cdr`, `read_cdr`, `to_cdr_bytes`,
and `from_cdr_bytes` return `Result` and enforce bounds at serialization.
Trailing zero-filled CDR padding is accepted uniformly, while non-zero trailing
bytes are rejected.

Generated `type_support()` returns
`Result[RosMessageType[T], RosError]`, carrying a validated interface identity,
RIHS01 hash, standalone codecs, and mandatory nested `write_cdr`/`read_cdr`
codecs so messages can be encoded inside other CDR payloads. Generated packages
depend directly on `ros/message_type` rather than on endpoint or RTPS packages.
Topics use message descriptors through `RosTopicType[T]`, which validates the
topic name and pairing:
`RosNode::create_publisher_for` and `create_subscription_for` accept a
`RosTopicType[T]`; build one with `RosTopicType::from_name(topic, support)` or
`RosTopicType::new(topic, support)`.

Services and actions compose message descriptors into typed interfaces:

- `RosServiceType[Req, Res]` combines a `RosService` descriptor with request
  and response `RosMessageType`s. `RosServiceType::new` and `from_name` reject
  descriptors whose wire identities do not match the service.
  `RosServiceClient::call(service_type, request)` encodes a request, performs
  the call, and decodes the response. `RosServiceServer::receive_request_for`,
  `take_request_for`, and `respond_for` provide typed request decoding and
  response encoding for both direct-socket and shared-socket executor flows. The
  raw `Bytes` methods (`request`, `receive_response`, `receive_request`,
  `take_request`, and `respond`) remain low-level escape hatches.
- `RosActionType[Goal, Result, Feedback]` combines a `RosAction` descriptor with
  goal, result, and feedback `RosMessageType`s. `RosActionClient` exposes typed
  `send_goal`, `get_result`, `cancel_goal`, `receive_feedback`, and
  `receive_goal_feedback` methods; `get_result` returns `RosActionResult` with
  the terminal status code and a `succeeded()` helper. `RosActionServer`
  exposes typed `take_send_goal_request` (returning
  `RosActionSendGoalRequest[Goal]`), `publish_feedback`, `respond_get_result`,
  and `take_get_result_request` methods. The standard cancel and goal-status
  flows already use typed `action_msgs` messages (`RosCancelGoalRequest`,
  `RosCancelGoalResponse`, and `RosActionGoalStatus`). Raw payload methods use
  explicit `*_payload` names.
- `RosParameterClient` exchanges `RosParameterValue` values covering all
  `rcl_interfaces/msg/ParameterValue` variants (`NotSet`, `BoolValue`,
  `IntegerValue`, `DoubleValue`, `StringValue`, `ByteArrayValue`,
  `BoolArrayValue`, `IntegerArrayValue`, `DoubleArrayValue`, and
  `StringArrayValue`), along with `RosParameterSetResult`,
  `RosParameterDescriptor`, and `RosParameterListResult`. Generic methods cover
  `get_parameter(s)`, `set_parameter(s)`, `set_parameters_atomically`,
  `get_parameter_type(s)`, `list_parameters`, and `describe_parameter(s)`. The
  integer, type, list, and describe convenience helpers remain as thin
  wrappers over the typed operations.

```moonbit nocheck
///|
let add_two_ints = @ros.RosServiceType::from_name(
  "/add_two_ints",
  "example_interfaces",
  "AddTwoInts",
  AddTwoInts_Request::type_support().unwrap(),
  AddTwoInts_Response::type_support().unwrap(),
).unwrap()

///|
let response = client
  .call(add_two_ints, AddTwoInts_Request::new(2L, 3L))
  .unwrap()
```

## Node and executor API

`transport.RosNode` groups publishers, subscriptions, and timers without
requiring user-defined node inheritance. `RosNode::new_ddsi` creates and
configures a fresh DDSI participant; participant IDs must be unique for each
participant on the same host and domain. The node API defaults to reliable,
volatile topic endpoints and supports configurable QoS
(`@rtps.SedpQos::reliable()` / `@rtps.SedpQos::best_effort()`). The example
uses `type_support()` and `RosTopicType` to keep the validated ROS type
identity, type hash, and CDR codecs together. Read published samples with
`ros2 topic echo /chatter`.

```moonbit nocheck
import {
  "OJII3/ros2-mbt/ros" @ros,
  "OJII3/ros2-mbt/ros/messages/std_msgs" @std_msgs,
  "OJII3/ros2-mbt/transport" @transport,
}

async main {
  let node = @transport.RosNode::new_ddsi(
    "/demo",
    "talker",
    domain_id=0U,
    participant_id=42U,
    ip=0x7F000001U,
  ).unwrap()
  let topic_type = @ros.RosTopicType::from_name(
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

Run the finite publisher with `moon run examples/node_talker`; it reads
`ROS_DOMAIN_ID`, `ROS2_MBT_IP`, and `ROS2_MBT_MULTICAST_IP` from the environment.

`RosNode::create_publisher` and `create_publisher_for` return a
`RosNodePublisher`; `RosNode::create_subscription` and
`create_subscription_for` return a `RosSubscriptionHandle`;
`create_publisher_for`/`create_subscription_for` accept a `RosTopicType[T]`, while
the raw methods accept explicit `RosTopic`, type-hash, and codec metadata;
`RosNode::create_timer` returns a `RosTimerHandle`. All three handles expose
`is_active()` and an idempotent `cancel()` that stops future work and remains
safe after repeated cancellation or after the node or executor has shut down.
Cancelling a publisher or subscription also unregisters its participant
endpoint so SEDP discovery state stays consistent. Publishing through an
inactive, cancelled, or closed publisher returns an `InvalidState` error
before encoding or publishing, and inactive publishers report zero subscriber
and pending-sample counts. Closing a node deactivates and clears all
publishers, subscriptions, and timers, closes node-owned managed handles so
later operations return `InvalidState` while `close` stays idempotent, and
stops executor dispatch. Subscription and publisher creation are transactional,
and managed node factories serialize commit with close under the node lock,
rolling back a newly created endpoint if the node closed during construction.

`Executor::spin` runs persistent per-node discovery, datagram, timer, and
heartbeat pumps that feed a bounded event queue, then executes subscription and
timer callbacks sequentially on the executor loop. Each discovery and datagram
pump waits until its previous event has been processed before reading the next
socket message, so slow callbacks apply backpressure instead of growing an
unbounded queue. Participant graph state, discovery updates, node endpoints,
and socket sends are serialized so concurrent pumps and callbacks cannot race;
subscription and timer callbacks still execute sequentially. A node can belong
to only one executor at a time; spin end, error, and shutdown release node
membership so a node can be attached to a new executor without double pumping,
while re-spinning an old executor cannot run detached nodes. Subscription
callbacks and timer callbacks return `Result[Unit, @errors.RosError]`;
failures carry an `@errors.ErrorKind` category and a diagnostic message, and
decoder failures, callback errors, and pump failures propagate out of
`Executor::spin` as `Err` with their original error category and message.

`RosError` preserves failure context beyond `kind()` and `message()`:
`with_context(context)` wraps an error while keeping its original category and
message, `wrap(cause, kind, message)` creates a new categorized error around a
cause, and `context()`, `cause()`, and `to_string()` expose and render the full
context/cause chain. Equality compares the complete chain. File-system and
stream boundaries preserve their underlying error text as a cause instead of
collapsing failures into generic messages. The `ros2-mbt` CLI prints errors and
exits with a non-zero status on failure.
Timer refresh happens after a successful callback. Malformed RTPS datagrams are
discarded deliberately so later valid datagrams and samples continue to be
processed, while operational receive, dispatch, and codec failures are
reported. Socket send failures are returned as structured `Io` errors rather
than escaping as exceptions. `Executor::shutdown()` stops all pumps and pending
timer waits, including timers with long periods.

The node API supports both reliable and best-effort topic QoS, with automatic
HEARTBEAT/ACKNACK state handling on the shared user socket. A reliable publisher
can communicate with both reliable and best-effort subscriptions, while a
best-effort publisher requires a best-effort subscription. Reliable writer ACK
handling validates per-reader count monotonicity and expected prefix/entity
correlation, ignores stale or spoofed controls, and only commits acknowledged
history discard and control counts after retransmission sends succeed so retries
remain coherent. Reliable reader sessions share one dispatch path across receive
APIs: duplicate DATA is never re-yielded, malformed datagrams are discarded
without terminating receive loops while socket/I/O failures still propagate, and
accepted samples are queued before ACK sends so an ACK send failure preserves
them for a later receive call. Service/action callbacks are not part of this
node API.

`RosNode::new` still accepts a participant configured by the caller. The
existing `create_publisher` and `create_subscription` methods remain available
for custom codecs and explicit wire metadata.

Each best-effort reader retains duplicate-detection history for the latest 256
sequence numbers. It can reassemble at most four incomplete samples with a
combined payload size of 16 MiB (plus fragment metadata). Oversized fragmented
samples are dropped before allocation. When the budget is exhausted, newer
samples replace the oldest incomplete samples, and the rest of an evicted
sample's fragments are ignored instead of starting the assembly again. Samples
outside the receive window and duplicate samples are discarded.

A reliable reader can hold at most eight incomplete samples with 64 MiB of
payload in total. One sample may use at most 64 MiB and 65536 fragment slots.
Data beyond these limits is not allocated; the writer retransmits it later. Its
duplicate-detection sequence history is a fixed 256-sequence window and its
retained GAP range table is capped at 256 entries; older sequence numbers fall
outside the window and are treated as stale rather than re-delivered. Reliable
writer history is bounded as described above, with `CapacityExceeded` on
`KEEP_ALL` overflow or oldest-sample eviction with GAP responses on `KEEP_LAST`.

## Development

Enter the development environment and update MoonBit dependencies:

```sh
nix develop
moon update
```

Run formatting, type checking, and native tests:

```sh
just verify
```

Run native release benchmarks for the CDR, ROS message, and RTPS hot paths:

```sh
just bench
```

Test layout: `*_test.mbt` files are blackbox public-API tests and cover the
facade re-exports (`ros`, `rtps`, `transport`), dynamic decode/YAML contract,
MCAP/rosbag public paths, and public wire/discovery/ROS APIs. `*_wbtest.mbt`
files are whitebox tests for package-private state, pump gates, and codec
invariants. Socket integration tests remain co-located in `transport/wire`,
`transport/discovery`, and `transport/ros` with `max_concurrent_tests = 1`:
they bind loopback UDP sockets and several rely on package-private helpers, so
moving them to a separate package would require exposing test hooks and is
deliberately avoided. Public paths stay blackbox, private tests stay in-package,
and the CLI prints diagnostics once on failure while exiting non-zero; successful
test runs are quiet.

Run the full ROS 2 interoperability suite in Podman:

```sh
just interop-podman
```

The CLI interoperability suite runs independent scenarios concurrently on
separate ROS domains. `ROS2_MBT_E2E_JOBS` sets the number of concurrent
scenarios and defaults to four. The container keeps its MoonBit build in a
named volume; set `ROS2_MBT_PODMAN_BUILD_CACHE` to a host directory to reuse
the build across container recreations.

## License

MIT. See [LICENSE](LICENSE).
