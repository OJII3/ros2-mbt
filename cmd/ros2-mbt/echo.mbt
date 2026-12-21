///|
fn print_dynamic_sample(
  schema : @schema.MessageSchema,
  payload : Bytes,
) -> Result[Unit, @errors.RosError] {
  let value = match @dynamic.decode(schema, payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let yaml = match @dynamic.to_yaml(value) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  println(yaml.trim_end(chars="\n"))
  println("---")
  Ok(())
}

///|
async fn echo_loop(
  subscription : CliTopicSubscription,
  schema : @schema.MessageSchema,
) -> Result[Unit, @errors.RosError] {
  while true {
    let payload = match subscription.receive() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match print_dynamic_sample(schema, payload) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  } nobreak {
    Ok(())
  }
}

///|
async fn run_topic_echo(
  topic_name : String,
  spin_time_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  let ros_name = match normalize_ros_topic_name(topic_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  with_cli_session(false, spin_time_ms, false, async fn(cli) {
    let publication = match find_topic_publication(cli.participant, ros_name) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let ros_type_identity = match
      @ros.dds_type_to_ros_type(publication.type_name()) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let advertised_type_hash = match publication.type_hash() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let loader = @schema.SchemaLoader::new()
    let schema = match
      loader.load_message_schema_for(
        ros_type_identity,
        expected_type_hash?=advertised_type_hash,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    with_topic_subscription(cli, publication, ros_name, async fn(subscription) {
      echo_loop(subscription, schema)
    })
  })
}
