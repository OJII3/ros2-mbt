///|
/// A ROS message source file known to the workspace resolver.
#derive(Eq, Debug)
pub struct MessageSource {
  priv package_name : String
  priv interface_namespace : String
  priv type_name : String
  priv source : String
}

///|
/// Create a source descriptor without parsing its contents yet.
pub fn MessageSource::new(
  package_name : String,
  interface_namespace : String,
  type_name : String,
  source : String,
) -> Result[MessageSource, @errors.RosError] {
  match
    @names.RosTypeIdentity::new(package_name, interface_namespace, type_name) {
    Ok(_) => ()
    Err(_) =>
      return Err(
        @errors.RosError::invalid_argument(
          "ROS message source names must be valid ROS interface identities",
        ),
      )
  }
  Ok({ package_name, interface_namespace, type_name, source, })
}

///|
/// Return the ROS package name.
pub fn MessageSource::package_name(self : MessageSource) -> String {
  self.package_name
}

///|
/// Return the interface namespace, such as `msg`, `srv`, or `action`.
pub fn MessageSource::interface_namespace(self : MessageSource) -> String {
  self.interface_namespace
}

///|
/// Return the ROS type name.
pub fn MessageSource::type_name(self : MessageSource) -> String {
  self.type_name
}

///|
/// Return the source definition text.
pub fn MessageSource::source(self : MessageSource) -> String {
  self.source
}

///|
/// A MoonBit package import used by generated message code.
#derive(Eq, Debug)
pub struct MessageImport {
  priv ros_package_name : String
  priv moon_package_path : String
  priv moon_alias : String
}

///|
pub extend MessageSource with Eq::{not_equal, equal}

///|
pub extend MessageSource with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend MessageImport with Eq::{not_equal, equal}

///|
pub extend MessageImport with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create an import mapping from a ROS package name to a MoonBit package.
pub fn MessageImport::new(
  ros_package_name : String,
  moon_package_path : String,
  moon_alias : String,
) -> Result[MessageImport, @errors.RosError] {
  if !rosidl_identifier(ros_package_name) {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS import package names must be identifiers",
      ),
    )
  }
  if !rosidl_package_path(moon_package_path) {
    return Err(
      @errors.RosError::invalid_argument(
        "MoonBit import paths must contain identifiers separated by /",
      ),
    )
  }
  if !rosidl_identifier(moon_alias) {
    return Err(
      @errors.RosError::invalid_argument(
        "MoonBit import aliases must be identifiers",
      ),
    )
  }
  Ok({ ros_package_name, moon_package_path, moon_alias, })
}

///|
/// Return the ROS package name represented by this import.
pub fn MessageImport::ros_package_name(self : MessageImport) -> String {
  self.ros_package_name
}

///|
/// Return the imported MoonBit package path.
pub fn MessageImport::moon_package_path(self : MessageImport) -> String {
  self.moon_package_path
}

///|
/// Return the alias used for the imported MoonBit package.
pub fn MessageImport::moon_alias(self : MessageImport) -> String {
  self.moon_alias
}

///|
/// A collection of `.msg` sources and their external package mappings.
pub struct MessageWorkspace {
  priv sources : Array[MessageSource]
  priv imports : Array[MessageImport]
}

///|
/// Create an empty message workspace.
pub fn MessageWorkspace::new() -> MessageWorkspace {
  { sources: [], imports: [], }
}

///|
/// Rejects duplicate ROS message identities.
pub fn MessageWorkspace::add_source(
  self : MessageWorkspace,
  source : MessageSource,
) -> Result[Unit, @errors.RosError] {
  for existing in self.sources {
    if existing.package_name == source.package_name &&
      existing.interface_namespace == source.interface_namespace &&
      existing.type_name == source.type_name {
      return Err(
        @errors.RosError::invalid_state(
          "the ROS message source is already registered",
        ),
      )
    }
  }
  self.sources.push(source)
  Ok(())
}

///|
/// Add one external package import mapping.
pub fn MessageWorkspace::add_import(
  self : MessageWorkspace,
  mapping : MessageImport,
) -> Result[Unit, @errors.RosError] {
  for existing in self.imports {
    if existing.ros_package_name == mapping.ros_package_name {
      if existing == mapping {
        return Ok(())
      }
      return Err(
        @errors.RosError::invalid_state(
          "the ROS package already has a different import mapping",
        ),
      )
    }
    if existing.moon_alias == mapping.moon_alias ||
      existing.moon_package_path == mapping.moon_package_path {
      return Err(
        @errors.RosError::invalid_state(
          "the MoonBit import alias or path is already in use",
        ),
      )
    }
  }
  self.imports.push(mapping)
  Ok(())
}

///|
/// Return the number of message sources in the workspace.
pub fn MessageWorkspace::source_count(self : MessageWorkspace) -> Int32 {
  self.sources.length()
}

///|
/// Return the number of external imports in the workspace.
pub fn MessageWorkspace::import_count(self : MessageWorkspace) -> Int32 {
  self.imports.length()
}

