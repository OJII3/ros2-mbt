///|
/// A typed ROS 2 topic pairing a topic descriptor with a message codec.
pub struct RosTopicType[T] {
  priv topic : RosTopic
  priv message_type : @message_type.RosMessageType[T]
}

///|
/// Create a typed topic descriptor and check that the message identity
/// matches the topic's ROS type.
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
/// Validate a ROS topic name and pair it with a message codec descriptor.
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
/// Return the underlying topic descriptor.
pub fn[T] RosTopicType::topic(self : RosTopicType[T]) -> RosTopic {
  self.topic
}

///|
/// Return the message codec descriptor.
pub fn[T] RosTopicType::message_type(
  self : RosTopicType[T],
) -> @message_type.RosMessageType[T] {
  self.message_type
}

///|
/// Encode a message for this topic.
pub fn[T] RosTopicType::encode(
  self : RosTopicType[T],
  message : T,
) -> Result[Bytes, @errors.RosError] {
  self.message_type.encode(message)
}

///|
/// Decode a message received on this topic.
pub fn[T] RosTopicType::decode(
  self : RosTopicType[T],
  payload : Bytes,
) -> Result[T, @errors.RosError] {
  self.message_type.decode(payload)
}
