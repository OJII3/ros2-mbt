///|
/// Calculate a message's absolute playback offset in milliseconds.
/// `rate_milli` stores the playback multiplier in thousandths.
pub fn playback_target_ms(
  log_time_ns : UInt64,
  first_log_time_ns : UInt64,
  rate_milli : UInt32,
) -> Result[Int64, @errors.RosError] {
  if rate_milli == 0U {
    return Err(
      @errors.RosError::invalid_argument("playback rate must be positive"),
    )
  }
  let delta_ns = if log_time_ns > first_log_time_ns {
    log_time_ns - first_log_time_ns
  } else {
    0UL
  }
  let delta_ms = delta_ns / 1_000_000UL
  let target_ms = delta_ms * 1000UL / rate_milli.to_uint64()
  if target_ms > 0x7FFFFFFFFFFFFFFFUL {
    return Err(
      @errors.RosError::capacity_exceeded(
        "playback delay exceeds the supported range",
      ),
    )
  }
  Ok(target_ms.reinterpret_as_int64())
}

///|
/// `sleep_ms` and `publish` return structured errors; sleep failures propagate
/// unchanged and publish failures keep their original category and cause while
/// adding playback context.
pub async fn play(
  recording : BagRecording,
  requested_topics : Array[String],
  rate_milli : UInt32,
  now_ms : () -> Int64,
  sleep_ms : async (Int32) -> Result[Unit, @errors.RosError],
  publish : async (String, Bytes) -> Result[Unit, @errors.RosError],
) -> Result[UInt64, @errors.RosError] {
  play_view(recording, requested_topics, rate_milli, now_ms, sleep_ms, async fn(
    topic,
    payload,
  ) {
    publish(topic, payload.to_owned())
  })
}

///|
/// Play the recording while passing each payload as a view of the per-message
/// read buffer. The view keeps that buffer alive; callers that need an owned
/// payload must copy it. Errors, pacing, and source closing match `play`.
pub async fn play_view(
  recording : BagRecording,
  requested_topics : Array[String],
  rate_milli : UInt32,
  now_ms : () -> Int64,
  sleep_ms : async (Int32) -> Result[Unit, @errors.RosError],
  publish : async (String, BytesView) -> Result[Unit, @errors.RosError],
) -> Result[UInt64, @errors.RosError] {
  if rate_milli == 0U {
    return Err(
      @errors.RosError::invalid_argument("playback rate must be positive"),
    )
  }
  let selection = match recording.select_topics(requested_topics) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  play_with_selection_view(
    recording, selection, rate_milli, now_ms, sleep_ms, publish,
  )
}

///|
pub async fn play_with_selection(
  recording : BagRecording,
  selection : BagTopicSelection,
  rate_milli : UInt32,
  now_ms : () -> Int64,
  sleep_ms : async (Int32) -> Result[Unit, @errors.RosError],
  publish : async (String, Bytes) -> Result[Unit, @errors.RosError],
) -> Result[UInt64, @errors.RosError] {
  play_with_selection_view(recording, selection, rate_milli, now_ms, sleep_ms, async fn(
    topic,
    payload,
  ) {
    publish(topic, payload.to_owned())
  })
}

///|
/// Play the selected topics while passing each payload as a view of the
/// per-message read buffer. Errors, pacing, and source closing match
/// `play_with_selection`.
pub async fn play_with_selection_view(
  recording : BagRecording,
  selection : BagTopicSelection,
  rate_milli : UInt32,
  now_ms : () -> Int64,
  sleep_ms : async (Int32) -> Result[Unit, @errors.RosError],
  publish : async (String, BytesView) -> Result[Unit, @errors.RosError],
) -> Result[UInt64, @errors.RosError] {
  if rate_milli == 0U {
    return Err(
      @errors.RosError::invalid_argument("playback rate must be positive"),
    )
  }
  let source = match recording.open_source_for(selection) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let first_log_time_ns = match source.first_log_time_ns() {
    Some(value) => value
    None => {
      source.close()
      return Ok(0UL)
    }
  }
  play_source_view(
    source, first_log_time_ns, rate_milli, now_ms, sleep_ms, publish,
  )
}

///|
/// The source is closed before returning.
pub async fn play_source(
  source : BagMessageSource,
  first_log_time_ns : UInt64,
  rate_milli : UInt32,
  now_ms : () -> Int64,
  sleep_ms : async (Int32) -> Result[Unit, @errors.RosError],
  publish : async (String, Bytes) -> Result[Unit, @errors.RosError],
) -> Result[UInt64, @errors.RosError] {
  play_source_view(source, first_log_time_ns, rate_milli, now_ms, sleep_ms, async fn(
    topic,
    payload,
  ) {
    publish(topic, payload.to_owned())
  })
}

///|
/// Play one source while passing each payload as a view of the per-message read
/// buffer. The source is closed before returning.
pub async fn play_source_view(
  source : BagMessageSource,
  first_log_time_ns : UInt64,
  rate_milli : UInt32,
  now_ms : () -> Int64,
  sleep_ms : async (Int32) -> Result[Unit, @errors.RosError],
  publish : async (String, BytesView) -> Result[Unit, @errors.RosError],
) -> Result[UInt64, @errors.RosError] {
  defer source.close()
  if rate_milli == 0U {
    return Err(
      @errors.RosError::invalid_argument("playback rate must be positive"),
    )
  }
  let start_ms = now_ms()
  let mut published = 0UL
  while true {
    let message = match source.next() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match message {
      None => return Ok(published)
      Some(message) => {
        let target_ms = match
          playback_target_ms(
            message.log_time_ns(),
            first_log_time_ns,
            rate_milli,
          ) {
          Ok(value) => value
          Err(error) => return Err(error)
        }
        let elapsed_ms = now_ms() - start_ms
        let delay_ms = target_ms - elapsed_ms
        if delay_ms > 0L {
          if delay_ms > 0x7FFFFFFFL {
            return Err(
              @errors.RosError::capacity_exceeded(
                "playback wait exceeds the supported range",
              ),
            )
          }
          match sleep_ms(delay_ms.to_int()) {
            Ok(_) => ()
            Err(error) => return Err(error)
          }
        }
        match publish(message.topic_name(), message.payload_view()) {
          Ok(_) => published += 1UL
          Err(error) =>
            return Err(
              error.with_context(
                "failed to publish bag message for topic " +
                message.topic_name(),
              ),
            )
        }
      }
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("bag playback stopped unexpectedly"))
  }
}

///|
/// `after_pass` runs after every pass, including the final one, before the
/// next pass starts or the result is returned. It can wait for downstream
/// consumers so a repeated playback cannot outrun them.
/// A loop that publishes no messages is rejected to prevent a busy loop.
pub async fn play_repeatedly(
  loop_enabled : Bool,
  play_pass : async () -> Result[UInt64, @errors.RosError],
  after_pass : async (UInt64) -> Unit,
) -> Result[UInt64, @errors.RosError] {
  while true {
    let message_count = match play_pass() {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    after_pass(message_count)
    if !loop_enabled {
      return Ok(message_count)
    }
    if message_count == 0UL {
      return Err(
        @errors.RosError::invalid_state(
          "cannot loop a bag pass with no messages",
        ),
      )
    }
  } nobreak {
    Err(
      @errors.RosError::invalid_state("bag playback loop stopped unexpectedly"),
    )
  }
}
