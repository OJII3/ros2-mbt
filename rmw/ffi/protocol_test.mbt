///|
/// Locate `rmw/ffi/bridge.h` relative to the repository root that `moon test`
/// runs in.
async fn bridge_header_text() -> String {
  for candidate in ["rmw/ffi/bridge.h", "bridge.h", "../bridge.h"] {
    if @fs.exists(candidate) {
      return @fs.read_text(candidate)
    }
  }
  fail(
    "rmw/ffi/bridge.h was not found; run `moon test` from the repository root",
  )
}

///|
/// Parse a decimal enum value, rejecting anything else so a formatting change
/// in the header cannot silently drop a constant.
fn parse_bridge_value(text : StringView) -> Int32? {
  let mut value = 0
  let mut digits = false
  for c in text {
    if c >= '0' && c <= '9' {
      value = value * 10 + (c.to_int() - '0'.to_int())
      digits = true
    } else {
      return None
    }
  }
  if digits {
    Some(value)
  } else {
    None
  }
}

///|
/// Every `MBT_*` enum constant declared in `bridge.h`.
fn bridge_constants(text : String) -> Array[(String, Int32)] {
  let entries : Array[(String, Int32)] = []
  for raw in text.split("\n") {
    let line = raw.trim()
    if line.has_prefix("MBT_") && line.has_suffix(",") {
      if line.split_once("=") is Some((name, value)) {
        if value.trim().strip_suffix(",") is Some(digits) {
          if parse_bridge_value(digits.trim()) is Some(number) {
            entries.push((name.trim().to_owned(), number))
          }
        }
      }
    }
  }
  entries
}

///|
/// `loop.mbt` protocol constants paired with the `bridge.h` constant that must
/// carry the same number. `loop.mbt` decodes what the C shim encodes, so the
/// two sides only work while these numbers agree.
fn protocol_pairs() -> Array[(Int32, String)] {
  [
    (@ffi.OP_CREATE_NODE, "MBT_OP_CREATE_NODE"),
    (@ffi.OP_DESTROY_NODE, "MBT_OP_DESTROY_NODE"),
    (@ffi.OP_CREATE_PUBLISHER, "MBT_OP_CREATE_PUBLISHER"),
    (@ffi.OP_DESTROY_PUBLISHER, "MBT_OP_DESTROY_PUBLISHER"),
    (@ffi.OP_PUBLISH, "MBT_OP_PUBLISH"),
    (@ffi.OP_CREATE_SUBSCRIPTION, "MBT_OP_CREATE_SUBSCRIPTION"),
    (@ffi.OP_DESTROY_SUBSCRIPTION, "MBT_OP_DESTROY_SUBSCRIPTION"),
    (@ffi.OP_TAKE, "MBT_OP_TAKE"),
    (@ffi.OP_CREATE_GUARD, "MBT_OP_CREATE_GUARD"),
    (@ffi.OP_DESTROY_GUARD, "MBT_OP_DESTROY_GUARD"),
    (@ffi.OP_TRIGGER_GUARD, "MBT_OP_TRIGGER_GUARD"),
    (@ffi.OP_WAIT, "MBT_OP_WAIT"),
    (@ffi.OP_PUBLISHER_COUNT, "MBT_OP_PUBLISHER_COUNT"),
    (@ffi.OP_SUBSCRIPTION_COUNT, "MBT_OP_SUBSCRIPTION_COUNT"),
    (@ffi.OP_GRAPH_NODE_NAMES, "MBT_OP_GRAPH_NODE_NAMES"),
    (@ffi.OP_GRAPH_TOPICS, "MBT_OP_GRAPH_TOPICS"),
    (@ffi.OP_GRAPH_SERVICES, "MBT_OP_GRAPH_SERVICES"),
    (@ffi.OP_TOPIC_ENDPOINTS, "MBT_OP_TOPIC_ENDPOINTS"),
    (@ffi.OP_COUNT_ENDPOINTS, "MBT_OP_COUNT_ENDPOINTS"),
    (@ffi.OP_TOPICS_BY_NODE, "MBT_OP_TOPICS_BY_NODE"),
    (@ffi.OP_SERVICES_BY_NODE, "MBT_OP_SERVICES_BY_NODE"),
    (@ffi.OP_SHUTDOWN_CONTEXT, "MBT_OP_SHUTDOWN_CONTEXT"),
    (@ffi.OP_CREATE_SERVICE, "MBT_OP_CREATE_SERVICE"),
    (@ffi.OP_DESTROY_SERVICE, "MBT_OP_DESTROY_SERVICE"),
    (@ffi.OP_CREATE_CLIENT, "MBT_OP_CREATE_CLIENT"),
    (@ffi.OP_DESTROY_CLIENT, "MBT_OP_DESTROY_CLIENT"),
    (@ffi.OP_SEND_REQUEST, "MBT_OP_SEND_REQUEST"),
    (@ffi.OP_TAKE_REQUEST, "MBT_OP_TAKE_REQUEST"),
    (@ffi.OP_SEND_RESPONSE, "MBT_OP_SEND_RESPONSE"),
    (@ffi.OP_TAKE_RESPONSE, "MBT_OP_TAKE_RESPONSE"),
    (@ffi.OP_CLIENT_MATCHED_COUNT, "MBT_OP_CLIENT_MATCHED_COUNT"),
    (@ffi.OP_CREATE_EVENT, "MBT_OP_CREATE_EVENT"),
    (@ffi.OP_DESTROY_EVENT, "MBT_OP_DESTROY_EVENT"),
    (@ffi.OP_TAKE_EVENT, "MBT_OP_TAKE_EVENT"),
    (@ffi.RET_OK, "MBT_RET_OK"),
    (@ffi.RET_ERROR, "MBT_RET_ERROR"),
    (@ffi.RET_TIMEOUT, "MBT_RET_TIMEOUT"),
    (@ffi.RET_UNSUPPORTED, "MBT_RET_UNSUPPORTED"),
    (@ffi.RET_INVALID_ARGUMENT, "MBT_RET_INVALID_ARGUMENT"),
    (@ffi.TAKE_NO_DATA.to_int(), "MBT_TAKE_NO_DATA"),
    (@ffi.TAKE_DATA.to_int(), "MBT_TAKE_DATA"),
    (@ffi.TAKE_INVALID_STATE.to_int(), "MBT_TAKE_INVALID_STATE"),
    (@ffi.TAKE_TIMEOUT.to_int(), "MBT_TAKE_TIMEOUT"),
    (@ffi.TAKE_DISCARDED_TOKEN.to_int(), "MBT_TAKE_DISCARDED_TOKEN"),
    (@ffi.RECORD_NODE, "MBT_RECORD_NODE"),
    (@ffi.RECORD_TOPIC, "MBT_RECORD_TOPIC"),
    (@ffi.RECORD_SERVICE, "MBT_RECORD_SERVICE"),
    (@ffi.RECORD_ENDPOINT, "MBT_RECORD_ENDPOINT"),
    (@ffi.EVENT_KIND_PUBLISHER, "MBT_EVENT_KIND_PUBLISHER"),
    (@ffi.EVENT_KIND_SUBSCRIPTION, "MBT_EVENT_KIND_SUBSCRIPTION"),
    (
      @ffi.EVENT_TYPE_SUBSCRIPTION_MATCHED,
      "MBT_EVENT_TYPE_SUBSCRIPTION_MATCHED",
    ),
    (@ffi.EVENT_TYPE_PUBLICATION_MATCHED, "MBT_EVENT_TYPE_PUBLICATION_MATCHED"),
  ]
}

