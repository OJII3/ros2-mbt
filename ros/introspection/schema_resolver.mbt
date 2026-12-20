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
fn resolve_message_schema(
  root_identity : @names.RosTypeIdentity,
  sources : Array[@rosidl.MessageSource],
) -> Result[MessageSchema, @errors.RosError] {
  let definitions : Array[SchemaMessage] = []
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
  Ok({ root, definitions, })
}
