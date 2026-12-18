///|
priv struct PendingMessageType {
  package_name : String
  type_name : String
}

///|
/// A message definition and all nested definitions needed to decode it.
pub struct MessageSchema {
  priv root : @rosidl.MessageDefinition
  priv definitions : Array[@rosidl.MessageDefinition]
}

///|
/// Return the root message definition.
pub fn MessageSchema::root(self : MessageSchema) -> @rosidl.MessageDefinition {
  self.root
}

///|
/// Find a loaded message definition by package and type name.
pub fn MessageSchema::find(
  self : MessageSchema,
  package_name : String,
  type_name : String,
) -> @rosidl.MessageDefinition? {
  for definition in self.definitions {
    if definition.package_name() == package_name &&
      definition.type_name() == type_name {
      return Some(definition)
    }
  }
  None
}

///|
fn parse_ros_type_path(
  type_path : String,
) -> Result[(String, String), @errors.RosError] {
  let parts = type_path.split("/").collect()
  if parts.length() != 3 || parts[1] != "msg" {
    return Err(
      @errors.RosError::invalid_argument(
        "expected a ROS message type such as package/msg/Type",
      ),
    )
  }
  Ok((parts[0].to_owned(), parts[2].to_owned()))
}

///|
fn parse_nested_type_path(
  owner_package : String,
  type_name : String,
) -> Result[(String, String), @errors.RosError] {
  let parts = type_name.split("/").collect()
  if parts.length() == 1 {
    return Ok((owner_package, type_name))
  }
  if parts.length() == 2 {
    return Ok((parts[0].to_owned(), parts[1].to_owned()))
  }
  if parts.length() == 3 && parts[1] == "msg" {
    return Ok((parts[0].to_owned(), parts[2].to_owned()))
  }
  Err(
    @errors.RosError::invalid_argument(
      "invalid nested ROS message type: " + type_name,
    ),
  )
}

///|
async fn find_message_source(
  package_name : String,
  type_name : String,
) -> Result[(String, String)?, @errors.RosError] {
  let prefixes = match @env.get_env_var("AMENT_PREFIX_PATH") {
    Some(value) => value.split(":").collect()
    None => []
  }
  for prefix in prefixes {
    let path = prefix.to_owned() +
      "/share/" +
      package_name +
      "/msg/" +
      type_name +
      ".msg"
    if @fs.exists(path) {
      let source = @fs.read_text(path) catch {
        _ =>
          return Err(
            @errors.RosError::io(
              "could not read ROS message definition: " + path,
            ),
          )
      }
      return Ok(Some((path, source)))
    }
  }
  Ok(None)
}

///|
async fn load_message_source(
  package_name : String,
  type_name : String,
) -> Result[@rosidl.MessageSource, @errors.RosError] {
  let source_text = match find_message_source(package_name, type_name) {
    Ok(Some((_, source))) => source
    Ok(None) =>
      match builtin_message_source(package_name, type_name) {
        Some(source) => source
        None =>
          return Err(
            @errors.RosError::not_found(
              "ROS message definition not found for " +
              package_name +
              "/msg/" +
              type_name +
              "; set AMENT_PREFIX_PATH to load its .msg definition",
            ),
          )
      }
    Err(message) => return Err(message)
  }
  @rosidl.MessageSource::new(package_name, "msg", type_name, source_text)
}

///|
/// Load a ROS message type and its nested definitions from AMENT prefixes or
/// the built-in schemas for common ROS messages.
pub async fn load_message_schema(
  type_path : String,
) -> Result[MessageSchema, @errors.RosError] {
  let (root_package, root_type) = match parse_ros_type_path(type_path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let pending = [{ package_name: root_package, type_name: root_type, }]
  let sources : Array[@rosidl.MessageSource] = []
  let mut cursor = 0
  while cursor < pending.length() {
    let current = pending[cursor]
    cursor += 1
    if sources.any(fn(source) {
        source.package_name() == current.package_name &&
        source.type_name() == current.type_name
      }) {
      continue
    }
    let source = match
      load_message_source(current.package_name, current.type_name) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let references = match @rosidl.message_referenced_types(source.source()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for reference in references {
      let (package_name, type_name) = match
        parse_nested_type_path(current.package_name, reference) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      pending.push({ package_name, type_name, })
    }
    sources.push(source)
  }
  let definitions : Array[@rosidl.MessageDefinition] = []
  for source in sources {
    let references = match @rosidl.message_referenced_types(source.source()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let nested_types : Array[@rosidl.MessageTypeReference] = []
    for reference in references {
      nested_types.push(
        @rosidl.MessageTypeReference::new(reference, "NestedMessage"),
      )
    }
    let definition = match
      @rosidl.parse_message(
        source.package_name(),
        "msg",
        source.type_name(),
        source.source(),
        nested_types~,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    definitions.push(definition)
  }
  if definitions.length() == 0 {
    return Err(
      @errors.RosError::invalid_data("the ROS message schema is empty"),
    )
  }
  let root = definitions[0]
  Ok({ root, definitions, })
}
