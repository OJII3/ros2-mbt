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
      "moon_wstring_listener",
      domain_id=config.domain_id,
      participant_id=45U,
      ip=config.ip,
      multicast_interface?=config.multicast_interface,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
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
  let mut received = 0
  match
    node.create_subscription_for(
      topic_type,
      fn(message) {
        println(message.data())
        received += 1
        if received >= 5 {
          executor.shutdown()
        }
        Ok(())
      },
      qos=@rtps.SedpQos::best_effort(),
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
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
