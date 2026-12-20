///|
async fn find_message_source(
  identity : @names.RosTypeIdentity,
) -> Result[String?, @errors.RosError] {
  let prefixes = match @env.get_env_var("AMENT_PREFIX_PATH") {
    Some(value) => value.split(":").collect()
    None => []
  }
  for prefix in prefixes {
    let path = prefix.to_owned() +
      "/share/" +
      identity.package_name() +
      "/msg/" +
      identity.type_name() +
      ".msg"
    if @fs.exists(path) {
      let source = @fs.read_text(path) catch {
        err =>
          return Err(
            @errors.RosError::wrap(
              @errors.RosError::new(Io, Error::to_string(err)),
              Io,
              "could not read ROS message definition: " + path,
            ),
          )
      }
      return Ok(Some(source))
    }
  }
  Ok(None)
}

///|
async fn load_message_source(
  identity : @names.RosTypeIdentity,
) -> Result[@rosidl.MessageSource, @errors.RosError] {
  let source_text = match find_message_source(identity) {
    Ok(Some(source)) => source
    Ok(None) =>
      match
        builtin_message_source(identity.package_name(), identity.type_name()) {
        Some(source) => source
        None =>
          return Err(
            @errors.RosError::not_found(
              "ROS message definition not found for " +
              identity.to_type_path() +
              "; set AMENT_PREFIX_PATH to load its .msg definition",
            ),
          )
      }
    Err(message) => return Err(message)
  }
  @rosidl.MessageSource::new(
    identity.package_name(),
    identity.interface_namespace(),
    identity.type_name(),
    source_text,
  )
}

///|
async fn collect_message_sources(
  root : @names.RosTypeIdentity,
) -> Result[Array[@rosidl.MessageSource], @errors.RosError] {
  let pending : Array[@names.RosTypeIdentity] = [root]
  let sources : Array[@rosidl.MessageSource] = []
  let mut cursor = 0
  while cursor < pending.length() {
    let current = pending[cursor]
    cursor += 1
    if sources.any(fn(source) {
        source.package_name() == current.package_name() &&
        source.interface_namespace() == current.interface_namespace() &&
        source.type_name() == current.type_name()
      }) {
      continue
    }
    let source = match load_message_source(current) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let references = match @rosidl.message_referenced_types(source.source()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for reference in references {
      let resolved = match
        @names.RosTypeIdentity::resolve_reference(
          current.package_name(),
          current.interface_namespace(),
          reference,
        ) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      pending.push(resolved)
    }
    sources.push(source)
  }
  Ok(sources)
}

///|
/// Load a message schema for a validated ROS message identity.
pub async fn load_message_schema_for(
  identity : @names.RosTypeIdentity,
) -> Result[MessageSchema, @errors.RosError] {
  if identity.interface_namespace() != "msg" {
    return Err(
      @errors.RosError::invalid_argument(
        "message schema loading requires a package/msg/Type identity",
      ),
    )
  }
  let sources = match collect_message_sources(identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  resolve_message_schema(identity, sources)
}

///|
/// Load a ROS message type and its nested definitions from AMENT prefixes or
/// the built-in schemas for common ROS messages.
pub async fn load_message_schema(
  type_path : String,
) -> Result[MessageSchema, @errors.RosError] {
  let identity = match @names.RosTypeIdentity::parse(type_path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  load_message_schema_for(identity)
}
