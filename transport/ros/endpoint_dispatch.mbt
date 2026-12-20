///|
/// A versioned condition notification used to wake tasks waiting for queued
/// endpoint traffic or graph changes without losing wakeups.
priv struct RosDispatchSignal {
  mut version : UInt64
  changed : @async.Cond
  mut closed : Bool
}

///|
fn RosDispatchSignal::new() -> RosDispatchSignal {
  { version: 0UL, changed: Cond(), closed: false, }
}

///|
fn RosDispatchSignal::notify(self : RosDispatchSignal) -> Unit {
  self.version += 1UL
  self.changed.broadcast()
}

///|
fn RosDispatchSignal::close(self : RosDispatchSignal) -> Unit {
  if !self.closed {
    self.closed = true
    self.notify()
  }
}

///|
async fn RosDispatchSignal::wait_after(
  self : RosDispatchSignal,
  version : UInt64,
) -> Unit {
  while self.version == version && !self.closed {
    self.changed.wait()
  }
}
