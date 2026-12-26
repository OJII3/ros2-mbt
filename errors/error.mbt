///|
#derive(Eq, Debug)
pub(all) enum ErrorKind {
  InvalidArgument
  NotFound
  InvalidData
  Unsupported
  CapacityExceeded
  Io
  Protocol
  Timeout
  InvalidState
}

///|
/// Structured error returned by ROS 2, RTPS, CDR, and transport APIs.
///
/// `kind()` and `message()` describe the outermost error. `context()` adds an
/// optional description of the operation that failed, and `cause()` preserves
/// an underlying structured error. Wrapping with `with_context` keeps the
/// original `kind()` so callers can still distinguish I/O, invalid-data, and
/// capacity failures. `to_string()` renders the full context/cause chain,
/// while equality compares the complete chain.
#derive(Eq, Debug)
pub struct RosError {
  priv kind : ErrorKind
  priv message : String
  priv context : String?
  priv cause : RosError?
}

///|
pub fn RosError::new(kind : ErrorKind, message : String) -> RosError {
  { kind, message, context: None, cause: None, }
}

///|
pub fn RosError::invalid_argument(message : String) -> RosError {
  RosError::new(InvalidArgument, message)
}

///|
pub fn RosError::not_found(message : String) -> RosError {
  RosError::new(NotFound, message)
}

///|
pub fn RosError::invalid_data(message : String) -> RosError {
  RosError::new(InvalidData, message)
}

///|
pub fn RosError::unsupported(message : String) -> RosError {
  RosError::new(Unsupported, message)
}

///|
pub fn RosError::capacity_exceeded(message : String) -> RosError {
  RosError::new(CapacityExceeded, message)
}

///|
pub fn RosError::io(message : String) -> RosError {
  RosError::new(Io, message)
}

///|
pub fn RosError::protocol(message : String) -> RosError {
  RosError::new(Protocol, message)
}

///|
pub fn RosError::timeout(message : String) -> RosError {
  RosError::new(Timeout, message)
}

///|
pub fn RosError::invalid_state(message : String) -> RosError {
  RosError::new(InvalidState, message)
}

///|
pub fn RosError::with_context(self : RosError, context : String) -> RosError {
  {
    kind: self.kind,
    message: self.message,
    context: Some(context),
    cause: Some(self),
  }
}

///|
pub fn RosError::wrap(
  cause : RosError,
  kind : ErrorKind,
  message : String,
) -> RosError {
  { kind, message, context: None, cause: Some(cause), }
}

///|
pub fn RosError::kind(self : RosError) -> ErrorKind {
  self.kind
}

///|
pub fn RosError::message(self : RosError) -> String {
  self.message
}

///|
pub fn RosError::context(self : RosError) -> String? {
  self.context
}

///|
pub fn RosError::cause(self : RosError) -> RosError? {
  self.cause
}

///|
pub fn RosError::to_string(self : RosError) -> String {
  match (self.context, self.cause) {
    (Some(context), Some(cause)) => context + ": " + cause.to_string()
    (Some(context), None) => context + ": " + self.message
    (None, Some(cause)) =>
      if self.message.length() == 0 {
        cause.to_string()
      } else {
        self.message + ": " + cause.to_string()
      }
    (None, None) => self.message
  }
}

///|
pub impl Show for RosError with fn to_string(self) {
  RosError::to_string(self)
}
