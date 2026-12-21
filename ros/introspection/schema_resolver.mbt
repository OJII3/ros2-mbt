///|
fn schema_collection_from_rosidl(
  collection : @rosidl.MessageFieldCollection,
) -> SchemaCollection {
  match collection {
    Scalar => Scalar
    FixedArray(length) => FixedArray(length)
    Sequence => Sequence
    BoundedSequence(length) => BoundedSequence(length)
  }
}

///|
fn schema_message_from_definition(
  definition : @rosidl.MessageDefinition,
) -> Result[SchemaMessage, @errors.RosError] {
  let identity = match
    @names.RosTypeIdentity::new(
      definition.package_name(),
      definition.interface_namespace(),
      definition.type_name(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let fields : Array[SchemaField] = []
  for field in definition.fields() {
    fields.push({
      name: field.name(),
      type_name: field.type_name(),
      collection: schema_collection_from_rosidl(field.collection()),
      string_upper_bound: field.string_upper_bound(),
    })
  }
  Ok({ identity, fields, })
}

///|
/// Build an introspection schema model from resolved message sources without
/// performing any I/O.
pub fn resolve_message_schema(
  root_identity : @names.RosTypeIdentity,
  sources : Array[@rosidl.MessageSource],
) -> Result[MessageSchema, @errors.RosError] {
  let definitions : Array[SchemaMessage] = []
  let by_identity : Map[String, SchemaMessage] = Map([])
  let mut root : SchemaMessage? = None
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
        source.interface_namespace(),
        source.type_name(),
        source.source(),
        nested_types~,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let message = match schema_message_from_definition(definition) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if message.identity == root_identity {
      root = Some(message)
    }
    let key = message.identity.to_type_path()
    if by_identity.get(key) is None {
      by_identity.set(key, message)
    }
    definitions.push(message)
  }
  let root = match root {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found(
          "the root ROS message definition is missing from the resolved sources",
        ),
      )
  }
  Ok({ root, definitions, by_identity, })
}

///|
/// Compute the RIHS01 type hash for a message from its resolved sources
/// without performing any I/O.
pub fn message_schema_type_hash(
  root_identity : @names.RosTypeIdentity,
  sources : Array[@rosidl.MessageSource],
) -> Result[String, @errors.RosError] {
  if root_identity.interface_namespace() != "msg" {
    return Err(
      @errors.RosError::invalid_argument(
        "message type hash computation requires a package/msg/Type identity",
      ),
    )
  }
  let workspace = @rosidl.MessageWorkspace::new()
  for source in sources {
    match workspace.add_source(source) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  for source in sources {
    let mapping = match
      @rosidl.MessageImport::new(
        source.package_name(),
        "ros/messages/" + source.package_name(),
        source.package_name(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match workspace.add_import(mapping) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  workspace.type_hash(
    root_identity.package_name(),
    root_identity.interface_namespace(),
    root_identity.type_name(),
  )
}

///|
/// Validate a computed RIHS01 type hash against an expected hash, such as the
/// one advertised by a discovered ROS 2 endpoint.
pub fn validate_message_type_hash(
  type_path : String,
  expected_type_hash : String,
  actual_type_hash : String,
) -> Result[Unit, @errors.RosError] {
  if !@names.ros_type_hash_is_valid(expected_type_hash) {
    return Err(
      @errors.RosError::invalid_data(
        "the advertised ROS message type hash for " +
        type_path +
        " is not a valid RIHS01 hash: " +
        expected_type_hash,
      ),
    )
  }
  if expected_type_hash != actual_type_hash {
    return Err(
      @errors.RosError::invalid_data(
        "ROS message type hash mismatch for " +
        type_path +
        ": advertised " +
        expected_type_hash +
        ", local schema has " +
        actual_type_hash,
      ),
    )
  }
  Ok(())
}

///|
/// Validate that a message schema resolved from sources matches an expected
/// RIHS01 type hash.
pub fn validate_message_schema_type_hash(
  root_identity : @names.RosTypeIdentity,
  sources : Array[@rosidl.MessageSource],
  expected_type_hash : String,
) -> Result[Unit, @errors.RosError] {
  let actual = match message_schema_type_hash(root_identity, sources) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  validate_message_type_hash(
    root_identity.to_type_path(),
    expected_type_hash,
    actual,
  )
}
