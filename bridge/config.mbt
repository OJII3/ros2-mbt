///|
/// Relay connection and ROS/MoQ mapping settings for `run_bridge`.
/// `reconnect` controls whether a failed MoQ session is retried with
/// exponential backoff while the DDS participant stays alive.
pub(all) struct BridgeConfig {
  relay_host : String
  relay_port : Int32
  path : String
  namespace_field : String
  ros_topics : Array[String]
  moq_tracks : Array[String]
  all_topics : Bool
  all_tracks : Bool
  discovery_ms : Int32
  trust : @native_transport.Trust
  reconnect : Bool
}

///|
/// Create a bridge configuration with defaults: relay path `/interop`,
/// namespace `ros2`, automatic discovery enabled in both directions, a 1000 ms
/// discovery delay, system TLS roots, and reconnect enabled.
pub fn BridgeConfig::new(
  relay_host : String,
  relay_port : Int32,
) -> BridgeConfig {
  {
    relay_host,
    relay_port,
    path: "/interop",
    namespace_field: "ros2",
    ros_topics: [],
    moq_tracks: [],
    all_topics: true,
    all_tracks: true,
    discovery_ms: 1000,
    trust: System,
    reconnect: true,
  }
}

///|
/// Create a bridge configuration from a `HOST:PORT` or `[IPv6]:PORT` relay
/// endpoint, using the same defaults as `BridgeConfig::new`.
pub fn BridgeConfig::from_relay(
  endpoint : String,
) -> Result[BridgeConfig, @errors.RosError] {
  let (host, port) = match parse_relay_endpoint(endpoint) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(BridgeConfig::new(host, port))
}

///|
/// Validate the single MoQ namespace field used for every bridged track.
/// Empty fields and the reserved fields `.` and `.session` are rejected.
pub fn validate_namespace(
  namespace_field : String,
) -> Result[Unit, @errors.RosError] {
  if namespace_field.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument("the MoQ namespace must not be empty"),
    )
  }
  if namespace_field == "." || namespace_field == ".session" {
    return Err(
      @errors.RosError::invalid_argument(
        "reserved MoQ namespace field: " + namespace_field,
      ),
    )
  }
  Ok(())
}

///|
/// Parse `HOST:PORT` or `[IPv6]:PORT` into a host and a 1-65535 port.
pub fn parse_relay_endpoint(
  text : String,
) -> Result[(String, Int32), @errors.RosError] {
  let (host, port_text) = if text.has_prefix("[") {
    let close = match text.find("]") {
      Some(index) => index
      None =>
        return Err(
          @errors.RosError::invalid_argument(
            "relay endpoint must be HOST:PORT or [IPv6]:PORT",
          ),
        )
    }
    let host = text[1:close].to_owned()
    let rest = text[close + 1:].to_owned()
    if !rest.has_prefix(":") {
      return Err(
        @errors.RosError::invalid_argument(
          "relay endpoint must be HOST:PORT or [IPv6]:PORT",
        ),
      )
    }
    (host, rest[1:].to_owned())
  } else {
    match text.split(":").collect() {
      [host, port] => (host.to_owned(), port.to_owned())
      _ =>
        return Err(
          @errors.RosError::invalid_argument(
            "relay endpoint must be HOST:PORT or [IPv6]:PORT",
          ),
        )
    }
  }
  if host.length() == 0 || host.contains("[") || host.contains("]") {
    return Err(
      @errors.RosError::invalid_argument(
        "relay endpoint must be HOST:PORT or [IPv6]:PORT",
      ),
    )
  }
  let port = @string.parse_int(port_text) catch {
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "relay port must be an integer between 1 and 65535",
        ),
      )
  }
  if port <= 0 || port > 65535 {
    return Err(
      @errors.RosError::invalid_argument(
        "relay port must be an integer between 1 and 65535",
      ),
    )
  }
  Ok((host, port))
}

