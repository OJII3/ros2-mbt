///|
const DEFAULT_SPIN_TIME_MS : String = "1000"

///|
const DEFAULT_MEASUREMENT_TIME_MS : String = "5000"

///|
fn positive_option(
  matches : @argparse.Matches,
  name : String,
  default_value : String,
) -> Result[Int32, @errors.RosError] {
  let value = match matches.values.get(name) {
    Some([value]) => value
    Some(_) =>
      return Err(
        @errors.RosError::invalid_argument(
          "option --" + name + " must have one value",
        ),
      )
    None => default_value
  }
  let parsed = @string.parse_int(value) catch {
    err =>
      return Err(
        @errors.RosError::from_error(InvalidArgument, err).with_context(
          "option --" + name + " must be a positive integer",
        ),
      )
  }
  if parsed <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "option --" + name + " must be a positive integer",
      ),
    )
  }
  Ok(parsed)
}

///|
fn topic_list_command() -> @argparse.Command {
  Command(
    "list",
    about="List discovered ROS topics.",
    options=[
      OptionArg("spin-time-ms", about="Discovery duration in milliseconds.", default_values=[
        DEFAULT_SPIN_TIME_MS,
      ]),
    ],
    flags=[
      FlagArg(
        "show-types",
        short='t',
        about="Additionally show each topic's type.",
      ),
      FlagArg(
        "verbose",
        short='v',
        about="List publisher and subscriber counts by topic.",
      ),
      FlagArg(
        "count-topics",
        short='c',
        about="Only display the number of discovered topics.",
      ),
      FlagArg(
        "include-hidden-topics",
        about="Include hidden topics in the list.",
      ),
    ],
  )
}

///|
fn topic_hz_command() -> @argparse.Command {
  Command(
    "hz",
    about="Measure the arrival rate of one ROS topic.",
    options=[
      OptionArg("spin-time-ms", about="Discovery duration in milliseconds.", default_values=[
        DEFAULT_SPIN_TIME_MS,
      ]),
      OptionArg("duration-ms", about="Measurement duration in milliseconds.", default_values=[
        DEFAULT_MEASUREMENT_TIME_MS,
      ]),
    ],
    positionals=[PositionArg("topic", about="ROS topic name.")],
  )
}

///|
fn topic_echo_command() -> @argparse.Command {
  Command(
    "echo",
    about="Echo messages from a ROS topic, detecting its type from discovery.",
    options=[
      OptionArg("spin-time-ms", about="Discovery duration in milliseconds.", default_values=[
        DEFAULT_SPIN_TIME_MS,
      ]),
    ],
    positionals=[PositionArg("topic", about="ROS topic name.")],
  )
}

///|
fn topic_command() -> @argparse.Command {
  Command(
    "topic",
    about="Inspect ROS topics.",
    subcommands=[topic_list_command(), topic_hz_command(), topic_echo_command()],
    subcommand_required=true,
  )
}

///|
fn node_list_command() -> @argparse.Command {
  Command("list", about="List discovered ROS nodes.", options=[
    OptionArg("spin-time-ms", about="Discovery duration in milliseconds.", default_values=[
      DEFAULT_SPIN_TIME_MS,
    ]),
  ])
}

///|
fn node_command() -> @argparse.Command {
  Command(
    "node",
    about="Inspect ROS nodes.",
    subcommands=[node_list_command()],
    subcommand_required=true,
  )
}

///|
fn bag_play_command() -> @argparse.Command {
  Command(
    "play",
    about="Play a ROS 2 MCAP bag.",
    options=[
      OptionArg(
        "rate",
        about="Playback speed multiplier (for example, 0.5 or 2.0).",
        default_values=["1.0"],
      ),
      OptionArg(
        "topics",
        about="Topic to play; repeat --topics to select multiple topics.",
      ),
      OptionArg(
        "discovery-time-ms",
        about="Wait for ROS topic discovery before playback.",
        default_values=[DEFAULT_SPIN_TIME_MS],
      ),
    ],
    flags=[FlagArg("loop", about="Repeat playback until interrupted.")],
    positionals=[
      PositionArg("bag_path", about="Bag directory or MCAP file path."),
    ],
  )
}

///|
fn bag_command() -> @argparse.Command {
  Command(
    "bag",
    about="Play ROS bag recordings.",
    subcommands=[bag_play_command()],
    subcommand_required=true,
  )
}

///|
fn root_command() -> @argparse.Command {
  Command(
    "ros2-mbt",
    about="Small ROS 2 discovery and diagnostics CLI for ros2-mbt.",
    subcommands=[topic_command(), node_command(), bag_command()],
    subcommand_required=true,
  )
}

///|
fn positional_value(
  matches : @argparse.Matches,
  name : String,
) -> Result[String, @errors.RosError] {
  match matches.values.get(name) {
    Some([value]) => Ok(value)
    Some(_) =>
      Err(
        @errors.RosError::invalid_argument(
          "positional argument " + name + " must have one value",
        ),
      )
    None =>
      Err(
        @errors.RosError::invalid_argument(
          "missing positional argument " + name,
        ),
      )
  }
}

