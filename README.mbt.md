# ros2-mbt

Native ROS 2 interoperability for MoonBit.

`ros2-mbt` lets MoonBit programs communicate with ROS 2 nodes directly over
DDS/RTPS, without linking against a ROS 2 client library.

> **Status:** `0.19.0` — experimental. APIs and interoperability coverage may
> change before `1.0.0`.

## Installation

```sh
moon add OJII3/ros2-mbt@0.19.0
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

The DDS backend is split into `rmw/dds/core`, a pure deterministic state machine
with injected time, identities, locators, and effect outputs, and
`rmw/dds/runtime`, the async driver that owns sockets, timers, waiters, and
effect execution. Waiting and callbacks live in the runtime and transport
layers, never in the `rmw` contract or the pure core. These are MoonBit-native
abstractions used by this library's DDS backend and by the loadable ROS 2 `rmw`
C ABI implementation described next.

An experimental loadable ROS 2 `rmw` C ABI implementation lives in `rmw/c_api_impl`;
see [RMW C ABI scope](#rmw-c-abi-scope) for the supported subset.

The ament package in `packaging/ament/rmw_fastrtps_standalone_mbt` wraps the same C ABI
shim as a ROS 2 middleware package. In a ROS 2 Jazzy environment with the
MoonBit toolchain on `PATH`, build and install it with
`cmake -S packaging/ament/rmw_fastrtps_standalone_mbt -B build/rmw -DCMAKE_INSTALL_PREFIX=<prefix>`
followed by `cmake --build build/rmw --parallel` and
`cmake --install build/rmw`, or with `colcon build --base-paths packaging/ament`; the
CMake project runs `moon build --release --target native rmw/c_api_impl` itself unless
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

## Web bridge (MoQ)

`ros2-mbt-bridge` connects ROS 2 topics to a [moq-mbt](https://github.com/OJII3/moq-mbt)
relay (Draft 22) so browser WebTransport clients can subscribe to ROS data and
publish CDR back to ROS. The Nix package installs both `ros2-mbt` and
`ros2-mbt-bridge`. The `bridge` package depends on `OJII3/moq-mbt@0.15.0`;
native builds link `libmsquic` and OpenSSL, which the Nix dev shells include.

From a moq-mbt checkout, start a relay that accepts raw QUIC and WebTransport
on the same port (the `src/cmd/relay_server` path is in moq-mbt, not ros2-mbt):

```sh
moon run --release --target native src/cmd/relay_server -- \
  --listen-tls-generate=localhost,127.0.0.1 \
  --bind=127.0.0.1 --port=4443 --web-http-listen=127.0.0.1:8080
