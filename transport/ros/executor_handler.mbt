///|
/// How many times one registered handler is polled in one executor pass before
/// the pass reports remaining work.
const EXECUTOR_HANDLER_WORK_PER_PASS : Int32 = 8

///|
/// A handler an `Executor` polls alongside subscription and timer callbacks.
///
/// `poll` runs on the executor loop and must not block: it performs at most one
/// unit of work and returns `Ok(true)` when it did work. The executor calls it
/// again immediately, up to `EXECUTOR_HANDLER_WORK_PER_PASS` times per pass, and
/// reports remaining work so the loop does not sleep between units. `Ok(false)`
/// means there is nothing to do and the executor moves on.
///
/// A handler has no wakeup source of its own. It is polled after every executor
/// wakeup (participant change, timer deadline, and shutdown), so runtime
/// activity that bumps the participant change version, such as an arriving
/// service request, wakes it. Use a timer when a handler must run on a
/// schedule.
///
/// A handler error is recorded in `Executor::take_callback_errors` with
/// `CallbackErrorSource::Handler` carrying the handler name, and the executor
/// stops polling that handler for the rest of the pass. A handler that loses
/// the shutdown race is cancelled like any other callback; cleanup that must
/// finish can wrap it in `@async.protect_from_cancel`.
pub struct RosExecutorHandler {
  priv name : String
  priv source : CallbackErrorSource
  priv node_namespace : String
  priv node_name : String
  priv poll : async () -> Result[Bool, @errors.RosError]
}

///|
/// Create an executor-level handler named `name`.
///
/// An executor-level handler is not attached to a node, so its recorded errors
/// report empty node namespace and name. The name only labels errors; several
/// handlers may share a name.
pub fn RosExecutorHandler::new(
  name : String,
  poll : async () -> Result[Bool, @errors.RosError],
) -> RosExecutorHandler {
  RosExecutorHandler::with_source(Handler(name), "", "", poll)
}

///|
pub fn RosExecutorHandler::name(self : RosExecutorHandler) -> String {
  self.name
}

///|
fn RosExecutorHandler::with_source(
  source : CallbackErrorSource,
  node_namespace : String,
  node_name : String,
  poll : async () -> Result[Bool, @errors.RosError],
) -> RosExecutorHandler {
  let name = match source {
    Handler(name) => name
    Service(name) => name
    Subscription(name) => name
    Timer(period_ms) => period_ms.to_string()
  }
  { name, source, node_namespace, node_name, poll, }
}

///|
/// Register a handler the executor polls alongside subscription and timer
/// callbacks.
///
/// Registration fails with `InvalidState` while the executor is spinning or
/// after `shutdown`; call `reset` first. A handler name must not be empty
/// (`InvalidArgument`). Handlers are kept across `reset` and stay registered
/// until the executor is dropped, so a handler whose endpoint closed should
/// return `Ok(false)`.
pub fn Executor::add_handler(
  self : Executor,
  handler : RosExecutorHandler,
) -> Result[Unit, @errors.RosError] {
  if self.running {
    return Err(
      @errors.RosError::invalid_state(
        "cannot add an executor handler while the executor is spinning",
      ),
    )
  }
  if self.shutdown_requested {
    return Err(
      @errors.RosError::invalid_state(
        "cannot add an executor handler after the executor was shut down",
      ),
    )
  }
  if handler.name == "" {
    return Err(
      @errors.RosError::invalid_argument(
        "an executor handler name must not be empty",
      ),
    )
  }
  self.handlers.push(handler)
  Ok(())
}

///|
/// Register a service server handler so `Executor::spin` serves requests the
/// way it drains subscriptions and timers, without a task of its own.
///
/// Each poll takes at most one request, decodes it with `service_type`, calls
/// `handler`, and answers it with `respond_for`. A request whose handler
/// returns an error is discarded (not answered) and the error is recorded with
/// `CallbackErrorSource::Service` carrying the service name and the node that
/// owns the server. When the handler is cancelled by shutdown, the taken
/// request stays pending; answer or discard it explicitly if that matters.
///
/// Registration fails with `InvalidArgument` when `service_type` does not
/// describe the server's service, and with the `add_handler` errors otherwise.
pub fn[Req, Res] Executor::add_service_handler(
  self : Executor,
  server : RosServiceServer,
  service_type : @ros_endpoints.RosServiceType[Req, Res],
  handler : async (Req) -> Result[Res, @errors.RosError],
) -> Result[Unit, @errors.RosError] {
  if server.service() != service_type.service() {
    return Err(
      @errors.RosError::invalid_argument(
        "the service type does not match the service server",
      ),
    )
  }
  let poll = ros_service_handler_poll(server, service_type, handler)
  self.add_handler(
    RosExecutorHandler::with_source(
      Service(server.service_name()),
      server.node_namespace(),
      server.node_name(),
      poll,
    ),
  )
}

///|
/// Poll every registered handler once, draining each until it reports no work
/// or the per-pass bound is reached. Returns whether any handler still had
/// work left when the pass ended.
async fn Executor::process_handlers(
  self : Executor,
) -> Result[Bool, @errors.RosError] {
  let mut more_work = false
  let mut index = 0
  while index < self.handlers.length() {
    let handler = self.handlers[index]
    index += 1
    let mut processed = 0
    while processed < EXECUTOR_HANDLER_WORK_PER_PASS {
      if self.should_stop() {
        return Ok(false)
      }
      let mut did_work = false
      let outcome = self.run_callback(async fn() {
        match (handler.poll)() {
          Ok(value) => {
            did_work = value
            Ok(())
          }
          Err(message) => Err(message)
        }
      })
      match outcome {
        CallbackCancelled => return Ok(false)
        CallbackDone(result) =>
          match result {
            Ok(_) => if did_work { processed += 1 } else { break }
            Err(message) => {
              self.record_callback_error(
                CallbackError::new(
                  handler.source,
                  handler.node_namespace,
                  handler.node_name,
                  message,
                ),
              )
              if self.callback_error_policy == Stop {
                return Err(message)
              }
              break
            }
          }
      }
    }
    if processed >= EXECUTOR_HANDLER_WORK_PER_PASS {
      more_work = true
    }
  }
  Ok(more_work)
}
