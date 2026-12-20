///|
fn print_dynamic_sample(
  schema : @introspection.MessageSchema,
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
fn find_topic_publication(
  participant : @transport.RosParticipant,
  ros_name : String,
) -> Result[@rtps.SedpEndpointData, @errors.RosError] {
  let dds_name = match @ros.ros_topic_to_dds(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut first_publication : @rtps.SedpEndpointData? = None
  for publication in participant.graph().publications() {
    if publication.topic_name() != dds_name {
      continue
    }
    match first_publication {
      None => first_publication = Some(publication)
      Some(first) if first.type_name() != publication.type_name() =>
        return Err(
          @errors.RosError::protocol(
            "topic has publishers with different message types",
          ),
        )
      Some(_) => ()
    }
  }
  match first_publication {
    Some(value) => Ok(value)
    None =>
      Err(
        @errors.RosError::not_found(
          "no publication was discovered for " + ros_name,
        ),
      )
  }
}

///|
fn echo_reader_id() -> Result[@rtps.EntityId, @errors.RosError] {
  @rtps.EntityId::new(b"ech", 0x04)
}

///|
async fn echo_loop(
  receive : async () -> Result[Bytes, @errors.RosError],
  schema : @introspection.MessageSchema,
) -> Result[Unit, @errors.RosError] {
  while true {
    match receive() {
      Ok(payload) =>
        match print_dynamic_sample(schema, payload) {
          Ok(_) => ()
          Err(message) => return Err(message)
        }
      Err(message) => return Err(message)
    }
  } nobreak {
    Ok(())
  }
}

///|
async fn echo_best_effort(
  subscription : @transport.RosSubscription,
  schema : @introspection.MessageSchema,
) -> Result[Unit, @errors.RosError] {
  echo_loop(
    async fn() { subscription.receive().map(fn(pair) { pair.0 }) },
    schema,
  )
}

///|
async fn echo_reliable(
  subscription : @transport.ReliableRosSubscription,
  schema : @introspection.MessageSchema,
) -> Result[Unit, @errors.RosError] {
  echo_loop(
    async fn() { subscription.receive().map(fn(pair) { pair.0 }) },
    schema,
  )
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
  let cli = match new_cli_participant(false) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut result : Result[Unit, @errors.RosError] = Ok(())
  @async.with_task_group() <| group => {
    group.spawn_bg(no_wait=true) <| () => {
      match cli.participant.announce_spdp_forever(CLI_DISCOVERY_INTERVAL_MS) {
        Ok(_) => ()
        Err(message) =>
          println(
            "error: discovery announcement failed: " + message.to_string(),
          )
      }
    }
    let publication = match
      spin_discovery(cli.participant, spin_time_ms, false) {
      Ok(_) =>
        match find_topic_publication(cli.participant, ros_name) {
          Ok(value) => value
          Err(message) => {
            cli.participant.close()
            result = Err(message)
            return
          }
        }
      Err(message) => {
        cli.participant.close()
        result = Err(message)
        return
      }
    }
    let ros_type_identity = match
      @ros.dds_type_to_ros_type(publication.type_name()) {
      Ok(value) => value
      Err(message) => {
        cli.participant.close()
        result = Err(message)
        return
      }
    }
    let schema = match
      @introspection.load_message_schema_for(ros_type_identity) {
      Ok(value) => value
      Err(message) => {
        cli.participant.close()
        result = Err(message)
        return
      }
    }
    let topic = match
      @ros.RosTopic::from_dds(
        ros_name,
        publication.topic_name(),
        publication.type_name(),
      ) {
      Ok(value) => value
      Err(message) => {
        cli.participant.close()
        result = Err(message)
        return
      }
    }
    let publisher_qos = match publication.qos() {
      Ok(value) => value
      Err(message) => {
        cli.participant.close()
        result = Err(message)
        return
      }
    }
    let requested_qos = @rtps.SedpQos::new(
      publisher_qos.reliability(),
      publisher_qos.durability(),
      publisher_qos.history(),
      publisher_qos.depth(),
    )
    let reader_id = match echo_reader_id() {
      Ok(value) => value
      Err(message) => {
        cli.participant.close()
        result = Err(message)
        return
      }
    }
    match
      cli.participant.register_topic_endpoint(
        topic,
        Subscription,
        reader_id,
        requested_qos,
      ) {
      Ok(_) => ()
      Err(message) => {
        cli.participant.close()
        result = Err(message)
        return
      }
    }
    let (discovery, user_socket) = match cli.participant.into_parts() {
      Ok(value) => value
      Err(message) => {
        result = Err(message)
        return
      }
    }
    defer {
      user_socket.close()
      discovery.close()
    }
    let is_reliable = publisher_qos.reliability() == @rtps.RELIABILITY_RELIABLE
    let echo_result = if is_reliable {
      let subscription = match
        @transport.ReliableRosSubscription::new_for_publication({
          topic,
          socket: user_socket,
          guid_prefix: cli.prefix,
          vendor_id: cli.vendor_id,
          reader_id,
          publication,
        }) {
        Ok(value) => value
        Err(message) => {
          result = Err(message)
          return
        }
      }
      echo_reliable(subscription, schema)
    } else {
      let subscription = match
        @transport.RosSubscription::new_for_publication(
          topic,
          user_socket,
          reader_id,
          publication,
          participant_prefix=cli.prefix,
        ) {
        Ok(value) => value
        Err(message) => {
          result = Err(message)
          return
        }
      }
      echo_best_effort(subscription, schema)
    }
    result = echo_result
  }
  result
}
