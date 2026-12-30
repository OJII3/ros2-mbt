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
) -> Result[Unit, @errors.RosError] {
  let ros_name = match @ros.dds_topic_to_ros_name(endpoint.topic_name()) {
    Ok(value) => value
    Err(_) => return Ok(())
  }
  if !include_hidden_topics && ros_name.is_hidden() {
    return Ok(())
  }
  let ros_name = ros_name.value()
  let type_name = match @ros.dds_type_to_ros_type(endpoint.type_name()) {
    Ok(identity) => identity.to_type_path()
    Err(_) => return Ok(())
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
      return Ok(())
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
  Ok(())
}

///|
fn topic_summaries(
  graph : @dds_core.RosDiscoveryGraph,
  include_hidden_topics : Bool,
) -> Result[Array[TopicSummary], @errors.RosError] {
  let topics : Array[TopicSummary] = []
  for publication in graph.publications() {
    match add_topic_endpoint(topics, publication, include_hidden_topics) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  for subscription in graph.subscriptions() {
    match add_topic_endpoint(topics, subscription, include_hidden_topics) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  topics.sort_by(fn(left, right) {
    left.ros_name.lexical_compare(right.ros_name)
  })
  for topic in topics {
    topic.type_names.sort_by(fn(left, right) { left.lexical_compare(right) })
  }
  Ok(topics)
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
  with_cli_session(spin_time_ms, async fn(cli) {
    @async.pause()
    let topics = match
      topic_summaries(
        cli.participant.ros_discovery_graph(),
        include_hidden_topics,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    print_topic_summaries(topics, show_types, verbose, count_topics)
    Ok(())
  })
}
