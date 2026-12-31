///|
async fn bridge_header_text() -> String {
  for candidate in ["rmw/c_api_impl/bridge.h", "bridge.h", "../bridge.h"] {
    if @fs.exists(candidate) {
      return @fs.read_text(candidate)
    }
  }
  fail(
    "rmw/c_api_impl/bridge.h was not found; run `moon test` from the repository root",
  )
}

///|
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
fn protocol_pairs() -> Array[(Int32, String)] {
  [
    (@c_api_impl.OP_CREATE_NODE, "MBT_OP_CREATE_NODE"),
    (@c_api_impl.OP_DESTROY_NODE, "MBT_OP_DESTROY_NODE"),
    (@c_api_impl.OP_CREATE_PUBLISHER, "MBT_OP_CREATE_PUBLISHER"),
    (@c_api_impl.OP_DESTROY_PUBLISHER, "MBT_OP_DESTROY_PUBLISHER"),
    (@c_api_impl.OP_PUBLISH, "MBT_OP_PUBLISH"),
    (@c_api_impl.OP_CREATE_SUBSCRIPTION, "MBT_OP_CREATE_SUBSCRIPTION"),
    (@c_api_impl.OP_DESTROY_SUBSCRIPTION, "MBT_OP_DESTROY_SUBSCRIPTION"),
    (@c_api_impl.OP_TAKE, "MBT_OP_TAKE"),
    (@c_api_impl.OP_CREATE_GUARD, "MBT_OP_CREATE_GUARD"),
    (@c_api_impl.OP_DESTROY_GUARD, "MBT_OP_DESTROY_GUARD"),
    (@c_api_impl.OP_TRIGGER_GUARD, "MBT_OP_TRIGGER_GUARD"),
    (@c_api_impl.OP_WAIT, "MBT_OP_WAIT"),
    (@c_api_impl.OP_PUBLISHER_COUNT, "MBT_OP_PUBLISHER_COUNT"),
    (@c_api_impl.OP_SUBSCRIPTION_COUNT, "MBT_OP_SUBSCRIPTION_COUNT"),
    (@c_api_impl.OP_GRAPH_NODE_NAMES, "MBT_OP_GRAPH_NODE_NAMES"),
    (@c_api_impl.OP_GRAPH_TOPICS, "MBT_OP_GRAPH_TOPICS"),
    (@c_api_impl.OP_GRAPH_SERVICES, "MBT_OP_GRAPH_SERVICES"),
    (@c_api_impl.OP_TOPIC_ENDPOINTS, "MBT_OP_TOPIC_ENDPOINTS"),
    (@c_api_impl.OP_COUNT_ENDPOINTS, "MBT_OP_COUNT_ENDPOINTS"),
    (@c_api_impl.OP_TOPICS_BY_NODE, "MBT_OP_TOPICS_BY_NODE"),
    (@c_api_impl.OP_SERVICES_BY_NODE, "MBT_OP_SERVICES_BY_NODE"),
    (@c_api_impl.OP_SHUTDOWN_CONTEXT, "MBT_OP_SHUTDOWN_CONTEXT"),
    (@c_api_impl.OP_CREATE_SERVICE, "MBT_OP_CREATE_SERVICE"),
    (@c_api_impl.OP_DESTROY_SERVICE, "MBT_OP_DESTROY_SERVICE"),
    (@c_api_impl.OP_CREATE_CLIENT, "MBT_OP_CREATE_CLIENT"),
    (@c_api_impl.OP_DESTROY_CLIENT, "MBT_OP_DESTROY_CLIENT"),
    (@c_api_impl.OP_SEND_REQUEST, "MBT_OP_SEND_REQUEST"),
    (@c_api_impl.OP_TAKE_REQUEST, "MBT_OP_TAKE_REQUEST"),
    (@c_api_impl.OP_SEND_RESPONSE, "MBT_OP_SEND_RESPONSE"),
    (@c_api_impl.OP_TAKE_RESPONSE, "MBT_OP_TAKE_RESPONSE"),
    (@c_api_impl.OP_CLIENT_MATCHED_COUNT, "MBT_OP_CLIENT_MATCHED_COUNT"),
    (@c_api_impl.OP_CREATE_EVENT, "MBT_OP_CREATE_EVENT"),
    (@c_api_impl.OP_DESTROY_EVENT, "MBT_OP_DESTROY_EVENT"),
    (@c_api_impl.OP_TAKE_EVENT, "MBT_OP_TAKE_EVENT"),
    (@c_api_impl.RET_OK, "MBT_RET_OK"),
    (@c_api_impl.RET_ERROR, "MBT_RET_ERROR"),
    (@c_api_impl.RET_TIMEOUT, "MBT_RET_TIMEOUT"),
    (@c_api_impl.RET_UNSUPPORTED, "MBT_RET_UNSUPPORTED"),
    (@c_api_impl.RET_INVALID_ARGUMENT, "MBT_RET_INVALID_ARGUMENT"),
    (@c_api_impl.TAKE_NO_DATA.to_int(), "MBT_TAKE_NO_DATA"),
    (@c_api_impl.TAKE_DATA.to_int(), "MBT_TAKE_DATA"),
    (@c_api_impl.TAKE_INVALID_STATE.to_int(), "MBT_TAKE_INVALID_STATE"),
    (@c_api_impl.TAKE_TIMEOUT.to_int(), "MBT_TAKE_TIMEOUT"),
    (@c_api_impl.TAKE_DISCARDED_TOKEN.to_int(), "MBT_TAKE_DISCARDED_TOKEN"),
    (@c_api_impl.RECORD_NODE, "MBT_RECORD_NODE"),
    (@c_api_impl.RECORD_TOPIC, "MBT_RECORD_TOPIC"),
    (@c_api_impl.RECORD_SERVICE, "MBT_RECORD_SERVICE"),
    (@c_api_impl.RECORD_ENDPOINT, "MBT_RECORD_ENDPOINT"),
    (@c_api_impl.EVENT_KIND_PUBLISHER, "MBT_EVENT_KIND_PUBLISHER"),
    (@c_api_impl.EVENT_KIND_SUBSCRIPTION, "MBT_EVENT_KIND_SUBSCRIPTION"),
    (
      @c_api_impl.EVENT_TYPE_SUBSCRIPTION_MATCHED,
      "MBT_EVENT_TYPE_SUBSCRIPTION_MATCHED",
    ),
    (
      @c_api_impl.EVENT_TYPE_PUBLICATION_MATCHED,
      "MBT_EVENT_TYPE_PUBLICATION_MATCHED",
    ),
  ]
}

///|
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
