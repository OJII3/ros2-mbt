///|
pub using @introspection {
  message_schema_type_hash,
  resolve_message_schema,
  validate_message_schema_type_hash,
  validate_message_type_hash,
  type MessageSchema,
  type SchemaCollection,
  type SchemaField,
  type SchemaMessage,
}

///|
priv struct CachedSchema {
  schema : @introspection.MessageSchema
  type_hash : String
}

///|
/// Native ROS message schema loader with cached source reads and parsed
/// schemas. Create one loader and reuse it to avoid repeating filesystem I/O
/// and `.msg` parsing across schema lookups.
pub struct SchemaLoader {
  priv prefixes : Array[String]
  priv source_cache : Map[String, @rosidl.MessageSource]
  priv schema_cache : Map[String, CachedSchema]
}

///|
fn read_ament_prefixes() -> Array[String] {
  match @env.get_env_var("AMENT_PREFIX_PATH") {
    Some(value) =>
      value.split(":").collect().map(fn(prefix) { prefix.to_owned() })
    None => []
  }
}

///|
fn SchemaLoader::from_prefixes(prefixes : Array[String]) -> SchemaLoader {
  { prefixes: prefixes.copy(), source_cache: Map([]), schema_cache: Map([]), }
}

///|
/// Create a schema loader reading installed message definitions from the
/// current `AMENT_PREFIX_PATH`.
pub fn SchemaLoader::new() -> SchemaLoader {
  SchemaLoader::from_prefixes(read_ament_prefixes())
}

///|
async fn SchemaLoader::find_message_source(
  self : SchemaLoader,
  identity : @names.RosTypeIdentity,
) -> Result[String?, @errors.RosError] {
  for prefix in self.prefixes {
    let path = prefix +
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
async fn SchemaLoader::load_message_source(
  self : SchemaLoader,
  identity : @names.RosTypeIdentity,
) -> Result[@rosidl.MessageSource, @errors.RosError] {
  let key = identity.to_type_path()
  match self.source_cache.get(key) {
    Some(source) => return Ok(source)
    None => ()
  }
  let source_text = match self.find_message_source(identity) {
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
  let source = match
    @rosidl.MessageSource::new(
      identity.package_name(),
      identity.interface_namespace(),
      identity.type_name(),
      source_text,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.source_cache.set(key, source)
  Ok(source)
}

///|
async fn SchemaLoader::collect_message_sources(
  self : SchemaLoader,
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
    let source = match self.load_message_source(current) {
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
///
/// When `expected_type_hash` is provided (for example, the RIHS01 hash
/// advertised by a discovered endpoint), the local schema's computed hash must
/// match it or an `InvalidData` error is returned. When omitted, the schema is
/// resolved by type name alone.
pub async fn SchemaLoader::load_message_schema_for(
  self : SchemaLoader,
  identity : @names.RosTypeIdentity,
  expected_type_hash? : String,
) -> Result[@introspection.MessageSchema, @errors.RosError] {
  if identity.interface_namespace() != "msg" {
    return Err(
      @errors.RosError::invalid_argument(
        "message schema loading requires a package/msg/Type identity",
      ),
    )
  }
  let key = identity.to_type_path()
  let cached : CachedSchema = match self.schema_cache.get(key) {
    Some(value) => value
    None => {
      let sources = match self.collect_message_sources(identity) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let schema = match
        @introspection.resolve_message_schema(identity, sources) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let type_hash = match
        @introspection.message_schema_type_hash(identity, sources) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let entry = CachedSchema::{ schema, type_hash, }
      self.schema_cache.set(key, entry)
      entry
    }
  }
  match expected_type_hash {
    Some(expected) =>
      match
        @introspection.validate_message_type_hash(
          key,
          expected,
          cached.type_hash,
        ) {
        Ok(_) => ()
        Err(message) => return Err(message)
      }
    None => ()
  }
  Ok(cached.schema)
}

///|
/// Load a ROS message type and its nested definitions from `AMENT_PREFIX_PATH`
/// or the built-in schemas for common ROS messages. Each call uses a fresh
/// loader; reuse `SchemaLoader` to cache source reads and parsed schemas.
///
/// When `expected_type_hash` is provided, the schema's computed RIHS01 hash
/// must match it. When omitted, the schema is resolved by type name alone.
pub async fn load_message_schema_for(
  identity : @names.RosTypeIdentity,
  expected_type_hash? : String,
) -> Result[@introspection.MessageSchema, @errors.RosError] {
  let loader = SchemaLoader::new()
  loader.load_message_schema_for(identity, expected_type_hash?)
}

///|
/// Load a ROS message type and its nested definitions by type path.
///
/// When `expected_type_hash` is provided, the schema's computed RIHS01 hash
/// must match it. When omitted, the schema is resolved by type name alone.
pub async fn SchemaLoader::load_message_schema(
  self : SchemaLoader,
  type_path : String,
  expected_type_hash? : String,
) -> Result[@introspection.MessageSchema, @errors.RosError] {
  let identity = match @names.RosTypeIdentity::parse(type_path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.load_message_schema_for(identity, expected_type_hash?)
}

///|
/// Load a ROS message type and its nested definitions by type path. Each call
/// uses a fresh loader; reuse `SchemaLoader` to cache source reads and parsed
/// schemas.
///
/// When `expected_type_hash` is provided, the schema's computed RIHS01 hash
/// must match it. When omitted, the schema is resolved by type name alone.
pub async fn load_message_schema(
  type_path : String,
  expected_type_hash? : String,
) -> Result[@introspection.MessageSchema, @errors.RosError] {
  let loader = SchemaLoader::new()
  loader.load_message_schema(type_path, expected_type_hash?)
}
