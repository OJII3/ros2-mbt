///|
/// Coarse, actionable category of a library error.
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
/// Create an error with an explicit category and message.
pub fn RosError::new(kind : ErrorKind, message : String) -> RosError {
  { kind, message, context: None, cause: None, }
}

///|
/// Create an `InvalidArgument` error.
pub fn RosError::invalid_argument(message : String) -> RosError {
  RosError::new(InvalidArgument, message)
}

///|
/// Create a `NotFound` error.
pub fn RosError::not_found(message : String) -> RosError {
  RosError::new(NotFound, message)
}

///|
/// Create an `InvalidData` error.
pub fn RosError::invalid_data(message : String) -> RosError {
  RosError::new(InvalidData, message)
}

///|
/// Create an `Unsupported` error.
pub fn RosError::unsupported(message : String) -> RosError {
  RosError::new(Unsupported, message)
}

///|
/// Create a `CapacityExceeded` error.
pub fn RosError::capacity_exceeded(message : String) -> RosError {
  RosError::new(CapacityExceeded, message)
}

///|
/// Create an `Io` error.
pub fn RosError::io(message : String) -> RosError {
  RosError::new(Io, message)
}

///|
/// Create a `Protocol` error.
pub fn RosError::protocol(message : String) -> RosError {
  RosError::new(Protocol, message)
}

///|
/// Create a `Timeout` error.
pub fn RosError::timeout(message : String) -> RosError {
  RosError::new(Timeout, message)
}

///|
/// Create an `InvalidState` error.
pub fn RosError::invalid_state(message : String) -> RosError {
  RosError::new(InvalidState, message)
}

///|
/// Wrap this error with a description of the failing operation, preserving its
/// category, message, and full cause chain.
pub fn RosError::with_context(self : RosError, context : String) -> RosError {
  {
    kind: self.kind,
    message: self.message,
    context: Some(context),
    cause: Some(self),
  }
}

///|
/// Wrap `cause` in a new error with an explicit category and message.
pub fn RosError::wrap(
  cause : RosError,
  kind : ErrorKind,
  message : String,
) -> RosError {
  { kind, message, context: None, cause: Some(cause), }
}

///|
/// Return the error category.
pub fn RosError::kind(self : RosError) -> ErrorKind {
  self.kind
}

///|
/// Return the human-readable error message.
pub fn RosError::message(self : RosError) -> String {
  self.message
}

///|
/// Return the optional operation context added by `with_context`.
pub fn RosError::context(self : RosError) -> String? {
  self.context
}

///|
/// Return the underlying structured cause, if any.
pub fn RosError::cause(self : RosError) -> RosError? {
  self.cause
}

///|
/// Render this error together with its context and cause chain.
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
