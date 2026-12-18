///|
/// Create a publisher using the message identity and codec from one descriptor.
pub async fn[T] RosNode::create_publisher_for(
  self : RosNode,
  topic_name : String,
  message_type : @ros_types.RosMessageType[T],
  qos~ : @rtps.SedpQos = @rtps.SedpQos::reliable(),
) -> Result[RosNodePublisher[T], @errors.RosError] {
  let topic = match
    @ros_types.RosTopic::new(
      topic_name,
      message_type.package_name(),
      message_type.interface_namespace(),
      message_type.type_name(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.create_publisher(
    topic,
    message_type.type_hash(),
    fn(message) { message_type.encode(message) },
    qos~,
  )
}

///|
/// Create a subscription using the message identity and codec from one descriptor.
pub async fn[T] RosNode::create_subscription_for(
  self : RosNode,
  topic_name : String,
  message_type : @ros_types.RosMessageType[T],
  callback : async (T) -> Result[Unit, @errors.RosError],
  qos~ : @rtps.SedpQos = @rtps.SedpQos::reliable(),
) -> Result[RosSubscriptionHandle, @errors.RosError] {
  let topic = match
    @ros_types.RosTopic::new(
      topic_name,
      message_type.package_name(),
      message_type.interface_namespace(),
      message_type.type_name(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  self.create_subscription(
    topic,
    message_type.type_hash(),
    fn(payload) { message_type.decode(payload) },
    callback,
    qos~,
  )
}
