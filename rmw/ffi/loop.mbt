///|
const RET_OK : Int32 = 0

///|
const RET_ERROR : Int32 = 1

///|
const RET_TIMEOUT : Int32 = 2

///|
const RET_UNSUPPORTED : Int32 = 3

///|
const RET_INVALID_ARGUMENT : Int32 = 11

///|
/// Outcome of a take-like command, reported in output slot 0 while the
/// command itself completes with `RET_OK`. The C shim branches on these
/// values, so they must stay in sync with `MBT_TAKE_*` in `bridge.h`.
///
/// 0 = nothing to take, 1 = data returned, 2 = the entity or runtime is in an
/// invalid state, 3 = the request deadline expired, 4 = the request token can
/// never be satisfied.
const TAKE_NO_DATA : Int64 = 0

///|
const TAKE_DATA : Int64 = 1

///|
const TAKE_INVALID_STATE : Int64 = 2

///|
const TAKE_TIMEOUT : Int64 = 3

///|
const TAKE_DISCARDED_TOKEN : Int64 = 4

///|
const OP_CREATE_NODE : Int32 = 1

///|
const OP_DESTROY_NODE : Int32 = 2

///|
const OP_CREATE_PUBLISHER : Int32 = 3

///|
const OP_DESTROY_PUBLISHER : Int32 = 4

///|
const OP_PUBLISH : Int32 = 5

///|
const OP_CREATE_SUBSCRIPTION : Int32 = 6

///|
const OP_DESTROY_SUBSCRIPTION : Int32 = 7

///|
const OP_TAKE : Int32 = 8

///|
const OP_CREATE_GUARD : Int32 = 9

///|
const OP_DESTROY_GUARD : Int32 = 10

///|
const OP_TRIGGER_GUARD : Int32 = 11

///|
const OP_WAIT : Int32 = 12

///|
const OP_PUBLISHER_COUNT : Int32 = 13

///|
const OP_SUBSCRIPTION_COUNT : Int32 = 14

///|
const OP_GRAPH_NODE_NAMES : Int32 = 15

///|
const OP_GRAPH_TOPICS : Int32 = 16

///|
const OP_GRAPH_SERVICES : Int32 = 17

///|
const OP_TOPIC_ENDPOINTS : Int32 = 18

///|
const OP_COUNT_ENDPOINTS : Int32 = 19

///|
const OP_TOPICS_BY_NODE : Int32 = 20

///|
const OP_SERVICES_BY_NODE : Int32 = 21

///|
const OP_SHUTDOWN_CONTEXT : Int32 = 22

///|
const OP_CREATE_SERVICE : Int32 = 23

///|
const OP_DESTROY_SERVICE : Int32 = 24

///|
const OP_CREATE_CLIENT : Int32 = 25

///|
const OP_DESTROY_CLIENT : Int32 = 26

///|
const OP_SEND_REQUEST : Int32 = 27

///|
const OP_TAKE_REQUEST : Int32 = 28

///|
const OP_SEND_RESPONSE : Int32 = 29

///|
const OP_TAKE_RESPONSE : Int32 = 30

///|
const OP_CLIENT_MATCHED_COUNT : Int32 = 31

///|
const OP_CREATE_EVENT : Int32 = 32

///|
const OP_DESTROY_EVENT : Int32 = 33

///|
const OP_TAKE_EVENT : Int32 = 34

///|
const RECORD_NODE : Int32 = 1

///|
const RECORD_TOPIC : Int32 = 2

///|
const RECORD_SERVICE : Int32 = 3

///|
const RECORD_ENDPOINT : Int32 = 4

///|
const EVENT_KIND_PUBLISHER : Int32 = 0

///|
const EVENT_KIND_SUBSCRIPTION : Int32 = 1

///|
const EVENT_TYPE_SUBSCRIPTION_MATCHED : Int32 = 5

///|
const EVENT_TYPE_PUBLICATION_MATCHED : Int32 = 10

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
