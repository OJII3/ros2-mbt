///|
/// ROS 2 action endpoints mapped to their DDS service and topic identities.
pub struct RosAction {
  priv ros_name : @names.RosName
  priv action_identity : @names.RosTypeIdentity
  priv send_goal_service : RosService
  priv get_result_service : RosService
  priv cancel_goal_service : RosService
  priv feedback_topic : RosTopic
  priv status_topic : RosTopic
}

///|
/// Create a ROS action descriptor from validated name and interface identity.
pub fn RosAction::new(
  ros_name : @names.RosName,
  action_identity : @names.RosTypeIdentity,
) -> Result[RosAction, @errors.RosError] {
  if action_identity.interface_namespace() != "action" {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS action interface namespace must be action",
      ),
    )
  }
  let action_name = action_identity.type_name()
  let base_name = ros_name.value()
  let send_goal_name = match
    @names.RosName::new(base_name + "/_action/send_goal") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_result_name = match
    @names.RosName::new(base_name + "/_action/get_result") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let cancel_goal_name = match
    @names.RosName::new(base_name + "/_action/cancel_goal") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let feedback_name = match
    @names.RosName::new(base_name + "/_action/feedback") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let status_name = match @names.RosName::new(base_name + "/_action/status") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let send_goal_identity = match
    action_identity.with_type_name(action_name + "_SendGoal") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_result_identity = match
    action_identity.with_type_name(action_name + "_GetResult") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let cancel_goal_identity = match
    @names.RosTypeIdentity::new("action_msgs", "srv", "CancelGoal") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let feedback_identity = match
    action_identity.with_type_name(action_name + "_FeedbackMessage") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let status_identity = match
    @names.RosTypeIdentity::new("action_msgs", "msg", "GoalStatusArray") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let send_goal_service = match
    RosService::new(send_goal_name, send_goal_identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_result_service = match
    RosService::new(get_result_name, get_result_identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let cancel_goal_service = match
    RosService::new(cancel_goal_name, cancel_goal_identity) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let feedback_topic = RosTopic::new(feedback_name, feedback_identity)
  let status_topic = RosTopic::new(status_name, status_identity)
  Ok({
    ros_name,
    action_identity,
    send_goal_service,
    get_result_service,
    cancel_goal_service,
    feedback_topic,
    status_topic,
  })
}

///|
/// Validate a ROS action name and package components and create a descriptor.
pub fn RosAction::from_name(
  ros_name : String,
  package_name : String,
  action_name : String,
) -> Result[RosAction, @errors.RosError] {
  let ros_name = match @names.RosName::new(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let action_identity = match
    @names.RosTypeIdentity::new(package_name, "action", action_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  RosAction::new(ros_name, action_identity)
}

///|
/// Return the ROS action name.
pub fn RosAction::ros_name(self : RosAction) -> String {
  self.ros_name.value()
}

///|
/// Return the validated ROS action name.
pub fn RosAction::name(self : RosAction) -> @names.RosName {
  self.ros_name
}

///|
/// Return the ROS package that defines the action.
pub fn RosAction::package_name(self : RosAction) -> String {
  self.action_identity.package_name()
}

///|
/// Return the ROS action type name.
pub fn RosAction::action_name(self : RosAction) -> String {
  self.action_identity.type_name()
}

///|
/// Return the action's interface identity.
pub fn RosAction::action_identity(self : RosAction) -> @names.RosTypeIdentity {
  self.action_identity
}

///|
/// Return the send-goal service descriptor.
pub fn RosAction::send_goal_service(self : RosAction) -> RosService {
  self.send_goal_service
}

///|
/// Return the get-result service descriptor.
pub fn RosAction::get_result_service(self : RosAction) -> RosService {
  self.get_result_service
}

///|
/// Return the cancel-goal service descriptor.
pub fn RosAction::cancel_goal_service(self : RosAction) -> RosService {
  self.cancel_goal_service
}

///|
/// Return the feedback topic descriptor.
pub fn RosAction::feedback_topic(self : RosAction) -> RosTopic {
  self.feedback_topic
}

///|
/// Return the status topic descriptor.
pub fn RosAction::status_topic(self : RosAction) -> RosTopic {
  self.status_topic
}
