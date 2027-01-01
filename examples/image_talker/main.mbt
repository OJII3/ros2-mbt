///|
const IMAGE_WIDTH : Int32 = 640

///|
const IMAGE_HEIGHT : Int32 = 480

///|
const IMAGE_BYTE_LENGTH : Int32 = IMAGE_WIDTH * IMAGE_HEIGHT * 3

///|
const IMAGE_COUNT : Int32 = 10

///|
const IMAGE_PERIOD_MS : Int32 = 50

///|
const IMAGE_SUBSCRIBER_TIMEOUT_MS : Int64 = 30000L

///|
/// Wait after graph discovery before the first publish so the remote reader has
/// finished matching the reliable writer.
const IMAGE_DISCOVERY_SETTLE_MS : Int64 = 150L

///|
/// Keep the participant alive after the last publish so HEARTBEAT/NACKFRAG
/// recovery can deliver any fragments lost to the peer's UDP receive buffer.
const IMAGE_LINGER_TIMEOUT_MS : Int64 = 3000L

///|
fn image_data() -> Array[Byte] {
  Array::makei(IMAGE_BYTE_LENGTH.to_int(), fn(index) { (index % 251).to_byte() })
}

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
      "moon_image_talker",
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
  let topic_type = match @sensor_msgs.Image::type_support() {
    Ok(message_type) =>
      match @ros.RosTopicType::from_name("/image", message_type) {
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
  let width = IMAGE_WIDTH.reinterpret_as_uint()
  let height = IMAGE_HEIGHT.reinterpret_as_uint()
  let step = (IMAGE_WIDTH * 3).reinterpret_as_uint()
  let data = image_data()
  let started_ms = @async.now()
  let mut settle_deadline_ms : Int64? = None
  let mut streaming = false
  let mut next_index : Int32 = 0
  let mut linger_started_ms : Int64 = 0L
  let done_message = "IMAGE_TALKER_DONE count=" +
    IMAGE_COUNT.to_string() +
    " bytes=" +
    (IMAGE_BYTE_LENGTH * IMAGE_COUNT).to_string()
  match
    node.create_timer(IMAGE_PERIOD_MS, fn() {
      let now = @async.now()
      if !streaming {
        match settle_deadline_ms {
          Some(deadline) => if now < deadline { return Ok(()) }
          None => {
            let subscriber_count = match publisher.subscriber_count() {
              Ok(value) => value
              Err(message) => return Err(message)
            }
            if subscriber_count == 0 {
              if now - started_ms >= IMAGE_SUBSCRIBER_TIMEOUT_MS {
                eprintln("IMAGE_TALKER_TIMEOUT waiting for a subscriber")
                executor.shutdown()
              }
              return Ok(())
            }
            settle_deadline_ms = Some(now + IMAGE_DISCOVERY_SETTLE_MS)
            return Ok(())
          }
        }
        streaming = true
      }
      if next_index >= IMAGE_COUNT {
        let pending_samples = match publisher.pending_sample_count() {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        if pending_samples <= 0 {
          eprintln(done_message)
          executor.shutdown()
          return Ok(())
        }
        if now - linger_started_ms >= IMAGE_LINGER_TIMEOUT_MS {
          eprintln(
            "IMAGE_TALKER_LINGER_TIMEOUT pending=" + pending_samples.to_string(),
          )
          eprintln(done_message)
          executor.shutdown()
          return Ok(())
        }
        return Ok(())
      }
      let index = next_index
      let image = @sensor_msgs.Image::new(
        @std_msgs.Header::new(
          @builtin_interfaces.Time::new(index, 0U),
          "image-" + index.to_string(),
        ),
        height,
        width,
        "rgb8",
        0,
        step,
        data,
      )
      match publisher.publish(image) {
        Ok(_) => println("published image-" + index.to_string())
        Err(message) => {
          println(message.to_string())
          executor.shutdown()
          return Ok(())
        }
      }
      next_index += 1
      if next_index == IMAGE_COUNT {
        linger_started_ms = now
      }
      Ok(())
    }) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      executor.shutdown()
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
