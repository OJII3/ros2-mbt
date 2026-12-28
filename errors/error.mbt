///|
/// Machine-readable category of a `RosError`.
///
/// `to_string()` renders these kinds as lowercase labels such as
/// `"invalid argument"` or `"io error"`.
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
/// capacity failures. `source_error()` returns the original MoonBit `Error`
/// when the error was converted with `from_error`.
///
/// Display contract: `to_string()` starts with the lowercase kind label of
/// `kind()` (`"invalid argument: ..."`, `"io error: ..."`), followed by the
/// context chain and message. A cause whose kind equals its parent's kind is
/// rendered without repeating the label, so `with_context` chains read as
/// `"invalid data: failed to read record: bad record length"`. Equality
/// compares kind, message, context, cause chain, and the text of any preserved
/// MoonBit error.
#derive(Eq, Debug)
pub struct RosError {
  priv kind : ErrorKind
  priv message : String
  priv context : String?
  priv cause : RosError?
  priv source : ErrorSource?
}

///|
/// MoonBit `Error` retained for `source_error()` together with its rendered
/// text.
///
/// MoonBit's `Error` implements neither `Eq` nor `Debug`, so the wrapper
/// compares and prints the text; the original error value is still kept.
priv struct ErrorSource {
  error : Error
  text : String
}

///|
impl Eq for ErrorSource with fn equal(self, other) {
  self.text == other.text
}

///|
impl Debug for ErrorSource with fn to_repr(self) {
  Repr(self.text)
}

///|
pub fn RosError::new(kind : ErrorKind, message : String) -> RosError {
  { kind, message, context: None, cause: None, source: None, }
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
/// Converts a MoonBit `Error` into a `RosError` of `kind`.
///
/// The rendered error text becomes `message()`, and the original `Error` is
/// kept so `source_error()` can return it. MoonBit's `Error` cannot be
/// inspected generically, so callers choose the `kind` of the failing
/// operation. `to_string()` includes both that kind and the error text.
pub fn RosError::from_error(kind : ErrorKind, err : Error) -> RosError {
  let text = Error::to_string(err)
  {
    kind,
    message: text,
    context: None,
    cause: None,
    source: Some({ error: err, text, }),
  }
}

///|
/// Converts a MoonBit `Error` from an I/O operation into an `Io` `RosError`,
/// preserving the original error for `source_error()`.
pub fn RosError::io_error(err : Error) -> RosError {
  RosError::from_error(Io, err)
}

///|
/// Returns the original MoonBit `Error` retained by `from_error`, or `None`
/// for errors built directly from a kind and message.
pub fn RosError::source_error(self : RosError) -> Error? {
  match self.source {
    Some(source) => Some(source.error)
    None => None
  }
}

///|
pub fn RosError::with_context(self : RosError, context : String) -> RosError {
  {
    kind: self.kind,
    message: self.message,
    context: Some(context),
    cause: Some(self),
    source: self.source,
  }
}

///|
pub fn RosError::wrap(
  cause : RosError,
  kind : ErrorKind,
  message : String,
) -> RosError {
  { kind, message, context: None, cause: Some(cause), source: cause.source, }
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
fn kind_label(kind : ErrorKind) -> String {
  match kind {
    InvalidArgument => "invalid argument"
    NotFound => "not found"
    InvalidData => "invalid data"
    Unsupported => "unsupported"
    CapacityExceeded => "capacity exceeded"
    Io => "io error"
    Protocol => "protocol error"
    Timeout => "timeout"
    InvalidState => "invalid state"
  }
}

///|
fn RosError::render(self : RosError, include_kind : Bool) -> String {
  let detail = match (self.context, self.cause) {
    (Some(context), Some(cause)) =>
      context + ": " + cause.render(cause.kind != self.kind)
    (Some(context), None) =>
      if self.message.length() == 0 {
        context
      } else {
        context + ": " + self.message
      }
    (None, Some(cause)) => {
      let cause_text = cause.render(cause.kind != self.kind)
      if self.message.length() == 0 {
        cause_text
      } else {
        self.message + ": " + cause_text
      }
    }
    (None, None) => self.message
  }
  if include_kind {
    if detail.length() == 0 {
      kind_label(self.kind)
    } else {
      kind_label(self.kind) + ": " + detail
    }
  } else {
    detail
  }
}

///|
/// Renders the error as `<kind>: <detail>` following the display contract
/// documented on `RosError`.
pub fn RosError::to_string(self : RosError) -> String {
  self.render(true)
}

///|
pub impl Show for RosError with fn to_string(self) {
  RosError::to_string(self)
}
