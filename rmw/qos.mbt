///|
/// ROS 2 CDR data representation identifiers.
pub const DATA_REPRESENTATION_XCDR1 : UInt16 = 0

///|
/// ROS 2 CDR data representation identifiers.
pub const DATA_REPRESENTATION_XCDR2 : UInt16 = 2

///|
/// The default ROS 2 deadline, lifespan, and liveliness lease duration.
///
/// Mirrors `RMW_DURATION_UNSPECIFIED`. QoS compatibility follows
/// `rmw_dds_common`: an offered unspecified deadline or liveliness lease
/// duration only satisfies an unspecified request, while a requested
/// unspecified duration accepts any valid offered duration. An explicit
/// `Duration::infinite()` is distinct from unspecified and is ordered after
/// every finite duration. Lifespan is not part of QoS compatibility and is not
/// compared.
pub const DURATION_UNSPECIFIED_SECONDS : UInt64 = 0UL

///|
/// The nanoseconds component of `RMW_DURATION_UNSPECIFIED`.
pub const DURATION_UNSPECIFIED_NANOSECONDS : UInt64 = 0UL

///|
/// The infinite duration sentinel, mirroring `RMW_DURATION_INFINITE`.
pub const DURATION_INFINITE_SECONDS : UInt64 = 9223372036UL

///|
/// The nanoseconds component of `RMW_DURATION_INFINITE`.
pub const DURATION_INFINITE_NANOSECONDS : UInt64 = 854775807UL

///|
/// A ROS 2 rmw time duration (`rmw_time_t`).
#derive(Eq, Debug)
pub struct Duration {
  priv sec : UInt64
  priv nsec : UInt64
}

///|
/// Create a duration from seconds and nanoseconds.
///
/// Use `Duration::is_valid` to reject invalid durations. Constructors keep
/// the raw components so that malformed values can be represented and
/// diagnosed by validation.
pub fn Duration::new(sec : UInt64, nsec : UInt64) -> Duration {
  { sec, nsec, }
}

///|
/// Create a duration from whole seconds.
pub fn Duration::from_seconds(seconds : UInt64) -> Duration {
  { sec: seconds, nsec: 0UL, }
}

///|
/// Return the zero/unspecified duration (`RMW_DURATION_UNSPECIFIED`).
///
/// This is distinct from `Duration::infinite()`. In QoS compatibility an
/// offered unspecified deadline or liveliness lease duration only satisfies an
/// unspecified request, while a requested unspecified duration accepts any
/// valid offered duration, matching `rmw_dds_common`. Lifespan is not part of
/// QoS compatibility and is not compared.
pub fn Duration::unspecified() -> Duration {
  { sec: DURATION_UNSPECIFIED_SECONDS, nsec: DURATION_UNSPECIFIED_NANOSECONDS, }
}

///|
/// Return the infinite duration (`RMW_DURATION_INFINITE`).
pub fn Duration::infinite() -> Duration {
  { sec: DURATION_INFINITE_SECONDS, nsec: DURATION_INFINITE_NANOSECONDS, }
}

///|
/// Return the seconds component.
pub fn Duration::sec(self : Duration) -> UInt64 {
  self.sec
}

///|
/// Return the nanoseconds component.
pub fn Duration::nsec(self : Duration) -> UInt64 {
  self.nsec
}

///|
/// Return whether this is `RMW_DURATION_UNSPECIFIED`.
pub fn Duration::is_unspecified(self : Duration) -> Bool {
  self.sec == 0UL && self.nsec == 0UL
}

///|
/// Return whether this is `RMW_DURATION_INFINITE`.
pub fn Duration::is_infinite(self : Duration) -> Bool {
  self.sec == DURATION_INFINITE_SECONDS &&
  self.nsec == DURATION_INFINITE_NANOSECONDS
}

