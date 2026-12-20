///|
async fn main {
  let config = match @config.load() {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let node = match
    @transport.RosNode::new_ddsi(
      "/demo",
      "moon_wstring_talker",
      domain_id=config.domain_id,
      participant_id=44U,
      ip=config.ip,
      multicast_interface?=config.multicast_interface,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let topic_type = match @example_interfaces.WStringMessage::type_support() {
    Ok(message_type) =>
      match @ros.RosTopicType::from_name("/wide_chatter", message_type) {
        Ok(value) => value
        Err(message) => {
          println(message.to_string())
          ignore(node.dispose_and_close())
          return
        }
      }
    Err(message) => {
      println(message.to_string())
      ignore(node.dispose_and_close())
      return
    }
  }
  let publisher = match node.create_publisher_for(topic_type) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      ignore(node.dispose_and_close())
      return
    }
  }
  let executor = @transport.Executor::new()
  match executor.add_node(node) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      ignore(node.dispose_and_close())
      return
    }
  }
  let mut index = 0
  match
    node.create_timer(1000, async fn() {
      let message = @example_interfaces.WStringMessage::new(
        "wide こんにちは 🙂 #" + index.to_string(),
      )
      match publisher.publish(message) {
        Ok(_) => ()
        Err(error) => return Err(error)
      }
      index += 1
      if index >= 5 {
        executor.shutdown()
      }
      Ok(())
    }) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      executor.shutdown()
      ignore(node.dispose_and_close())
      return
    }
  }
  match executor.spin() {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
  match node.dispose_and_close() {
    Ok(_) => ()
    Err(message) => println(message.to_string())
  }
}