FP=$(curl -fsS http://127.0.0.1:8080/certificate.sha256)
```

ROS 2 topics and MoQ tracks are bridged automatically by default. Each ROS
topic maps to one MoQ track in the configured namespace: `/chatter` becomes
namespace `ros2`, track `chatter`; `/robot/status` becomes track
`robot/status` (the namespace stays one field). Every sample is one MoQ Object
in its own group, and its payload is the serialized ROS message body (CDR),
matching the MoQ-to-ROS direction and preserving exact field types and values.

```sh
ros2-mbt-bridge --relay 127.0.0.1:4443 --namespace ros2 --tls-fingerprint "$FP"
```

Automatic discovery works in both directions:

- ROS to MoQ scans ROS publications after startup and then about once per
  second, adding each newly discovered topic as a MoQ track with the same
  namespace/track mapping. Topics that disappear from the ROS graph are retired
  and their subscriptions closed, and automatic ROS-to-MoQ subscriptions are
  capped at 1024. Topics whose publications advertise more than one message
  type are skipped and reported once. When a MoQ subscriber leaves or a
  publication request is rejected, the bridge schedules a fresh `PUBLISH`
  request and keeps the ROS subscription alive.
- MoQ to ROS issues `SUBSCRIBE_TRACKS` for `--namespace`. Each MoQ
  publication directly under that namespace (exactly one namespace field equal
  to `--namespace`; tracks with nested namespace fields are rejected) is
  mapped to ROS topic `"/" + track`, and its message type must be resolvable
  from an existing ROS publication or subscription on that topic; otherwise the
  publication is rejected with `DOES_NOT_EXIST`. Inbound Objects and datagrams
  are queued per track with a bounded queue of at most 64 payloads and 4 MiB
  (normal enqueue drops the oldest payloads on overflow, while requeue and
  front-restore paths trim the newest payloads from the back; drops are logged
  once per topic until the queue drains) and retried after ROS publish failures.
  Rejected subscribe requests are logged and retried instead of ending the
  bridge.

In both directions, a failed MoQ Object open, send, or finish is retried per
topic after a short delay (requeueing the payload and logging once per failure
episode) rather than ending the session. In-flight Object streams and pending
Object opens time out after 10 s, abort the stuck stream, and requeue the
payload. ROS-to-MoQ queues use the same 64-payload and 4 MiB limits, dropping
the oldest payloads on enqueue (front-restore paths trim the newest from the
back), dropping an oversized incoming payload by itself, and logging overflow
once per topic until the queue drains. Both directions also share a global
budget of 4096 queued payloads and 64 MiB of payload bytes
(`BRIDGE_GLOBAL_PAYLOAD_LIMIT` and `BRIDGE_GLOBAL_BYTE_LIMIT`); a payload that
would exceed the global budget is dropped and logged once per topic until the
queue drains.
The driver waits on DDS change notifications and the earliest core or MoQ
deadline, polling MoQ at least every 10 ms.
While the MoQ session reports output backpressure, the driver issues no new MoQ
operations. Operations whose loss would drop work (publish requests, cancels,
aborts, publication/subscription responses, object sends, and writer releases)
are retained in order and replayed after backpressure clears; operations that
the core already retries on `Skipped` report `Skipped` instead. If the core
abandons a pending command (for example on slot retirement, a command timeout,
or session reset), its `AbandonCommand` removes the matching retained command
so stale work is not issued. MoQ session errors are classified through the
core's `MoqFailure::from_session_error` for both session operations and driver
`SessionError` failures: fatal session errors trigger a reconnect, permanent
request rejections disable that topic, and other errors are retried per topic.
In addition to failure results, permanent rejections received as local publish
or subscribe notices mark that topic rejected and stop retrying it; the bridge
logs the rejection and clears that topic's queued payloads.

Passing `--topic` disables automatic ROS-to-MoQ discovery for that bridge and
uses only the explicit topic list; passing `--track` likewise disables automatic
MoQ-to-ROS discovery. The direction without explicit entries stays automatic.
Static `--topic` requires the ROS publisher to exist at startup, and static
`--track` requires a matching ROS publication or subscription at startup. The
bridge waits for those explicit endpoints in DDS discovery up to
`--discovery-ms` (default 1000 ms) and starts as soon as they appear; if they
are still missing at the deadline, setup fails with a terminal error naming the
missing endpoint. Automatic discovery does not wait at startup and continues
from later DDS graph changes. To
avoid bidirectional echo loops, automatic topic discovery skips topics that
already have an active MoQ-to-ROS mapping for the same track, and automatic track
discovery rejects MoQ publications whose ROS topic is already bridged
ROS-to-MoQ; same-topic bidirectional automatic bridging is therefore skipped.

TLS trust rules match moq-mbt, but the bridge has its own flag names: the
default is system roots; `--tls-fingerprint HEX` (repeatable) and
`--tls-root PATH` (repeatable) are mutually exclusive; `--tls-system-roots` is
a flag that requires at least one root; `--tls-insecure` excludes all other
trust options and is for loopback development only (moq-mbt's probe CLIs spell
this `--tls-disable-verify`).

In a browser, connect WebTransport to `https://HOST:PORT/PATH` (for example
`https://127.0.0.1:4443/interop`) with subprotocol `moqt-22`, then subscribe to
namespace `ros2` and track `chatter`. A self-signed relay's leaf SHA-256 from
`/certificate.sha256` is passed through WebTransport's
`serverCertificateHashes`; `localhost`/`127.0.0.1` is a secure context for local
testing. See moq-mbt's relay and browser sample documentation for the client
API.

### Embedding the bridge

The `bridge` package is a normal library package; the CLI only parses flags and
calls it. Applications can construct a configuration and await `run_bridge` (or
`config.run()`) from their own async code:

```moonbit nocheck
///|
import {
  "OJII3/ros2-mbt/bridge",
}

///|
async fn main {
  let config = @bridge.BridgeConfig::new("127.0.0.1", 4443)
  match @bridge.run_bridge(config) {
    Ok(_) => ()
    Err(error) => println(error.to_string())
  }
}
```

`BridgeConfig::from_relay("HOST:PORT")` is a shortcut for the same defaults, and
the `BridgeConfig` fields are public for customization. `run_bridge` creates its
own DDS participant from the same `ROS2_MBT_*` environment settings as the CLI
and runs until its async task is cancelled. The relay path must be non-empty and
start with `/` or `?`. Retryable MoQ failures (handshake timeout, transient
connection loss, post-connect session end, or temporary driver failures) are
retried with exponential backoff from 500 ms up to 30 s while the DDS
participant stays alive. Setup runs once; DDS subscriptions, publishers, and
queues are preserved across MoQ reconnects, and only MoQ-side state is reset
before reconnecting. Reconnects use only the exponential backoff; there is no
extra discovery delay. Terminal failures (invalid configuration, invalid client
setup, unsupported ALPN, permanent TLS/certificate errors including msquic
TLS/certificate and handshake/ALPN/protocol status codes, a peer close during
the handshake, and DDS endpoint errors) are returned immediately without
reconnecting, with the relay endpoint and underlying error in the message. The
MoQ handshake polls the transport in
10 ms slices with async suspension points, so cancellation interrupts it
promptly instead of waiting for the 10 s handshake timeout. Closing uses the
non-blocking QUIC close path with a 100 ms per-stage bound (at most about 200 ms)
under cancellation protection. Cancellation drains queued payloads for up to
500 ms and then closes the connection, returning `Ok(())`. At shutdown the core
logs and clears any unsent ROS-to-MoQ payloads for publishers without an active
MoQ stream, with the topic name and payload count; the driver dispatches those
`Log` commands and logs MoQ client errors, `Fail`/`FailSession` commands, and
dispatch errors instead of ignoring them. Spawn it in an
`@async.with_task_group` to run it alongside other application tasks.

