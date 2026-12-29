///|
#derive(Eq, Debug)
pub(all) enum MessageFieldCollection {
  Scalar
  FixedArray(Int32)
  Sequence
  BoundedSequence(Int32)
}

///|
pub fn MessageFieldCollection::fixed_array_length(
  self : MessageFieldCollection,
) -> Int32? {
  match self {
    FixedArray(length) => Some(length)
    _ => None
  }
}

///|
pub fn MessageFieldCollection::is_sequence(
  self : MessageFieldCollection,
) -> Bool {
  match self {
    Sequence | BoundedSequence(_) => true
    _ => false
  }
}

///|
pub fn MessageFieldCollection::sequence_bound(
  self : MessageFieldCollection,
) -> Int32? {
  match self {
    BoundedSequence(length) => Some(length)
    _ => None
  }
}

///|
#derive(Eq, Debug)
pub struct MessageField {
  priv type_name : String
  priv name : String
  priv collection : MessageFieldCollection
  priv string_upper_bound : Int32?
  priv default_value : String?
}

///|
#derive(Eq, Debug)
pub struct MessageTypeReference {
  priv ros_name : String
  priv moon_name : String
}

///|
#derive(Eq, Debug)
pub struct MessageConstant {
  priv type_name : String
  priv name : String
  priv value : String
}

///|
#derive(Eq, Debug)
pub struct MessageDefinition {
  priv package_name : String
  priv interface_namespace : String
  priv type_name : String
  priv fields : Array[MessageField]
  priv constants : Array[MessageConstant]
  priv nested_types : Array[MessageTypeReference]
}

///|
#derive(Eq, Debug)
pub struct ServiceDefinition {
  priv package_name : String
  priv service_name : String
  priv request : MessageDefinition
  priv response : MessageDefinition
}

///|
pub extend MessageFieldCollection with Eq::{not_equal, equal}

///|
pub extend MessageFieldCollection with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend MessageField with Eq::{not_equal, equal}

///|
pub extend MessageField with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend MessageTypeReference with Eq::{not_equal, equal}

///|
pub extend MessageTypeReference with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend MessageConstant with Eq::{not_equal, equal}

///|
pub extend MessageConstant with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend MessageDefinition with Eq::{not_equal, equal}

///|
pub extend MessageDefinition with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ServiceDefinition with Eq::{not_equal, equal}

///|
pub extend ServiceDefinition with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn MessageField::new(type_name : String, name : String) -> MessageField {
  {
    type_name,
    name,
    collection: Scalar,
    string_upper_bound: None,
    default_value: None,
  }
}

///|
pub fn MessageField::with_collection(
  self : MessageField,
  collection : MessageFieldCollection,
) -> MessageField {
  { ..self, collection, }
}

///|
pub fn MessageField::with_string_upper_bound(
  self : MessageField,
  string_upper_bound : Int32,
) -> MessageField {
  { ..self, string_upper_bound: Some(string_upper_bound), }
}

///|
pub fn MessageField::default_value(self : MessageField) -> String? {
  self.default_value
}

///|
fn MessageField::with_default_value(
  self : MessageField,
  default_value : String,
) -> MessageField {
  { ..self, default_value: Some(default_value), }
}

///|
pub fn MessageField::type_name(self : MessageField) -> String {
  self.type_name
}

///|
pub fn MessageField::name(self : MessageField) -> String {
  self.name
}

///|
pub fn MessageField::collection(self : MessageField) -> MessageFieldCollection {
  self.collection
}

///|
pub fn MessageField::string_upper_bound(self : MessageField) -> Int32? {
  self.string_upper_bound
}

///|
/// Derive the MoonBit type name from the ROS reference's type name, applying
/// the same prelude and keyword collision rules as generated message types.
pub fn MessageTypeReference::new(ros_name : String) -> MessageTypeReference {
  let type_name = match @names.RosTypeReference::parse(ros_name) {
    Ok(reference) => reference.type_name()
    Err(_) => {
      let parts = ros_name.split("/").collect()
      parts[parts.length() - 1].to_owned()
    }
  }
  { ros_name, moon_name: moon_message_type_name(type_name), }
}

///|
/// Override the derived MoonBit type name with a capitalized, non-reserved
/// identifier or a qualified `@alias.Type` reference whose alias and type name
/// are valid MoonBit names.
pub fn MessageTypeReference::with_moon_name(
  self : MessageTypeReference,
  moon_name : String,
) -> Result[MessageTypeReference, @errors.RosError] {
  if !rosidl_moon_type_reference_name(moon_name) {
    return Err(
      @errors.RosError::invalid_argument(
        "MoonBit message type names must be capitalized identifiers or @alias.Type references that are not MoonBit reserved names",
      ),
    )
  }
  Ok({ ..self, moon_name, })
}

///|
pub fn MessageTypeReference::ros_name(self : MessageTypeReference) -> String {
  self.ros_name
}

///|
pub fn MessageTypeReference::moon_name(self : MessageTypeReference) -> String {
  self.moon_name
}

///|
pub fn MessageConstant::new(
  type_name : String,
  name : String,
  value : String,
) -> MessageConstant {
  { type_name, name, value, }
}

///|
pub fn MessageConstant::type_name(self : MessageConstant) -> String {
  self.type_name
}

///|
pub fn MessageConstant::name(self : MessageConstant) -> String {
  self.name
}

