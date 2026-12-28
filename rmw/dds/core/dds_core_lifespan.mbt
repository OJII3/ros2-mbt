///|
const CORE_INT64_MAX : Int64 = 0x7FFFFFFFFFFFFFFFL

///|
fn core_ms_to_ns(now_ms : Int64) -> Int64 {
  let max_ms = CORE_INT64_MAX / 1_000_000L
  if now_ms > max_ms {
    CORE_INT64_MAX
  } else if now_ms < -max_ms {
    -CORE_INT64_MAX
  } else {
    now_ms * 1_000_000L
  }
}

///|
fn core_ns_add(lhs : Int64, rhs : Int64) -> Int64 {
  if rhs > 0L {
    if lhs > CORE_INT64_MAX - rhs {
      CORE_INT64_MAX
    } else {
      lhs + rhs
    }
  } else if rhs < 0L {
    if lhs < -CORE_INT64_MAX - rhs {
      -CORE_INT64_MAX
    } else {
      lhs + rhs
    }
  } else {
    lhs
  }
}

///|
fn core_ns_deadline_ms(deadline_ns : Int64) -> Int64 {
  if deadline_ns <= 0L {
    0L
  } else {
    (deadline_ns - 1L) / 1_000_000L + 1L
  }
}

///|
/// Return the SEDP lifespan duration in nanoseconds, or `None` for the DDS
/// infinite sentinel.
fn core_sedp_lifespan_ns(qos : @rtps_discovery.SedpQos) -> Int64? {
  let seconds = qos.lifespan_seconds()
  let fraction = qos.lifespan_fraction()
  if seconds == 0x7FFFFFFF && fraction == 0xFFFFFFFFU {
    return None
  }
  if seconds < 0 {
    return Some(0L)
  }
  let seconds_ns = seconds.to_int64() * 1_000_000_000L
  let fraction_ns = ((fraction.to_uint64() * 1_000_000_000UL) >> 32).reinterpret_as_int64()
  Some(seconds_ns + fraction_ns)
}

///|
fn core_source_expires_at_ns(
  source_timestamp_ns : Int64,
  lifespan_ns : Int64?,
) -> Int64? {
  match lifespan_ns {
    Some(value) => Some(core_ns_add(source_timestamp_ns, value))
    None => None
  }
}

///|
fn core_expired_at(expires_at_ns : Int64?, now_ms : Int64) -> Bool {
  match expires_at_ns {
    Some(expires_at_ns) => core_ms_to_ns(now_ms) >= expires_at_ns
    None => false
  }
}

///|
fn core_lifespan_cutoff_ns(now_ms : Int64, lifespan_ns : Int64) -> Int64 {
  let now_ns = core_ms_to_ns(now_ms)
  if lifespan_ns > 0L && now_ns < -CORE_INT64_MAX + lifespan_ns {
    -CORE_INT64_MAX
  } else {
    now_ns - lifespan_ns
  }
}

///|
fn core_publisher_sample_bytes(
  publisher : CorePublisher,
  payload : Bytes,
  related_sample_identity : @rtps_core.SampleIdentity?,
) -> Int32 {
  let data = @rtps_core.DataSubmessage::new(
    @rtps_core.EntityId::unknown(),
    publisher.endpoint_guid.entity_id(),
    1L,
    payload,
  )
  let data = match related_sample_identity {
    Some(identity) => data.with_related_sample_identity(identity)
    None => data
  }
  data.to_payload_length()
}

///|
fn core_publisher_history_bytes(publisher : CorePublisher) -> Int32 {
  let mut total = 0
  for sample in publisher.history {
    total += sample.bytes
  }
  total
}

///|
fn core_prune_subscription_queue(
  subscription : CoreSubscription,
  now_ms : Int64,
) -> Int32 {
  let mut removed = 0
  let mut index = 0
  while index < subscription.queue.length() {
    let sample = subscription.queue[index]
    if core_expired_at(sample.expires_at_ns, now_ms) {
      ignore(subscription.queue.remove(index))
      removed += 1
    } else {
      index += 1
    }
  }
  removed
}

///|
fn core_prune_client_responses(
  client : CoreServiceClient,
  now_ms : Int64,
) -> Int32 {
  let mut removed = 0
  let mut index = 0
  while index < client.responses.length() {
    let response = client.responses[index]
    if core_expired_at(response.expires_at_ns, now_ms) {
      ignore(client.responses.remove(index))
      removed += 1
    } else {
      index += 1
    }
  }
  removed
}

///|
fn core_prune_server_requests(
  server : CoreServiceServer,
  now_ms : Int64,
) -> Int32 {
  let mut removed = 0
  let mut index = 0
  while index < server.pending_requests.length() {
    let request = server.pending_requests[index]
    if core_expired_at(request.expires_at_ns, now_ms) {
      ignore(server.pending_requests.remove(index))
      let mut issued_index = 0
      while issued_index < server.issued.length() {
        if server.issued[issued_index] == request.token {
          ignore(server.issued.remove(issued_index))
        } else {
          issued_index += 1
        }
      }
      removed += 1
    } else {
      index += 1
    }
  }
  removed
}