///|
/// Validate the nanoseconds component and the infinite-duration bound.
pub fn Duration::is_valid(self : Duration) -> Bool {
  @spec.duration_is_valid(self.sec, self.nsec)
}

///|
/// Return whether an offered duration satisfies a requested duration.
///
/// An offered unspecified duration only satisfies an unspecified request. A
/// requested unspecified duration accepts any valid offered duration. Once
/// both durations are specified, the offered duration must not be longer than
/// the requested duration, with the infinite sentinel ordered after every
/// finite duration. This mirrors `rmw_dds_common`'s three-state deadline and
/// liveliness lease compatibility rule.
fn Duration::satisfies_offered(self : Duration, requested : Duration) -> Bool {
  @spec.duration_satisfies_offered(
    self.sec,
    self.nsec,
    requested.sec,
    requested.nsec,
  )
}

///|
/// QoS reliability policy (`rmw_qos_reliability_policy_t`).
#derive(Eq, Debug)
pub(all) enum Reliability {
  BestEffort
  Reliable
}

///|
/// QoS durability policy (`rmw_qos_durability_policy_t`).
#derive(Eq, Debug)
pub(all) enum Durability {
  Volatile
  TransientLocal
}

///|
/// QoS history policy (`rmw_qos_history_policy_t`).
#derive(Eq, Debug)
pub(all) enum History {
  KeepLast
  KeepAll
}

///|
/// QoS liveliness policy (`rmw_qos_liveliness_policy_t`).
#derive(Eq, Debug)
pub(all) enum Liveliness {
  Automatic
  ManualByNode
  ManualByTopic
}

///|
/// A ROS 2 QoS profile.
///
/// Mirrors `rmw_qos_profile_t`: history, depth, reliability, durability,
/// deadline, lifespan, liveliness, liveliness lease duration, and
/// ROS-namespace-convention handling. `data_representation` is carried as an
/// extension for middleware endpoint metadata.
#derive(Eq, Debug)
pub struct Qos {
  priv reliability : Reliability
  priv durability : Durability
  priv history : History
  priv depth : Int32
  priv deadline : Duration
  priv lifespan : Duration
  priv liveliness : Liveliness
  priv liveliness_lease_duration : Duration
  priv data_representation : Array[UInt16]
  priv avoid_ros_namespace_conventions : Bool
}

///|
/// Create a QoS profile with the ROS 2 defaults for duration and data
/// representation fields.
pub fn Qos::new(
  reliability : Reliability,
  durability : Durability,
  history : History,
  depth : Int32,
) -> Qos {
  {
    reliability,
    durability,
    history,
    depth,
    deadline: Duration::unspecified(),
    lifespan: Duration::unspecified(),
    liveliness: Automatic,
    liveliness_lease_duration: Duration::unspecified(),
    data_representation: [DATA_REPRESENTATION_XCDR1],
    avoid_ros_namespace_conventions: false,
  }
}

///|
/// Return a copy with the given deadline.
pub fn Qos::with_deadline(self : Qos, deadline : Duration) -> Qos {
  { ..self, deadline, }
}

///|
/// Return a copy with the given reliability policy.
pub fn Qos::with_reliability(self : Qos, reliability : Reliability) -> Qos {
  { ..self, reliability, }
}

///|
/// Return a copy with the given durability policy.
pub fn Qos::with_durability(self : Qos, durability : Durability) -> Qos {
  { ..self, durability, }
}

///|
/// Return a copy with the given history policy.
pub fn Qos::with_history(self : Qos, history : History) -> Qos {
  { ..self, history, }
}

///|
/// Return a copy with the given history depth.
pub fn Qos::with_depth(self : Qos, depth : Int32) -> Qos {
  { ..self, depth, }
}

///|
/// Return a copy with the given lifespan.
pub fn Qos::with_lifespan(self : Qos, lifespan : Duration) -> Qos {
  { ..self, lifespan, }
}