///|
/// Resolve and parse one source with all nested type references inferred from
/// the workspace and its import mappings.
pub fn MessageWorkspace::resolve(
  self : MessageWorkspace,
  package_name : String,
  interface_namespace : String,
  type_name : String,
) -> Result[MessageDefinition, @errors.RosError] {
  let source_index = rosidl_workspace_source_index(
    self.sources,
    package_name,
    interface_namespace,
    type_name,
  )
  if source_index < 0 {
    return Err(
      @errors.RosError::not_found("the ROS message source was not found"),
    )
  }
  let source = self.sources[source_index]
  let nested_types = match self.nested_types_for(source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  parse_message(
    source.package_name,
    source.interface_namespace,
    source.type_name,
    source.source,
    nested_types~,
  )
}

///|
/// Local message sources are returned in dependency-first order.
pub fn MessageWorkspace::dependency_order(
  self : MessageWorkspace,
  package_name : String,
  interface_namespace : String,
) -> Result[Array[MessageSource], @errors.RosError] {
  let candidates : Array[Int32] = []
  for index in 0..<self.sources.length() {
    let source = self.sources[index]
    if source.package_name == package_name &&
      source.interface_namespace == interface_namespace {
      candidates.push(index)
    }
  }
  if candidates.length() == 0 {
    return Err(
      @errors.RosError::not_found("the ROS message package was not found"),
    )
  }
  let resolved_indices : Array[Int32] = []
  while resolved_indices.length() < candidates.length() {
    let mut progress = false
    for candidate in candidates {
      if rosidl_workspace_contains_index(resolved_indices, candidate) {
        continue
      }
      let dependencies = match
        self.local_dependencies(self.sources[candidate]) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let mut ready = true
      for dependency in dependencies {
        if !rosidl_workspace_contains_index(resolved_indices, dependency) {
          ready = false
          break
        }
      }
      if ready {
        resolved_indices.push(candidate)
        progress = true
      }
    }
    if !progress {
      return Err(
        @errors.RosError::invalid_argument("cyclic ROS message dependency"),
      )
    }
  }
  let ordered : Array[MessageSource] = []
  for index in resolved_indices {
    ordered.push(self.sources[index])
  }
  Ok(ordered)
}

///|
fn MessageWorkspace::nested_types_for(
  self : MessageWorkspace,
  source : MessageSource,
) -> Result[Array[MessageTypeReference], @errors.RosError] {
  let referenced_types = match
    rosidl_workspace_referenced_types(source.source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let nested_types : Array[MessageTypeReference] = []
  for referenced_type in referenced_types {
    let reference = match self.reference_for(source, referenced_type) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    nested_types.push(reference)
  }
  Ok(nested_types)
}

///|
fn MessageWorkspace::reference_for(
  self : MessageWorkspace,
  owner : MessageSource,
  type_name : String,
) -> Result[MessageTypeReference, @errors.RosError] {
  let reference = match @names.RosTypeReference::parse(type_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let referenced_type = reference.type_name()
  let resolved_identity = if reference.is_qualified() {
    match reference.resolve(owner.package_name, owner.interface_namespace) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  } else {
    let resolved_namespace = if owner.interface_namespace == "action" &&
      rosidl_workspace_source_index(
        self.sources,
        owner.package_name,
        "action",
        referenced_type,
      ) >=
      0 {
      "action"
    } else if owner.interface_namespace == "srv" ||
      owner.interface_namespace == "action" {
      "msg"
    } else {
      owner.interface_namespace
    }
    match
      @names.RosTypeIdentity::new(
        owner.package_name,
        resolved_namespace,
        referenced_type,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  }
  let resolved_package = resolved_identity.package_name()
  if resolved_package == owner.package_name {
    let source_index = rosidl_workspace_source_index(
      self.sources,
      resolved_package,
      resolved_identity.interface_namespace(),
      referenced_type,
    )
    if source_index < 0 {
      return Err(
        @errors.RosError::not_found(
          "unresolved ROS message dependency: " + type_name,
        ),
      )
    }
    return Ok(MessageTypeReference::new(type_name, referenced_type))
  }
  let mapping = match self.import_for(resolved_package) {
    Some(value) => value
    None =>
      return Err(
        @errors.RosError::not_found(
          "missing MoonBit import for ROS package: " + resolved_package,
        ),
      )
  }
  Ok(
    MessageTypeReference::new(
      type_name,
      "@" + mapping.moon_alias + "." + referenced_type,
    ),
  )
}

///|
fn MessageWorkspace::local_dependencies(
  self : MessageWorkspace,
  source : MessageSource,
) -> Result[Array[Int32], @errors.RosError] {
  let referenced_types = match
    rosidl_workspace_referenced_types(source.source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let dependencies : Array[Int32] = []
  for referenced_type in referenced_types {
    let reference = match @names.RosTypeReference::parse(referenced_type) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let resolved_identity = if reference.is_qualified() {
      match reference.resolve(source.package_name, source.interface_namespace) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
    } else {
      let resolved_namespace = if source.interface_namespace == "action" &&
        rosidl_workspace_source_index(
          self.sources,
          source.package_name,
          "action",
          reference.type_name(),
        ) >=
        0 {
        "action"
      } else if source.interface_namespace == "srv" ||
        source.interface_namespace == "action" {
        "msg"
      } else {
        source.interface_namespace
      }
      match
        @names.RosTypeIdentity::new(
          source.package_name,
          resolved_namespace,
          reference.type_name(),
        ) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
    }
    let resolved_package = resolved_identity.package_name()
    let dependency = rosidl_workspace_source_index(
      self.sources,
      resolved_package,
      resolved_identity.interface_namespace(),
      resolved_identity.type_name(),
    )
    if resolved_package == source.package_name {
      if dependency < 0 {
        return Err(
          @errors.RosError::not_found(
            "unresolved ROS message dependency: " + referenced_type,
          ),
        )
      }
      if !rosidl_workspace_contains_index(dependencies, dependency) {
        dependencies.push(dependency)
      }
    } else {
      match self.import_for(resolved_package) {
        Some(_) => ()
        None =>
          return Err(
            @errors.RosError::not_found(
              "missing MoonBit import for ROS package: " + resolved_package,
            ),
          )
      }
    }
  }
  Ok(dependencies)
}

///|
fn MessageWorkspace::imports_for_source(
  self : MessageWorkspace,
  source : MessageSource,
) -> Result[Array[MessageImport], @errors.RosError] {
  let referenced_types = match
    rosidl_workspace_referenced_types(source.source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let imports : Array[MessageImport] = []
  for referenced_type in referenced_types {
    let reference = match @names.RosTypeReference::parse(referenced_type) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if !reference.is_qualified() {
      continue
    }
    let identity = match
      reference.resolve(source.package_name, source.interface_namespace) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let package_name = identity.package_name()
    if package_name == source.package_name {
      continue
    }
    let mapping = match self.import_for(package_name) {
      Some(value) => value
      None =>
        return Err(
          @errors.RosError::not_found(
            "missing MoonBit import for ROS package: " + package_name,
          ),
        )
    }
    if !rosidl_workspace_contains_import(imports, package_name) {
      imports.push(mapping)
    }
  }
  Ok(imports)
}

///|
fn MessageWorkspace::import_for(
  self : MessageWorkspace,
  ros_package_name : String,
) -> MessageImport? {
  for mapping in self.imports {
    if mapping.ros_package_name == ros_package_name {
      return Some(mapping)
    }
  }
  None
}

///|
fn rosidl_workspace_source_index(
  sources : Array[MessageSource],
  package_name : String,
  interface_namespace : String,
  type_name : String,
) -> Int32 {
  for index in 0..<sources.length() {
    let source = sources[index]
    if source.package_name == package_name &&
      source.interface_namespace == interface_namespace &&
      source.type_name == type_name {
      return index
    }
  }
  -1
}

///|
fn rosidl_workspace_referenced_types(
  source : String,
) -> Result[Array[String], @errors.RosError] {
  let referenced_types : Array[String] = []
  for raw_line in source.split("\n") {
    let line = rosidl_trim(rosidl_without_comment(raw_line.to_owned()))
    if line.length() == 0 {
      continue
    }
    if line.contains("=") && !line.contains("<=") {
      continue
    }
    let words = rosidl_words(line)
    if words.length() < 2 {
      return Err(
        @errors.RosError::invalid_argument(
          "ROS message fields must have a type and a name",
        ),
      )
    }
    let (base_type, _, _) = match rosidl_parse_field_type(words[0]) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if rosidl_moon_type(base_type) is Ok(_) {
      continue
    }
    if !rosidl_workspace_contains_string(referenced_types, base_type) {
      referenced_types.push(base_type)
    }
  }
  Ok(referenced_types)
}

///|
/// Return the non-primitive message types referenced by a ROS `.msg` source.
pub fn message_referenced_types(
  source : String,
) -> Result[Array[String], @errors.RosError] {
  rosidl_workspace_referenced_types(source)
}

///|
fn rosidl_package_path(value : String) -> Bool {
  let parts = value.split("/").collect()
  if parts.length() == 0 {
    return false
  }
  for part in parts {
    if !rosidl_identifier(part.to_owned()) {
      return false
    }
  }
  true
}

///|
fn rosidl_workspace_contains_string(
  values : Array[String],
  value : String,
) -> Bool {
  for existing in values {
    if existing == value {
      return true
    }
  }
  false
}

///|
fn rosidl_workspace_contains_index(
  values : Array[Int32],
  value : Int32,
) -> Bool {
  for existing in values {
    if existing == value {
      return true
    }
  }
  false
}

///|
fn rosidl_workspace_contains_import(
  imports : Array[MessageImport],
  ros_package_name : String,
) -> Bool {
  for mapping in imports {
    if mapping.ros_package_name == ros_package_name {
      return true
    }
  }
  false
}

///|
fn rosidl_workspace_import_block(imports : Array[MessageImport]) -> String {
  if imports.length() == 0 {
    return ""
  }
  let mut output = "import {\n"
  for mapping in imports {
    output += "  \"" +
      mapping.moon_package_path +
      "\" @" +
      mapping.moon_alias +
      ",\n"
  }
  output += "}\n\n"
  output
}