///|
fn DdsCore::expire_publisher_lifespan(
  self : DdsCore,
  publisher : CorePublisher,
  now_ms : Int64,
) -> Unit {
  ignore(self)
  let lifespan_ns = match publisher.lifespan_ns {
    Some(value) => value
    None => return
  }
  let cutoff_ns = core_lifespan_cutoff_ns(now_ms, lifespan_ns)
  let mut has_expired = false
  for sample in publisher.history {
    if core_ms_to_ns(sample.write_time_ms) <= cutoff_ns {
      has_expired = true
      break
    }
  }
  if has_expired {
    let retained : Array[CorePublisherSample] = []
    for sample in publisher.history {
      if core_ms_to_ns(sample.write_time_ms) > cutoff_ns {
        retained.push(sample)
      }
    }
    publisher.history = retained
  }
  for target in publisher.targets {
    match target.writer {
      Reliable(state) => {
        ignore(state.expire_history_before(cutoff_ns))
        if state.history_length() == 0 {
          target.next_heartbeat_ms = None
        }
      }
      BestEffort(_) => ()
    }
  }
}

///|
/// Whether any open local endpoint has a finite lifespan and therefore needs
/// sample expiry work.
fn core_has_finite_lifespan(self : DdsCore) -> Bool {
  for publisher in self.publishers {
    if !publisher.closed {
      match publisher.lifespan_ns {
        Some(_) => return true
        None => ()
      }
    }
  }
  for subscription in self.subscriptions {
    if !subscription.closed {
      match subscription.lifespan_ns {
        Some(_) => return true
        None => ()
      }
    }
  }
  false
}

///|
/// Remove samples whose lifespan elapsed at `now_ms` from publisher histories,
/// remote target histories, subscription queues, and service queues.
fn DdsCore::expire_lifespan(self : DdsCore, now_ms : Int64) -> Unit {
  if !core_has_finite_lifespan(self) {
    return
  }
  for publisher in self.publishers {
    if !publisher.closed {
      self.expire_publisher_lifespan(publisher, now_ms)
    }
  }
  for subscription in self.subscriptions {
    if !subscription.closed {
      match subscription.lifespan_ns {
        Some(_) => ignore(core_prune_subscription_queue(subscription, now_ms))
        None => ()
      }
    }
  }
  for client in self.service_clients {
    if !client.closed {
      ignore(core_prune_client_responses(client, now_ms))
    }
  }
  for server in self.service_servers {
    if !server.closed {
      ignore(core_prune_server_requests(server, now_ms))
    }
  }
}

///|
fn lifespan_next_deadline_ms(self : DdsCore) -> Int64? {
  if !core_has_finite_lifespan(self) {
    return None
  }
  let mut deadline : Int64? = None
  for publisher in self.publishers {
    if publisher.closed {
      continue
    }
    match publisher.lifespan_ns {
      Some(lifespan_ns) => {
        for sample in publisher.history {
          let expires_at_ns = core_ns_add(
            core_ms_to_ns(sample.write_time_ms),
            lifespan_ns,
          )
          deadline = core_min_deadline(
            deadline,
            core_ns_deadline_ms(expires_at_ns),
          )
        }
        for target in publisher.targets {
          match target.writer {
            Reliable(state) =>
              match state.earliest_history_timestamp_ns() {
                Some(timestamp_ns) =>
                  deadline = core_min_deadline(
                    deadline,
                    core_ns_deadline_ms(core_ns_add(timestamp_ns, lifespan_ns)),
                  )
                None => ()
              }
            BestEffort(_) => ()
          }
        }
      }
      None => ()
    }
  }
  for subscription in self.subscriptions {
    if subscription.closed {
      continue
    }
    match subscription.lifespan_ns {
      None => continue
      Some(_) => ()
    }
    for sample in subscription.queue {
      match sample.expires_at_ns {
        Some(expires_at_ns) =>
          deadline = core_min_deadline(
            deadline,
            core_ns_deadline_ms(expires_at_ns),
          )
        None => ()
      }
    }
  }
  for client in self.service_clients {
    if client.closed {
      continue
    }
    if client.responses.length() == 0 {
      continue
    }
    for response in client.responses {
      match response.expires_at_ns {
        Some(expires_at_ns) =>
          deadline = core_min_deadline(
            deadline,
            core_ns_deadline_ms(expires_at_ns),
          )
        None => ()
      }
    }
  }
  for server in self.service_servers {
    if server.closed {
      continue
    }
    if server.pending_requests.length() == 0 {
      continue
    }
    for request in server.pending_requests {
      match request.expires_at_ns {
        Some(expires_at_ns) =>
          deadline = core_min_deadline(
            deadline,
            core_ns_deadline_ms(expires_at_ns),
          )
        None => ()
      }
    }
  }
  deadline
}
