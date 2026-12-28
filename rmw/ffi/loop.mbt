///|
/// Return codes the loop completes commands with. They mirror the `MBT_RET_*`
/// enum in `bridge.h`; `protocol_test.mbt` checks that both sides agree.
pub const RET_OK : Int32 = 0

///|
pub const RET_ERROR : Int32 = 1

///|
pub const RET_TIMEOUT : Int32 = 2

///|
pub const RET_UNSUPPORTED : Int32 = 3

///|
pub const RET_INVALID_ARGUMENT : Int32 = 11

///|
/// Outcome of a take-like command, reported in output slot 0 while the
/// command itself completes with `RET_OK`. The C shim branches on these
/// values, so they must stay in sync with `MBT_TAKE_*` in `bridge.h`.
///
/// 0 = nothing to take, 1 = data returned, 2 = the entity or runtime is in an
/// invalid state, 3 = the request deadline expired, 4 = the request token can
/// never be satisfied.
pub const TAKE_NO_DATA : Int64 = 0

///|
pub const TAKE_DATA : Int64 = 1

///|
pub const TAKE_INVALID_STATE : Int64 = 2

///|
pub const TAKE_TIMEOUT : Int64 = 3

///|
pub const TAKE_DISCARDED_TOKEN : Int64 = 4

///|
/// Command opcodes the C shim sends and the loop dispatches on. They mirror
/// the `MBT_OP_*` enum in `bridge.h`; `protocol_test.mbt` checks that both
/// sides agree.
pub const OP_CREATE_NODE : Int32 = 1

///|
pub const OP_DESTROY_NODE : Int32 = 2

///|
pub const OP_CREATE_PUBLISHER : Int32 = 3

///|
pub const OP_DESTROY_PUBLISHER : Int32 = 4

///|
pub const OP_PUBLISH : Int32 = 5

///|
pub const OP_CREATE_SUBSCRIPTION : Int32 = 6

///|
pub const OP_DESTROY_SUBSCRIPTION : Int32 = 7

///|
pub const OP_TAKE : Int32 = 8

///|
pub const OP_CREATE_GUARD : Int32 = 9

///|
pub const OP_DESTROY_GUARD : Int32 = 10

///|
pub const OP_TRIGGER_GUARD : Int32 = 11

///|
pub const OP_WAIT : Int32 = 12

///|
pub const OP_PUBLISHER_COUNT : Int32 = 13

///|
pub const OP_SUBSCRIPTION_COUNT : Int32 = 14

///|
pub const OP_GRAPH_NODE_NAMES : Int32 = 15

///|
pub const OP_GRAPH_TOPICS : Int32 = 16

///|
pub const OP_GRAPH_SERVICES : Int32 = 17

///|
pub const OP_TOPIC_ENDPOINTS : Int32 = 18

///|
pub const OP_COUNT_ENDPOINTS : Int32 = 19

///|
pub const OP_TOPICS_BY_NODE : Int32 = 20

///|
pub const OP_SERVICES_BY_NODE : Int32 = 21

///|
pub const OP_SHUTDOWN_CONTEXT : Int32 = 22

///|
pub const OP_CREATE_SERVICE : Int32 = 23

///|
pub const OP_DESTROY_SERVICE : Int32 = 24

///|
pub const OP_CREATE_CLIENT : Int32 = 25

///|
pub const OP_DESTROY_CLIENT : Int32 = 26

///|
pub const OP_SEND_REQUEST : Int32 = 27

///|
pub const OP_TAKE_REQUEST : Int32 = 28

///|
pub const OP_SEND_RESPONSE : Int32 = 29

///|
pub const OP_TAKE_RESPONSE : Int32 = 30

///|
pub const OP_CLIENT_MATCHED_COUNT : Int32 = 31

///|
pub const OP_CREATE_EVENT : Int32 = 32

///|
pub const OP_DESTROY_EVENT : Int32 = 33

///|
pub const OP_TAKE_EVENT : Int32 = 34

///|
/// Record kinds the loop emits through the record API. They mirror the
/// `MBT_RECORD_*` enum in `bridge.h`.
pub const RECORD_NODE : Int32 = 1

///|
pub const RECORD_TOPIC : Int32 = 2

///|
pub const RECORD_SERVICE : Int32 = 3

///|
pub const RECORD_ENDPOINT : Int32 = 4

///|
/// Event kinds and `rmw_event_type_t` values the loop reports. They mirror
/// `MBT_EVENT_KIND_*` and `MBT_EVENT_TYPE_*` in `bridge.h`.
pub const EVENT_KIND_PUBLISHER : Int32 = 0

///|
pub const EVENT_KIND_SUBSCRIPTION : Int32 = 1

///|
pub const EVENT_TYPE_SUBSCRIPTION_MATCHED : Int32 = 5

///|
pub const EVENT_TYPE_PUBLICATION_MATCHED : Int32 = 10

///|
priv struct NodeState {
  participant : @runtime.DdsParticipant
  graph_guard : @runtime.GuardCondition
  graph_guard_id : Int64
  context_id : Int64
  mut closed : Bool
}

///|
priv struct PublisherState {
  node_id : Int64
  handle : @runtime.PublisherHandle
  mut closed : Bool
}

///|
priv struct SubscriptionState {
  node_id : Int64
  handle : @runtime.SubscriptionHandle
  mut closed : Bool
}

///|
priv struct GuardState {
  condition : @runtime.GuardCondition
  mut closed : Bool
}

///|
priv struct ServiceState {
  node_id : Int64
  handle : @runtime.ServiceHandle
  mut closed : Bool
}

///|
priv struct ClientState {
  node_id : Int64
  handle : @runtime.ClientHandle
  mut closed : Bool
}

///|
priv struct EventState {
  node_id : Int64
  kind : Int32
  entity_id : Int64
  mut last_count : Int32
  mut total_count : Int32
  mut closed : Bool
}

///|
priv struct RmwState {
  mut next_id : Int64
  nodes : @hashmap.HashMap[Int64, NodeState]
  publishers : @hashmap.HashMap[Int64, PublisherState]
  subscriptions : @hashmap.HashMap[Int64, SubscriptionState]
  guards : @hashmap.HashMap[Int64, GuardState]
  services : @hashmap.HashMap[Int64, ServiceState]
  clients : @hashmap.HashMap[Int64, ClientState]
  events : @hashmap.HashMap[Int64, EventState]
}
