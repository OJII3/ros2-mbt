///|
/// Create a publisher from a typed topic descriptor carrying validated topic
/// metadata and message codecs.
pub async fn[T] RosNode::create_publisher_for(
  self : RosNode,
  topic_type : @ros_types.RosTopicType[T],
  qos~ : @rtps_discovery.SedpQos = @rtps_discovery.SedpQos::reliable(),
) -> Result[RosNodePublisher[T], @errors.RosError] {
  let message_type = topic_type.message_type()
  self.create_publisher(
    topic_type.topic(),
    message_type.type_hash(),
    fn(message) { topic_type.encode(message) },
    qos~,
  )
}

///|
/// Create a subscription from a typed topic descriptor carrying validated
/// topic metadata and message codecs.
pub async fn[T] RosNode::create_subscription_for(
  self : RosNode,
  topic_type : @ros_types.RosTopicType[T],
  callback : async (T) -> Result[Unit, @errors.RosError],
  qos~ : @rtps_discovery.SedpQos = @rtps_discovery.SedpQos::reliable(),
) -> Result[RosSubscriptionHandle, @errors.RosError] {
  let message_type = topic_type.message_type()
  self.create_subscription(
    topic_type.topic(),
    message_type.type_hash(),
    fn(payload) { topic_type.decode(payload) },
    callback,
    qos~,
  )
}
