///|
struct TopicSummary {
  ros_name : String
  type_names : Array[String]
  mut publishers : Int32
  mut subscriptions : Int32
}

///|
fn add_topic_endpoint(
  topics : Array[TopicSummary],
  endpoint : @rtps.SedpEndpointData,
  include_hidden_topics : Bool,
) -> Unit {
  let ros_name = match @ros.dds_topic_to_ros_name(endpoint.topic_name()) {
    Ok(value) => value
    Err(_) => return
  }
  if !include_hidden_topics && ros_name.is_hidden() {
    return
  }
  let ros_name = ros_name.value()
  let type_name = match @ros.dds_type_to_ros_type(endpoint.type_name()) {
    Ok(identity) => identity.to_type_path()
    Err(_) => endpoint.type_name()
  }
  for topic in topics {
    if topic.ros_name == ros_name {
      if !topic.type_names.contains(type_name) {
        topic.type_names.push(type_name)
      }
      match endpoint.kind() {
        Publication => topic.publishers += 1
        Subscription => topic.subscriptions += 1
      }
      return
    }
  }
  let summary = TopicSummary::{
    ros_name,
    type_names: [type_name],
    publishers: 0,
    subscriptions: 0,
  }
  match endpoint.kind() {
    Publication => summary.publishers = 1
    Subscription => summary.subscriptions = 1
  }
  topics.push(summary)
}

///|
fn topic_summaries(
  graph : @transport.RosDiscoveryGraph,
  include_hidden_topics : Bool,
) -> Array[TopicSummary] {
  let topics : Array[TopicSummary] = []
  for publication in graph.publications() {
    add_topic_endpoint(topics, publication, include_hidden_topics)
  }
  for subscription in graph.subscriptions() {
    add_topic_endpoint(topics, subscription, include_hidden_topics)
  }
  topics.sort_by(fn(left, right) {
    left.ros_name.lexical_compare(right.ros_name)
  })
  for topic in topics {
    topic.type_names.sort_by(fn(left, right) { left.lexical_compare(right) })
  }
  topics
}

///|
fn print_topic_list(topics : Array[TopicSummary], show_types : Bool) -> Unit {
  for topic in topics {
    let type_suffix = if show_types {
      " [" + topic.type_names.join(", ") + "]"
    } else {
      ""
    }
    println(topic.ros_name + type_suffix)
  }
}

///|
fn print_topic_verbose_section(
  topics : Array[TopicSummary],
  publishers : Bool,
) -> Unit {
  for topic in topics {
    let count = if publishers { topic.publishers } else { topic.subscriptions }
    if count == 0 {
      continue
    }
    let endpoint_word = if publishers { "publisher" } else { "subscriber" }
    let plural_suffix = if count == 1 { "" } else { "s" }
    println(
      " * \{topic.ros_name} [\{topic.type_names.join(", ")}] \{count} \{endpoint_word}\{plural_suffix}",
    )
  }
}

///|
fn print_topic_list_verbose(topics : Array[TopicSummary]) -> Unit {
  println("Published topics:")
  print_topic_verbose_section(topics, true)
  println("")
  println("Subscribed topics:")
  print_topic_verbose_section(topics, false)
  println("")
}

///|
fn print_topic_summaries(
  topics : Array[TopicSummary],
  show_types : Bool,
  verbose : Bool,
  count_topics : Bool,
) -> Unit {
  if count_topics {
    println(topics.length().to_string())
  } else if topics.length() > 0 {
    if verbose {
      print_topic_list_verbose(topics)
    } else {
      print_topic_list(topics, show_types)
    }
  }
}

///|
async fn run_topic_list(
  spin_time_ms : Int32,
  show_types : Bool,
  verbose : Bool,
  count_topics : Bool,
  include_hidden_topics : Bool,
) -> Result[Unit, @errors.RosError] {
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
    result = match spin_discovery(cli.participant, spin_time_ms, false) {
      Ok(_) => {
        print_topic_summaries(
          topic_summaries(cli.participant.graph(), include_hidden_topics),
          show_types,
          verbose,
          count_topics,
        )
        Ok(())
      }
      Err(message) => Err(message)
    }
  }
  cli.participant.close()
  result
}