///|
/// Map a ROS topic to a MoQ track in the given namespace. The track name is
/// the normalized ROS topic without its leading slash.
pub fn track_name_for_topic(
  namespace_field : String,
  ros_topic : String,
) -> Result[@protocol.TrackName, @errors.RosError] {
  match validate_namespace(namespace_field) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let ros_name = match @ros.RosName::new(ros_topic) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let normalized = ros_name.normalize().value()
  Ok(
    @protocol.TrackName::from_utf8_field(
      namespace_field,
      normalized[1:].to_owned(),
    ),
  )
}

///|
/// Map a MoQ track name back to the absolute ROS topic `"/" + track`.
pub fn ros_topic_for_track(track : String) -> Result[String, @errors.RosError] {
  if track.has_prefix("/") {
    return Err(
      @errors.RosError::invalid_argument(
        "MoQ track name must not start with '/': " + track,
      ),
    )
  }
  let ros_name = match @ros.RosName::new(track) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(ros_name.normalize().value())
}

///|
/// Validate and normalize ROS topics and MoQ tracks. Rejects duplicate
/// normalized ROS topics, duplicate MoQ tracks, and a track used in both
/// directions. Returns the normalized ROS topics.
pub fn validate_bridge_mappings(
  namespace_field : String,
  ros_topics : Array[String],
  moq_tracks : Array[String],
) -> Result[Array[String], @errors.RosError] {
  match validate_namespace(namespace_field) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let seen_topics : Map[String, Bool] = Map([])
  let ros_to_moq_tracks : Map[String, Bool] = Map([])
  let normalized_topics : Array[String] = []
  for topic in ros_topics {
    let normalized = match normalize_topic(topic) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match track_name_for_topic(namespace_field, normalized) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    if seen_topics.get(normalized) is Some(_) {
      return Err(
        @errors.RosError::invalid_argument("duplicate ROS topic: " + normalized),
      )
    }
    seen_topics.set(normalized, true)
    ros_to_moq_tracks.set(normalized[1:].to_owned(), true)
    normalized_topics.push(normalized)
  }
  let seen_tracks : Map[String, Bool] = Map([])
  for track in moq_tracks {
    match ros_topic_for_track(track) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    if seen_tracks.get(track) is Some(_) {
      return Err(
        @errors.RosError::invalid_argument("duplicate MoQ track: " + track),
      )
    }
    seen_tracks.set(track, true)
    if ros_to_moq_tracks.get(track) is Some(_) {
      return Err(
        @errors.RosError::invalid_argument(
          "MoQ track is used in both directions: " + track,
        ),
      )
    }
  }
  Ok(normalized_topics)
}

///|
/// Resolve TLS options with the same exclusivity rules as moq-mbt:
/// insecure excludes all other options, fingerprints exclude roots, and
/// system roots require at least one root file. With no options the system
/// trust store is used.
pub fn build_trust(
  insecure : Bool,
  fingerprints : Array[String],
  roots : Array[String],
  system_roots : Bool,
) -> Result[@native_transport.Trust, @errors.RosError] {
  if system_roots && roots.is_empty() {
    return Err(
      @errors.RosError::invalid_argument(
        "--tls-system-roots requires at least one --tls-root",
      ),
    )
  }
  if insecure {
    if !roots.is_empty() || !fingerprints.is_empty() || system_roots {
      return Err(
        @errors.RosError::invalid_argument(
          "--tls-insecure cannot be combined with --tls-root, --tls-fingerprint, or --tls-system-roots",
        ),
      )
    }
    return Ok(Insecure)
  }
  if !fingerprints.is_empty() {
    if !roots.is_empty() {
      return Err(
        @errors.RosError::invalid_argument(
          "--tls-fingerprint cannot be combined with --tls-root",
        ),
      )
    }
    let trust = @native_transport.Trust::fingerprints_from_hex(fingerprints) catch {
      err =>
        return Err(
          @errors.RosError::from_error(InvalidArgument, err).with_context(
            "invalid --tls-fingerprint option",
          ),
        )
    }
    return Ok(trust)
  }
  if roots.is_empty() {
    return Ok(System)
  }
  let trust = @native_transport.Trust::roots(roots, system=system_roots)
  trust.validate() catch {
    err =>
      return Err(
        @errors.RosError::from_error(InvalidArgument, err).with_context(
          "invalid TLS root options",
        ),
      )
  }
  Ok(trust)
}