///|
/// Return a copy with the given liveliness policy.
pub fn Qos::with_liveliness(self : Qos, liveliness : Liveliness) -> Qos {
  { ..self, liveliness, }
}

///|
/// Return a copy with the given liveliness lease duration.
pub fn Qos::with_liveliness_lease_duration(
  self : Qos,
  liveliness_lease_duration : Duration,
) -> Qos {
  { ..self, liveliness_lease_duration, }
}

///|
/// Return a copy with the given data representation set.
pub fn Qos::with_data_representation(
  self : Qos,
  data_representation : Array[UInt16],
) -> Qos {
  { ..self, data_representation: data_representation.copy(), }
}

///|
/// Return a copy that opts out of ROS namespace conventions when supported.
pub fn Qos::with_avoid_ros_namespace_conventions(
  self : Qos,
  avoid_ros_namespace_conventions : Bool,
) -> Qos {
  { ..self, avoid_ros_namespace_conventions, }
}

///|
/// Return the reliability policy.
pub fn Qos::reliability(self : Qos) -> Reliability {
  self.reliability
}

///|
/// Return the durability policy.
pub fn Qos::durability(self : Qos) -> Durability {
  self.durability
}

///|
/// Return the history policy.
pub fn Qos::history(self : Qos) -> History {
  self.history
}

///|
/// Return the history depth.
pub fn Qos::depth(self : Qos) -> Int32 {
  self.depth
}

///|
/// Return the deadline duration.
pub fn Qos::deadline(self : Qos) -> Duration {
  self.deadline
}

///|
/// Return the lifespan duration.
pub fn Qos::lifespan(self : Qos) -> Duration {
  self.lifespan
}

///|
/// Return the liveliness policy.
pub fn Qos::liveliness(self : Qos) -> Liveliness {
  self.liveliness
}

///|
/// Return the liveliness lease duration.
pub fn Qos::liveliness_lease_duration(self : Qos) -> Duration {
  self.liveliness_lease_duration
}

///|
/// Return the supported CDR data representations.
pub fn Qos::data_representation(self : Qos) -> Array[UInt16] {
  self.data_representation.copy()
}

///|
/// Return whether ROS namespace conventions are bypassed.
pub fn Qos::avoid_ros_namespace_conventions(self : Qos) -> Bool {
  self.avoid_ros_namespace_conventions
}

///|
/// Validate a QoS profile.
///
/// KEEP_LAST requires a positive depth, durations must be finite or the
/// infinite sentinel, and the data representation set must be non-empty and
/// contain only known representations.
pub fn Qos::validate(self : Qos) -> Result[Unit, @errors.RosError] {
  if !@spec.qos_depth_valid(self.history == KeepLast, self.depth) {
    if self.depth < 0 {
      return Err(
        @errors.RosError::invalid_argument(
          "a ROS QoS history depth must not be negative",
        ),
      )
    } else {
      return Err(
        @errors.RosError::invalid_argument(
          "a ROS QoS KEEP_LAST history depth must be positive",
        ),
      )
    }
  }
  if !@spec.duration_is_valid(self.deadline.sec(), self.deadline.nsec()) {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS QoS deadline duration is invalid",
      ),
    )
  }
  if !@spec.duration_is_valid(self.lifespan.sec(), self.lifespan.nsec()) {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS QoS lifespan duration is invalid",
      ),
    )
  }
  if !@spec.duration_is_valid(
      self.liveliness_lease_duration.sec(),
      self.liveliness_lease_duration.nsec(),
    ) {
    return Err(
      @errors.RosError::invalid_argument(
        "the ROS QoS liveliness lease duration is invalid",
      ),
    )
  }
  let representations : FixedArray[UInt16] = FixedArray::from_array(
    self.data_representation,
  )
  if !@spec.data_representation_is_valid(representations) {
    if representations.length() == 0 {
      return Err(
        @errors.RosError::invalid_argument(
          "the ROS QoS data representation must not be empty",
        ),
      )
    } else {
      return Err(
        @errors.RosError::invalid_argument(
          "the ROS QoS data representation is not XCDR1 or XCDR2",
        ),
      )
    }
  }
  Ok(())
}