///|
/// The C shim and the MoonBit loop exchange raw integers, so the numbers in
/// `bridge.h` are the contract. `bridge.h` is the single source of truth: this
/// test fails when a constant is renumbered or added on only one side.
async test "bridge.h protocol numbers match the MoonBit constants" {
  let constants = bridge_constants(bridge_header_text())
  let pairs = protocol_pairs()
  for pair in pairs {
    let (value, name) = pair
    let mut found = false
    for entry in constants {
      if entry.0 == name {
        found = true
        if entry.1 != value {
          fail(
            name +
            " is " +
            entry.1.to_string() +
            " in bridge.h but " +
            value.to_string() +
            " in loop.mbt",
          )
        }
      }
    }
    if !found {
      fail(name + " is missing from bridge.h")
    }
  }
  let prefixes = [
    "MBT_OP_", "MBT_RET_", "MBT_TAKE_", "MBT_RECORD_", "MBT_EVENT_",
  ]
  // Constants the C shim defines without a MoonBit counterpart. The loop only
  // ever completes commands with RET_OK or the failure codes it maps from
  // errors, so it never produces MBT_RET_BAD_ALLOC.
  let unpaired = ["MBT_RET_BAD_ALLOC"]
  for entry in constants {
    let name = entry.0
    let mut protocol = false
    for prefix in prefixes {
      if name.has_prefix(prefix) {
        protocol = true
      }
    }
    if protocol && !unpaired.contains(name) {
      let mut covered = false
      for pair in pairs {
        if pair.1 == name {
          covered = true
        }
      }
      if !covered {
        fail(name + " in bridge.h has no loop.mbt constant")
      }
    }
  }
}
