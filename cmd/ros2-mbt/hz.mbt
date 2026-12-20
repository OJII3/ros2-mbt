///|
fn print_hz_stats(stats : HzStats, duration_ms : Int32) -> Unit {
  match summarize_hz_stats(stats, duration_ms) {
    None => println("average rate: 0.0")
    Some(summary) => {
      println("average rate: " + summary.average.to_string())
      println("min: " + summary.min.to_string())
      println("max: " + summary.max.to_string())
    }
  }
  println("samples: " + stats.samples.to_string())
}

///|
async fn collect_hz_stats(
  duration_ms : Int32,
  now_ms : () -> Int64,
  receive_sample : async (Int32) -> Result[Bool, @errors.RosError],
) -> Result[HzStats, @errors.RosError] {
  let deadline = now_ms() + duration_ms.to_int64()
  let stats = HzStats::{ samples: 0, intervals: [], }
  let mut previous_sample_ms : Int64? = None
  while true {
    let remaining_ms = (deadline - now_ms()).to_int()
    if remaining_ms <= 0 {
      return Ok(stats)
    }
    let timeout_ms = remaining_ms.min(CLI_DISCOVERY_POLL_MS)
    match receive_sample(timeout_ms) {
      Ok(false) => ()
      Ok(true) =>
        previous_sample_ms = Some(
          add_sample(stats, previous_sample_ms, now_ms()),
        )
      Err(message) => return Err(message)
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("measurement loop stopped"))
  }
}

///|
async fn[T] receive_with_timeout(
  receive : async () -> Result[T, @errors.RosError],
  timeout_ms : Int32,
) -> Result[Bool, @errors.RosError] {
  match @async.with_timeout_opt(timeout_ms, receive) {
    None => Ok(false)
    Some(Ok(_)) => Ok(true)
    Some(Err(message)) => Err(message)
  }
}

///|
async fn measure_topic_subscription(
  subscription : CliTopicSubscription,
  duration_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  let stats = match
    collect_hz_stats(duration_ms, fn() { @async.now() }, async fn(timeout_ms) {
      receive_with_timeout(async fn() { subscription.receive() }, timeout_ms)
    }) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  print_hz_stats(stats, duration_ms)
  Ok(())
}

///|
async fn run_topic_hz(
  topic_name : String,
  spin_time_ms : Int32,
  duration_ms : Int32,
) -> Result[Unit, @errors.RosError] {
  let ros_name = match normalize_ros_topic_name(topic_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if duration_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the measurement duration must be positive",
      ),
    )
  }
  with_cli_session(false, spin_time_ms, false, async fn(cli) {
    let publication = match find_topic_publication(cli.participant, ros_name) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    with_topic_subscription(cli, publication, ros_name, async fn(subscription) {
      measure_topic_subscription(subscription, duration_ms)
    })
  })
}
