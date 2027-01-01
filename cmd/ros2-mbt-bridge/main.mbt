///|
const DEFAULT_BRIDGE_PATH : String = "/interop"

///|
const DEFAULT_BRIDGE_NAMESPACE : String = "ros2"

///|
const DEFAULT_BRIDGE_FORMAT : String = "json"

///|
const DEFAULT_BRIDGE_DISCOVERY_MS : String = "1000"

///|
fn positive_option(
  matches : @argparse.Matches,
  name : String,
  default_value : String,
) -> Result[Int32, @errors.RosError] {
  let value = match matches.values.get(name) {
    Some([value]) => value
    Some(_) =>
      return Err(
        @errors.RosError::invalid_argument(
          "option --" + name + " must have one value",
        ),
      )
    None => default_value
  }
  let parsed = @string.parse_int(value) catch {
    err =>
      return Err(
        @errors.RosError::from_error(InvalidArgument, err).with_context(
          "option --" + name + " must be a positive integer",
        ),
      )
  }
  if parsed <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "option --" + name + " must be a positive integer",
      ),
    )
  }
  Ok(parsed)
}

///|
fn bridge_option_value(
  matches : @argparse.Matches,
  name : String,
  default_value : String,
) -> Result[String, @errors.RosError] {
  match matches.values.get(name) {
    Some([value]) => Ok(value)
    Some(_) =>
      Err(
        @errors.RosError::invalid_argument(
          "option --" + name + " must have one value",
        ),
      )
    None => Ok(default_value)
  }
}

///|
fn flag_enabled(matches : @argparse.Matches, name : String) -> Bool {
  matches.flags.get(name).unwrap_or(false)
}

///|
fn bridge_command() -> @argparse.Command {
  Command(
    "ros2-mbt-bridge",
    about="Bridge ROS 2 topics and MoQ tracks for web clients",
    options=[
      OptionArg(
        "relay",
        about="MoQ relay endpoint as HOST:PORT or [IPv6]:PORT.",
      ),
      OptionArg("path", about="MoQ relay path.", default_values=[
        DEFAULT_BRIDGE_PATH,
      ]),
      OptionArg("namespace", about="MoQ namespace field for bridged tracks.", default_values=[
        DEFAULT_BRIDGE_NAMESPACE,
      ]),
      OptionArg(
        "topic",
        about="ROS topic to publish to MoQ; repeat --topic for multiple topics.",
      ),
      OptionArg(
        "track",
        about="MoQ track to forward to ROS; repeat --track for multiple tracks.",
      ),
      OptionArg("format", about="ROS-to-MoQ payload format: json or cdr.", default_values=[
        DEFAULT_BRIDGE_FORMAT,
      ]),
      OptionArg(
        "discovery-ms",
        about="Discovery duration in milliseconds before bridging.",
        default_values=[DEFAULT_BRIDGE_DISCOVERY_MS],
      ),
      OptionArg(
        "tls-fingerprint",
        about="SHA-256 leaf fingerprint pin in hex; repeatable.",
      ),
      OptionArg("tls-root", about="PEM root certificate file; repeatable."),
    ],
    flags=[
      FlagArg(
        "tls-insecure",
        about="Disable TLS verification (loopback development only).",
      ),
      FlagArg(
        "tls-system-roots",
        about="Also use system trust roots with --tls-root.",
      ),
    ],
  )
}

///|
async fn run_bridge_command(
  matches : @argparse.Matches,
) -> Result[Unit, @errors.RosError] {
  let relay_text = match matches.values.get("relay") {
    Some([value]) => value
    Some(_) =>
      return Err(
        @errors.RosError::invalid_argument("option --relay must have one value"),
      )
    None =>
      return Err(
        @errors.RosError::invalid_argument("missing required option --relay"),
      )
  }
  let (relay_host, relay_port) = match
    @bridge.parse_relay_endpoint(relay_text) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let path = match bridge_option_value(matches, "path", DEFAULT_BRIDGE_PATH) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let namespace_value = match
    bridge_option_value(matches, "namespace", DEFAULT_BRIDGE_NAMESPACE) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match @bridge.validate_namespace(namespace_value) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let format_text = match
    bridge_option_value(matches, "format", DEFAULT_BRIDGE_FORMAT) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let format = match @bridge.parse_bridge_format(format_text) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let discovery_ms = match
    positive_option(matches, "discovery-ms", DEFAULT_BRIDGE_DISCOVERY_MS) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let raw_topics = matches.values.get("topic").unwrap_or([])
  let moq_tracks = matches.values.get("track").unwrap_or([])
  let ros_topics = match
    @bridge.validate_bridge_mappings(namespace_value, raw_topics, moq_tracks) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if ros_topics.is_empty() && moq_tracks.is_empty() {
    return Err(
      @errors.RosError::invalid_argument(
        "bridge requires at least one --topic or --track",
      ),
    )
  }
  let trust = match
    @bridge.build_trust(
      flag_enabled(matches, "tls-insecure"),
      matches.values.get("tls-fingerprint").unwrap_or([]),
      matches.values.get("tls-root").unwrap_or([]),
      flag_enabled(matches, "tls-system-roots"),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  @bridge.run_bridge({
    relay_host,
    relay_port,
    path,
    namespace_field: namespace_value,
    ros_topics,
    moq_tracks,
    format,
    discovery_ms,
    trust,
  })
}

///|
async fn main {
  let matches = bridge_command().parse()
  let result = run_bridge_command(matches)
  match result {
    Err(message) => eprintln(error_report(message))
    Ok(_) => ()
  }
  @env.exit(exit_code_for_result(result))
}

///|
fn error_report(error : @errors.RosError) -> String {
  "error: " + error.to_string()
}

///|
fn exit_code_for_error(error : @errors.RosError) -> Int32 {
  match error.kind() {
    InvalidArgument => 2
    NotFound => 3
    _ => 1
  }
}

///|
fn exit_code_for_result(result : Result[Unit, @errors.RosError]) -> Int32 {
  match result {
    Ok(_) => 0
    Err(error) => exit_code_for_error(error)
  }
}