///|
pub fn MessageConstant::value(self : MessageConstant) -> String {
  self.value
}

///|
pub fn MessageDefinition::new(
  package_name : String,
  interface_namespace : String,
  type_name : String,
  fields : Array[MessageField],
  nested_types~ : Array[MessageTypeReference] = [],
) -> Result[MessageDefinition, @errors.RosError] {
  if !rosidl_identifier(package_name) ||
    !rosidl_identifier(interface_namespace) ||
    !rosidl_identifier(type_name) {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS message package, namespace, and type must be identifiers",
      ),
    )
  }
  for nested_type in nested_types {
    if !rosidl_type_reference_name(nested_type.ros_name) {
      return Err(
        @errors.RosError::invalid_argument(
          "ROS nested message type names must be identifiers or paths",
        ),
      )
    }
    if !rosidl_moon_type_reference_name(nested_type.moon_name) {
      return Err(
        @errors.RosError::invalid_argument(
          "MoonBit nested message type names must be capitalized identifiers or @alias.Type references that are not MoonBit reserved names",
        ),
      )
    }
  }
  for index, field in fields {
    if fields[:index].any(fn(previous) { previous.name == field.name }) {
      return Err(
        @errors.RosError::invalid_argument(
          "ROS message field names must be unique",
        ),
      )
    }
    if !rosidl_identifier(field.name) {
      return Err(
        @errors.RosError::invalid_argument(
          "ROS message field names must be identifiers",
        ),
      )
    }
    if field.string_upper_bound is Some(bound) &&
      (
        (field.type_name != "string" && field.type_name != "wstring") ||
        bound <= 0
      ) {
      return Err(
        @errors.RosError::invalid_argument(
          "ROS string upper bounds require a positive bound",
        ),
      )
    }
    if rosidl_moon_type_for_field(field.type_name, nested_types) is Err(message) {
      return Err(message)
    }
    match field.collection {
      FixedArray(length) =>
        if length <= 0 {
          return Err(
            @errors.RosError::invalid_argument(
              "ROS fixed array lengths must be positive",
            ),
          )
        }
      Scalar => ()
      Sequence => ()
      BoundedSequence(length) =>
        if length <= 0 {
          return Err(
            @errors.RosError::invalid_argument(
              "ROS bounded sequence lengths must be positive",
            ),
          )
        }
    }
  }
  Ok({
    package_name,
    interface_namespace,
    type_name,
    fields: fields.copy(),
    constants: [],
    nested_types: nested_types.copy(),
  })
}

///|
pub fn MessageDefinition::with_constants(
  self : MessageDefinition,
  constants : Array[MessageConstant],
) -> Result[MessageDefinition, @errors.RosError] {
  for index, constant in constants {
    if constants[:index].any(fn(previous) { previous.name == constant.name }) {
      return Err(
        @errors.RosError::invalid_argument(
          "ROS message constant names must be unique",
        ),
      )
    }
    if !rosidl_constant_identifier(constant.name) {
      return Err(
        @errors.RosError::invalid_argument(
          "ROS message constant names must be uppercase identifiers",
        ),
      )
    }
    if rosidl_constant_literal(constant.type_name, constant.value)
      is Err(message) {
      return Err(message)
    }
  }
  Ok({ ..self, constants: constants.copy(), })
}

///|
pub fn MessageDefinition::nested_types(
  self : MessageDefinition,
) -> Array[MessageTypeReference] {
  self.nested_types.copy()
}

///|
pub fn MessageDefinition::package_name(self : MessageDefinition) -> String {
  self.package_name
}

///|
pub fn MessageDefinition::interface_namespace(
  self : MessageDefinition,
) -> String {
  self.interface_namespace
}

///|
pub fn MessageDefinition::type_name(self : MessageDefinition) -> String {
  self.type_name
}

///|
pub fn MessageDefinition::fields(
  self : MessageDefinition,
) -> Array[MessageField] {
  self.fields.copy()
}

///|
pub fn MessageDefinition::constants(
  self : MessageDefinition,
) -> Array[MessageConstant] {
  self.constants.copy()
}

///|
pub fn ServiceDefinition::new(
  package_name : String,
  service_name : String,
  request : MessageDefinition,
  response : MessageDefinition,
) -> Result[ServiceDefinition, @errors.RosError] {
  if !rosidl_identifier(package_name) || !rosidl_identifier(service_name) {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS service package and type must be identifiers",
      ),
    )
  }
  if request.package_name() != package_name ||
    request.interface_namespace() != "srv" ||
    request.type_name() != service_name + "_Request" {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS service request definition has the wrong identity",
      ),
    )
  }
  if response.package_name() != package_name ||
    response.interface_namespace() != "srv" ||
    response.type_name() != service_name + "_Response" {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS service response definition has the wrong identity",
      ),
    )
  }
  Ok({ package_name, service_name, request, response, })
}

///|
pub fn ServiceDefinition::package_name(self : ServiceDefinition) -> String {
  self.package_name
}

///|
pub fn ServiceDefinition::service_name(self : ServiceDefinition) -> String {
  self.service_name
}

///|
pub fn ServiceDefinition::request(
  self : ServiceDefinition,
) -> MessageDefinition {
  self.request
}

///|
pub fn ServiceDefinition::response(
  self : ServiceDefinition,
) -> MessageDefinition {
  self.response
}

///|
