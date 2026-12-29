///|
#derive(Eq, Debug)
pub struct ActionDefinition {
  priv package_name : String
  priv action_name : String
  priv goal : MessageDefinition
  priv result : MessageDefinition
  priv feedback : MessageDefinition
}

///|
pub extend ActionDefinition with Eq::{not_equal, equal}

///|
pub extend ActionDefinition with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn ActionDefinition::new(
  package_name : String,
  action_name : String,
  goal : MessageDefinition,
  result : MessageDefinition,
  feedback : MessageDefinition,
) -> Result[ActionDefinition, @errors.RosError] {
  if !rosidl_identifier(package_name) || !rosidl_identifier(action_name) {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS action package and type must be identifiers",
      ),
    )
  }
  if !rosidl_action_message_identity(goal, package_name, action_name, "Goal") ||
    !rosidl_action_message_identity(result, package_name, action_name, "Result") ||
    !rosidl_action_message_identity(
      feedback, package_name, action_name, "Feedback",
    ) {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS action message definitions have the wrong identity",
      ),
    )
  }
  Ok({ package_name, action_name, goal, result, feedback, })
}

///|
fn rosidl_action_message_identity(
  definition : MessageDefinition,
  package_name : String,
  action_name : String,
  suffix : String,
) -> Bool {
  definition.package_name() == package_name &&
  definition.interface_namespace() == "action" &&
  definition.type_name() == action_name + "_" + suffix
}

///|
pub fn ActionDefinition::package_name(self : ActionDefinition) -> String {
  self.package_name
}

///|
pub fn ActionDefinition::action_name(self : ActionDefinition) -> String {
  self.action_name
}

///|
pub fn ActionDefinition::goal(self : ActionDefinition) -> MessageDefinition {
  self.goal
}

///|
pub fn ActionDefinition::result(self : ActionDefinition) -> MessageDefinition {
  self.result
}

///|
pub fn ActionDefinition::feedback(self : ActionDefinition) -> MessageDefinition {
  self.feedback
}

///|
/// ROS action service wrappers and transport are separate layers.
/// The goal, result, and feedback type hashes are always emitted as
/// `<Type>_TYPE_HASH` constants, so the result is `Err` with `InvalidState`
/// when one of them cannot be resolved; nested fields need a `MessageWorkspace`
/// for that.
pub fn ActionDefinition::generate_moonbit(
  self : ActionDefinition,
) -> Result[String, @errors.RosError] {
  let goal_type_hash = match self.goal.type_hash() {
    Ok(value) => value
    Err(message) => return Err(rosidl_type_hash_error(self.goal, message))
  }
  let result_type_hash = match self.result.type_hash() {
    Ok(value) => value
    Err(message) => return Err(rosidl_type_hash_error(self.result, message))
  }
  let feedback_type_hash = match self.feedback.type_hash() {
    Ok(value) => value
    Err(message) => return Err(rosidl_type_hash_error(self.feedback, message))
  }
  self.generate_code(goal_type_hash, result_type_hash, feedback_type_hash)
}

///|
fn ActionDefinition::generate_code(
  self : ActionDefinition,
  goal_type_hash : String,
  result_type_hash : String,
  feedback_type_hash : String,
) -> Result[String, @errors.RosError] {
  let goal = match self.goal.generate_code(goal_type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result = match self.result.generate_code(result_type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let feedback = match self.feedback.generate_code(feedback_type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(goal + "\n\n" + result + "\n\n" + feedback)
}

///|
fn ActionDefinition::protocol_messages(
  self : ActionDefinition,
  uuid_moon_type : String,
  time_moon_type : String,
) -> Result[Array[MessageDefinition], @errors.RosError] {
  let uuid_ros_type = "unique_identifier_msgs/UUID"
  let time_ros_type = "builtin_interfaces/Time"
  let goal_name = self.goal.type_name()
  let result_name = self.result.type_name()
  let feedback_name = self.feedback.type_name()
  let uuid_reference = match
    MessageTypeReference::new(uuid_ros_type).with_moon_name(uuid_moon_type) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let time_reference = match
    MessageTypeReference::new(time_ros_type).with_moon_name(time_moon_type) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let goal_reference = MessageTypeReference::new(goal_name)
  let result_reference = MessageTypeReference::new(result_name)
  let feedback_reference = MessageTypeReference::new(feedback_name)
  let send_goal_request = match
    MessageDefinition::new(
      self.package_name,
      "action",
      self.action_name + "_SendGoal_Request",
      [
        MessageField::new(uuid_ros_type, "goal_id"),
        MessageField::new(goal_name, "goal"),
      ],
      nested_types=[uuid_reference, goal_reference],
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let send_goal_response = match
    MessageDefinition::new(
      self.package_name,
      "action",
      self.action_name + "_SendGoal_Response",
      [
        MessageField::new("bool", "accepted"),
        MessageField::new(time_ros_type, "stamp"),
      ],
      nested_types=[time_reference],
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_result_request = match
    MessageDefinition::new(
      self.package_name,
      "action",
      self.action_name + "_GetResult_Request",
      [MessageField::new(uuid_ros_type, "goal_id")],
      nested_types=[uuid_reference],
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_result_response = match
    MessageDefinition::new(
      self.package_name,
      "action",
      self.action_name + "_GetResult_Response",
      [
        MessageField::new("int8", "status"),
        MessageField::new(result_name, "result"),
      ],
      nested_types=[result_reference],
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let feedback_message = match
    MessageDefinition::new(
      self.package_name,
      "action",
      self.action_name + "_FeedbackMessage",
      [
        MessageField::new(uuid_ros_type, "goal_id"),
        MessageField::new(feedback_name, "feedback"),
      ],
      nested_types=[uuid_reference, feedback_reference],
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok([
    send_goal_request, send_goal_response, get_result_request, get_result_response,
    feedback_message,
  ])
}

///|
pub fn parse_action(
  package_name : String,
  action_name : String,
  source : String,
  nested_types~ : Array[MessageTypeReference] = [],
) -> Result[ActionDefinition, @errors.RosError] {
  let (goal_source, result_source, feedback_source) = match
    rosidl_action_sections(source) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let goal = match
    parse_message(
      package_name,
      "action",
      action_name + "_Goal",
      goal_source,
      nested_types~,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result = match
    parse_message(
      package_name,
      "action",
      action_name + "_Result",
      result_source,
      nested_types~,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let feedback = match
    parse_message(
      package_name,
      "action",
      action_name + "_Feedback",
      feedback_source,
      nested_types~,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  ActionDefinition::new(package_name, action_name, goal, result, feedback)
}

///|
fn rosidl_action_sections(
  source : String,
) -> Result[(String, String, String), @errors.RosError] {
  let sections : FixedArray[String] = ["", "", ""]
  let mut section_index = 0
  for raw_line in source.split("\n") {
    if rosidl_trim(raw_line.to_owned()) == "---" {
      if section_index >= 2 {
        return Err(
          @errors.RosError::invalid_data(
            "ROS action definitions must contain two --- separators",
          ),
        )
      }
      section_index += 1
      continue
    }
    sections[section_index] = sections[section_index] +
      raw_line.to_owned() +
      "\n"
  }
  if section_index != 2 {
    return Err(
      @errors.RosError::invalid_data(
        "ROS action definitions must contain two --- separators",
      ),
    )
  }
  Ok((sections[0], sections[1], sections[2]))
}