///|
/// The ROS 2 default QoS profile: reliable, volatile, KEEP_LAST(10).
pub fn Qos::default() -> Qos {
  Qos::new(Reliable, Volatile, KeepLast, 10)
}

///|
/// The ROS 2 system default profile.
///
/// In this model `Qos::system_default()` resolves to
/// reliable/volatile/KEEP_LAST(10), matching `Qos::default()`. ROS 2's actual
/// `SYSTEM_DEFAULT` QoS profile is implementation-defined.
pub fn Qos::system_default() -> Qos {
  Qos::default()
}

///|
/// A reliable, volatile, KEEP_LAST profile.
pub fn Qos::reliable(depth~ : Int32 = 10) -> Qos {
  Qos::new(Reliable, Volatile, KeepLast, depth)
}

///|
/// A best-effort, volatile, KEEP_LAST profile.
pub fn Qos::best_effort(depth~ : Int32 = 10) -> Qos {
  Qos::new(BestEffort, Volatile, KeepLast, depth)
}

///|
/// A reliable, transient-local, KEEP_LAST profile.
pub fn Qos::transient_local(depth~ : Int32 = 10) -> Qos {
  Qos::new(Reliable, TransientLocal, KeepLast, depth)
}

///|
/// The ROS 2 sensor-data QoS profile: best effort, volatile, KEEP_LAST(5).
pub fn Qos::sensor_data() -> Qos {
  Qos::best_effort(depth=5)
}

///|
/// The ROS 2 services default QoS profile.
pub fn Qos::services_default() -> Qos {
  Qos::new(Reliable, Volatile, KeepLast, 10)
}

///|
/// Check whether this offered QoS satisfies a requested QoS.
///
/// Follows the ROS 2 RMW QoS compatibility rules with this model's duration
/// convention:
/// reliability and durability must be at least as strong as requested, the
/// offered deadline must not be looser than requested, an offered `Automatic`
/// liveliness cannot satisfy a requested `ManualByTopic` liveliness (other
/// liveliness combinations are compatible, matching
/// `rmw_dds_common`), the offered liveliness lease must not be longer than
/// requested, and the data representations must intersect. Deadline and
/// liveliness lease durations use the three-state rule of `rmw_dds_common`: an
/// offered unspecified duration only satisfies an unspecified request, a
/// requested unspecified duration accepts any valid offered duration, and
/// otherwise the offered duration must not be longer than the requested one
/// (with the infinite sentinel ordered after every finite duration). Lifespan
/// is not part of QoS compatibility and is not compared. Both profiles must
/// pass `Qos::validate`; malformed or unknown profiles are never compatible.
pub fn Qos::compatible_with(self : Qos, requested : Qos) -> Bool {
  match self.validate() {
    Ok(_) => ()
    Err(_) => return false
  }
  match requested.validate() {
    Ok(_) => ()
    Err(_) => return false
  }
  let offered_representations : FixedArray[UInt16] = FixedArray::from_array(
    self.data_representation,
  )
  let requested_representations : FixedArray[UInt16] = FixedArray::from_array(
    requested.data_representation,
  )
  @spec.reliability_compatible(
    self.reliability == Reliable,
    requested.reliability == Reliable,
  ) &&
  @spec.durability_compatible(
    self.durability == TransientLocal,
    requested.durability == TransientLocal,
  ) &&
  self.deadline.satisfies_offered(requested.deadline) &&
  @spec.liveliness_compatible(
    self.liveliness == Automatic,
    requested.liveliness == ManualByTopic,
  ) &&
  self.liveliness_lease_duration.satisfies_offered(
    requested.liveliness_lease_duration,
  ) &&
  @spec.representation_intersects(
    offered_representations, requested_representations,
  )
}
