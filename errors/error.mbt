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
#derive(Eq, Debug)
pub struct RosError {
  priv kind : ErrorKind
  priv message : String
}

///|
/// Create an error with an explicit category and message.
pub fn RosError::new(kind : ErrorKind, message : String) -> RosError {
  { kind, message, }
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
/// Return the human-readable error message.
pub fn RosError::to_string(self : RosError) -> String {
  self.message
}

///|
pub impl Show for RosError with fn to_string(self) {
  RosError::to_string(self)
}