## Library usage

`transport.RosNode` groups publishers, subscriptions, and timers.
`RosNode::new` creates a node with the default backend settings (domain 0,
loopback IP 127.0.0.1, and an automatically selected participant id). For
explicit DDS settings, import `transport/runtime` as `@transport_runtime` and
call `@transport_runtime.create_ddsi_node`; when `participant_id` is omitted, an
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
interface, import `transport/runtime` as `@transport_runtime` and call
`@transport_runtime.create_ddsi_node("/demo", "talker", domain_id=..., ip=...)`
instead of `RosNode::new`:

```moonbit nocheck
///|
import {
  "OJII3/ros2-mbt/ros",
  "OJII3/ros2-mbt/transport",
  "OJII3/ros2-mbt/transport/runtime" @transport_runtime,
}
```

`Executor::spin` starts each node's runtime driver and then runs subscription
and timer callbacks sequentially, along with the handlers registered through
`Executor::add_handler` and `Executor::add_service_handler`. A service server
can therefore be served by the executor, but service clients and action
clients and servers are not driven by it and must be awaited from a task of
their own. A node can belong to only one executor at a time. Applications that
do not use an executor can start the driver directly with
`@transport_runtime.spawn_node_driver(node, group)`. Callback errors are recorded
by default and can be retrieved with `Executor::take_callback_errors()`;
`Executor::set_callback_error_policy(Stop)` restores stop-on-error behavior.
Shutdown cancels a running callback unless it opts out with
`@async.protect_from_cancel`.

Publishers, subscriptions, and timers expose `is_active()` and idempotent
`cancel()`. Timer deadlines are anchored to the previous deadline and missed
ticks are skipped, so drift does not accumulate.

### QoS and matching

The DDS backend supports only XCDR1 data representation, and service and
client endpoints accept only `@rmw.Qos::services_default()` or the parameters
profile (reliable, volatile, keep-last depth 1000), with any lifespan; other
service QoS profiles fail to create. KEEP_ALL publisher
histories and subscriptions are bounded and report `CapacityExceeded` on
overflow. QoS compatibility follows the ROS 2 offered/requested rules defined
once in `qos` and proved with `moon prove`; deadline and liveliness lease
durations use the three-state match model in `qos/duration`. Endpoints also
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
| Web bridge | Native MoQ client (`OJII3/moq-mbt` 0.15.0): ROS-to-MoQ raw CDR, MoQ-to-ROS raw CDR |

This is a DDS/RTPS compatibility layer, not a complete ROS 2 implementation.

## Known limitations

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
- The MoQ bridge forwards raw CDR payloads in both directions; it does not
  encode or decode ROS messages dynamically. `--topic` requires an existing ROS
  publisher within `discovery_ms` of startup, and `--track` requires an existing
  ROS publication or subscription on `"/" + track` within the same bounded wait.
  The bridge does not implement MoQ FETCH. It
  reconnects a dropped MoQ session with exponential backoff while preserving
  ROS endpoints and queues; setup is not rerun and reconnect has no extra
  discovery delay. Terminal configuration, setup, TLS/certificate, unsupported
  ALPN, and DDS errors stop the bridge instead of reconnecting. Shutdown drain
  only waits for ROS-to-MoQ publishers with an active MoQ publication stream;
  the core logs and clears queued payloads for unconnected publishers with the
  topic name and count, and dispatch errors during the drain are logged. Each
  ROS-to-MoQ topic and MoQ-to-ROS track keeps at most 64 queued payloads and
  4 MiB, dropping the
  oldest on normal enqueue and trimming the newest from the back when restoring
  requeued payloads; an incoming payload larger than the byte limit is dropped
  by itself. Across both directions, queued payloads are also bounded to 4096
  payloads and 64 MiB total; payloads that would exceed the global budget are
  dropped. Up to 16 ROS-to-MoQ objects may be in flight at once (one per
  publisher). A failed MoQ Object open, send, or finish is retried per
  topic without ending the session, and an in-flight Object or pending open
  that makes no progress for 10 s is aborted and its payload requeued. QoS
  mirroring is partial: the bridge mirrors reliability, durability, history,
  and depth, but not deadline, lifespan, liveliness, or data representation.

## License

MIT. See [LICENSE](LICENSE).
