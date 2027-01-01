///|
async fn main {
  let config = match @env_config.load() {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let node = match
    @transport_runtime.create_ddsi_node(
      "/demo",
      "moon_node_talker",
      domain_id=config.domain_id,
      ip=config.ip,
      multicast_interface?=config.multicast_interface,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let topic_type = match @std_msgs.StringMessage::type_support() {
    Ok(message_type) =>
      match @ros.RosTopicType::from_name("/chatter", message_type) {
        Ok(value) => value
        Err(message) => {
          println(message.to_string())
          ignore(node.close())
          return
        }
      }
    Err(message) => {
      println(message.to_string())
      ignore(node.close())
      return
    }
  }
  let publisher = match node.create_publisher_for(topic_type) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      ignore(node.close())
      return
    }
  }
  let executor = @transport.Executor::new()
  match executor.add_node(node) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      ignore(node.close())
      return
    }
  }
  let mut count = 0
  match
    node.create_timer(1000, fn() {
      count += 1
      match
        publisher.publish(@std_msgs.StringMessage::new("hello from RosNode")) {
        Ok(_) => println("published sample " + count.to_string())
        Err(message) => println(message.to_string())
      }
      if count == 5 {
        executor.shutdown()
      }
      Ok(())
    }) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      executor.shutdown()
      ignore(node.close())
      return
    }
  }
  match executor.spin() {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
  match node.close() {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
}
