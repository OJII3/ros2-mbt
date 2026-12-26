///|
pub struct RosTopicType[T] {
  priv topic : RosTopic
  priv message_type : @message_type.RosMessageType[T]
}

///|
pub fn[T] RosTopicType::new(
  topic : RosTopic,
  message_type : @message_type.RosMessageType[T],
) -> Result[RosTopicType[T], @errors.RosError] {
  if topic.type_identity() != message_type.identity() {
    return Err(
      @errors.RosError::invalid_argument(
        "the message type does not match the ROS topic descriptor",
      ),
    )
  }
  Ok({ topic, message_type, })
}

///|
pub fn[T] RosTopicType::from_name(
  ros_name : String,
  message_type : @message_type.RosMessageType[T],
) -> Result[RosTopicType[T], @errors.RosError] {
  let ros_name = match @names.RosName::new(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let topic = RosTopic::new(ros_name, message_type.identity())
  RosTopicType::new(topic, message_type)
}

///|
pub fn[T] RosTopicType::topic(self : RosTopicType[T]) -> RosTopic {
  self.topic
}

///|
pub fn[T] RosTopicType::message_type(
  self : RosTopicType[T],
) -> @message_type.RosMessageType[T] {
  self.message_type
}

///|
pub fn[T] RosTopicType::encode(
  self : RosTopicType[T],
  message : T,
) -> Result[Bytes, @errors.RosError] {
  self.message_type.encode(message)
}

///|
pub fn[T] RosTopicType::decode(
  self : RosTopicType[T],
  payload : Bytes,
) -> Result[T, @errors.RosError] {
  self.message_type.decode(payload)
}