///|
fn flag_enabled(matches : @argparse.Matches, name : String) -> Bool {
  matches.flags.get(name).unwrap_or(false)
}

///|
async fn dispatch_topic(
  matches : @argparse.Matches,
) -> Result[Unit, @errors.RosError] {
  match matches.subcommand {
    None =>
      Err(@errors.RosError::invalid_argument("a topic subcommand is required"))
    Some(("list", list_matches)) => {
      let spin_time_ms = match
        positive_option(list_matches, "spin-time-ms", DEFAULT_SPIN_TIME_MS) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      run_topic_list(
        spin_time_ms,
        flag_enabled(list_matches, "show-types"),
        flag_enabled(list_matches, "verbose"),
        flag_enabled(list_matches, "count-topics"),
        flag_enabled(list_matches, "include-hidden-topics"),
      )
    }
    Some(("hz", hz_matches)) => {
      let topic = match positional_value(hz_matches, "topic") {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let spin_time_ms = match
        positive_option(hz_matches, "spin-time-ms", DEFAULT_SPIN_TIME_MS) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let duration_ms = match
        positive_option(hz_matches, "duration-ms", DEFAULT_MEASUREMENT_TIME_MS) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      run_topic_hz(topic, spin_time_ms, duration_ms)
    }
    Some(("echo", echo_matches)) => {
      let topic = match positional_value(echo_matches, "topic") {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let spin_time_ms = match
        positive_option(echo_matches, "spin-time-ms", DEFAULT_SPIN_TIME_MS) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      run_topic_echo(topic, spin_time_ms)
    }
    Some((name, _)) =>
      Err(
        @errors.RosError::invalid_argument("unknown topic subcommand: " + name),
      )
  }
}

///|
async fn dispatch_node(
  matches : @argparse.Matches,
) -> Result[Unit, @errors.RosError] {
  match matches.subcommand {
    None =>
      Err(@errors.RosError::invalid_argument("a node subcommand is required"))
    Some(("list", list_matches)) => {
      let spin_time_ms = match
        positive_option(list_matches, "spin-time-ms", DEFAULT_SPIN_TIME_MS) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      run_node_list(spin_time_ms)
    }
    Some((name, _)) =>
      Err(
        @errors.RosError::invalid_argument("unknown node subcommand: " + name),
      )
  }
}

///|
async fn dispatch_bag(
  matches : @argparse.Matches,
) -> Result[Unit, @errors.RosError] {
  match matches.subcommand {
    None =>
      Err(@errors.RosError::invalid_argument("a bag subcommand is required"))
    Some(("play", play_matches)) => {
      let bag_path = match positional_value(play_matches, "bag_path") {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let rate_value = match play_matches.values.get("rate") {
        Some([value]) => value
        Some(_) =>
          return Err(
            @errors.RosError::invalid_argument(
              "option --rate must have one value",
            ),
          )
        None => "1.0"
      }
      let rate_milli = match parse_rate_milli(rate_value) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let discovery_time_ms = match
        positive_option(play_matches, "discovery-time-ms", DEFAULT_SPIN_TIME_MS) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let topics = play_matches.values.get("topics").unwrap_or([])
      run_bag_play(
        bag_path,
        topics,
        rate_milli,
        discovery_time_ms,
        flag_enabled(play_matches, "loop"),
      )
    }
    Some((name, _)) =>
      Err(@errors.RosError::invalid_argument("unknown bag subcommand: " + name))
  }
}

///|
async fn main {
  let matches = root_command().parse()
  let result = match matches.subcommand {
    Some(("topic", topic_matches)) => dispatch_topic(topic_matches)
    Some(("node", node_matches)) => dispatch_node(node_matches)
    Some(("bag", bag_matches)) => dispatch_bag(bag_matches)
    Some((name, _)) =>
      Err(@errors.RosError::invalid_argument("unknown subcommand: " + name))
    None => Err(@errors.RosError::invalid_argument("a subcommand is required"))
  }
  match result {
    Err(message) => eprintln(error_report(message))
    Ok(_) => ()
  }
  @env.exit(exit_code_for_result(result))
}

///|
/// Formats a CLI failure for standard error.
fn error_report(error : @errors.RosError) -> String {
  "error: " + error.to_string()
}

///|
/// Maps an error kind to the CLI exit status: `2` for invalid arguments, `3`
/// for missing resources, and `1` for every other failure.
fn exit_code_for_error(error : @errors.RosError) -> Int32 {
  match error.kind() {
    InvalidArgument => 2
    NotFound => 3
    _ => 1
  }
}

///|
fn exit_code_for_result(result : Result[Unit, @errors.RosError]) -> Int32 {
  match result {
    Ok(_) => 0
    Err(error) => exit_code_for_error(error)
  }
}
